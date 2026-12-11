// ca91c1392fd098a4, compute: ScreenProbes_TraceRays_BVH_Shared_ShaderBinning_WithFar. Its console code is d5f6125b52723fc9's
// (the listings differ only in the container's words at 0x00-0x14), and this file is that program's replacement.
// The screen probes' rays through the scene's ray-tracing structure, with a far segment: walks whose candidate body
// is the shader-binning record lookup (sites 1 to 3; site 3 continues site 2's ray beyond a distance), then two walks
// with a facing body (sites 4 and 5).
//
// The layer's translation of the console program turned into HLSL with its walks left in (bindings as the translation
// makes them, README "Bindings"; [WaveSize(32)] [numthreads(64, 1, 1)]: the console's wave of 64 as two host waves,
// whose exchanges through group-shared words 1024 to 1026 and their barriers are the translation's), with these
// changes, each marked where it is (`// site N`; offsets are the console listing's). The structure views are three
// places in the table at root parameter 1 (ca91c1392fd098a4.compute.views): view 0 (t248) at +0x00 (sites 1 and 3), view 1
// (t249) at +0x20 (site 2), view 2 (t250) at +0x80 (sites 4 and 5).
// - sites 1, 2 and 3, the walks from E 0x868 to X 0x11c8, E 0x16f8 to X 0x2170 and E 0x22a8 to X 0x2c00: host ray
//   queries of views 0, 1 and 0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES (the walks' cull multiplier 1 at 0xd88 / 0x1c10 /
//   0x27c0, with the instance's own facing flags), instance mask 0xda (0xc14 / 0x1a94 / 0x2644), t min 0, and the ray
//   the code holds at E (site 1: origin P + 1e-4 * direction; site 2 the same origin, t max the t the code holds after site 1; site 3 that
//   origin advanced along the ray by the code's distance, t max reduced by it). Each record body (opaque test
//   0xe94 / 0x1d1c / 0x28cc) runs in the Proceed loop for each non-opaque candidate and commits where its decision
//   does (J 0x1054 / 0x1ffc / 0x2a8c); it reads the candidate's t and, through the candidate's pointers (1 here), the
//   instance's +48 (InstanceID), +52 (contribution to the hit group index), +60 (0), the triangle's +48 (geometry
//   index << 8) and at site 2 also +52/+56 (primitive index), each the query's candidate value. The code after X
//   reads of the walk: the committed triangle and instance pointers (1 on a hit, 0 on a miss), t (the committed t,
//   else t max at E), the hit kind (0xFE front, 0xFF back), the barycentrics I and J (bary.x, bary.y), the body's
//   running values, which the body carries from candidate to candidate as the walk does, at site 1 the cap flag and
//   at sites 2 and 3 the pass count, which it compares with the cap (the stop, below). Its loads through the committed
//   pointers (after site 1, and after site 3 where they are site 3's pointers if it ran, else site 2's) are the
//   committed hit's instance +52 (contribution), +60 (0), +112 (InstanceIndex) and triangle +48 (geometry index
//   << 8), +52/+56 (primitive index): the committed hit of site 2, replaced by site 3's when site 3 commits one.
// - sites 4 and 5, the walks from E 0x2fb0 to X 0x3730 (for the lanes that enter it) and E 0x38f8 to X 0x4078: host
//   ray queries of view 2, RAY_FLAG_FORCE_NON_OPAQUE (cull multiplier 0 at 0x34c8 / 0x3e10, force field 8 at 0x34cc /
//   0x3e14), instance mask 0xff (instance +48 > 0xffffff, 0x335c / 0x3ca4), t min 0, origin P, the probe direction,
//   t max 10000. Each facing body (C 0x35cc / 0x3f14) runs in the Proceed loop for every candidate: it keeps the
//   least t of the front faces met and commits back faces (J, the select at 0x35e0 / after 0x3f14); the instance's
//   winding bit it XORs into the facing is 0 and the facing is the query's CandidateTriangleFrontFace, which holds the
//   instance's flip. The code after X reads the committed triangle pointer (1 / 0), t (the committed t, else 10000),
//   the front-face least t and the cap flag (the stop, below); it loads nothing through the walk's pointers.
// - The stop: the console's walks count their passes in a scalar register (s75 at sites 1 and 2, from 0x83c and
//   0x16a8; s74 at site 3 from 0x2288; s54 at site 4 from 0x2f84; s45 at site 5 from 0x38cc) and add 1 each pass. The
//   cap s72 is the dword at +0x78 of the pass constants (the view at +0x180 of the table at root parameter 1, loaded
//   at 0x5b8), which the title sets to 0xFFFF; here it is _1170, the program's own load of that dword. Each Proceed
//   loop counts the candidates it is entered for from 0 and, before the body runs for one, adds 1 and tests the count
//   against _1170 as its walk does; at the cap it ends the query (Abort) and leaves, the committed hit as it stands.
//   - Sites 1, 4 and 5 leave when the cap is at most the count (`s_cmp_le_u32` s72, count at 0xa2c / 0x3174 /
//     0x3abc) with their cap flag all ones (v42 / v47 / v49, else 0): the loop sets _1538 / _11079 / _13528 to all
//     ones there. The code after X reads the flag, not the count.
//   - Sites 2 and 3 have no flag: they copy the count to v22 each pass (0x1700 / 0x22b0) and go on while the cap is
//     above it (`s_cmp_gt_u32` s72, count at 0x18bc / 0x246c). The code after site 3 compares v22 with the cap
//     (`v_cmp_le_u32` s72, v22 at 0x2c64: _10348); v22 is site 3's count where it ran, else site 2's. The loops count
//     in _4820 / _7757, the values that compare reads (_10305).
//   - The console's count is one for the wave of 64, but every lane enters the walk at E with the others and only
//     leaves it, one pass a round for each lane still in, so for a lane still walking the wave's count is the lane's
//     own pass count, and v22 holds that of the lane's last pass; the host's count is the lane's own, in either of
//     the two host waves. A pass of the console's walk is a node visit and a pass of the candidate loop is a
//     candidate, and a ray meets at most as many candidates as it visits nodes: the host's stop never ends a ray the
//     console's would not have ended; it may let one go on that the console's would have ended, and the count the
//     code after sites 2 and 3 reads is at most the console's.
// - The walks' other registers keep their values at E: followed per lane through the console code from each X, with
//   the other walks as queries, no lane reads one before writing it.
// - The root loads before the walks (header +48) are gone; so are the walks' group-shared stacks and the eight LDS
//   meetings between the program's first exchange and its last exchanges, which ordered only the stacks; with the
//   walks goes the translation's bound on their loops (4096 passes).
// - Title memory by address (t254, u253), which only the walks and the loads through their pointers read, is not
//   declared (the host still binds it): no memory_copy_* read is left. The stores are the translation's.
// Not established: that the host's facing (CandidateTriangleFrontFace and the back-face cull) is the console's
// (the sign of the walk's triangle-test denominator, the instance's winding bit); that the ray flags the walks'
// multipliers select are those named above, which rests on the 9ac4b1d124bf5473 and f22a76fcb967ee59 readings of
// the same code; which of the body's running values each console register after X is (all are given as the body
// computes them).
// Not established either: that no running value of the record body at sites 2 and 3 takes the candidate's instance
// address, which the body still computes from the view's address words and the candidate's pointers (1): the
// compiler finds that address reaching the running values through the body's if-converted selects, in arms the
// candidate's own conditions were not followed through to rule out. The walk's other registers reach the bodies
// only in arms the candidate does not take (the compiled body does not depend on them).

#include "view_heap_layout.hlsli"

static uint _738;

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);
// The host top levels of the structure views (the table at root parameter 1: +0x00 sites 1 and 3, +0x20 site 2,
// +0x80 sites 4 and 5).
RaytracingAccelerationStructure scene0 : register(t248, space1);
RaytracingAccelerationStructure scene1 : register(t249, space1);
RaytracingAccelerationStructure scene2 : register(t250, space1);
// The committed hit of site 2, or of site 3 where it ran, whose pointers the code after site 3 loads through.
static uint rq23_contribution;
static uint rq23_geometry;
static uint rq23_instance_index;
static uint rq23_primitive;
cbuffer _44_46 : register(b0, space0)
{
    float4 _46_m0[4] : packoffset(c0);
};


// The views the code takes from the view heap by index, typed as the translation's handles.
Buffer<float4> heap_Buffer_float4(uint i) { Buffer<float4> r = ResourceDescriptorHeap[i]; return r; }
ByteAddressBuffer heap_ByteAddressBuffer(uint i) { ByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
RWBuffer<float4> heap_RWBuffer_float4(uint i) { RWBuffer<float4> r = ResourceDescriptorHeap[i]; return r; }
RWByteAddressBuffer heap_RWByteAddressBuffer(uint i) { RWByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }

static uint3 gl_WorkGroupID;
struct SPIRV_Cross_Input
{
    uint3 gl_WorkGroupID : SV_GroupID;
};

groupshared uint _50[1027];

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
    uint4 _63 = asuint(_46_m0[2u]);
    uint _65 = gl_WorkGroupID.x + _63.x;
    _50[1026u] = 0u;
    GroupMemoryBarrierWithGroupSync();
    uint _77;
    InterlockedAdd(_50[1026u], (WaveGetLaneIndex() == 0u) ? 32u : 0u, _77);
    uint _78 = WaveReadLaneFirst(_77);
    uint _81 = (_78 + WaveGetLaneIndex()) % 64u;
    uint4 _86 = asuint(_46_m0[1u]);
    uint _87 = _86.y;
    uint _90 = _86.x;
    uint _91 = _63.y;
    uint _92 = _63.z;
    uint _93 = _63.w;
    uint4 _96 = asuint(_46_m0[3u]);
    uint _97 = _96.x;
    uint _98 = _96.y;
    uint _100 = _78 + WaveGetLaneIndex();
    uint _101 = _100 & 63u;
    uint _103 = _96.z;
    uint _104 = _96.w;
    uint _108 = 1024u + ((_100 >> 6u) << 1u);
    uint _17239;
    uint _17240;
    uint _17241;
    uint _17242;
    if (_65 == 4294967295u)
    {
        _17239 = 65535u;
        _17240 = 0u;
        _17241 = 0u;
        _17242 = 0u;
    }
    else
    {
        uint _136 = (_65 << 7u) + _81;
        uint _137 = _65 * 12u;
        uint _139 = min(_136, 134217727u);
        uint _143 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_90 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(_139).x);
        uint _153 = asuint(asfloat(table_lists.Load<uint>((min((((_87 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _154 = min(_153, NULL_SLOT);
        uint _165 = asuint(asfloat(view_shifts.Load<uint>((min((min(_153, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _171 = _137 + _165;
        uint _179 = asuint(asfloat(heap_ByteAddressBuffer(_154).Load<uint>((min(((_171 < _165) ? _137 : _171), 2147483584u) >> 2u) * 4 + 0)));
        uint _180 = _137 + 4u;
        uint _181 = _180 + _165;
        float _188 = asfloat(heap_ByteAddressBuffer(_154).Load<uint>((min(((_181 < _165) ? _180 : _181), 2147483584u) >> 2u) * 4 + 0));
        uint _189 = _137 + 8u;
        uint _191 = _189 + _165;
        bool _200 = !(_188 >= 0.0f);
        bool _202 = 1073741823u < _143;
        uint _208 = min((((_90 + 608u) >> 5u) << 2u), 2147483584u);
        uint _218 = asuint(asfloat(table_lists.Load<uint>((min((((_87 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _219 = min(_218, NULL_SLOT);
        uint _228 = asuint(asfloat(view_shifts.Load<uint>((min((min(_218, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        bool _230 = _200 ? false : (!_202);
        uint _250 = _230 ? asuint(mad(0.0002441704273223876953125f, asfloat(_230 ? asuint(float(_230 ? (8191u & _143) : 0u)) : 0u), -1.0f)) : _143;
        uint _254 = _230 ? asuint(mad(0.0002441704273223876953125f, asfloat(_230 ? asuint(float(_230 ? ((_143 >> 13u) & 8191u) : _143)) : 0u), -1.0f)) : 0u;
        uint _257 = _230 ? (2147483647u & _250) : 31u;
        uint _261 = 76u + _228;
        float _269 = asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_261 < _228) ? 76u : _261), 2147483584u) >> 2u) * 4 + 0));
        uint _270 = 80u + _228;
        float _278 = asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_270 < _228) ? 80u : _270), 2147483584u) >> 2u) * 4 + 0));
        uint _279 = 40u + _228;
        uint _288 = 44u + _228;
        uint _297 = 48u + _228;
        uint _306 = 16u + _228;
        uint _315 = 20u + _228;
        uint _324 = 24u + _228;
        uint _333 = 28u + _228;
        uint _342 = 32u + _228;
        uint _350 = 36u + _228;
        uint _365 = min((((_90 + 896u) >> 5u) << 2u), 2147483584u);
        precise float _374 = 0.5f + asfloat(_230 ? asuint(float((_179 >> 13u) & 8191u)) : 0u);
        precise float _379 = 0.5f + asfloat(_230 ? asuint(float(_179 & 8191u)) : 0u);
        precise float _382 = _278 + _278;
        precise float _385 = _269 + _269;
        precise float _389 = (-0.0f) - asfloat(_230 ? asuint(_382) : 0u);
        float _396 = asfloat(_250);
        precise float _398 = 1.0f - abs(_396);
        float _406 = asfloat(_230 ? asuint(mad(_389, asfloat(_230 ? asuint(_374) : 0u), 1.0f)) : 0u);
        float _417 = asfloat(_254);
        precise float _419 = asfloat(_230 ? asuint(_398) : 0u) - abs(_417);
        float _422 = asfloat(_230 ? asuint(mad(asfloat(_230 ? asuint(_385) : 0u), asfloat(_230 ? asuint(_379) : 0u), -1.0f)) : 0u);
        float _435 = asfloat(_230 ? asuint(_419) : 0u);
        precise float _437 = 1.0f - abs(_435);
        float _440 = asfloat(_230 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_306 < _228) ? 16u : _306), 2147483584u) >> 2u) * 4 + 0)), _422, asfloat(_230 ? asuint(mad(_406, asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_315 < _228) ? 20u : _315), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_324 < _228) ? 24u : _324), 2147483584u) >> 2u) * 4 + 0)))) : 0u))) : 0u);
        precise float _441 = _188 * _440;
        bool _442 = _188 == 0.0f;
        float _448 = asfloat(_230 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_333 < _228) ? 28u : _333), 2147483584u) >> 2u) * 4 + 0)), _422, asfloat(_230 ? asuint(mad(_406, asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_342 < _228) ? 32u : _342), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_350 < _228) ? 36u : _350), 2147483584u) >> 2u) * 4 + 0)))) : 0u))) : 0u);
        precise float _449 = _188 * _448;
        float _455 = asfloat(_230 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_279 < _228) ? 40u : _279), 2147483584u) >> 2u) * 4 + 0)), _422, asfloat(_230 ? asuint(mad(_406, asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_288 < _228) ? 44u : _288), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_219).Load<uint>((min(((_297 < _228) ? 48u : _297), 2147483584u) >> 2u) * 4 + 0)))) : 4294967295u))) : 4294967295u);
        precise float _456 = _188 * _455;
        float _462 = asfloat(_230 ? asuint(_437) : 0u);
        bool _467 = _200 ? false : (_202 ? false : ((0.0f < _462) || (0.0f > _462)));
        precise float _468 = 1.0f / _462;
        precise float _473 = asfloat(_230 ? (2147483647u & _254) : 4294967295u) - asfloat(_257);
        uint _480 = _467 ? asuint(mad(asfloat(_467 ? asuint(_473) : _257), asfloat(_467 ? asuint(_468) : 0u), 1.0f)) : _257;
        float _481 = asfloat(_480);
        precise float _482 = 0.785398185253143310546875f * _481;
        uint _487 = _467 ? asuint((_481 == 0.0f) ? 0.0f : _482) : 0u;
        float _488 = asfloat(_487);
        precise float _489 = 0.15915493667125701904296875f * _488;
        precise float _495 = (-0.0f) - _462;
        uint _511 = _179 >> 26u;
        bool _513 = (asuint(asfloat(heap_ByteAddressBuffer(_154).Load<uint>((min(((_191 < _165) ? _189 : _191), 2147483584u) >> 2u) * 4 + 0))) & 117440512u) == 50331648u;
        precise float _516 = (-0.0f) - asfloat(_230 ? asuint(trunc(asfloat(_230 ? asuint((_488 == 0.0f) ? 0.0f : _489) : 4294967295u))) : 4294967295u);
        uint _520 = _511 & 4u;
        bool _521 = _520 == 0u;
        float _522 = asfloat(_230 ? asuint(mad(_488, 0.15915493667125701904296875f, _516)) : _487);
        precise float _524 = _522 - round(_522);
        float _526 = (_522 == 0.0f) ? _522 : _524;
        precise float _527 = _526 * 6.283185482025146484375f;
        float _530 = abs(_526);
        uint _535 = _230 ? asuint((_530 == 0.25f) ? 0.0f : cos(_527)) : 4294967295u;
        float _536 = asfloat(_230 ? asuint(sqrt(asfloat(_230 ? asuint(mad(_495, _462, 2.0f)) : _480))) : _480);
        precise float _537 = _536 * _462;
        uint _546 = _230 ? asuint(mad(_495, _462, 1.0f)) : 0u;
        uint _551 = _230 ? asuint((_530 == 0.5f) ? 0.0f : sin(_527)) : _487;
        uint _553 = _230 ? (2147483647u & _535) : 4294967295u;
        precise float _559 = (-0.0f) - abs(asfloat(_535));
        float _566 = asfloat(_230 ? asuint((_200 ? false : (_202 ? false : (0.0f > _396))) ? _559 : asfloat(_553)) : _143);
        float _567 = asfloat(_230 ? asuint(((_536 == 0.0f) || (_462 == 0.0f)) ? 0.0f : _537) : _480);
        precise float _568 = _566 * _567;
        bool _570 = _567 == 0.0f;
        uint _574 = _230 ? asuint(((_566 == 0.0f) || _570) ? 0.0f : _568) : _143;
        precise float _580 = (-0.0f) - abs(asfloat(_551));
        uint _585 = _230 ? (2147483647u & _546) : _487;
        float _587 = asfloat(_230 ? asuint((_200 ? false : (_202 ? false : (0.0f > _417))) ? _580 : asfloat(_230 ? (2147483647u & _551) : 4294967295u)) : 0u);
        precise float _588 = _587 * _567;
        uint _593 = _230 ? asuint(((_587 == 0.0f) || _570) ? 0.0f : _588) : 0u;
        precise float _600 = (-0.0f) - abs(asfloat(_546));
        uint _603 = _230 ? asuint((_200 ? false : (_202 ? false : (0.0f > _435))) ? _600 : asfloat(_585)) : 0u;
        uint _686;
        uint _687;
        uint _688;
        if (_200 ? false : (_202 ? false : (_513 ? (!_521) : true)))
        {
            _686 = _546;
            _687 = _230 ? 0u : _480;
            _688 = _585;
        }
        else
        {
            uint _624 = _230 ? asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 64u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(_139).x) : 0u;
            uint _634 = asuint(asfloat(table_lists.Load<uint>((min((((_87 + 384u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _636 = (_634 >> 31u) != 0u;
            uint _641 = min((_636 ? HEAP_VIEW_SLOT : _634), NULL_SLOT);
            uint _646 = min(((_636 ? (_634 << 4u) : 0u) + 272u), 2147483584u) >> 2u;
            float4 _659 = asfloat(uint4(heap_ByteAddressBuffer(_641).Load<uint>(_646 * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_646 + 1u) * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_646 + 2u) * 4 + 0), heap_ByteAddressBuffer(_641).Load<uint>((_646 + 3u) * 4 + 0)));
            float _660 = _659.x;
            precise float _664 = _659.y - _660;
            float _667 = asfloat(_624);
            uint _671 = _230 ? asuint(clamp(mad(_667, _659.z, _659.w), 0.0f, 1.0f)) : _487;
            uint _676 = _230 ? asuint(mad(asfloat(_230 ? asuint(_664) : _480), asfloat(_671), _660)) : _480;
            uint _679 = _676 | _624;
            _686 = _624;
            _687 = _230 ? asuint(((_679 & 2147483647u) == 0u) ? asfloat(_679) : min(asfloat(_676), _667)) : _480;
            _688 = _671;
        }
        uint _689 = _230 ? 1034147594u : _686;
        uint _695 = _230 ? 0u : _688;
        uint _701 = _230 ? ((_200 ? false : (_202 ? false : (_513 && _521))) ? _689 : 1017370378u) : _686;
        uint _706 = (_200 ? false : (_202 ? false : ((119u < _81) && ((1u & _511) == 1u)))) ? _701 : _687;
        uint _707 = _230 ? _706 : _686;
        float _709 = asfloat(_707);
        bool _712 = _200 ? false : (_202 ? false : (0.0f == _709));
        float _713 = asfloat(_230 ? asuint((_442 || (_448 == 0.0f)) ? 0.0f : _449) : 0u);
        precise float _714 = _713 * _713;
        bool _715 = _713 == 0.0f;
        uint _722 = min((((_87 + 384u) >> 5u) << 2u), 2147483584u);
        uint _727 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
        bool _729 = (_727 >> 31u) != 0u;
        uint _733 = min((_729 ? HEAP_VIEW_SLOT : _727), NULL_SLOT);
        float _747 = asfloat(_230 ? asuint((_442 || (_440 == 0.0f)) ? 0.0f : _441) : 0u);
        float _752 = asfloat(_230 ? asuint((_442 || (_455 == 0.0f)) ? 0.0f : _456) : 0u);
        uint _760 = _712 ? asuint(rsqrt(asfloat(_712 ? asuint(mad(_752, _752, asfloat(_712 ? asuint(mad(_747, _747, asfloat(_712 ? asuint(_715 ? 0.0f : _714) : _695))) : _695))) : _695))) : 3212836864u;
        float _762 = asfloat(_760);
        precise float _763 = _747 * _762;
        bool _765 = _762 == 0.0f;
        precise float _770 = _713 * _762;
        uint _774 = _712 ? asuint((_715 || _765) ? 0.0f : _770) : _553;
        precise float _775 = _752 * _762;
        uint _780 = _712 ? asuint(((_752 == 0.0f) || _765) ? 0.0f : _775) : 0u;
        float _781 = asfloat(_712 ? asuint(((_747 == 0.0f) || _765) ? 0.0f : _763) : _695);
        precise float _782 = (-0.0f) - asfloat(uint2(_738, heap_ByteAddressBuffer(_733).Load<uint>(((min(((_729 ? (_727 << 4u) : 0u) + 96u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y;
        precise float _783 = _781 * _782;
        bool _785 = _782 == 0.0f;
        uint _789 = _712 ? asuint(((_781 == 0.0f) || _785) ? 0.0f : _783) : (_230 ? 0u : 4294967295u);
        float _790 = asfloat(_774);
        precise float _791 = _790 * _782;
        uint _796 = _712 ? asuint(((_790 == 0.0f) || _785) ? 0.0f : _791) : (_230 ? 0u : _687);
        float _797 = asfloat(_780);
        precise float _798 = _797 * _782;
        uint _803 = _712 ? asuint(((_797 == 0.0f) || _785) ? 0.0f : _798) : _695;
        uint _808 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
        uint _809 = min(_808, NULL_SLOT);
        uint _818 = asuint(asfloat(view_shifts.Load<uint>((min((min(_808, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _819 = 1200u + _818;
        uint _828 = 1204u + _818;
        uint _837 = 1208u + _818;
        uint _846 = 1212u + _818;
        float _854 = asfloat(heap_ByteAddressBuffer(_809).Load<uint>((min(((_846 < _818) ? 1212u : _846), 2147483584u) >> 2u) * 4 + 0));
        uint _855 = 1292u + _818;
        float _864 = asfloat(_574);
        float _868 = asfloat(_593);
        float _872 = asfloat(_603);
        precise float _880 = asfloat(_230 ? asuint(mad(_709, _864, _747)) : 0u) + asfloat(_789);
        uint _882 = _230 ? asuint(_880) : 0u;
        precise float _885 = asfloat(_230 ? asuint(mad(_709, _868, _713)) : 0u) + asfloat(_796);
        uint _887 = _230 ? asuint(_885) : 0u;
        precise float _890 = asfloat(_230 ? asuint(mad(_709, _872, _752)) : 0u) + asfloat(_803);
        uint _892 = _230 ? asuint(_890) : 0u;
        float _893 = asfloat(_882);
        float _897 = asfloat(_892);
        float _901 = asfloat(_887);
        uint _911;
        uint _913;
        uint _915;
        _911 = _230 ? asuint(mad(_854, _893, asfloat(heap_ByteAddressBuffer(_809).Load<uint>((min(((_819 < _818) ? 1200u : _819), 2147483584u) >> 2u) * 4 + 0)))) : _803;
        _913 = _230 ? asuint(mad(_854, _901, asfloat(heap_ByteAddressBuffer(_809).Load<uint>((min(((_828 < _818) ? 1204u : _828), 2147483584u) >> 2u) * 4 + 0)))) : _789;
        _915 = _230 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_809).Load<uint>((min(((_855 < _818) ? 1292u : _855), 2147483584u) >> 2u) * 4 + 0)), _897, asfloat(heap_ByteAddressBuffer(_809).Load<uint>((min(((_837 < _818) ? 1208u : _837), 2147483584u) >> 2u) * 4 + 0)))) : _774;
        uint _918;
        bool _964;
        bool _18114;
        bool _18827;
        uint _905 = 0u;
        uint _907 = 0u;
        uint _909 = _796;
        uint _917 = _780;
        bool _919 = _230;
        bool _921 = _230;
        uint _910;
        float _923;
        bool _925;
        float _926;
        bool _928;
        float _929;
        bool _931;
        uint _932;
        for (;;)
        {
            _923 = asfloat(_911);
            _925 = abs(_923) > 1.0f;
            _926 = asfloat(_913);
            _928 = abs(_926) > 1.0f;
            _929 = asfloat(_915);
            _931 = abs(_929) > 1.0f;
            _910 = _919 ? _907 : _909;
            _932 = _919 ? 0u : _917;
            uint _937 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
            uint _938 = min(_937, NULL_SLOT);
            uint _947 = asuint(asfloat(view_shifts.Load<uint>((min((min(_937, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _948 = 1836u + _947;
            _918 = (_919 && (_925 || (_928 || _931))) ? (((asuint(asfloat(heap_ByteAddressBuffer(_938).Load<uint>((min(((_948 < _947) ? 1836u : _948), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _907) ? 4294967295u : 0u) : _932;
            _964 = 4294967295u == _918;
            if (_919 ? (_964 && _921) : _921)
            {
                uint _908 = _907 + 1u;
                uint _17171 = _908 << 4u;
                uint _17172 = _17171 + 1200u;
                uint _17173 = _17171 + 1292u;
                uint _17178 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
                uint _17179 = min(_17178, NULL_SLOT);
                uint _17188 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17178, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _17189 = _17172 + _17188;
                uint _17197 = _17172 + 4u;
                uint _17198 = _17197 + _17188;
                uint _17206 = _17172 + 8u;
                uint _17207 = _17206 + _17188;
                uint _17215 = _17172 + 12u;
                uint _17216 = _17215 + _17188;
                float _17223 = asfloat(heap_ByteAddressBuffer(_17179).Load<uint>((min(((_17216 < _17188) ? _17215 : _17216), 2147483584u) >> 2u) * 4 + 0));
                uint _17224 = _17173 + _17188;
                bool _920 = _919 && _964;
                uint _906 = _905 + 1u;
                bool _922 = _919 ? _964 : true;
                if (_906 < 4096u)
                {
                    _905 = _906;
                    _907 = _908;
                    _909 = _910;
                    _911 = _920 ? asuint(mad(_17223, _893, asfloat(heap_ByteAddressBuffer(_17179).Load<uint>((min(((_17189 < _17188) ? _17172 : _17189), 2147483584u) >> 2u) * 4 + 0)))) : _911;
                    _913 = _920 ? asuint(mad(_17223, _901, asfloat(heap_ByteAddressBuffer(_17179).Load<uint>((min(((_17198 < _17188) ? _17197 : _17198), 2147483584u) >> 2u) * 4 + 0)))) : _913;
                    _915 = _920 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_17179).Load<uint>((min(((_17224 < _17188) ? _17173 : _17224), 2147483584u) >> 2u) * 4 + 0)), _897, asfloat(heap_ByteAddressBuffer(_17179).Load<uint>((min(((_17207 < _17188) ? _17206 : _17207), 2147483584u) >> 2u) * 4 + 0)))) : _915;
                    _917 = _918;
                    _919 = _920;
                    _921 = _922;
                    continue;
                }
                else
                {
                    _18827 = true;
                    _18114 = false;
                    break;
                }
            }
            else
            {
                _18827 = false;
                _18114 = true;
                break;
            }
        }
        bool _18112;
        uint _18146;
        uint _18152;
        uint _18158;
        uint _18164;
        if (_18114)
        {
            uint _969 = _230 ? asuint(mad(_923, 0.5f, 0.5f)) : _911;
            uint _972 = _230 ? asuint(mad(_926, 0.5f, 0.5f)) : _913;
            uint _975 = _230 ? asuint(mad(_929, 0.5f, 0.5f)) : _915;
            float _976 = asfloat(_969);
            bool _977 = 1.0f < _976;
            float _978 = asfloat(_972);
            bool _979 = 1.0f < _978;
            float _980 = asfloat(_975);
            bool _981 = 1.0f < _980;
            uint _986 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
            bool _988 = (_986 >> 31u) != 0u;
            uint _992 = min((_988 ? HEAP_VIEW_SLOT : _986), NULL_SLOT);
            uint _1008 = (_200 ? false : (_202 ? false : (_977 || (_979 || _981)))) ? asuint(asfloat(uint2(_738, heap_ByteAddressBuffer(_992).Load<uint>(((min(((_988 ? (_986 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) : _910;
            bool _1014 = (0.0f <= _978) && ((0.0f <= _976) && ((0.0f <= _980) && ((_511 & 8u) != 0u)));
            bool _1019 = _200 ? false : (_202 ? false : (_977 ? false : (_979 ? false : (_981 ? false : _1014))));
            uint _1027 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
            uint _1028 = min(_1027, NULL_SLOT);
            uint _1037 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1027, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _1038 = 1032u + _1037;
            uint _1052 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
            bool _1054 = (_1052 >> 31u) != 0u;
            uint _1058 = min((_1054 ? HEAP_VIEW_SLOT : _1052), NULL_SLOT);
            float _1065 = asfloat(heap_ByteAddressBuffer(_1058).Load<uint>((min(((_1054 ? (_1052 << 4u) : 0u) + 160u), 2147483584u) >> 2u) * 4 + 0));
            uint _1071 = 1052u + (_1019 ? ((_1019 ? uint(int(asfloat(_1019 ? asuint(float(_1008)) : _1008))) : _1008) << 4u) : _1008);
            uint _1073 = _1071 + _1037;
            precise float _1086 = 3.4641015529632568359375f * _1065;
            uint _1091 = _1019 ? asuint((_1065 == 0.0f) ? 0.0f : _1086) : _972;
            precise float _1093 = 1.0f / asfloat(_1019 ? asuint(float(asuint(asfloat(heap_ByteAddressBuffer(_1028).Load<uint>((min(((_1038 < _1037) ? 1032u : _1038), 2147483584u) >> 2u) * 4 + 0))))) : _969);
            uint _1095 = _1019 ? asuint(_1093) : _969;
            float _1096 = asfloat(_1091);
            float _1097 = asfloat(_1019 ? asuint(asfloat(heap_ByteAddressBuffer(_1028).Load<uint>((min(((_1073 < _1037) ? _1071 : _1073), 2147483584u) >> 2u) * 4 + 0))) : _1008);
            precise float _1098 = _1096 * _1097;
            float _1105 = asfloat(_1019 ? asuint(((_1096 == 0.0f) || (_1097 == 0.0f)) ? 0.0f : _1098) : _1008);
            float _1106 = asfloat(_1095);
            precise float _1107 = _1105 * _1106;
            uint _1141;
            if (_200 || (_202 || (_977 || (_979 || (_981 || _1014)))))
            {
                _1141 = _1019 ? asuint(((_1105 == 0.0f) || (_1106 == 0.0f)) ? 0.0f : _1107) : _1008;
            }
            else
            {
                uint _1123 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
                bool _1125 = (_1123 >> 31u) != 0u;
                uint _1129 = min((_1125 ? HEAP_VIEW_SLOT : _1123), NULL_SLOT);
                _1141 = asuint(asfloat(uint2(_738, heap_ByteAddressBuffer(_1129).Load<uint>(((min(((_1125 ? (_1123 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y);
            }
            precise float _1142 = _893 * _893;
            bool _1143 = _893 == 0.0f;
            uint _1151 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
            bool _1153 = (_1151 >> 31u) != 0u;
            uint _1157 = min((_1153 ? HEAP_VIEW_SLOT : _1151), NULL_SLOT);
            uint _1170 = asuint(asfloat(uint3(_738, _738, heap_ByteAddressBuffer(_1157).Load<uint>(((min(((_1153 ? (_1151 << 4u) : 0u) + 112u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z);
            uint _1175 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
            uint _1176 = min(_1175, NULL_SLOT);
            uint _1185 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1175, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _1186 = 1992u + _1185;
            float _1194 = asfloat(heap_ByteAddressBuffer(_1176).Load<uint>((min(((_1186 < _1185) ? 1992u : _1186), 2147483584u) >> 2u) * 4 + 0));
            float _1195 = asfloat(_1141);
            uint _1199 = (_882 >> 23u) & 255u;
            bool _1205 = _1199 == 255u;
            bool _1206 = (_882 & 8388607u) == 0u;
            uint _1212 = _1205 ? 9u : ((_1199 == 0u) ? (_1206 ? 6u : 7u) : 8u);
            uint _1221 = ((!_1206) && _1205) ? uint((_882 & 4194304u) != 0u) : (((_882 >> 31u) != 0u) ? (11u - _1212) : _1212);
            bool _1224 = ((3u >> _1221) & 1u) != 0u;
            uint _1230 = (_887 >> 23u) & 255u;
            bool _1234 = _1230 == 255u;
            bool _1235 = (_887 & 8388607u) == 0u;
            uint _1240 = _1234 ? 9u : ((_1230 == 0u) ? (_1235 ? 6u : 7u) : 8u);
            uint _1247 = ((!_1235) && _1234) ? uint((_887 & 4194304u) != 0u) : (((_887 >> 31u) != 0u) ? (11u - _1240) : _1240);
            bool _1250 = ((3u >> _1247) & 1u) != 0u;
            uint _1252 = (_892 >> 23u) & 255u;
            bool _1256 = _1252 == 255u;
            bool _1257 = (_892 & 8388607u) == 0u;
            uint _1262 = _1256 ? 9u : ((_1252 == 0u) ? (_1257 ? 6u : 7u) : 8u);
            uint _1269 = ((!_1257) && _1256) ? uint((_892 & 4194304u) != 0u) : (((_892 >> 31u) != 0u) ? (11u - _1262) : _1262);
            bool _1272 = ((3u >> _1269) & 1u) != 0u;
            uint _1275 = (_200 ? false : (_202 ? false : (0.0f <= _1195))) ? _1141 : 1176256512u;
            uint _1277 = _230 ? _1275 : 65535u;
            uint _1282 = _230 ? asuint(mad(_897, _897, asfloat(_230 ? asuint(mad(_901, _901, asfloat(_230 ? asuint(_1143 ? 0.0f : _1142) : _918))) : _918))) : _918;
            uint _1286 = _230 ? asuint(sqrt(asfloat(_1282))) : _1095;
            bool _1289 = asfloat(_1286) > abs(_1194);
            bool _1291 = _200 ? false : (_202 ? false : _1289);
            uint _1295 = _1291 ? 31u : _1141;
            bool _1301 = ((516u >> _1247) & 1u) != 0u;
            bool _1304 = ((516u >> _1221) & 1u) != 0u;
            bool _1309 = _200 ? false : (_202 ? false : (_1224 ? false : (_1250 ? false : (_1272 ? false : _1289))));
            bool _1314 = ((516u >> _1269) & 1u) != 0u;
            bool _1320 = _1301 || (_1304 || _1314);
            uint _4594;
            uint _4595;
            uint _4596;
            uint _4597;
            uint _4598;
            uint _4599;
            uint _4600;
            uint _4601;
            uint _4602;
            uint _4603;
            uint _4604;
            uint _4605;
            uint _4606;
            uint _4607;
            uint _4608;
            uint _4609;
            uint _4610;
            uint _4611;
            uint _4612;
            uint _4613;
            uint _4614;
            uint _4615;
            uint _4616;
            uint _4617;
            uint _4618;
            uint _4619;
            uint _4620;
            uint _4621;
            uint _4622;
            uint _4623;
            uint _4624;
            uint _4625;
            uint _4626;
            uint _4627;
            uint _4628;
            uint _4629;
            uint _4630;
            uint _4631;
            uint _4632;
            uint _4633;
            uint _4634;
            uint _4635;
            uint _4636;
            uint _4637;
            uint _4638;
            uint _4639;
            bool _18116;
            bool _18831;
            if (_200 || (_202 || (_1224 || (_1250 || (_1272 || (_1289 ? _1320 : true))))))
            {
                _4594 = _1309 ? 31u : _1295;
                _4595 = _1286;
                _4596 = _1309 ? 4294967295u : (_1291 ? 4294967295u : _1091);
                _4597 = _1309 ? 4294967295u : (_1291 ? 4294967295u : _975);
                _4598 = _1309 ? 0u : (_1291 ? 0u : _1282);
                _4599 = 0u;
                _4600 = 4294967295u;
                _4601 = _1309 ? 3212836864u : (_1291 ? 3212836864u : _760);
                _4602 = 0u;
                _4603 = 0u;
                _4604 = 0u;
                _4605 = _1277;
                _4606 = 0u;
                _4607 = 0u;
                _4608 = 0u;
                _4609 = 0u;
                _4610 = 0u;
                _4611 = 0u;
                _4612 = 0u;
                _4613 = 0u;
                _4614 = 0u;
                _4615 = 0u;
                _4616 = _1309 ? 4294967295u : (_1291 ? 4294967295u : 0u);
                _4617 = 0u;
                _4618 = 0u;
                _4619 = 0u;
                _4620 = 0u;
                _4621 = 0u;
                _4622 = 0u;
                _4623 = 0u;
                _4624 = 0u;
                _4625 = 0u;
                _4626 = 0u;
                _4627 = 0u;
                _4628 = 0u;
                _4629 = 0u;
                _4630 = 0u;
                _4631 = 0u;
                _4632 = 0u;
                _4633 = 0u;
                _4634 = 0u;
                _4635 = 0u;
                _4636 = 0u;
                _4637 = 0u;
                _4638 = 0u;
                _4639 = 0u;
                _18831 = _18827;
                _18116 = true;
            }
            else
            {
                uint _1328 = (_593 >> 23u) & 255u;
                bool _1332 = _1328 == 255u;
                bool _1333 = (_593 & 8388607u) == 0u;
                uint _1338 = _1332 ? 9u : ((_1328 == 0u) ? (_1333 ? 6u : 7u) : 8u);
                uint _1345 = ((!_1333) && _1332) ? uint((_593 & 4194304u) != 0u) : (((_593 >> 31u) != 0u) ? (11u - _1338) : _1338);
                uint _1350 = (_574 >> 23u) & 255u;
                bool _1354 = _1350 == 255u;
                bool _1355 = (_574 & 8388607u) == 0u;
                uint _1360 = _1354 ? 9u : ((_1350 == 0u) ? (_1355 ? 6u : 7u) : 8u);
                uint _1367 = ((!_1355) && _1354) ? uint((_574 & 4194304u) != 0u) : (((_574 >> 31u) != 0u) ? (11u - _1360) : _1360);
                uint _1372 = (_603 >> 23u) & 255u;
                bool _1376 = _1372 == 255u;
                bool _1377 = (_603 & 8388607u) == 0u;
                uint _1382 = _1376 ? 9u : ((_1372 == 0u) ? (_1377 ? 6u : 7u) : 8u);
                uint _1389 = ((!_1377) && _1376) ? uint((_603 & 4194304u) != 0u) : (((_603 >> 31u) != 0u) ? (11u - _1382) : _1382);
                uint _18624;
                uint _18628;
                uint _18632;
                uint _18636;
                uint _18640;
                uint _18644;
                uint _18648;
                uint _18652;
                uint _18656;
                uint _18660;
                uint _18664;
                uint _18668;
                uint _18672;
                uint _18676;
                uint _18680;
                uint _18684;
                uint _18688;
                uint _18692;
                uint _18696;
                uint _18700;
                uint _18704;
                uint _18708;
                uint _18712;
                uint _18716;
                uint _18720;
                uint _18724;
                uint _18728;
                uint _18732;
                uint _18736;
                uint _18740;
                uint _18744;
                uint _18748;
                uint _18752;
                uint _18756;
                uint _18760;
                uint _18764;
                uint _18768;
                uint _18772;
                uint _18776;
                uint _18780;
                uint _18784;
                uint _18788;
                uint _18792;
                uint _18796;
                uint _18800;
                uint _18804;
                bool _18830;
                bool _18855;
                if ((((3u >> _1345) & 1u) != 0u) || ((((3u >> _1367) & 1u) != 0u) || (((3u >> _1389) & 1u) != 0u)))
                {
                    _18624 = 31u;
                    _18628 = _1286;
                    _18632 = 4294967295u;
                    _18636 = 4294967295u;
                    _18640 = 0u;
                    _18644 = 0u;
                    _18648 = 4294967295u;
                    _18652 = 3212836864u;
                    _18656 = 0u;
                    _18660 = 0u;
                    _18664 = 0u;
                    _18668 = _1277;
                    _18672 = 0u;
                    _18676 = 0u;
                    _18680 = 0u;
                    _18684 = 0u;
                    _18688 = 0u;
                    _18692 = 0u;
                    _18696 = 0u;
                    _18700 = 0u;
                    _18704 = 0u;
                    _18708 = 0u;
                    _18712 = 4294967295u;
                    _18716 = 0u;
                    _18720 = 0u;
                    _18724 = 0u;
                    _18728 = 0u;
                    _18732 = 0u;
                    _18736 = 0u;
                    _18740 = 0u;
                    _18744 = 0u;
                    _18748 = 0u;
                    _18752 = 0u;
                    _18756 = 0u;
                    _18760 = 0u;
                    _18764 = 0u;
                    _18768 = 0u;
                    _18772 = 0u;
                    _18776 = 0u;
                    _18780 = 0u;
                    _18784 = 0u;
                    _18788 = 0u;
                    _18792 = 0u;
                    _18796 = 0u;
                    _18800 = 0u;
                    _18804 = 0u;
                    _18830 = _18827;
                    _18855 = true;
                }
                else
                {
                    uint _18623;
                    uint _18627;
                    uint _18631;
                    uint _18635;
                    uint _18639;
                    uint _18643;
                    uint _18647;
                    uint _18651;
                    uint _18655;
                    uint _18659;
                    uint _18663;
                    uint _18667;
                    uint _18671;
                    uint _18675;
                    uint _18679;
                    uint _18683;
                    uint _18687;
                    uint _18691;
                    uint _18695;
                    uint _18699;
                    uint _18703;
                    uint _18707;
                    uint _18711;
                    uint _18715;
                    uint _18719;
                    uint _18723;
                    uint _18727;
                    uint _18731;
                    uint _18735;
                    uint _18739;
                    uint _18743;
                    uint _18747;
                    uint _18751;
                    uint _18755;
                    uint _18759;
                    uint _18763;
                    uint _18767;
                    uint _18771;
                    uint _18775;
                    uint _18779;
                    uint _18783;
                    uint _18787;
                    uint _18791;
                    uint _18795;
                    uint _18799;
                    uint _18803;
                    bool _18829;
                    bool _18854;
                    if ((((516u >> _1345) & 1u) != 0u) || ((((516u >> _1367) & 1u) != 0u) || (((516u >> _1389) & 1u) != 0u)))
                    {
                        _18623 = 31u;
                        _18627 = _1286;
                        _18631 = 4294967295u;
                        _18635 = 4294967295u;
                        _18639 = 0u;
                        _18643 = 0u;
                        _18647 = 4294967295u;
                        _18651 = 3212836864u;
                        _18655 = 0u;
                        _18659 = 0u;
                        _18663 = 0u;
                        _18667 = _1277;
                        _18671 = 0u;
                        _18675 = 0u;
                        _18679 = 0u;
                        _18683 = 0u;
                        _18687 = 0u;
                        _18691 = 0u;
                        _18695 = 0u;
                        _18699 = 0u;
                        _18703 = 0u;
                        _18707 = 0u;
                        _18711 = 4294967295u;
                        _18715 = 0u;
                        _18719 = 0u;
                        _18723 = 0u;
                        _18727 = 0u;
                        _18731 = 0u;
                        _18735 = 0u;
                        _18739 = 0u;
                        _18743 = 0u;
                        _18747 = 0u;
                        _18751 = 0u;
                        _18755 = 0u;
                        _18759 = 0u;
                        _18763 = 0u;
                        _18767 = 0u;
                        _18771 = 0u;
                        _18775 = 0u;
                        _18779 = 0u;
                        _18783 = 0u;
                        _18787 = 0u;
                        _18791 = 0u;
                        _18795 = 0u;
                        _18799 = 0u;
                        _18803 = 0u;
                        _18829 = _18827;
                        _18854 = true;
                    }
                    else
                    {
                        uint _1406 = _93 & 4294967040u;
                        uint _1408 = _97 & 255u;
                        uint _1409 = _1406 | 48u;
                        uint _1448 = asuint(asfloat((1u)));
                        float _1455 = mad(9.9999997473787516355514526367188e-05f, _872, _897);
                        uint _1457 = asuint(_1455);
                        float _1458 = mad(9.9999997473787516355514526367188e-05f, _868, _901);
                        uint _1459 = asuint(_1458);
                        uint _1462 = (_101 < 32u) ? 0u : (_101 - 32u);
                        float _1470 = mad(9.9999997473787516355514526367188e-05f, _864, _893);
                        uint _1471 = asuint(_1470);
                        uint _1481 = uint((uint64_t(_93) | (uint64_t(_97 & 65535u) << 32ull)) >> 8ull);
                        uint _1482 = (countbits((_1462 >= 32u) ? 4294967295u : ((1u << (_1462 & 31u)) - 1u)) + countbits((_101 >= 32u) ? 4294967295u : ((1u << (_101 & 31u)) - 1u))) << 2u;
                        uint _1488;
                        uint _1492;
                        uint _1496;
                        uint _1498;
                        uint _1502;
                        uint _1514;
                        uint _1516;
                        uint _1518;
                        uint _1520;
                        uint _1522;
                        uint _1524;
                        uint _1526;
                        uint _1528;
                        uint _1530;
                        uint _1532;
                        uint _1534;
                        uint _1536;
                        uint _1538;
                        uint _1540;
                        uint _1542;
                        uint _1544;
                        uint _1546;
                        uint _1548;
                        uint _1550;
                        uint _1552;
                        uint _1554;
                        uint _1556;
                        uint _1558;
                        uint _4029;
                        uint _1490;
                        uint _1494;
                        uint _1500;
                        uint _1504;
                        uint _1506;
                        uint _1508;
                        uint _1510;
                        uint _1512;
                        uint _1560;
                        uint _1562;
                        uint _1564;
                        uint _1566;
                        uint _1568;
                        uint _1570;
                        uint _1572;
                        bool _18118;
                        bool _18828;
                        uint _1485 = 0u;
                        uint _1487 = 0u;
                        uint _1489 = 0u;
                        uint _1491 = 0u;
                        uint _1493 = 1176256512u;
                        uint _1495 = 0u;
                        uint _1497 = _1482;
                        uint _1499 = 31u;
                        uint _1501 = _574;
                        uint _1503 = 0u;
                        uint _1505 = _1277;
                        uint _1507 = 0u;
                        uint _1509 = 0u;
                        uint _1511 = 0u;
                        uint _1513 = _593;
                        uint _1515 = _1471;
                        uint _1517 = 0u;
                        uint _1519 = _1459;
                        uint _1521 = _603;
                        uint _1523 = 0u;
                        uint _1525 = 0u;
                        uint _1527 = 4294967295u;
                        uint _1529 = 0u;
                        uint _1531 = _1457;
                        uint _1533 = _1448;
                        uint _1535 = _1481;
                        uint _1537 = 0u;
                        uint _1539 = 0u;
                        uint _1541 = _1448;
                        uint _1543 = 0u;
                        uint _1545 = 0u;
                        uint _1547 = 0u;
                        uint _1549 = 0u;
                        uint _1551 = 0u;
                        uint _1553 = 4294967295u;
                        uint _1555 = 4294967295u;
                        uint _1557 = 4294967295u;
                        uint _1559 = 0u;
                        uint _1561 = 0u;
                        uint _1563 = 0u;
                        uint _1565 = 0u;
                        uint _1567 = 0u;
                        uint _1569 = 0u;
                        uint _1571 = 0u;
                        bool _1573;
                        // site 1: the walk of console E 0x868 to X 0x11c8, as a host ray query of structure view 0 (t248). Every
                        // value the code after X reads of the walk is given below; the walk's own registers keep their values at E.
                        _1514 = _1513;
                        _1516 = _1515;
                        _1518 = _1517;
                        _1520 = _1519;
                        _1522 = _1521;
                        _1524 = _1523;
                        _1526 = _1525;
                        _1530 = _1529;
                        _1532 = _1531;
                        _1534 = _1533;
                        _1536 = _1535;
                        _1540 = _1539;
                        _1542 = _1541;
                        _1544 = _1543;
                        _1546 = _1545;
                        _1548 = _1547;
                        _1550 = _1549;
                        _1552 = _1551;
                        _1554 = _1553;
                        _1556 = _1555;
                        _1558 = _1557;
                        _1560 = _1559;
                        _1562 = _1561;
                        _1564 = _1563;
                        _1566 = _1565;
                        _1568 = _1567;
                        _1570 = _1569;
                        _1572 = _1571;
                        _1494 = _1493; _1500 = _1499;
                        _1506 = _1505;
                        _1508 = _1507;
                        _1490 = _1489;
                        _1504 = _1503;
                        _1510 = _1509;
                        _1512 = _1511;
                        _1538 = 0u;
                        uint rq1_contribution = 0u;
                        uint rq1_geometry = 0u;
                        uint rq1_instance_index = 0u;
                        uint rq1_primitive = 0u;
                        {
                            float3 rq_origin = float3(asfloat(_1515), asfloat(_1519), asfloat(_1531));
                            float3 rq_direction = float3(asfloat(_1501), asfloat(_1513), asfloat(_1521));
                            float rq_tmax = asfloat(_1505);
                            if ((0.0f <= rq_tmax) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayDesc rq_ray = { rq_origin, 0.0f, rq_direction, rq_tmax };
                                RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq1;
                                rq1.TraceRayInline(scene0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 218u, rq_ray);
                                uint rq1_passes = 0u;
                                while (rq1.Proceed())
                                {
                                    // The walk's stop (console 0xa24-0xa4c): the count + 1, then s_cmp_le_u32 cap (+0x78), count;
                                    // at the cap the flag v42 is all ones and the walk leaves.
                                    rq1_passes += 1u;
                                    if (_1170 <= rq1_passes)
                                    {
                                        _1538 = 4294967295u;
                                        rq1.Abort();
                                        break;
                                    }
                                    if (rq1.CandidateType() != CANDIDATE_NON_OPAQUE_TRIANGLE)
                                    {
                                        continue;
                                    }
                                    // The candidate as the walk gives it to the body: a triangle node (_1940, _3488) that passed the
                                    // triangle test (_3524, _3527, _3532: culled, t < 0, t >= t max), not opaque (_3566); its t; its
                                    // triangle and instance pointers (_1492, _1496): 1.
                                    bool _1940 = true;
                                    bool _3488 = true;
                                    bool _3524 = false;
                                    bool _3527 = false;
                                    bool _3532 = false;
                                    uint _3523 = asuint(rq1.CandidateTriangleRayT());
                                    float _3526 = asfloat(_3523);
                                    _1492 = 1u;
                                    _1496 = 1u;
                                    // the opaque test's value (triangle +48 bit 0 | the force bits), read only where a candidate is opaque
                                    uint _3551 = 0u;
                                    bool _3566 = true;
                                    bool _3570 = 0u != _1492;
                                    uint _3571 = _3566 ? 0u : _1565;
                                    uint64_t _3576 = (uint64_t(_3566 ? (_1496 >> 3u) : _1496) | (uint64_t(_3566 ? 0u : _1492) << 32ull)) << 6ull;
                                    uint _3580 = _3566 ? uint(_3576) : _1496;
                                    uint _3582 = _3580 + _1406;
                                    uint _3584 = _3566 ? _3582 : _1496;
                                    uint _3594 = _3566 ? ((_1408 + (_3566 ? uint(_3576 >> 32ull) : _1492)) + uint(_1940 && (_3488 && (_3524 ? false : (_3527 ? false : (_3532 ? false : (_3566 && (_3582 < _3580)))))))) : _3551;
                                    bool _3595 = 0u != _1496;
                                    uint _3597 = _3566 ? (52u | _3584) : _1492;
                                    uint _3600 = (_3594 & 255u) << 16u;
                                    uint _3633 = (rq1.CandidateInstanceContributionToHitGroupIndex());
                                    bool _3641 = _3566 && (_3570 && _3595);
                                    uint _3643 = _3641 ? (60u | _3584) : _3571;
                                    uint _3683 = (0u);
                                    uint64_t _3692 = (uint64_t(_3641 ? (_1492 >> 3u) : _1569) | (uint64_t(_3641 ? 0u : _1571) << 32ull)) << 6ull;
                                    uint _3696 = _3641 ? uint(_3692) : _1569;
                                    uint _3697 = _3641 ? uint(_3692 >> 32ull) : _1571;
                                    uint64_t _3702 = (uint64_t(_3641 ? asuint(asfloat(_3683)) : _3571) | (uint64_t(_3641 ? 0u : _1567) << 32ull)) << 8ull;
                                    uint _3706 = _3641 ? uint(_3702) : _3571;
                                    uint _3708 = _3706 + _3696;
                                    uint _3722 = _3641 ? (((_3641 ? uint(_3702 >> 32ull) : _1567) + _3697) + uint(_1940 && (_3488 && (_3524 ? false : (_3527 ? false : (_3532 ? false : (_3566 && (_3570 && (_3595 && (_3708 < _3706)))))))))) : _1567;
                                    uint _3724 = _3641 ? (48u | (_3641 ? _3708 : _3571)) : _3571;
                                    uint _3760 = (rq1.CandidateGeometryIndex() << 8u);
                                    uint _3765 = _3641 ? ((_3641 ? asuint(asfloat(_3760)) : _3571) >> 8u) : _3571;
                                    uint _3769 = (_3566 ? (_3765 + (_3566 ? (16777215u & (_3566 ? asuint(asfloat(_3633)) : _1492)) : _1492)) : _1492) * 116u;
                                    uint _3774 = asuint(asfloat(table_lists.Load<uint>((_208 >> 2u) * 4 + 0)));
                                    uint _3782 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3774, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _3783 = _3769 + _3782;
                                    uint _3786 = min(_3774, NULL_SLOT);
                                    uint _3794 = _3566 ? asuint(asfloat(heap_ByteAddressBuffer(_3786).Load<uint>((min(((_3783 < _3782) ? _3769 : _3783), 2147483584u) >> 2u) * 4 + 0))) : _1492;
                                    uint _3797 = _3566 ? (4096u & _3794) : _3722;
                                    bool _3798 = 0u == _3797;
                                    uint _3802 = (_3566 && _3798) ? (2048u & _3794) : (_3566 ? 0u : _3765);
                                    bool _3803 = 0u == _3802;
                                    bool _3805 = _3566 && (_3798 && _3803);
                                    uint _3808 = _3805 ? (245760u & _3794) : _3802;
                                    bool _3809 = 0u == _3808;
                                    bool _3812 = _3566 && (_3798 && (_3803 && _3809));
                                    bool _3820 = 1u == (_3812 ? (1u & (_3812 ? (_3794 >> 9u) : _3794)) : _3794);
                                    uint _3821 = _3812 ? _1493 : _3794;
                                    bool _3826 = _3566 && (_3798 && (_3803 && (_3809 && ((_3526 < asfloat(_1493)) && _3820))));
                                    uint _3828 = _3826 ? (48u | _3584) : _3821;
                                    uint _3865 = _3826 ? asuint(asfloat((rq1.CandidateInstanceID()))) : _3584;
                                    bool _3885 = _3566 && (_3798 && (_3803 && (!_3809)));
                                    uint _3886 = _3885 ? _1499 : (_3826 ? (1023u & _3865) : (_3812 ? _1499 : _3797));
                                    uint _3887 = _3885 ? _1493 : (_3826 ? _3523 : _3821);
                                    uint _3894 = (_3566 && (_3798 && (!_3803))) ? 0u : (_3885 ? 0u : (_3812 ? ((_1940 ? (_3488 ? (_3524 || (_3527 || (_3532 || (_3566 ? (_3798 ? (_3803 ? (_3809 ? (!_3820) : true) : true) : true) : true)))) : true) : true) ? 4294967295u : 0u) : _3808));
                                    bool _3901 = _1940 && (_3488 && (_3524 ? false : (_3527 ? false : (_3532 ? false : (_3566 && (4294967295u == _3894))))));
                                    _1494 = _3805 ? _3887 : _1493;
                                    _1500 = _3805 ? _3886 : _1499;
                                    // J: _3901 commits.
                                    if (_3901)
                                    {
                                        rq1.CommitNonOpaqueTriangleHit();
                                    }
                                    _1493 = _1494; _1499 = _1500;
                                }
                                _1494 = _1493; _1500 = _1499;
                                if (rq1.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                {
                                    _1510 = 1u;
                                    _1512 = 1u;
                                    _1506 = asuint(rq1.CommittedRayT());
                                    _1508 = rq1.CommittedTriangleFrontFace() ? 254u : 255u;
                                    _1490 = asuint(rq1.CommittedTriangleBarycentrics().x);
                                    _1504 = asuint(rq1.CommittedTriangleBarycentrics().y);
                                    rq1_contribution = rq1.CommittedInstanceContributionToHitGroupIndex();
                                    rq1_geometry = rq1.CommittedGeometryIndex();
                                    rq1_instance_index = rq1.CommittedInstanceIndex();
                                    rq1_primitive = rq1.CommittedPrimitiveIndex();
                                }
                            }
                        }
                        _18828 = false;
                        _18118 = true;
                        uint _18622;
                        uint _18626;
                        uint _18630;
                        uint _18634;
                        uint _18638;
                        uint _18642;
                        uint _18646;
                        uint _18650;
                        uint _18654;
                        uint _18658;
                        uint _18662;
                        uint _18666;
                        uint _18670;
                        uint _18674;
                        uint _18678;
                        uint _18682;
                        uint _18686;
                        uint _18690;
                        uint _18694;
                        uint _18698;
                        uint _18702;
                        uint _18706;
                        uint _18710;
                        uint _18714;
                        uint _18718;
                        uint _18722;
                        uint _18726;
                        uint _18730;
                        uint _18734;
                        uint _18738;
                        uint _18742;
                        uint _18746;
                        uint _18750;
                        uint _18754;
                        uint _18758;
                        uint _18762;
                        uint _18766;
                        uint _18770;
                        uint _18774;
                        uint _18778;
                        uint _18782;
                        uint _18786;
                        uint _18790;
                        uint _18794;
                        uint _18798;
                        uint _18802;
                        bool _18853;
                        if (_18118)
                        {
                            float _4033 = asfloat(_1506);
                            uint _4040 = (_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : (asfloat(_1494) <= _4033))))) ? _1500 : 31u;
                            bool _4042 = 4294967295u == _1538;
                            bool _4048 = 0u != _1510;
                            bool _4054 = 0u != ((_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : _4048)))) ? ((_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : (4u > (4u & _1510)))))) ? 1u : 2u) : 0u);
                            uint _18621;
                            uint _18625;
                            uint _18629;
                            uint _18633;
                            uint _18637;
                            uint _18641;
                            uint _18645;
                            uint _18649;
                            uint _18653;
                            uint _18657;
                            uint _18661;
                            uint _18665;
                            uint _18669;
                            uint _18673;
                            uint _18677;
                            uint _18681;
                            uint _18685;
                            uint _18689;
                            uint _18693;
                            uint _18697;
                            uint _18701;
                            uint _18705;
                            uint _18709;
                            uint _18713;
                            uint _18717;
                            uint _18721;
                            uint _18725;
                            uint _18729;
                            uint _18733;
                            uint _18737;
                            uint _18741;
                            uint _18745;
                            uint _18749;
                            uint _18753;
                            uint _18757;
                            uint _18761;
                            uint _18765;
                            uint _18769;
                            uint _18773;
                            uint _18777;
                            uint _18781;
                            uint _18785;
                            uint _18789;
                            uint _18793;
                            uint _18797;
                            uint _18801;
                            if (_4042 ? false : (!_4054))
                            {
                                _18621 = _4040;
                                _18625 = _1490;
                                _18629 = 4294967295u;
                                _18633 = 4294967295u;
                                _18637 = 0u;
                                _18641 = 0u;
                                _18645 = 4294967295u;
                                _18649 = 3212836864u;
                                _18653 = 0u;
                                _18657 = 0u;
                                _18661 = _1504;
                                _18665 = _1506;
                                _18669 = _1508;
                                _18673 = _1510;
                                _18677 = _1512;
                                _18681 = _1514;
                                _18685 = _1516;
                                _18689 = _1518;
                                _18693 = _1520;
                                _18697 = _1522;
                                _18701 = _1524;
                                _18705 = _1526;
                                _18709 = 4294967295u;
                                _18713 = _1530;
                                _18717 = _1532;
                                _18721 = _1534;
                                _18725 = _1536;
                                _18729 = _4029;
                                _18733 = _1538;
                                _18737 = _1540;
                                _18741 = _1542;
                                _18745 = _1544;
                                _18749 = _1546;
                                _18753 = _1548;
                                _18757 = _1550;
                                _18761 = _1552;
                                _18765 = _1554;
                                _18769 = _1556;
                                _18773 = _1558;
                                _18777 = _1560;
                                _18781 = _1562;
                                _18785 = _1564;
                                _18789 = _1566;
                                _18793 = _1568;
                                _18797 = _1570;
                                _18801 = _1572;
                            }
                            else
                            {
                                uint64_t _4059 = uint64_t(_1512 >> 3u) << 6ull;
                                uint _4060 = uint(_4059);
                                uint _4062 = uint(_4059 >> 32ull);
                                uint _4063 = _4060 + _1406;
                                bool _4064 = _4063 < _4060;
                                uint _4071 = _1408 + _4062;
                                uint _4073 = _4071 + uint(_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : (_4042 ? _4064 : (_4054 && _4064))))));
                                bool _4074 = 0u != _1512;
                                uint _4075 = 52u | _4063;
                                uint _4078 = (_4073 & 255u) << 16u;
                                uint _4110 = (rq1_contribution);
                                bool _4114 = _4048 && _4074;
                                bool _4116 = _4042 ? _4114 : (_4054 && _4114);
                                uint _4117 = 60u | _4063;
                                uint _4118 = _4116 ? _4117 : 0u;
                                uint _4120 = _1510 >> 3u;
                                uint _4158 = (0u);
                                uint64_t _4167 = (uint64_t(_4116 ? _4120 : 3212836864u) | (uint64_t(_4116 ? 0u : _4075) << 32ull)) << 6ull;
                                uint64_t _4177 = (uint64_t(_4116 ? asuint(asfloat(_4158)) : 0u) | (uint64_t(_4116 ? 0u : 4294967295u) << 32ull)) << 8ull;
                                uint _4181 = _4116 ? uint(_4177) : 0u;
                                uint _4183 = _4181 + (_4116 ? uint(_4167) : 3212836864u);
                                bool _4187 = _4048 && (_4074 && (_4183 < _4181));
                                uint _4197 = _4116 ? (((_4116 ? uint(_4177 >> 32ull) : 4294967295u) + (_4116 ? uint(_4167 >> 32ull) : _4075)) + uint(_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : (_4042 ? _4187 : (_4054 && _4187))))))) : 4294967295u;
                                uint _4199 = _4116 ? (48u | (_4116 ? _4183 : 0u)) : 0u;
                                uint _4235 = (rq1_geometry << 8u);
                                uint _4240 = _4116 ? ((_4116 ? asuint(asfloat(_4235)) : 0u) >> 8u) : 0u;
                                uint _4248 = (_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : (_4042 ? _4042 : (_4054 && _4042)))))) ? 1023u : 0u;
                                bool _4249 = !_4042;
                                bool _4251 = _4048 && (_4074 && _4249);
                                bool _4253 = _4042 ? _4251 : (_4054 && _4251);
                                uint _4254 = _4253 ? _4117 : _4248;
                                uint64_t _4302 = (uint64_t(_4253 ? _4120 : _4199) | (uint64_t(_4253 ? 0u : _4197) << 32ull)) << 6ull;
                                uint64_t _4312 = (uint64_t(_4253 ? asuint(asfloat((0u))) : _4248) | (uint64_t(_4253 ? 0u : _4240) << 32ull)) << 8ull;
                                uint _4316 = _4253 ? uint(_4312) : _4248;
                                uint _4318 = _4316 + (_4253 ? uint(_4302) : _4199);
                                bool _4323 = _4048 && (_4074 && (_4042 ? false : (_4318 < _4316)));
                                uint _4335 = _4253 ? (48u | (_4253 ? _4318 : _4248)) : _4248;
                                uint _4371 = (rq1_geometry << 8u);
                                uint _4377 = 7u & _1510;
                                uint _4378 = _1406 | 112u;
                                bool _4380 = _4042 ? _4249 : (_4054 && _4249);
                                uint _4381 = _4378 + _4060;
                                uint _4383 = _4380 ? _4381 : 4294967295u;
                                uint _4393 = _4380 ? (_4071 + uint(_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : (_4042 ? false : (_4054 && (_4042 ? false : (_4381 < _4378))))))))) : 3212836864u;
                                uint _4429 = (rq1_instance_index);
                                uint _4435 = _4253 ? _4117 : 0u;
                                uint _4474 = (0u);
                                bool _4482 = _4048 && (_4074 && (_4042 ? false : (2u > _4377)));
                                uint _4490 = _4253 ? ((_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : (_4042 ? _4482 : (_4054 && _4482)))))) ? (_4253 ? ((_4377 << 2u) + 52u) : _4063) : 52u) : 0u;
                                uint64_t _4495 = (uint64_t(_4253 ? _4120 : 0u) | (uint64_t(_4253 ? 0u : _4073) << 32ull)) << 6ull;
                                uint _4499 = _4253 ? uint(_4495) : 0u;
                                uint64_t _4505 = (uint64_t(_4253 ? asuint(asfloat(_4474)) : 4294967295u) | (uint64_t(_4253 ? 0u : _4393) << 32ull)) << 8ull;
                                uint _4511 = _4490 + _4499;
                                uint _4513 = _4253 ? _4511 : 4294967295u;
                                bool _4516 = _4048 && (_4074 && (_4042 ? false : (_4511 < _4490)));
                                uint _4525 = _4253 ? ((_4253 ? uint(_4495 >> 32ull) : _4073) + uint(_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : (_4042 ? _4516 : (_4054 && _4516))))))) : _4393;
                                uint _4526 = _4513 + (_4253 ? uint(_4505) : _4063);
                                uint _4528 = _4253 ? _4526 : _4063;
                                bool _4531 = _4048 && (_4074 && (_4042 ? false : (_4526 < _4513)));
                                precise float _4582 = 9.9999997473787516355514526367188e-05f + _4033;
                                _18621 = _4040;
                                _18625 = _1490;
                                _18629 = _4253 ? ((_4253 ? asuint(asfloat(_4371)) : _4248) >> 8u) : _4248;
                                _18633 = _4380 ? (65535u & (_4380 ? asuint(asfloat(_4429)) : 4294967295u)) : 4294967295u;
                                _18637 = _1504;
                                _18641 = 1u;
                                _18645 = _4253 ? asuint(asfloat((rq1_primitive))) : 4294967295u;
                                _18649 = _4380 ? asuint(_4582) : _4525;
                                _18653 = _4380 ? uint(_1289 && (_1301 ? false : (_1304 ? false : (_1314 ? false : (_4042 ? false : (_4054 && (_4042 ? false : (254u == _1508)))))))) : _4499;
                                _18657 = _1490;
                                _18661 = _1504;
                                _18665 = _1506;
                                _18669 = _1508;
                                _18673 = _1510;
                                _18677 = _1512;
                                _18681 = _4060;
                                _18685 = _4062;
                                _18689 = _1518;
                                _18693 = _1520;
                                _18697 = _1522;
                                _18701 = _1524;
                                _18705 = _1526;
                                _18709 = _4240 + (16777215u & asuint(asfloat(_4110)));
                                _18713 = _1530;
                                _18717 = _1532;
                                _18721 = _1534;
                                _18725 = _1536;
                                _18729 = _4029;
                                _18733 = _1538;
                                _18737 = _1540;
                                _18741 = _1542;
                                _18745 = _1544;
                                _18749 = _1546;
                                _18753 = _1548;
                                _18757 = _1550;
                                _18761 = _1552;
                                _18765 = _1554;
                                _18769 = _1556;
                                _18773 = _1558;
                                _18777 = _1560;
                                _18781 = _1562;
                                _18785 = _1564;
                                _18789 = _1566;
                                _18793 = _1568;
                                _18797 = _1570;
                                _18801 = _1572;
                            }
                            _18622 = _18621;
                            _18626 = _18625;
                            _18630 = _18629;
                            _18634 = _18633;
                            _18638 = _18637;
                            _18642 = _18641;
                            _18646 = _18645;
                            _18650 = _18649;
                            _18654 = _18653;
                            _18658 = _18657;
                            _18662 = _18661;
                            _18666 = _18665;
                            _18670 = _18669;
                            _18674 = _18673;
                            _18678 = _18677;
                            _18682 = _18681;
                            _18686 = _18685;
                            _18690 = _18689;
                            _18694 = _18693;
                            _18698 = _18697;
                            _18702 = _18701;
                            _18706 = _18705;
                            _18710 = _18709;
                            _18714 = _18713;
                            _18718 = _18717;
                            _18722 = _18721;
                            _18726 = _18725;
                            _18730 = _18729;
                            _18734 = _18733;
                            _18738 = _18737;
                            _18742 = _18741;
                            _18746 = _18745;
                            _18750 = _18749;
                            _18754 = _18753;
                            _18758 = _18757;
                            _18762 = _18761;
                            _18766 = _18765;
                            _18770 = _18769;
                            _18774 = _18773;
                            _18778 = _18777;
                            _18782 = _18781;
                            _18786 = _18785;
                            _18790 = _18789;
                            _18794 = _18793;
                            _18798 = _18797;
                            _18802 = _18801;
                            _18853 = true;
                        }
                        else
                        {
                            _18622 = _738;
                            _18626 = _738;
                            _18630 = _738;
                            _18634 = _738;
                            _18638 = _738;
                            _18642 = _738;
                            _18646 = _738;
                            _18650 = _738;
                            _18654 = _738;
                            _18658 = _738;
                            _18662 = _738;
                            _18666 = _738;
                            _18670 = _738;
                            _18674 = _738;
                            _18678 = _738;
                            _18682 = _738;
                            _18686 = _738;
                            _18690 = _738;
                            _18694 = _738;
                            _18698 = _738;
                            _18702 = _738;
                            _18706 = _738;
                            _18710 = _738;
                            _18714 = _738;
                            _18718 = _738;
                            _18722 = _738;
                            _18726 = _738;
                            _18730 = _738;
                            _18734 = _738;
                            _18738 = _738;
                            _18742 = _738;
                            _18746 = _738;
                            _18750 = _738;
                            _18754 = _738;
                            _18758 = _738;
                            _18762 = _738;
                            _18766 = _738;
                            _18770 = _738;
                            _18774 = _738;
                            _18778 = _738;
                            _18782 = _738;
                            _18786 = _738;
                            _18790 = _738;
                            _18794 = _738;
                            _18798 = _738;
                            _18802 = _738;
                            _18853 = false;
                        }
                        _18623 = _18622;
                        _18627 = _18626;
                        _18631 = _18630;
                        _18635 = _18634;
                        _18639 = _18638;
                        _18643 = _18642;
                        _18647 = _18646;
                        _18651 = _18650;
                        _18655 = _18654;
                        _18659 = _18658;
                        _18663 = _18662;
                        _18667 = _18666;
                        _18671 = _18670;
                        _18675 = _18674;
                        _18679 = _18678;
                        _18683 = _18682;
                        _18687 = _18686;
                        _18691 = _18690;
                        _18695 = _18694;
                        _18699 = _18698;
                        _18703 = _18702;
                        _18707 = _18706;
                        _18711 = _18710;
                        _18715 = _18714;
                        _18719 = _18718;
                        _18723 = _18722;
                        _18727 = _18726;
                        _18731 = _18730;
                        _18735 = _18734;
                        _18739 = _18738;
                        _18743 = _18742;
                        _18747 = _18746;
                        _18751 = _18750;
                        _18755 = _18754;
                        _18759 = _18758;
                        _18763 = _18762;
                        _18767 = _18766;
                        _18771 = _18770;
                        _18775 = _18774;
                        _18779 = _18778;
                        _18783 = _18782;
                        _18787 = _18786;
                        _18791 = _18790;
                        _18795 = _18794;
                        _18799 = _18798;
                        _18803 = _18802;
                        _18829 = _18828;
                        _18854 = _18853;
                    }
                    _18624 = _18623;
                    _18628 = _18627;
                    _18632 = _18631;
                    _18636 = _18635;
                    _18640 = _18639;
                    _18644 = _18643;
                    _18648 = _18647;
                    _18652 = _18651;
                    _18656 = _18655;
                    _18660 = _18659;
                    _18664 = _18663;
                    _18668 = _18667;
                    _18672 = _18671;
                    _18676 = _18675;
                    _18680 = _18679;
                    _18684 = _18683;
                    _18688 = _18687;
                    _18692 = _18691;
                    _18696 = _18695;
                    _18700 = _18699;
                    _18704 = _18703;
                    _18708 = _18707;
                    _18712 = _18711;
                    _18716 = _18715;
                    _18720 = _18719;
                    _18724 = _18723;
                    _18728 = _18727;
                    _18732 = _18731;
                    _18736 = _18735;
                    _18740 = _18739;
                    _18744 = _18743;
                    _18748 = _18747;
                    _18752 = _18751;
                    _18756 = _18755;
                    _18760 = _18759;
                    _18764 = _18763;
                    _18768 = _18767;
                    _18772 = _18771;
                    _18776 = _18775;
                    _18780 = _18779;
                    _18784 = _18783;
                    _18788 = _18787;
                    _18792 = _18791;
                    _18796 = _18795;
                    _18800 = _18799;
                    _18804 = _18803;
                    _18830 = _18829;
                    _18855 = _18854;
                }
                _4594 = _18624;
                _4595 = _18628;
                _4596 = _18632;
                _4597 = _18636;
                _4598 = _18640;
                _4599 = _18644;
                _4600 = _18648;
                _4601 = _18652;
                _4602 = _18656;
                _4603 = _18660;
                _4604 = _18664;
                _4605 = _18668;
                _4606 = _18672;
                _4607 = _18676;
                _4608 = _18680;
                _4609 = _18684;
                _4610 = _18688;
                _4611 = _18692;
                _4612 = _18696;
                _4613 = _18700;
                _4614 = _18704;
                _4615 = _18708;
                _4616 = _18712;
                _4617 = _18716;
                _4618 = _18720;
                _4619 = _18724;
                _4620 = _18728;
                _4621 = _18732;
                _4622 = _18736;
                _4623 = _18740;
                _4624 = _18744;
                _4625 = _18748;
                _4626 = _18752;
                _4627 = _18756;
                _4628 = _18760;
                _4629 = _18764;
                _4630 = _18768;
                _4631 = _18772;
                _4632 = _18776;
                _4633 = _18780;
                _4634 = _18784;
                _4635 = _18788;
                _4636 = _18792;
                _4637 = _18796;
                _4638 = _18800;
                _4639 = _18804;
                _18831 = _18830;
                _18116 = _18855;
            }
            uint _18145;
            uint _18151;
            uint _18157;
            uint _18163;
            bool _18851;
            if (_18116)
            {
                uint _4640 = _1291 ? 0u : _4595;
                uint _4641 = _1291 ? 0u : _4606;
                uint _4642 = _1291 ? 0u : _4604;
                bool _4645 = _200 ? false : (_202 ? false : (!_1289));
                uint _4646 = _4645 ? 0u : _4599;
                uint _4647 = _4645 ? 4294967295u : _4616;
                uint _4648 = _4645 ? 0u : _4598;
                uint _4649 = _4645 ? 3212836864u : _4601;
                uint _4650 = _4645 ? 31u : _4594;
                uint _4652 = _4645 ? 4294967295u : _4596;
                uint _4653 = _4645 ? 4294967295u : _4597;
                uint _4654 = _4645 ? 4294967295u : _4600;
                uint _4655 = _4645 ? 0u : _4603;
                uint _4657 = _4645 ? 0u : _4602;
                uint _10860;
                uint _10861;
                uint _10862;
                uint _10863;
                uint _10864;
                uint _10865;
                uint _10866;
                uint _10867;
                uint _10868;
                uint _10869;
                uint _10870;
                uint _10871;
                uint _10872;
                uint _10873;
                uint _10874;
                uint _10875;
                uint _10876;
                uint _10877;
                uint _10878;
                uint _10879;
                uint _10880;
                uint _10881;
                uint _10882;
                uint _10883;
                uint _10884;
                uint _10885;
                uint _10886;
                uint _10887;
                uint _10888;
                uint _10889;
                uint _10890;
                uint _10891;
                uint _10892;
                uint _10893;
                uint _10894;
                uint _10895;
                uint _10896;
                uint _10897;
                uint _10898;
                uint _10899;
                uint _10900;
                uint _10901;
                uint _10902;
                uint _10903;
                uint _10904;
                uint _10905;
                uint _10906;
                uint _10907;
                bool _18120;
                bool _18839;
                if (_200 || (_202 || (_1224 || (_1250 || (_1272 || _1289)))))
                {
                    _10860 = _4650;
                    _10861 = _4645 ? 0u : _4640;
                    _10862 = _4652;
                    _10863 = _4653;
                    _10864 = _4648;
                    _10865 = _4646;
                    _10866 = _4654;
                    _10867 = _4649;
                    _10868 = _4657;
                    _10869 = _4655;
                    _10870 = _4646;
                    _10871 = _4645 ? 0u : _4642;
                    _10872 = _4605;
                    _10873 = _4645 ? 0u : _4641;
                    _10874 = _4607;
                    _10875 = _4608;
                    _10876 = _4609;
                    _10877 = _4610;
                    _10878 = _4611;
                    _10879 = _4612;
                    _10880 = _4613;
                    _10881 = _4614;
                    _10882 = _4615;
                    _10883 = _4647;
                    _10884 = _4617;
                    _10885 = _4618;
                    _10886 = _4619;
                    _10887 = _4620;
                    _10888 = _4621;
                    _10889 = _4622;
                    _10890 = _4623;
                    _10891 = _4624;
                    _10892 = _4625;
                    _10893 = _4626;
                    _10894 = _4627;
                    _10895 = _4628;
                    _10896 = _4629;
                    _10897 = _4630;
                    _10898 = _4631;
                    _10899 = _4632;
                    _10900 = _4633;
                    _10901 = _4634;
                    _10902 = _4635;
                    _10903 = _4636;
                    _10904 = _4637;
                    _10905 = _4638;
                    _10906 = _4639;
                    _10907 = 0u;
                    _18839 = _18831;
                    _18120 = true;
                }
                else
                {
                    uint _18254;
                    uint _18260;
                    uint _18266;
                    uint _18272;
                    uint _18278;
                    uint _18284;
                    uint _18290;
                    uint _18296;
                    uint _18302;
                    uint _18308;
                    uint _18314;
                    uint _18320;
                    uint _18326;
                    uint _18332;
                    uint _18338;
                    uint _18344;
                    uint _18350;
                    uint _18356;
                    uint _18362;
                    uint _18368;
                    uint _18374;
                    uint _18380;
                    uint _18386;
                    uint _18392;
                    uint _18398;
                    uint _18404;
                    uint _18410;
                    uint _18416;
                    uint _18422;
                    uint _18428;
                    uint _18434;
                    uint _18440;
                    uint _18446;
                    uint _18452;
                    uint _18458;
                    uint _18464;
                    uint _18470;
                    uint _18476;
                    uint _18482;
                    uint _18488;
                    uint _18494;
                    uint _18500;
                    uint _18506;
                    uint _18512;
                    uint _18518;
                    uint _18524;
                    uint _18530;
                    uint _18536;
                    bool _18838;
                    bool _18861;
                    if (_1320)
                    {
                        _18254 = 31u;
                        _18260 = 0u;
                        _18266 = 4294967295u;
                        _18272 = 4294967295u;
                        _18278 = 0u;
                        _18284 = 0u;
                        _18290 = 4294967295u;
                        _18296 = 3212836864u;
                        _18302 = 0u;
                        _18308 = 0u;
                        _18314 = 0u;
                        _18320 = 0u;
                        _18326 = _4605;
                        _18332 = 0u;
                        _18338 = _4607;
                        _18344 = _4608;
                        _18350 = _4609;
                        _18356 = _4610;
                        _18362 = _4611;
                        _18368 = _4612;
                        _18374 = _4613;
                        _18380 = _4614;
                        _18386 = _4615;
                        _18392 = 4294967295u;
                        _18398 = _4617;
                        _18404 = _4618;
                        _18410 = _4619;
                        _18416 = _4620;
                        _18422 = _4621;
                        _18428 = _4622;
                        _18434 = _4623;
                        _18440 = _4624;
                        _18446 = _4625;
                        _18452 = _4626;
                        _18458 = _4627;
                        _18464 = _4628;
                        _18470 = _4629;
                        _18476 = _4630;
                        _18482 = _4631;
                        _18488 = _4632;
                        _18494 = _4633;
                        _18500 = _4634;
                        _18506 = _4635;
                        _18512 = _4636;
                        _18518 = _4637;
                        _18524 = _4638;
                        _18530 = _4639;
                        _18536 = 0u;
                        _18838 = _18831;
                        _18861 = true;
                    }
                    else
                    {
                        uint _4665 = (_593 >> 23u) & 255u;
                        bool _4669 = _4665 == 255u;
                        bool _4670 = (_593 & 8388607u) == 0u;
                        uint _4675 = _4669 ? 9u : ((_4665 == 0u) ? (_4670 ? 6u : 7u) : 8u);
                        uint _4682 = ((!_4670) && _4669) ? uint((_593 & 4194304u) != 0u) : (((_593 >> 31u) != 0u) ? (11u - _4675) : _4675);
                        uint _4687 = (_574 >> 23u) & 255u;
                        bool _4691 = _4687 == 255u;
                        bool _4692 = (_574 & 8388607u) == 0u;
                        uint _4697 = _4691 ? 9u : ((_4687 == 0u) ? (_4692 ? 6u : 7u) : 8u);
                        uint _4704 = ((!_4692) && _4691) ? uint((_574 & 4194304u) != 0u) : (((_574 >> 31u) != 0u) ? (11u - _4697) : _4697);
                        uint _4709 = (_603 >> 23u) & 255u;
                        bool _4713 = _4709 == 255u;
                        bool _4714 = (_603 & 8388607u) == 0u;
                        uint _4719 = _4713 ? 9u : ((_4709 == 0u) ? (_4714 ? 6u : 7u) : 8u);
                        uint _4726 = ((!_4714) && _4713) ? uint((_603 & 4194304u) != 0u) : (((_603 >> 31u) != 0u) ? (11u - _4719) : _4719);
                        uint _18253;
                        uint _18259;
                        uint _18265;
                        uint _18271;
                        uint _18277;
                        uint _18283;
                        uint _18289;
                        uint _18295;
                        uint _18301;
                        uint _18307;
                        uint _18313;
                        uint _18319;
                        uint _18325;
                        uint _18331;
                        uint _18337;
                        uint _18343;
                        uint _18349;
                        uint _18355;
                        uint _18361;
                        uint _18367;
                        uint _18373;
                        uint _18379;
                        uint _18385;
                        uint _18391;
                        uint _18397;
                        uint _18403;
                        uint _18409;
                        uint _18415;
                        uint _18421;
                        uint _18427;
                        uint _18433;
                        uint _18439;
                        uint _18445;
                        uint _18451;
                        uint _18457;
                        uint _18463;
                        uint _18469;
                        uint _18475;
                        uint _18481;
                        uint _18487;
                        uint _18493;
                        uint _18499;
                        uint _18505;
                        uint _18511;
                        uint _18517;
                        uint _18523;
                        uint _18529;
                        uint _18535;
                        bool _18837;
                        bool _18860;
                        if ((((3u >> _4682) & 1u) != 0u) || ((((3u >> _4704) & 1u) != 0u) || (((3u >> _4726) & 1u) != 0u)))
                        {
                            _18253 = 31u;
                            _18259 = 0u;
                            _18265 = 4294967295u;
                            _18271 = 4294967295u;
                            _18277 = 0u;
                            _18283 = 0u;
                            _18289 = 4294967295u;
                            _18295 = 3212836864u;
                            _18301 = 0u;
                            _18307 = 0u;
                            _18313 = 0u;
                            _18319 = 0u;
                            _18325 = _4605;
                            _18331 = 0u;
                            _18337 = _4607;
                            _18343 = _4608;
                            _18349 = _4609;
                            _18355 = _4610;
                            _18361 = _4611;
                            _18367 = _4612;
                            _18373 = _4613;
                            _18379 = _4614;
                            _18385 = _4615;
                            _18391 = 4294967295u;
                            _18397 = _4617;
                            _18403 = _4618;
                            _18409 = _4619;
                            _18415 = _4620;
                            _18421 = _4621;
                            _18427 = _4622;
                            _18433 = _4623;
                            _18439 = _4624;
                            _18445 = _4625;
                            _18451 = _4626;
                            _18457 = _4627;
                            _18463 = _4628;
                            _18469 = _4629;
                            _18475 = _4630;
                            _18481 = _4631;
                            _18487 = _4632;
                            _18493 = _4633;
                            _18499 = _4634;
                            _18505 = _4635;
                            _18511 = _4636;
                            _18517 = _4637;
                            _18523 = _4638;
                            _18529 = _4639;
                            _18535 = 0u;
                            _18837 = _18831;
                            _18860 = true;
                        }
                        else
                        {
                            uint _18252;
                            uint _18258;
                            uint _18264;
                            uint _18270;
                            uint _18276;
                            uint _18282;
                            uint _18288;
                            uint _18294;
                            uint _18300;
                            uint _18306;
                            uint _18312;
                            uint _18318;
                            uint _18324;
                            uint _18330;
                            uint _18336;
                            uint _18342;
                            uint _18348;
                            uint _18354;
                            uint _18360;
                            uint _18366;
                            uint _18372;
                            uint _18378;
                            uint _18384;
                            uint _18390;
                            uint _18396;
                            uint _18402;
                            uint _18408;
                            uint _18414;
                            uint _18420;
                            uint _18426;
                            uint _18432;
                            uint _18438;
                            uint _18444;
                            uint _18450;
                            uint _18456;
                            uint _18462;
                            uint _18468;
                            uint _18474;
                            uint _18480;
                            uint _18486;
                            uint _18492;
                            uint _18498;
                            uint _18504;
                            uint _18510;
                            uint _18516;
                            uint _18522;
                            uint _18528;
                            uint _18534;
                            bool _18836;
                            bool _18859;
                            if ((((516u >> _4682) & 1u) != 0u) || ((((516u >> _4704) & 1u) != 0u) || (((516u >> _4726) & 1u) != 0u)))
                            {
                                _18252 = 31u;
                                _18258 = 0u;
                                _18264 = 4294967295u;
                                _18270 = 4294967295u;
                                _18276 = 0u;
                                _18282 = 0u;
                                _18288 = 4294967295u;
                                _18294 = 3212836864u;
                                _18300 = 0u;
                                _18306 = 0u;
                                _18312 = 0u;
                                _18318 = 0u;
                                _18324 = _4605;
                                _18330 = 0u;
                                _18336 = _4607;
                                _18342 = _4608;
                                _18348 = _4609;
                                _18354 = _4610;
                                _18360 = _4611;
                                _18366 = _4612;
                                _18372 = _4613;
                                _18378 = _4614;
                                _18384 = _4615;
                                _18390 = 4294967295u;
                                _18396 = _4617;
                                _18402 = _4618;
                                _18408 = _4619;
                                _18414 = _4620;
                                _18420 = _4621;
                                _18426 = _4622;
                                _18432 = _4623;
                                _18438 = _4624;
                                _18444 = _4625;
                                _18450 = _4626;
                                _18456 = _4627;
                                _18462 = _4628;
                                _18468 = _4629;
                                _18474 = _4630;
                                _18480 = _4631;
                                _18486 = _4632;
                                _18492 = _4633;
                                _18498 = _4634;
                                _18504 = _4635;
                                _18510 = _4636;
                                _18516 = _4637;
                                _18522 = _4638;
                                _18528 = _4639;
                                _18534 = 0u;
                                _18836 = _18831;
                                _18859 = true;
                            }
                            else
                            {
                                float _4743 = mad(9.9999997473787516355514526367188e-05f, _864, _893);
                                uint _4744 = asuint(_4743);
                                float _4745 = mad(9.9999997473787516355514526367188e-05f, _868, _901);
                                uint _4746 = asuint(_4745);
                                float _4747 = mad(9.9999997473787516355514526367188e-05f, _872, _897);
                                uint _4748 = asuint(_4747);
                                uint _4749 = _103 & 4294967040u;
                                uint _4750 = _104 & 255u;
                                uint _4751 = _4749 | 48u;
                                uint64_t _4757 = (uint64_t(_103) | (uint64_t(_104 & 65535u) << 32ull)) >> 8ull;
                                uint _4758 = uint(_4757);
                                uint _4760 = uint(_4757 >> 32ull);
                                uint _4797 = asuint(asfloat((1u)));
                                uint _4806 = (_101 < 32u) ? 0u : (_101 - 32u);
                                uint _4814 = (countbits((_4806 >= 32u) ? 4294967295u : ((1u << (_4806 & 31u)) - 1u)) + countbits((_101 >= 32u) ? 4294967295u : ((1u << (_101 & 31u)) - 1u))) << 2u;
                                uint _4815 = _4814 >> 2u;
                                uint _4822;
                                uint _4824;
                                uint _4834;
                                uint _4852;
                                uint _4854;
                                uint _4856;
                                uint _4858;
                                uint _4860;
                                uint _4862;
                                uint _4864;
                                uint _4866;
                                uint _4868;
                                uint _4870;
                                uint _4872;
                                uint _4874;
                                uint _4878;
                                uint _4880;
                                uint _4882;
                                uint _4884;
                                uint _4886;
                                uint _4888;
                                uint _4890;
                                uint _4892;
                                uint _4894;
                                uint _4896;
                                uint _4898;
                                uint64_t _5317;
                                bool _6691;
                                uint _7629;
                                uint _4826;
                                uint _4828;
                                uint _4830;
                                uint _4832;
                                uint _4836;
                                uint _4838;
                                uint _4840;
                                uint _4842;
                                uint _4844;
                                uint _4846;
                                uint _4848;
                                uint _4850;
                                uint _4876;
                                uint _4900;
                                uint _4902;
                                uint _4904;
                                uint _4906;
                                uint _4908;
                                uint _4910;
                                uint _4912;
                                uint _4914;
                                bool _18122;
                                bool _18832;
                                uint _4817 = 0u;
                                uint _4819 = 0u;
                                uint _4821 = 0u;
                                uint _4823 = 0u;
                                uint _4825 = 1176256512u;
                                uint _4827 = 1176256512u;
                                uint _4829 = 1176256512u;
                                uint _4831 = 31u;
                                uint _4833 = _4744;
                                uint _4835 = 0u;
                                uint _4837 = 0u;
                                uint _4839 = 1176256512u;
                                uint _4841 = 0u;
                                uint _4843 = 0u;
                                uint _4845 = 0u;
                                uint _4847 = 0u;
                                uint _4849 = _4605;
                                uint _4851 = _4615;
                                uint _4853 = 4294967295u;
                                uint _4855 = _4617;
                                uint _4857 = _4618;
                                uint _4859 = _4746;
                                uint _4861 = _4748;
                                uint _4863 = _574;
                                uint _4865 = _593;
                                uint _4867 = _603;
                                uint _4869 = _4814;
                                uint _4871 = 0u;
                                uint _4873 = _4797;
                                uint _4875 = 0u;
                                uint _4877 = _4758;
                                uint _4879 = 0u;
                                uint _4881 = _4797;
                                uint _4883 = _4632;
                                uint _4885 = _4633;
                                uint _4887 = _4634;
                                uint _4889 = _4635;
                                uint _4891 = _4636;
                                uint _4893 = 4294967295u;
                                uint _4895 = 4294967295u;
                                uint _4897 = 4294967295u;
                                uint _4899 = 0u;
                                uint _4901 = 0u;
                                uint _4903 = 0u;
                                uint _4905 = 0u;
                                uint _4907 = 0u;
                                uint _4909 = 0u;
                                uint _4911 = 0u;
                                uint _4913 = 0u;
                                uint _4820;
                                bool _4915;
                                // site 2: the walk of console E 0x16f8 to X 0x2170, as a host ray query of structure view 1 (t249). Every
                                // value the code after X reads of the walk is given below; the walk's own registers keep their values at E.
                                _4820 = _4819;
                                _4834 = _4833;
                                _4854 = _4853;
                                _4862 = _4861;
                                _4864 = _4863;
                                _4866 = _4865;
                                _4868 = _4867;
                                _4870 = _4869;
                                _4872 = _4871;
                                _4874 = _4873;
                                _4878 = _4877;
                                _4880 = _4879;
                                _4882 = _4881;
                                _4884 = _4883;
                                _4886 = _4885;
                                _4888 = _4887;
                                _4890 = _4889;
                                _4892 = _4891;
                                _4894 = _4893;
                                _4896 = _4895;
                                _4898 = _4897;
                                _4900 = _4899;
                                _4902 = _4901;
                                _4904 = _4903;
                                _4906 = _4905;
                                _4826 = _4825; _4828 = _4827; _4830 = _4829; _4832 = _4831; _4838 = _4837; _4840 = _4839; _4876 = _4875;
                                _4850 = _4849;
                                _4836 = _4835;
                                _4842 = _4841;
                                _4844 = _4843;
                                _4846 = _4845;
                                _4848 = _4847;
                                {
                                    float3 rq_origin = float3(asfloat(_4833), asfloat(_4859), asfloat(_4861));
                                    float3 rq_direction = float3(asfloat(_4863), asfloat(_4865), asfloat(_4867));
                                    float rq_tmax = asfloat(_4849);
                                    if ((0.0f <= rq_tmax) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                    {
                                        RayDesc rq_ray = { rq_origin, 0.0f, rq_direction, rq_tmax };
                                        RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq2;
                                        rq2.TraceRayInline(scene1, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 218u, rq_ray);
                                        while (rq2.Proceed())
                                        {
                                            // The walk's stop (console 0x16f8, 0x1700, 0x18bc): the count + 1, kept as v22,
                                            // then s_cmp_gt_u32 cap (+0x78), count: the walk goes on while the cap is above it.
                                            _4820 += 1u;
                                            if (!(_1170 > _4820))
                                            {
                                                rq2.Abort();
                                                break;
                                            }
                                            if (rq2.CandidateType() != CANDIDATE_NON_OPAQUE_TRIANGLE)
                                            {
                                                continue;
                                            }
                                            // The candidate as the walk gives it to the body: a triangle node (_5273, _6829) that passed the
                                            // triangle test (_6865, _6868, _6873: culled, t < 0, t >= t max), not opaque (_6906); its t; its
                                            // triangle and instance pointers (_4822, _4824): 1.
                                            bool _5273 = true;
                                            bool _6829 = true;
                                            bool _6865 = false;
                                            bool _6868 = false;
                                            bool _6873 = false;
                                            uint _6864 = asuint(rq2.CandidateTriangleRayT());
                                            float _6867 = asfloat(_6864);
                                            _4822 = 1u;
                                            _4824 = 1u;
                                            // the opaque test's value (triangle +48 bit 0 | the force bits), read only where a candidate is opaque
                                            uint _6892 = 0u;
                                            bool _6906 = true;
                                            bool _6910 = 0u != _4822;
                                            uint _6911 = _6906 ? 0u : _4905;
                                            uint64_t _6916 = (uint64_t(_6906 ? (_4824 >> 3u) : _4824) | (uint64_t(_6906 ? 0u : _4822) << 32ull)) << 6ull;
                                            uint _6920 = _6906 ? uint(_6916) : _4824;
                                            uint _6922 = _6920 + _4749;
                                            uint _6924 = _6906 ? _6922 : _4824;
                                            uint _6934 = _6906 ? ((_4750 + (_6906 ? uint(_6916 >> 32ull) : _4822)) + uint(_5273 && (_6829 && (_6865 ? false : (_6868 ? false : (_6873 ? false : (_6906 && (_6922 < _6920)))))))) : _6892;
                                            bool _6935 = 0u != _4824;
                                            uint _6937 = _6906 ? (52u | _6924) : _4822;
                                            uint _6940 = (_6934 & 255u) << 16u;
                                            uint _6973 = (rq2.CandidateInstanceContributionToHitGroupIndex());
                                            bool _6980 = _6906 && (_6910 && _6935);
                                            uint _6981 = 60u | _6924;
                                            uint _6982 = _6980 ? _6981 : _6911;
                                            uint _6984 = _4822 >> 3u;
                                            uint _7022 = (0u);
                                            uint64_t _7031 = (uint64_t(_6980 ? _6984 : _4909) | (uint64_t(_6980 ? 0u : _4911) << 32ull)) << 6ull;
                                            uint _7035 = _6980 ? uint(_7031) : _4909;
                                            uint _7036 = _6980 ? uint(_7031 >> 32ull) : _4911;
                                            uint64_t _7041 = (uint64_t(_6980 ? asuint(asfloat(_7022)) : _6911) | (uint64_t(_6980 ? 0u : _4907) << 32ull)) << 8ull;
                                            uint _7045 = _6980 ? uint(_7041) : _6911;
                                            uint _7047 = _7045 + _7035;
                                            uint _7061 = _6980 ? (((_6980 ? uint(_7041 >> 32ull) : _4907) + _7036) + uint(_5273 && (_6829 && (_6865 ? false : (_6868 ? false : (_6873 ? false : (_6906 && (_6910 && (_6935 && (_7047 < _7045)))))))))) : _4907;
                                            uint _7063 = _6980 ? (48u | (_6980 ? _7047 : _6911)) : _6911;
                                            uint _7099 = (rq2.CandidateGeometryIndex() << 8u);
                                            uint _7104 = _6980 ? ((_6980 ? asuint(asfloat(_7099)) : _6911) >> 8u) : _6911;
                                            uint _7106 = _6906 ? (_7104 + (_6906 ? (16777215u & (_6906 ? asuint(asfloat(_6973)) : _4822)) : _4822)) : _7061;
                                            uint _7107 = _7106 * 116u;
                                            uint _7112 = asuint(asfloat(table_lists.Load<uint>((_208 >> 2u) * 4 + 0)));
                                            uint _7120 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7112, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _7121 = _7107 + _7120;
                                            uint _7124 = min(_7112, NULL_SLOT);
                                            uint _7132 = _6906 ? asuint(asfloat(heap_ByteAddressBuffer(_7124).Load<uint>((min(((_7121 < _7120) ? _7107 : _7121), 2147483584u) >> 2u) * 4 + 0))) : _4822;
                                            uint _7134 = _6906 ? (4096u & _7132) : _7104;
                                            bool _7135 = 0u == _7134;
                                            bool _7136 = _6906 && _7135;
                                            uint _7138 = _7136 ? (2048u & _7132) : _7134;
                                            bool _7139 = 0u == _7138;
                                            uint _7143 = (_6906 && (_7135 && _7139)) ? (245760u & _7132) : _7138;
                                            bool _7144 = 0u == _7143;
                                            bool _7147 = _6906 && (_7135 && (_7139 && _7144));
                                            uint _7153 = _7147 ? _4831 : _7106;
                                            uint _7155 = _7147 ? (1u & (_7147 ? (_7132 >> 9u) : _7132)) : _7132;
                                            bool _7156 = 1u == _7155;
                                            bool _7161 = _6906 && (_7135 && (_7139 && (_7144 && ((_6867 < asfloat(_4829)) && _7156))));
                                            uint _7163 = _7161 ? (48u | _6924) : _7143;
                                            uint _7165 = _7161 ? _6864 : (_7147 ? _4829 : _7036);
                                            uint _7201 = (rq2.CandidateInstanceID());
                                            uint _7204 = _7161 ? asuint(asfloat(_7201)) : _7155;
                                            uint _7206 = _7161 ? (1023u & _7204) : _7153;
                                            uint _7207 = _7147 ? _4827 : _7204;
                                            bool _7224 = _6906 && (_7135 && (_7139 && (!_7144)));
                                            uint _7227 = _7224 ? (131072u & _7207) : (_7147 ? ((_5273 ? (_6829 ? (_6865 || (_6868 || (_6873 || (_6906 ? (_7135 ? (_7139 ? (_7144 ? (!_7156) : true) : true) : true) : true)))) : true) : true) ? 4294967295u : 0u) : _7035);
                                            uint _7231 = _7224 ? ((_7227 << 14u) | _4875) : (_7147 ? _4875 : _7163);
                                            bool _7233 = _6867 < asfloat(_4827);
                                            bool _7234 = 0u == _7227;
                                            bool _7238 = _7135 && (_7139 && (_7144 ? false : (_7233 && _7234)));
                                            bool _7239 = _6906 && _7238;
                                            uint _7240 = _7239 ? 4294967295u : (_7224 ? _4827 : _7207);
                                            bool _7243 = _6906 && (_6910 && (_6935 && _7238));
                                            uint _7244 = _7243 ? _6981 : _7240;
                                            uint _7285 = _7243 ? (7u & _4822) : _6934;
                                            uint64_t _7291 = (uint64_t(_7243 ? _6984 : _7227) | (uint64_t(_7243 ? 0u : _7165) << 32ull)) << 6ull;
                                            uint _7296 = _7243 ? uint(_7291 >> 32ull) : _7165;
                                            uint _7299 = _7243 ? ((_7285 << 2u) + 52u) : _4913;
                                            uint _7315 = _7243 ? ((_5273 && (_6829 && (_6865 ? false : (_6868 ? false : (_6873 ? false : (_6906 && (_6910 && (_6935 && (_7135 && (_7139 && (_7144 ? false : (_7233 && (_7234 && (2u > _7285)))))))))))))) ? _7299 : 52u) : _6934;
                                            uint _7316 = _7315 + (_7243 ? uint(_7291) : _7227);
                                            uint _7318 = _7243 ? _7316 : _6934;
                                            uint _7334 = _7243 ? (_7296 + uint(_5273 && (_6829 && (_6865 ? false : (_6868 ? false : (_6873 ? false : (_6906 && (_6910 && (_6935 && (_7135 && (_7139 && (_7144 ? false : (_7233 && (_7234 && (_7316 < _7315))))))))))))))) : _7227;
                                            uint64_t _7339 = (uint64_t(_7243 ? asuint(asfloat((0u))) : _6924) | (uint64_t(_7243 ? 0u : _7240) << 32ull)) << 8ull;
                                            uint _7345 = _7318 + (_7243 ? uint(_7339) : _6924);
                                            uint _7347 = _7243 ? _7345 : _6924;
                                            uint _7403 = _7243 ? asuint(asfloat((rq2.CandidatePrimitiveIndex()))) : _7240;
                                            uint _7408 = _7239 ? ((_7231 & 2147483648u) | _7206) : _7403;
                                            uint _7411 = _7239 ? (2147450880u & (_7239 ? (_7403 << 15u) : _7347)) : _7347;
                                            bool _7428 = _6906 && (_7135 && (_7139 ? false : (_6867 < asfloat(_4839))));
                                            uint _7430 = _7428 ? (48u | _7411) : ((_6906 && (_7135 && (_7139 && (_7144 ? false : _7233)))) ? _6864 : _7408);
                                            bool _7477 = _6906 && (_7135 && (!_7139));
                                            uint _7478 = _7477 ? _4875 : (_7239 ? ((_7408 | _7411) | 16384u) : _7231);
                                            uint _7479 = _7477 ? _4827 : _7430;
                                            uint _7480 = _7477 ? _4831 : (_7224 ? _4831 : _7206);
                                            uint _7481 = _7477 ? _4829 : (_7224 ? _4829 : _7296);
                                            bool _7488 = _6906 && (!_7135);
                                            uint _7491 = _4825 | _6864;
                                            uint _7498 = _7488 ? 0u : (_7477 ? 0u : (_7224 ? 0u : _7334));
                                            bool _7505 = _5273 && (_6829 && (_6865 ? false : (_6868 ? false : (_6873 ? false : (_6906 && (4294967295u == _7498))))));
                                            _4826 = _7488 ? asuint(((_7491 & 2147483647u) == 0u) ? asfloat(_7491) : min(asfloat(_4825), _6867)) : _4825;
                                            _4828 = _7136 ? _7479 : _4827;
                                            _4830 = _7136 ? _7481 : _4829;
                                            _4832 = _7136 ? _7480 : _4831;
                                            _4838 = _7428 ? (1u + (_7428 ? (1023u & (_7428 ? asuint(asfloat((rq2.CandidateInstanceID()))) : _4837)) : _4837)) : _4837;
                                            _4840 = _7428 ? _6864 : _4839;
                                            _4876 = _7136 ? _7478 : _4875;
                                            // J: _7505 commits.
                                            if (_7505)
                                            {
                                                rq2.CommitNonOpaqueTriangleHit();
                                            }
                                            _4825 = _4826; _4827 = _4828; _4829 = _4830; _4831 = _4832; _4837 = _4838; _4839 = _4840; _4875 = _4876;
                                        }
                                        _4826 = _4825; _4828 = _4827; _4830 = _4829; _4832 = _4831; _4838 = _4837; _4840 = _4839; _4876 = _4875;
                                        if (rq2.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                        {
                                            _4846 = 1u;
                                            _4848 = 1u;
                                            _4850 = asuint(rq2.CommittedRayT());
                                            _4836 = rq2.CommittedTriangleFrontFace() ? 254u : 255u;
                                            _4842 = asuint(rq2.CommittedTriangleBarycentrics().x);
                                            _4844 = asuint(rq2.CommittedTriangleBarycentrics().y);
                                            rq23_contribution = rq2.CommittedInstanceContributionToHitGroupIndex();
                                            rq23_geometry = rq2.CommittedGeometryIndex();
                                            rq23_instance_index = rq2.CommittedInstanceIndex();
                                            rq23_primitive = rq2.CommittedPrimitiveIndex();
                                        }
                                    }
                                }
                                _18832 = false;
                                _18122 = true;
                                uint _18251;
                                uint _18257;
                                uint _18263;
                                uint _18269;
                                uint _18275;
                                uint _18281;
                                uint _18287;
                                uint _18293;
                                uint _18299;
                                uint _18305;
                                uint _18311;
                                uint _18317;
                                uint _18323;
                                uint _18329;
                                uint _18335;
                                uint _18341;
                                uint _18347;
                                uint _18353;
                                uint _18359;
                                uint _18365;
                                uint _18371;
                                uint _18377;
                                uint _18383;
                                uint _18389;
                                uint _18395;
                                uint _18401;
                                uint _18407;
                                uint _18413;
                                uint _18419;
                                uint _18425;
                                uint _18431;
                                uint _18437;
                                uint _18443;
                                uint _18449;
                                uint _18455;
                                uint _18461;
                                uint _18467;
                                uint _18473;
                                uint _18479;
                                uint _18485;
                                uint _18491;
                                uint _18497;
                                uint _18503;
                                uint _18509;
                                uint _18515;
                                uint _18521;
                                uint _18527;
                                uint _18533;
                                bool _18835;
                                bool _18858;
                                if (_18122)
                                {
                                    float _7633 = asfloat(_4850);
                                    uint _7635 = (asfloat(_4828) < _7633) ? _4876 : 0u;
                                    uint _7638 = (asfloat(_4830) <= _7633) ? _4832 : 31u;
                                    bool _7640 = 0u == _4846;
                                    uint _7688;
                                    uint _7689;
                                    if (_7640 && (_1194 <= 0.0f))
                                    {
                                        _7688 = _4830;
                                        _7689 = 0u;
                                    }
                                    else
                                    {
                                        precise float _7643 = _4745 * _4745;
                                        bool _7644 = _4745 == 0.0f;
                                        precise float _7648 = _4745 * _868;
                                        precise float _7671 = (-0.0f) - asfloat(_7640 ? asuint(mad(_4747, _4747, asfloat(_7640 ? asuint(mad(_4743, _4743, asfloat(_7640 ? asuint(_7644 ? 0.0f : _7643) : _4830))) : _4830))) : _4830);
                                        float _7675 = asfloat(_7640 ? asuint(mad(_4747, _872, asfloat(_7640 ? asuint(mad(_4743, _864, asfloat(_7640 ? asuint((_7644 || (_868 == 0.0f)) ? 0.0f : _7648) : _4834))) : _4834))) : _4834);
                                        uint _7683 = _7640 ? asuint(sqrt(asfloat(_7640 ? asuint(mad(_7675, _7675, asfloat(_7640 ? asuint(mad(_1194, _1194, _7671)) : _4830))) : _4830))) : _4830;
                                        precise float _7685 = asfloat(_7683) - _7675;
                                        _7688 = _7683;
                                        _7689 = _7640 ? asuint(_7685) : 0u;
                                    }
                                    float _7691 = asfloat(_7689);
                                    precise float _7692 = asfloat(_4605) - _7691;
                                    uint _7694 = _7640 ? asuint(_7692) : _7688;
                                    uint _10304;
                                    uint _10305;
                                    uint _10306;
                                    uint _10307;
                                    uint _10308;
                                    uint _10309;
                                    uint _10310;
                                    uint _10311;
                                    uint _10312;
                                    uint _10313;
                                    uint _10314;
                                    uint _10315;
                                    uint _10316;
                                    uint _10317;
                                    uint _10318;
                                    uint _10319;
                                    uint _10320;
                                    uint _10321;
                                    uint _10322;
                                    uint _10323;
                                    uint _10324;
                                    uint _10325;
                                    uint _10326;
                                    uint _10327;
                                    uint _10328;
                                    uint _10329;
                                    uint _10330;
                                    uint _10331;
                                    uint _10332;
                                    uint _10333;
                                    uint _10334;
                                    uint _10335;
                                    uint _10336;
                                    uint _10337;
                                    uint _10338;
                                    uint _10339;
                                    bool _18124;
                                    bool _18834;
                                    if (_7640 ? (!(0.0f < asfloat(_7694))) : true)
                                    {
                                        _10304 = _4826;
                                        _10305 = _4820;
                                        _10306 = 4u & _4846;
                                        _10307 = _4605;
                                        _10308 = _4836;
                                        _10309 = _4838;
                                        _10310 = _4840;
                                        _10311 = _4842;
                                        _10312 = _4844;
                                        _10313 = _4846;
                                        _10314 = _4848;
                                        _10315 = _4850;
                                        _10316 = 0u;
                                        _10317 = _4758;
                                        _10318 = _4760;
                                        _10319 = _4862;
                                        _10320 = _4864;
                                        _10321 = _4866;
                                        _10322 = _4868;
                                        _10323 = _4870;
                                        _10324 = _4872;
                                        _10325 = _4874;
                                        _10326 = _4876;
                                        _10327 = _4878;
                                        _10328 = _7629;
                                        _10329 = _4880;
                                        _10330 = _4882;
                                        _10331 = _4884;
                                        _10332 = _4886;
                                        _10333 = _4888;
                                        _10334 = _4890;
                                        _10335 = _4892;
                                        _10336 = _4894;
                                        _10337 = _4896;
                                        _10338 = _4898;
                                        _10339 = _4900;
                                        _18834 = _18832;
                                        _18124 = true;
                                    }
                                    else
                                    {
                                        uint _7700 = _93 & 4294967040u;
                                        uint64_t _7705 = (uint64_t(_93) | (uint64_t(_97 & 65535u) << 32ull)) >> 8ull;
                                        uint _7706 = uint(_7705);
                                        uint _7709 = _97 & 255u;
                                        uint _7710 = _7700 | 48u;
                                        float _7711 = mad(_7691, _864, _4743);
                                        uint _7712 = asuint(_7711);
                                        float _7713 = mad(_7691, _868, _4745);
                                        uint _7714 = asuint(_7713);
                                        float _7715 = mad(_7691, _872, _4747);
                                        uint _7716 = asuint(_7715);
                                        uint _7753 = asuint(asfloat((1u)));
                                        uint _7759;
                                        uint _7761;
                                        uint _7769;
                                        uint _7771;
                                        uint _7773;
                                        uint _7789;
                                        uint _7791;
                                        uint _7793;
                                        uint _7795;
                                        uint _7797;
                                        uint _7799;
                                        uint _7801;
                                        uint _7803;
                                        uint _7805;
                                        uint _7807;
                                        uint _7809;
                                        uint _7811;
                                        uint _7813;
                                        uint _7815;
                                        uint _7817;
                                        uint _7819;
                                        uint _7821;
                                        uint _7823;
                                        uint _7825;
                                        uint _7827;
                                        uint _7829;
                                        uint _10300;
                                        uint _7763;
                                        uint _7765;
                                        uint _7767;
                                        uint _7775;
                                        uint _7777;
                                        uint _7779;
                                        uint _7781;
                                        uint _7783;
                                        uint _7785;
                                        uint _7787;
                                        uint _7831;
                                        uint _7833;
                                        uint _7835;
                                        uint _7837;
                                        uint _7839;
                                        uint _7841;
                                        uint _7843;
                                        bool _18126;
                                        bool _18833;
                                        uint _7754 = 0u;
                                        uint _7756 = 0u;
                                        uint _7758 = 0u;
                                        uint _7760 = _4814;
                                        uint _7762 = _4826;
                                        uint _7764 = _4828;
                                        uint _7766 = _7694;
                                        uint _7768 = 0u;
                                        uint _7770 = 0u;
                                        uint _7772 = _7712;
                                        uint _7774 = _4836;
                                        uint _7776 = _4838;
                                        uint _7778 = _4840;
                                        uint _7780 = _4842;
                                        uint _7782 = _4844;
                                        uint _7784 = 0u;
                                        uint _7786 = 0u;
                                        uint _7788 = _7714;
                                        uint _7790 = _4854;
                                        uint _7792 = 0u;
                                        uint _7794 = _4758;
                                        uint _7796 = _4760;
                                        uint _7798 = _7716;
                                        uint _7800 = _574;
                                        uint _7802 = _593;
                                        uint _7804 = _603;
                                        uint _7806 = _7753;
                                        uint _7808 = _7706;
                                        uint _7810 = 0u;
                                        uint _7812 = _7753;
                                        uint _7814 = _7629;
                                        uint _7816 = _4880;
                                        uint _7818 = _4882;
                                        uint _7820 = _4884;
                                        uint _7822 = _4886;
                                        uint _7824 = 4294967295u;
                                        uint _7826 = 4294967295u;
                                        uint _7828 = 4294967295u;
                                        uint _7830 = _4894;
                                        uint _7832 = _4896;
                                        uint _7834 = _4898;
                                        uint _7836 = _4900;
                                        uint _7838 = _4902;
                                        uint _7840 = _4904;
                                        uint _7842 = _4906;
                                        uint _7757;
                                        bool _7844;
                                        // site 3: the walk of console E 0x22a8 to X 0x2c00, as a host ray query of structure view 0 (t248). Every
                                        // value the code after X reads of the walk is given below; the walk's own registers keep their values at E.
                                        _7757 = _7756;
                                        _7771 = _7770;
                                        _7799 = _7798;
                                        _7801 = _7800;
                                        _7803 = _7802;
                                        _7805 = _7804;
                                        _7807 = _7806;
                                        _7809 = _7808;
                                        _7811 = _7810;
                                        _7813 = _7812;
                                        _7815 = _7814;
                                        _7817 = _7816;
                                        _7819 = _7818;
                                        _7821 = _7820;
                                        _7823 = _7822;
                                        _7825 = _7824;
                                        _7827 = _7826;
                                        _7829 = _7828;
                                        _7831 = _7830;
                                        _7833 = _7832;
                                        _7835 = _7834;
                                        _7837 = _7836;
                                        _7763 = _7762; _7765 = _7764; _7777 = _7776; _7779 = _7778;
                                        _7767 = _7766;
                                        _7775 = _7774;
                                        _7781 = _7780;
                                        _7783 = _7782;
                                        _7785 = _7784;
                                        _7787 = _7786;
                                        {
                                            float3 rq_origin = float3(asfloat(_7772), asfloat(_7788), asfloat(_7798));
                                            float3 rq_direction = float3(asfloat(_7800), asfloat(_7802), asfloat(_7804));
                                            float rq_tmax = asfloat(_7766);
                                            if ((0.0f <= rq_tmax) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                            {
                                                RayDesc rq_ray = { rq_origin, 0.0f, rq_direction, rq_tmax };
                                                RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq3;
                                                rq3.TraceRayInline(scene0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 218u, rq_ray);
                                                while (rq3.Proceed())
                                                {
                                                    // The walk's stop (console 0x22a8, 0x22b0, 0x246c): the count + 1, kept as v22,
                                                    // then s_cmp_gt_u32 cap (+0x78), count: the walk goes on while the cap is above it.
                                                    _7757 += 1u;
                                                    if (!(_1170 > _7757))
                                                    {
                                                        rq3.Abort();
                                                        break;
                                                    }
                                                    if (rq3.CandidateType() != CANDIDATE_NON_OPAQUE_TRIANGLE)
                                                    {
                                                        continue;
                                                    }
                                                    // The candidate as the walk gives it to the body: a triangle node (_8202, _9751) that passed the
                                                    // triangle test (_9787, _9790, _9795: culled, t < 0, t >= t max), not opaque (_9828); its t; its
                                                    // triangle and instance pointers (_7769, _7771): 1.
                                                    bool _8202 = true;
                                                    bool _9751 = true;
                                                    bool _9787 = false;
                                                    bool _9790 = false;
                                                    bool _9795 = false;
                                                    uint _9786 = asuint(rq3.CandidateTriangleRayT());
                                                    float _9789 = asfloat(_9786);
                                                    _7769 = 1u;
                                                    _7771 = 1u;
                                                    // the opaque test's value (triangle +48 bit 0 | the force bits), read only where a candidate is opaque
                                                    uint _9814 = 0u;
                                                    bool _9828 = true;
                                                    bool _9832 = 0u != _7769;
                                                    uint _9833 = _9828 ? 0u : _7836;
                                                    uint64_t _9838 = (uint64_t(_9828 ? (_7771 >> 3u) : _7771) | (uint64_t(_9828 ? 0u : _7769) << 32ull)) << 6ull;
                                                    uint _9842 = _9828 ? uint(_9838) : _7771;
                                                    uint _9844 = _9842 + _7700;
                                                    uint _9846 = _9828 ? _9844 : _7771;
                                                    uint _9856 = _9828 ? ((_7709 + (_9828 ? uint(_9838 >> 32ull) : _7769)) + uint(_8202 && (_9751 && (_9787 ? false : (_9790 ? false : (_9795 ? false : (_9828 && (_9844 < _9842)))))))) : _9814;
                                                    bool _9857 = 0u != _7771;
                                                    uint _9859 = _9828 ? (52u | _9846) : _7769;
                                                    uint _9895 = (rq3.CandidateInstanceContributionToHitGroupIndex());
                                                    bool _9902 = _9828 && (_9832 && _9857);
                                                    uint _9904 = _9902 ? (60u | _9846) : _9833;
                                                    uint _9944 = (0u);
                                                    uint64_t _9953 = (uint64_t(_9902 ? (_7769 >> 3u) : _7840) | (uint64_t(_9902 ? 0u : _7842) << 32ull)) << 6ull;
                                                    uint _9957 = _9902 ? uint(_9953) : _7840;
                                                    uint _9958 = _9902 ? uint(_9953 >> 32ull) : _7842;
                                                    uint64_t _9963 = (uint64_t(_9902 ? asuint(asfloat(_9944)) : _9833) | (uint64_t(_9902 ? 0u : _7838) << 32ull)) << 8ull;
                                                    uint _9967 = _9902 ? uint(_9963) : _9833;
                                                    uint _9969 = _9967 + _9957;
                                                    uint _9983 = _9902 ? (((_9902 ? uint(_9963 >> 32ull) : _7838) + _9958) + uint(_8202 && (_9751 && (_9787 ? false : (_9790 ? false : (_9795 ? false : (_9828 && (_9832 && (_9857 && (_9969 < _9967)))))))))) : _7838;
                                                    uint _9985 = _9902 ? (48u | (_9902 ? _9969 : _9833)) : _9833;
                                                    uint _10021 = (rq3.CandidateGeometryIndex() << 8u);
                                                    uint _10026 = _9902 ? ((_9902 ? asuint(asfloat(_10021)) : _9833) >> 8u) : _9833;
                                                    uint _10029 = (_9828 ? (_10026 + (_9828 ? (16777215u & (_9828 ? asuint(asfloat(_9895)) : _7769)) : _7769)) : _7769) * 116u;
                                                    uint _10034 = asuint(asfloat(table_lists.Load<uint>((_208 >> 2u) * 4 + 0)));
                                                    uint _10042 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10034, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                                    uint _10043 = _10029 + _10042;
                                                    uint _10046 = min(_10034, NULL_SLOT);
                                                    uint _10054 = _9828 ? asuint(asfloat(heap_ByteAddressBuffer(_10046).Load<uint>((min(((_10043 < _10042) ? _10029 : _10043), 2147483584u) >> 2u) * 4 + 0))) : _7769;
                                                    uint _10056 = _9828 ? (4096u & _10054) : _10026;
                                                    bool _10057 = 0u == _10056;
                                                    bool _10058 = _9828 && _10057;
                                                    uint _10060 = _10058 ? (2048u & _10054) : _10056;
                                                    bool _10061 = 0u == _10060;
                                                    uint _10065 = (_9828 && (_10057 && _10061)) ? (245760u & _10054) : _9846;
                                                    bool _10066 = 0u == _10065;
                                                    bool _10069 = _9828 && (_10057 && (_10061 && _10066));
                                                    bool _10089 = _9828 && (_10057 && (_10061 && (!_10066)));
                                                    bool _10096 = _9828 && (_10057 && (_10061 && (_10066 ? false : (_9789 < asfloat(_7764)))));
                                                    uint _10099 = _10096 ? _9786 : (_10089 ? _7764 : (_10069 ? _7764 : _9856));
                                                    uint _10100 = _10089 ? 0u : (_10096 ? (131072u & _10054) : (_10069 ? ((_8202 && (_9751 && (_9787 ? false : (_9790 ? false : (_9795 ? false : (_9828 && (_10057 && (_10061 && (_10066 && (0u == (_10069 ? (512u & _10054) : _10065))))))))))) ? 4294967295u : 0u) : _10065));
                                                    bool _10105 = _9828 && (_10057 && (_10061 ? false : (_9789 < asfloat(_7778))));
                                                    uint _10107 = _10105 ? (48u | _10100) : _10054;
                                                    bool _10154 = _9828 && (_10057 && (!_10061));
                                                    uint _10156 = _10154 ? _7764 : _10099;
                                                    bool _10159 = _9828 && (!_10057);
                                                    uint _10162 = _7762 | _9786;
                                                    uint _10169 = _10159 ? 0u : (_10154 ? 0u : _10100);
                                                    bool _10176 = _8202 && (_9751 && (_9787 ? false : (_9790 ? false : (_9795 ? false : (_9828 && (4294967295u == _10169))))));
                                                    _7763 = _10159 ? asuint(((_10162 & 2147483647u) == 0u) ? asfloat(_10162) : min(asfloat(_7762), _9789)) : _7762;
                                                    _7765 = _10058 ? _10156 : _7764;
                                                    _7777 = _10105 ? (1u + (_10105 ? (1023u & (_10105 ? asuint(asfloat((rq3.CandidateInstanceID()))) : _7776)) : _7776)) : _7776;
                                                    _7779 = _10105 ? _9786 : _7778;
                                                    // J: _10176 commits.
                                                    if (_10176)
                                                    {
                                                        rq3.CommitNonOpaqueTriangleHit();
                                                    }
                                                    _7762 = _7763; _7764 = _7765; _7776 = _7777; _7778 = _7779;
                                                }
                                                _7763 = _7762; _7765 = _7764; _7777 = _7776; _7779 = _7778;
                                                if (rq3.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                                {
                                                    _7785 = 1u;
                                                    _7787 = 1u;
                                                    _7767 = asuint(rq3.CommittedRayT());
                                                    _7775 = rq3.CommittedTriangleFrontFace() ? 254u : 255u;
                                                    _7781 = asuint(rq3.CommittedTriangleBarycentrics().x);
                                                    _7783 = asuint(rq3.CommittedTriangleBarycentrics().y);
                                                    rq23_contribution = rq3.CommittedInstanceContributionToHitGroupIndex();
                                                    rq23_geometry = rq3.CommittedGeometryIndex();
                                                    rq23_instance_index = rq3.CommittedInstanceIndex();
                                                    rq23_primitive = rq3.CommittedPrimitiveIndex();
                                                }
                                            }
                                        }
                                        _18833 = false;
                                        _18126 = true;
                                        uint _18537;
                                        uint _18538;
                                        uint _18539;
                                        uint _18540;
                                        uint _18541;
                                        uint _18542;
                                        uint _18543;
                                        uint _18544;
                                        uint _18545;
                                        uint _18546;
                                        uint _18547;
                                        uint _18548;
                                        uint _18549;
                                        uint _18550;
                                        uint _18551;
                                        uint _18552;
                                        uint _18553;
                                        uint _18554;
                                        uint _18555;
                                        uint _18556;
                                        uint _18557;
                                        uint _18558;
                                        uint _18559;
                                        uint _18560;
                                        uint _18561;
                                        uint _18562;
                                        uint _18563;
                                        uint _18564;
                                        uint _18565;
                                        uint _18566;
                                        uint _18567;
                                        uint _18568;
                                        uint _18569;
                                        uint _18570;
                                        uint _18571;
                                        uint _18572;
                                        bool _18862;
                                        if (_18126)
                                        {
                                            _18537 = _7763;
                                            _18538 = _7757;
                                            _18539 = 4u & _7785;
                                            _18540 = _7771;
                                            _18541 = _7775;
                                            _18542 = _7777;
                                            _18543 = _7779;
                                            _18544 = _7781;
                                            _18545 = _7783;
                                            _18546 = _7785;
                                            _18547 = _7787;
                                            _18548 = _7767;
                                            _18549 = 1u;
                                            _18550 = _7706;
                                            _18551 = uint(_7705 >> 32ull);
                                            _18552 = _7799;
                                            _18553 = _7801;
                                            _18554 = _7803;
                                            _18555 = _7805;
                                            _18556 = _7807;
                                            _18557 = _7809;
                                            _18558 = _10300;
                                            _18559 = _7811;
                                            _18560 = _7813;
                                            _18561 = _7815;
                                            _18562 = _7817;
                                            _18563 = _7819;
                                            _18564 = _7821;
                                            _18565 = _7823;
                                            _18566 = _7825;
                                            _18567 = _7827;
                                            _18568 = _7829;
                                            _18569 = _7831;
                                            _18570 = _7833;
                                            _18571 = _7835;
                                            _18572 = _7837;
                                            _18862 = true;
                                        }
                                        else
                                        {
                                            _18537 = _738;
                                            _18538 = _738;
                                            _18539 = _738;
                                            _18540 = _738;
                                            _18541 = _738;
                                            _18542 = _738;
                                            _18543 = _738;
                                            _18544 = _738;
                                            _18545 = _738;
                                            _18546 = _738;
                                            _18547 = _738;
                                            _18548 = _738;
                                            _18549 = _738;
                                            _18550 = _738;
                                            _18551 = _738;
                                            _18552 = _738;
                                            _18553 = _738;
                                            _18554 = _738;
                                            _18555 = _738;
                                            _18556 = _738;
                                            _18557 = _738;
                                            _18558 = _738;
                                            _18559 = _738;
                                            _18560 = _738;
                                            _18561 = _738;
                                            _18562 = _738;
                                            _18563 = _738;
                                            _18564 = _738;
                                            _18565 = _738;
                                            _18566 = _738;
                                            _18567 = _738;
                                            _18568 = _738;
                                            _18569 = _738;
                                            _18570 = _738;
                                            _18571 = _738;
                                            _18572 = _738;
                                            _18862 = false;
                                        }
                                        _10304 = _18537;
                                        _10305 = _18538;
                                        _10306 = _18539;
                                        _10307 = _18540;
                                        _10308 = _18541;
                                        _10309 = _18542;
                                        _10310 = _18543;
                                        _10311 = _18544;
                                        _10312 = _18545;
                                        _10313 = _18546;
                                        _10314 = _18547;
                                        _10315 = _18548;
                                        _10316 = _18549;
                                        _10317 = _18550;
                                        _10318 = _18551;
                                        _10319 = _18552;
                                        _10320 = _18553;
                                        _10321 = _18554;
                                        _10322 = _18555;
                                        _10323 = _18556;
                                        _10324 = _18557;
                                        _10325 = _18558;
                                        _10326 = _18559;
                                        _10327 = _18560;
                                        _10328 = _18561;
                                        _10329 = _18562;
                                        _10330 = _18563;
                                        _10331 = _18564;
                                        _10332 = _18565;
                                        _10333 = _18566;
                                        _10334 = _18567;
                                        _10335 = _18568;
                                        _10336 = _18569;
                                        _10337 = _18570;
                                        _10338 = _18571;
                                        _10339 = _18572;
                                        _18834 = _18833;
                                        _18124 = _18862;
                                    }
                                    uint _18250;
                                    uint _18256;
                                    uint _18262;
                                    uint _18268;
                                    uint _18274;
                                    uint _18280;
                                    uint _18286;
                                    uint _18292;
                                    uint _18298;
                                    uint _18304;
                                    uint _18310;
                                    uint _18316;
                                    uint _18322;
                                    uint _18328;
                                    uint _18334;
                                    uint _18340;
                                    uint _18346;
                                    uint _18352;
                                    uint _18358;
                                    uint _18364;
                                    uint _18370;
                                    uint _18376;
                                    uint _18382;
                                    uint _18388;
                                    uint _18394;
                                    uint _18400;
                                    uint _18406;
                                    uint _18412;
                                    uint _18418;
                                    uint _18424;
                                    uint _18430;
                                    uint _18436;
                                    uint _18442;
                                    uint _18448;
                                    uint _18454;
                                    uint _18460;
                                    uint _18466;
                                    uint _18472;
                                    uint _18478;
                                    uint _18484;
                                    uint _18490;
                                    uint _18496;
                                    uint _18502;
                                    uint _18508;
                                    uint _18514;
                                    uint _18520;
                                    uint _18526;
                                    uint _18532;
                                    bool _18857;
                                    if (_18124)
                                    {
                                        float _10343 = asfloat(_10315);
                                        uint _10345 = uint(asfloat(_10304) <= _10343);
                                        bool _10346 = 0u != _10313;
                                        bool _10348 = _1170 <= _10305;
                                        bool _10349 = 0u != (_10346 ? ((4u > _10306) ? 1u : 2u) : 0u);
                                        uint _18249;
                                        uint _18255;
                                        uint _18261;
                                        uint _18267;
                                        uint _18273;
                                        uint _18279;
                                        uint _18285;
                                        uint _18291;
                                        uint _18297;
                                        uint _18303;
                                        uint _18309;
                                        uint _18315;
                                        uint _18321;
                                        uint _18327;
                                        uint _18333;
                                        uint _18339;
                                        uint _18345;
                                        uint _18351;
                                        uint _18357;
                                        uint _18363;
                                        uint _18369;
                                        uint _18375;
                                        uint _18381;
                                        uint _18387;
                                        uint _18393;
                                        uint _18399;
                                        uint _18405;
                                        uint _18411;
                                        uint _18417;
                                        uint _18423;
                                        uint _18429;
                                        uint _18435;
                                        uint _18441;
                                        uint _18447;
                                        uint _18453;
                                        uint _18459;
                                        uint _18465;
                                        uint _18471;
                                        uint _18477;
                                        uint _18483;
                                        uint _18489;
                                        uint _18495;
                                        uint _18501;
                                        uint _18507;
                                        uint _18513;
                                        uint _18519;
                                        uint _18525;
                                        uint _18531;
                                        if (_10348 ? false : (!_10349))
                                        {
                                            _18249 = _7638;
                                            _18255 = _7635;
                                            _18261 = 4294967295u;
                                            _18267 = 4294967295u;
                                            _18273 = 0u;
                                            _18279 = 0u;
                                            _18285 = 4294967295u;
                                            _18291 = 3212836864u;
                                            _18297 = 0u;
                                            _18303 = 0u;
                                            _18309 = 0u;
                                            _18315 = 0u;
                                            _18321 = _10307;
                                            _18327 = _10345;
                                            _18333 = _10308;
                                            _18339 = _10309;
                                            _18345 = _10310;
                                            _18351 = _10311;
                                            _18357 = _10312;
                                            _18363 = _10313;
                                            _18369 = _10314;
                                            _18375 = _10315;
                                            _18381 = _7689;
                                            _18387 = 4294967295u;
                                            _18393 = _10316;
                                            _18399 = _10317;
                                            _18405 = _10318;
                                            _18411 = _10319;
                                            _18417 = _10320;
                                            _18423 = _10321;
                                            _18429 = _10322;
                                            _18435 = _10323;
                                            _18441 = _10324;
                                            _18447 = _10325;
                                            _18453 = _10326;
                                            _18459 = _10327;
                                            _18465 = _10328;
                                            _18471 = _10329;
                                            _18477 = _10330;
                                            _18483 = _10331;
                                            _18489 = _10332;
                                            _18495 = _10333;
                                            _18501 = _10334;
                                            _18507 = _10335;
                                            _18513 = _10336;
                                            _18519 = _10337;
                                            _18525 = _10338;
                                            _18531 = _10339;
                                        }
                                        else
                                        {
                                            uint64_t _10357 = (uint64_t(_10317) | (uint64_t(_10318) << 32ull)) << 8ull;
                                            uint _10358 = uint(_10357);
                                            uint _10360 = uint(_10357 >> 32ull);
                                            uint64_t _10362 = uint64_t(_10314 >> 3u) << 6ull;
                                            uint _10363 = uint(_10362);
                                            uint _10365 = uint(_10362 >> 32ull);
                                            uint _10366 = 255u & _10360;
                                            uint _10367 = _10363 + _10358;
                                            bool _10368 = _10367 < _10363;
                                            uint _10371 = _10365 + _10366;
                                            uint _10373 = _10371 + uint(_10348 ? _10368 : (_10349 && _10368));
                                            bool _10374 = 0u != _10314;
                                            uint _10375 = 52u | _10367;
                                            uint _10378 = (_10373 & 255u) << 16u;
                                            uint _10410 = (rq23_contribution);
                                            bool _10414 = _10346 && _10374;
                                            bool _10415 = _10349 && _10414;
                                            bool _10416 = _10348 ? _10414 : _10415;
                                            uint _10417 = 60u | _10367;
                                            uint _10418 = _10416 ? _10417 : 4294967295u;
                                            uint _10420 = _10313 >> 3u;
                                            uint _10458 = (0u);
                                            uint64_t _10467 = (uint64_t(_10416 ? _10420 : _10360) | (uint64_t(_10416 ? 0u : _10307) << 32ull)) << 6ull;
                                            uint64_t _10477 = (uint64_t(_10416 ? asuint(asfloat(_10458)) : 4294967295u) | (uint64_t(_10416 ? 0u : 3212836864u) << 32ull)) << 8ull;
                                            uint _10481 = _10416 ? uint(_10477) : 4294967295u;
                                            uint _10483 = _10481 + (_10416 ? uint(_10467) : _10360);
                                            bool _10487 = _10346 && (_10374 && (_10483 < _10481));
                                            uint _10493 = _10416 ? (((_10416 ? uint(_10477 >> 32ull) : 3212836864u) + (_10416 ? uint(_10467 >> 32ull) : _10307)) + uint(_10348 ? _10487 : (_10349 && _10487))) : 3212836864u;
                                            uint _10495 = _10416 ? (48u | (_10416 ? _10483 : 0u)) : 4294967295u;
                                            uint _10531 = (rq23_geometry << 8u);
                                            uint _10536 = _10416 ? ((_10416 ? asuint(asfloat(_10531)) : 0u) >> 8u) : 0u;
                                            uint _10538 = _10348 ? 1023u : 0u;
                                            bool _10539 = _10348 ? false : _10415;
                                            uint _10540 = _10539 ? _10417 : _10538;
                                            uint64_t _10588 = (uint64_t(_10539 ? _10420 : _10495) | (uint64_t(_10539 ? 0u : _10493) << 32ull)) << 6ull;
                                            uint64_t _10598 = (uint64_t(_10539 ? asuint(asfloat((0u))) : _10538) | (uint64_t(_10539 ? 0u : _10536) << 32ull)) << 8ull;
                                            uint _10602 = _10539 ? uint(_10598) : _10538;
                                            uint _10604 = _10602 + (_10539 ? uint(_10588) : _10493);
                                            uint _10616 = _10539 ? (48u | (_10539 ? _10604 : _10538)) : _10538;
                                            uint _10652 = (rq23_geometry << 8u);
                                            uint _10658 = 7u & _10313;
                                            bool _10659 = _10348 ? false : _10349;
                                            uint _10661 = _10659 ? (112u | _10358) : 4294967295u;
                                            uint _10662 = _10661 + _10363;
                                            uint _10664 = _10659 ? _10662 : 4294967295u;
                                            uint _10669 = _10659 ? (_10371 + uint(_10348 ? false : (_10349 && (_10662 < _10661)))) : 3212836864u;
                                            uint _10705 = (rq23_instance_index);
                                            uint _10711 = _10539 ? _10417 : 0u;
                                            uint64_t _10760 = (uint64_t(_10539 ? _10420 : 4294967295u) | (uint64_t(_10539 ? 0u : _10669) << 32ull)) << 6ull;
                                            uint _10771 = _10539 ? ((_10348 ? false : (_10349 && (_10346 && (_10374 && (2u > _10658))))) ? (_10539 ? ((_10658 << 2u) + 52u) : 0u) : 52u) : 0u;
                                            uint _10772 = _10771 + (_10539 ? uint(_10760) : 4294967295u);
                                            uint _10774 = _10539 ? _10772 : 4294967295u;
                                            uint _10781 = _10539 ? ((_10539 ? uint(_10760 >> 32ull) : _10669) + uint(_10348 ? false : (_10349 && (_10346 && (_10374 && (_10772 < _10771)))))) : _10669;
                                            uint64_t _10786 = (uint64_t(_10539 ? asuint(asfloat((0u))) : _10367) | (uint64_t(_10539 ? 0u : _10366) << 32ull)) << 8ull;
                                            uint _10792 = _10774 + (_10539 ? uint(_10786) : _10367);
                                            uint _10794 = _10539 ? _10792 : _10367;
                                            precise float _10844 = 9.9999997473787516355514526367188e-05f + _7691;
                                            precise float _10853 = asfloat(_10659 ? asuint(_10844) : _10794) + _10343;
                                            _18249 = _7638;
                                            _18255 = _7635;
                                            _18261 = _10539 ? ((_10539 ? asuint(asfloat(_10652)) : _10538) >> 8u) : _10538;
                                            _18267 = _10659 ? (65535u & (_10659 ? asuint(asfloat(_10705)) : 4294967295u)) : 4294967295u;
                                            _18273 = _10312;
                                            _18279 = _10316;
                                            _18285 = _10539 ? asuint(asfloat((rq23_primitive))) : 4294967295u;
                                            _18291 = _10659 ? asuint(_10853) : _10781;
                                            _18297 = _10659 ? uint(_10348 ? false : (_10349 && (254u == _10308))) : _10771;
                                            _18303 = _10311;
                                            _18309 = 1u;
                                            _18315 = _10659 ? ((_10348 ? false : (_10349 && (asfloat(_10310) <= _10343))) ? _10309 : 0u) : 0u;
                                            _18321 = _10658;
                                            _18327 = _10345;
                                            _18333 = _10308;
                                            _18339 = _10309;
                                            _18345 = _10310;
                                            _18351 = _10311;
                                            _18357 = _10312;
                                            _18363 = _10313;
                                            _18369 = _10314;
                                            _18375 = _10315;
                                            _18381 = _7689;
                                            _18387 = _10536 + (16777215u & asuint(asfloat(_10410)));
                                            _18393 = _10316;
                                            _18399 = _10363;
                                            _18405 = _10365;
                                            _18411 = _10319;
                                            _18417 = _10320;
                                            _18423 = _10321;
                                            _18429 = _10322;
                                            _18435 = _10323;
                                            _18441 = _10324;
                                            _18447 = _10325;
                                            _18453 = _10326;
                                            _18459 = _10327;
                                            _18465 = _10328;
                                            _18471 = _10329;
                                            _18477 = _10330;
                                            _18483 = _10331;
                                            _18489 = _10332;
                                            _18495 = _10333;
                                            _18501 = _10334;
                                            _18507 = _10335;
                                            _18513 = _10336;
                                            _18519 = _10337;
                                            _18525 = _10338;
                                            _18531 = _10339;
                                        }
                                        _18250 = _18249;
                                        _18256 = _18255;
                                        _18262 = _18261;
                                        _18268 = _18267;
                                        _18274 = _18273;
                                        _18280 = _18279;
                                        _18286 = _18285;
                                        _18292 = _18291;
                                        _18298 = _18297;
                                        _18304 = _18303;
                                        _18310 = _18309;
                                        _18316 = _18315;
                                        _18322 = _18321;
                                        _18328 = _18327;
                                        _18334 = _18333;
                                        _18340 = _18339;
                                        _18346 = _18345;
                                        _18352 = _18351;
                                        _18358 = _18357;
                                        _18364 = _18363;
                                        _18370 = _18369;
                                        _18376 = _18375;
                                        _18382 = _18381;
                                        _18388 = _18387;
                                        _18394 = _18393;
                                        _18400 = _18399;
                                        _18406 = _18405;
                                        _18412 = _18411;
                                        _18418 = _18417;
                                        _18424 = _18423;
                                        _18430 = _18429;
                                        _18436 = _18435;
                                        _18442 = _18441;
                                        _18448 = _18447;
                                        _18454 = _18453;
                                        _18460 = _18459;
                                        _18466 = _18465;
                                        _18472 = _18471;
                                        _18478 = _18477;
                                        _18484 = _18483;
                                        _18490 = _18489;
                                        _18496 = _18495;
                                        _18502 = _18501;
                                        _18508 = _18507;
                                        _18514 = _18513;
                                        _18520 = _18519;
                                        _18526 = _18525;
                                        _18532 = _18531;
                                        _18857 = true;
                                    }
                                    else
                                    {
                                        _18250 = _738;
                                        _18256 = _738;
                                        _18262 = _738;
                                        _18268 = _738;
                                        _18274 = _738;
                                        _18280 = _738;
                                        _18286 = _738;
                                        _18292 = _738;
                                        _18298 = _738;
                                        _18304 = _738;
                                        _18310 = _738;
                                        _18316 = _738;
                                        _18322 = _738;
                                        _18328 = _738;
                                        _18334 = _738;
                                        _18340 = _738;
                                        _18346 = _738;
                                        _18352 = _738;
                                        _18358 = _738;
                                        _18364 = _738;
                                        _18370 = _738;
                                        _18376 = _738;
                                        _18382 = _738;
                                        _18388 = _738;
                                        _18394 = _738;
                                        _18400 = _738;
                                        _18406 = _738;
                                        _18412 = _738;
                                        _18418 = _738;
                                        _18424 = _738;
                                        _18430 = _738;
                                        _18436 = _738;
                                        _18442 = _738;
                                        _18448 = _738;
                                        _18454 = _738;
                                        _18460 = _738;
                                        _18466 = _738;
                                        _18472 = _738;
                                        _18478 = _738;
                                        _18484 = _738;
                                        _18490 = _738;
                                        _18496 = _738;
                                        _18502 = _738;
                                        _18508 = _738;
                                        _18514 = _738;
                                        _18520 = _738;
                                        _18526 = _738;
                                        _18532 = _738;
                                        _18857 = false;
                                    }
                                    _18251 = _18250;
                                    _18257 = _18256;
                                    _18263 = _18262;
                                    _18269 = _18268;
                                    _18275 = _18274;
                                    _18281 = _18280;
                                    _18287 = _18286;
                                    _18293 = _18292;
                                    _18299 = _18298;
                                    _18305 = _18304;
                                    _18311 = _18310;
                                    _18317 = _18316;
                                    _18323 = _18322;
                                    _18329 = _18328;
                                    _18335 = _18334;
                                    _18341 = _18340;
                                    _18347 = _18346;
                                    _18353 = _18352;
                                    _18359 = _18358;
                                    _18365 = _18364;
                                    _18371 = _18370;
                                    _18377 = _18376;
                                    _18383 = _18382;
                                    _18389 = _18388;
                                    _18395 = _18394;
                                    _18401 = _18400;
                                    _18407 = _18406;
                                    _18413 = _18412;
                                    _18419 = _18418;
                                    _18425 = _18424;
                                    _18431 = _18430;
                                    _18437 = _18436;
                                    _18443 = _18442;
                                    _18449 = _18448;
                                    _18455 = _18454;
                                    _18461 = _18460;
                                    _18467 = _18466;
                                    _18473 = _18472;
                                    _18479 = _18478;
                                    _18485 = _18484;
                                    _18491 = _18490;
                                    _18497 = _18496;
                                    _18503 = _18502;
                                    _18509 = _18508;
                                    _18515 = _18514;
                                    _18521 = _18520;
                                    _18527 = _18526;
                                    _18533 = _18532;
                                    _18835 = _18834;
                                    _18858 = _18857;
                                }
                                else
                                {
                                    _18251 = _738;
                                    _18257 = _738;
                                    _18263 = _738;
                                    _18269 = _738;
                                    _18275 = _738;
                                    _18281 = _738;
                                    _18287 = _738;
                                    _18293 = _738;
                                    _18299 = _738;
                                    _18305 = _738;
                                    _18311 = _738;
                                    _18317 = _738;
                                    _18323 = _738;
                                    _18329 = _738;
                                    _18335 = _738;
                                    _18341 = _738;
                                    _18347 = _738;
                                    _18353 = _738;
                                    _18359 = _738;
                                    _18365 = _738;
                                    _18371 = _738;
                                    _18377 = _738;
                                    _18383 = _738;
                                    _18389 = _738;
                                    _18395 = _738;
                                    _18401 = _738;
                                    _18407 = _738;
                                    _18413 = _738;
                                    _18419 = _738;
                                    _18425 = _738;
                                    _18431 = _738;
                                    _18437 = _738;
                                    _18443 = _738;
                                    _18449 = _738;
                                    _18455 = _738;
                                    _18461 = _738;
                                    _18467 = _738;
                                    _18473 = _738;
                                    _18479 = _738;
                                    _18485 = _738;
                                    _18491 = _738;
                                    _18497 = _738;
                                    _18503 = _738;
                                    _18509 = _738;
                                    _18515 = _738;
                                    _18521 = _738;
                                    _18527 = _738;
                                    _18533 = _738;
                                    _18835 = _18832;
                                    _18858 = false;
                                }
                                _18252 = _18251;
                                _18258 = _18257;
                                _18264 = _18263;
                                _18270 = _18269;
                                _18276 = _18275;
                                _18282 = _18281;
                                _18288 = _18287;
                                _18294 = _18293;
                                _18300 = _18299;
                                _18306 = _18305;
                                _18312 = _18311;
                                _18318 = _18317;
                                _18324 = _18323;
                                _18330 = _18329;
                                _18336 = _18335;
                                _18342 = _18341;
                                _18348 = _18347;
                                _18354 = _18353;
                                _18360 = _18359;
                                _18366 = _18365;
                                _18372 = _18371;
                                _18378 = _18377;
                                _18384 = _18383;
                                _18390 = _18389;
                                _18396 = _18395;
                                _18402 = _18401;
                                _18408 = _18407;
                                _18414 = _18413;
                                _18420 = _18419;
                                _18426 = _18425;
                                _18432 = _18431;
                                _18438 = _18437;
                                _18444 = _18443;
                                _18450 = _18449;
                                _18456 = _18455;
                                _18462 = _18461;
                                _18468 = _18467;
                                _18474 = _18473;
                                _18480 = _18479;
                                _18486 = _18485;
                                _18492 = _18491;
                                _18498 = _18497;
                                _18504 = _18503;
                                _18510 = _18509;
                                _18516 = _18515;
                                _18522 = _18521;
                                _18528 = _18527;
                                _18534 = _18533;
                                _18836 = _18835;
                                _18859 = _18858;
                            }
                            _18253 = _18252;
                            _18259 = _18258;
                            _18265 = _18264;
                            _18271 = _18270;
                            _18277 = _18276;
                            _18283 = _18282;
                            _18289 = _18288;
                            _18295 = _18294;
                            _18301 = _18300;
                            _18307 = _18306;
                            _18313 = _18312;
                            _18319 = _18318;
                            _18325 = _18324;
                            _18331 = _18330;
                            _18337 = _18336;
                            _18343 = _18342;
                            _18349 = _18348;
                            _18355 = _18354;
                            _18361 = _18360;
                            _18367 = _18366;
                            _18373 = _18372;
                            _18379 = _18378;
                            _18385 = _18384;
                            _18391 = _18390;
                            _18397 = _18396;
                            _18403 = _18402;
                            _18409 = _18408;
                            _18415 = _18414;
                            _18421 = _18420;
                            _18427 = _18426;
                            _18433 = _18432;
                            _18439 = _18438;
                            _18445 = _18444;
                            _18451 = _18450;
                            _18457 = _18456;
                            _18463 = _18462;
                            _18469 = _18468;
                            _18475 = _18474;
                            _18481 = _18480;
                            _18487 = _18486;
                            _18493 = _18492;
                            _18499 = _18498;
                            _18505 = _18504;
                            _18511 = _18510;
                            _18517 = _18516;
                            _18523 = _18522;
                            _18529 = _18528;
                            _18535 = _18534;
                            _18837 = _18836;
                            _18860 = _18859;
                        }
                        _18254 = _18253;
                        _18260 = _18259;
                        _18266 = _18265;
                        _18272 = _18271;
                        _18278 = _18277;
                        _18284 = _18283;
                        _18290 = _18289;
                        _18296 = _18295;
                        _18302 = _18301;
                        _18308 = _18307;
                        _18314 = _18313;
                        _18320 = _18319;
                        _18326 = _18325;
                        _18332 = _18331;
                        _18338 = _18337;
                        _18344 = _18343;
                        _18350 = _18349;
                        _18356 = _18355;
                        _18362 = _18361;
                        _18368 = _18367;
                        _18374 = _18373;
                        _18380 = _18379;
                        _18386 = _18385;
                        _18392 = _18391;
                        _18398 = _18397;
                        _18404 = _18403;
                        _18410 = _18409;
                        _18416 = _18415;
                        _18422 = _18421;
                        _18428 = _18427;
                        _18434 = _18433;
                        _18440 = _18439;
                        _18446 = _18445;
                        _18452 = _18451;
                        _18458 = _18457;
                        _18464 = _18463;
                        _18470 = _18469;
                        _18476 = _18475;
                        _18482 = _18481;
                        _18488 = _18487;
                        _18494 = _18493;
                        _18500 = _18499;
                        _18506 = _18505;
                        _18512 = _18511;
                        _18518 = _18517;
                        _18524 = _18523;
                        _18530 = _18529;
                        _18536 = _18535;
                        _18838 = _18837;
                        _18861 = _18860;
                    }
                    _10860 = _18254;
                    _10861 = _18260;
                    _10862 = _18266;
                    _10863 = _18272;
                    _10864 = _18278;
                    _10865 = _18284;
                    _10866 = _18290;
                    _10867 = _18296;
                    _10868 = _18302;
                    _10869 = _18308;
                    _10870 = _18314;
                    _10871 = _18320;
                    _10872 = _18326;
                    _10873 = _18332;
                    _10874 = _18338;
                    _10875 = _18344;
                    _10876 = _18350;
                    _10877 = _18356;
                    _10878 = _18362;
                    _10879 = _18368;
                    _10880 = _18374;
                    _10881 = _18380;
                    _10882 = _18386;
                    _10883 = _18392;
                    _10884 = _18398;
                    _10885 = _18404;
                    _10886 = _18410;
                    _10887 = _18416;
                    _10888 = _18422;
                    _10889 = _18428;
                    _10890 = _18434;
                    _10891 = _18440;
                    _10892 = _18446;
                    _10893 = _18452;
                    _10894 = _18458;
                    _10895 = _18464;
                    _10896 = _18470;
                    _10897 = _18476;
                    _10898 = _18482;
                    _10899 = _18488;
                    _10900 = _18494;
                    _10901 = _18500;
                    _10902 = _18506;
                    _10903 = _18512;
                    _10904 = _18518;
                    _10905 = _18524;
                    _10906 = _18530;
                    _10907 = _18536;
                    _18839 = _18838;
                    _18120 = _18861;
                }
                uint _18144;
                uint _18150;
                uint _18156;
                uint _18162;
                bool _18850;
                if (_18120)
                {
                    bool _10908 = 0u == _10870;
                    bool _10909 = 1023u == _10862;
                    bool _10910 = 0u != _10870;
                    uint _10915 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
                    bool _10917 = (_10915 >> 31u) != 0u;
                    uint _10921 = min((_10917 ? HEAP_VIEW_SLOT : _10915), NULL_SLOT);
                    bool _10933 = _10908 || _10909;
                    bool _10935 = _200 ? false : (_202 ? false : _10933);
                    uint _10936 = _10935 ? 0u : _10874;
                    uint _13348;
                    uint _13349;
                    uint _13350;
                    uint _13351;
                    uint _13352;
                    uint _13353;
                    uint _13354;
                    uint _13355;
                    uint _13356;
                    uint _13357;
                    uint _13358;
                    uint _13359;
                    uint _13360;
                    uint _13361;
                    uint _13362;
                    uint _13363;
                    bool _18128;
                    bool _18841;
                    if (_200 ? false : (_202 ? false : (_521 ? false : _10933)))
                    {
                        _13348 = _10872;
                        _13349 = _10873;
                        _13350 = _10936;
                        _13351 = _10875;
                        _13352 = _10883;
                        _13353 = _10886;
                        _13354 = _10887;
                        _13355 = _10888;
                        _13356 = _10889;
                        _13357 = _10896;
                        _13358 = _10900;
                        _13359 = _10901;
                        _13360 = _10902;
                        _13361 = _10903;
                        _13362 = _10904;
                        _13363 = _10905;
                        _18841 = _18839;
                        _18128 = true;
                    }
                    else
                    {
                        uint _10940 = _91 & 4294967040u;
                        uint _10941 = _92 & 255u;
                        uint _10944 = _10935 ? (_10940 | 48u) : _10872;
                        uint _10945 = _10935 ? 4294967295u : _10895;
                        uint _10984 = asuint(asfloat((1u)));
                        uint _10985 = _10935 ? _10984 : _10889;
                        uint _10998 = uint((uint64_t(_91) | (uint64_t(_92 & 65535u) << 32ull)) >> 8ull);
                        uint _10999 = _10935 ? 0u : _10892;
                        uint _11000 = _10935 ? _10998 : _10890;
                        uint _11001 = _10935 ? 4294967295u : _10897;
                        uint _11004 = (_101 < 32u) ? 0u : (_101 - 32u);
                        uint _11013 = _10935 ? 1176256512u : _10872;
                        uint _11014 = _10935 ? 4294967295u : _10896;
                        uint _11015 = _10935 ? 0u : _10876;
                        uint _11016 = _10935 ? 0u : _10875;
                        uint _11018 = _10935 ? ((_10935 ? (countbits((_11004 >= 32u) ? 4294967295u : ((1u << (_11004 & 31u)) - 1u)) + (_10935 ? countbits((_101 >= 32u) ? 4294967295u : ((1u << (_101 & 31u)) - 1u)) : _10872)) : _10873) << 2u) : _10877;
                        uint _11019 = _10935 ? 1176256512u : _10873;
                        uint _11020 = _10935 ? _574 : _10878;
                        uint _11021 = _10935 ? _593 : _10880;
                        uint _11022 = _10935 ? _603 : _10883;
                        uint _11023 = _10935 ? _882 : _10879;
                        uint _11024 = _10935 ? _887 : _10881;
                        uint _11025 = _10935 ? _892 : _10888;
                        uint _11026 = _10935 ? 0u : _10882;
                        uint _11029 = _10935 ? _10984 : _10893;
                        uint _11033;
                        uint _11039;
                        uint _11041;
                        uint _11045;
                        uint _11047;
                        uint _11049;
                        uint _11051;
                        uint _11053;
                        uint _11055;
                        uint _11057;
                        uint _11059;
                        uint _11061;
                        uint _11063;
                        uint _11065;
                        uint _11067;
                        uint _11069;
                        uint _11071;
                        uint _11073;
                        uint _11075;
                        uint _11077;
                        uint _11079;
                        uint _11081;
                        uint _11083;
                        uint _11085;
                        uint _11087;
                        uint _11089;
                        uint _11091;
                        uint _11093;
                        uint _11095;
                        uint _11097;
                        uint _11099;
                        uint _11101;
                        bool _13248;
                        uint _11035;
                        uint _11037;
                        uint _11043;
                        bool _18130;
                        bool _18840;
                        uint _11030 = 0u;
                        uint _11032 = 0u;
                        uint _11034 = _11013;
                        uint _11036 = _11019;
                        uint _11038 = _10936;
                        uint _11040 = _11016;
                        uint _11042 = _11015;
                        uint _11044 = _11018;
                        uint _11046 = _11020;
                        uint _11048 = _11023;
                        uint _11050 = _11021;
                        uint _11052 = _11024;
                        uint _11054 = _11026;
                        uint _11056 = _11022;
                        uint _11058 = _10884;
                        uint _11060 = _10885;
                        uint _11062 = _10886;
                        uint _11064 = _10887;
                        uint _11066 = _11025;
                        uint _11068 = _10985;
                        uint _11070 = _11000;
                        uint _11072 = _10891;
                        uint _11074 = _10999;
                        uint _11076 = _11029;
                        uint _11078 = _10894;
                        uint _11080 = _10945;
                        uint _11082 = _11014;
                        uint _11084 = _11001;
                        uint _11086 = _10898;
                        uint _11088 = _10899;
                        uint _11090 = _10900;
                        uint _11092 = _10901;
                        uint _11094 = _10902;
                        uint _11096 = _10903;
                        uint _11098 = _10904;
                        uint _11100 = _10905;
                        bool _11102 = _10935;
                        bool _11104 = _10935;
                        uint _11106;
                        bool _11107;
                        // site 4: the walk of console E 0x2fb0 to X 0x3730, as a host ray query of structure view 2 (t250), for the lanes that enter it (_10935). Every
                        // value the code after X reads of the walk is given below; the walk's own registers keep their values at E.
                        _11039 = _11038;
                        _11041 = _11040;
                        _11057 = _11056;
                        _11063 = _11062;
                        _11065 = _11064;
                        _11067 = _11066;
                        _11069 = _11068;
                        _11083 = _11082;
                        _11091 = _11090;
                        _11093 = _11092;
                        _11095 = _11094;
                        _11097 = _11096;
                        _11099 = _11098;
                        _11101 = _11100;
                        _11035 = _11034;
                        _11043 = _11042;
                        _11037 = _11036;
                        _11079 = _11078;
                        if (_10935)
                        {
                            _11079 = 0u;
                            float3 rq_origin = float3(asfloat(_11048), asfloat(_11052), asfloat(_11066));
                            float3 rq_direction = float3(asfloat(_11046), asfloat(_11050), asfloat(_11056));
                            float rq_tmax = asfloat(_11034);
                            if ((0.0f <= rq_tmax) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayDesc rq_ray = { rq_origin, 0.0f, rq_direction, rq_tmax };
                                RayQuery<RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq4;
                                rq4.TraceRayInline(scene2, RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 255u, rq_ray);
                                uint rq4_passes = 0u;
                                while (rq4.Proceed())
                                {
                                    // The walk's stop (console 0x316c-0x3194): the count + 1, then s_cmp_le_u32 cap (+0x78), count;
                                    // at the cap the flag v47 is all ones and the walk leaves.
                                    rq4_passes += 1u;
                                    if (_1170 <= rq4_passes)
                                    {
                                        _11079 = 4294967295u;
                                        rq4.Abort();
                                        break;
                                    }
                                    if (rq4.CandidateType() != CANDIDATE_NON_OPAQUE_TRIANGLE)
                                    {
                                        continue;
                                    }
                                    uint _13067 = asuint(rq4.CandidateTriangleRayT());
                                    bool _11102 = true;
                                    bool _11489 = true;
                                    bool _13031 = true;
                                    bool _13068 = false;
                                    bool _13071 = false;
                                    bool _13077 = false;
                                    float _13070 = asfloat(_13067);
                                    // the walk's 1 / den and candidate pointer, read only where a candidate is opaque
                                    uint _13038 = 0u;
                                    uint _11039 = 0u;
                                    bool _13089 = true;
                                    uint _13094 = 0u;
                                    uint _13106 = _11036 | _13067;
                                    uint _13114 = _13089 ? (_13094 ^ (_13089 ? ((_11102 && (_11489 && (_13031 && (_13068 ? false : (_13071 ? false : (_13077 ? false : (_13089 && rq4.CandidateTriangleFrontFace()))))))) ? (_13089 ? 254u : _11039) : 255u) : _13038)) : _13038;
                                    bool _13122 = _11102 && (_11489 && (_13031 && (_13068 ? false : (_13071 ? false : (_13077 ? false : (_13089 && (254u == _13114)))))));
                                    _11037 = _13089 ? (_13122 ? (_13089 ? asuint(((_13106 & 2147483647u) == 0u) ? asfloat(_13106) : min(asfloat(_11036), _13070)) : _11039) : _11036) : _11036;
                                    // J (the select after the minimum): a back face commits.
                                    if (!_13122)
                                    {
                                        rq4.CommitNonOpaqueTriangleHit();
                                    }
                                    _11036 = _11037;
                                }
                                _11037 = _11036;
                                if (rq4.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                {
                                    _11043 = 1u;
                                    _11035 = asuint(rq4.CommittedRayT());
                                }
                            }
                        }
                        _18840 = false;
                        _18130 = true;
                        uint _18209;
                        uint _18210;
                        uint _18211;
                        uint _18212;
                        uint _18213;
                        uint _18214;
                        uint _18215;
                        uint _18216;
                        uint _18217;
                        uint _18218;
                        uint _18219;
                        uint _18220;
                        uint _18221;
                        uint _18222;
                        uint _18223;
                        uint _18224;
                        bool _18863;
                        if (_18130)
                        {
                            bool _13251 = 0u != _11043;
                            bool _13252 = 4294967295u == _11079;
                            uint _13253 = _10935 ? 0u : _11041;
                            uint _13254 = _10935 ? 0u : _11039;
                            uint _13259 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
                            bool _13261 = (_13259 >> 31u) != 0u;
                            uint _13264 = _13261 ? (_13259 << 4u) : 0u;
                            uint _13265 = min((_13261 ? HEAP_VIEW_SLOT : _13259), NULL_SLOT);
                            float4 _13275 = asfloat(uint4(_738, _738, _738, heap_ByteAddressBuffer(_13265).Load<uint>(((min((_13264 + 448u), 2147483584u) >> 2u) + 3u) * 4 + 0)));
                            float _13276 = _13275.w;
                            float _13287 = asfloat(_11035);
                            float _13288 = asfloat(_11037);
                            bool _13290 = _13251 || _13252;
                            bool _13294 = _200 ? false : (_202 ? false : (_10908 ? _13290 : (_10909 && _13290)));
                            precise float _13295 = 0.001000000047497451305389404296875f + _13276;
                            precise float _13299 = 0.001000000047497451305389404296875f - _13276;
                            precise float _13302 = 0.001000000047497451305389404296875f - asfloat(uint4(_738, _738, _738, heap_ByteAddressBuffer(_13265).Load<uint>(((min((_13264 + 480u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w;
                            bool _13306 = asfloat(_13294 ? asuint(_13295) : _13254) > _13288;
                            bool _13308 = asfloat(_13294 ? asuint(_13299) : _11043) < _13287;
                            bool _13310 = _13287 >= asfloat(_13294 ? asuint(_13302) : _13253);
                            bool _13312 = _13251 ? _13310 : (_13252 && _13310);
                            uint _13318 = _13294 ? uint(_200 ? false : (_202 ? false : (_10908 ? _13312 : (_10909 && _13312)))) : _13254;
                            bool _13322 = (_13287 < _13288) ? (_13306 ? (_13308 || _13310) : _13310) : (_13306 && _13308);
                            bool _13324 = _13251 ? _13322 : (_13252 && _13322);
                            uint _13330 = _13294 ? ((_200 ? false : (_202 ? false : (_10908 ? _13324 : (_10909 && _13324)))) ? 4294967295u : 0u) : _13253;
                            bool _13331 = 4294967295u == _13330;
                            bool _13339 = _13331 && (0u != _13318);
                            _18209 = _11035;
                            _18210 = _10935 ? uint(_200 ? false : (_202 ? false : (_10908 ? _13339 : (_10909 && _13339)))) : _11037;
                            _18211 = _10935 ? uint(_200 ? false : (_202 ? false : (_10908 ? _13331 : (_10909 && _13331)))) : _13318;
                            _18212 = _13330;
                            _18213 = _11057;
                            _18214 = _11063;
                            _18215 = _11065;
                            _18216 = _11067;
                            _18217 = _11069;
                            _18218 = _11083;
                            _18219 = _11091;
                            _18220 = _11093;
                            _18221 = _11095;
                            _18222 = _11097;
                            _18223 = _11099;
                            _18224 = _11101;
                            _18863 = true;
                        }
                        else
                        {
                            _18209 = _738;
                            _18210 = _738;
                            _18211 = _738;
                            _18212 = _738;
                            _18213 = _738;
                            _18214 = _738;
                            _18215 = _738;
                            _18216 = _738;
                            _18217 = _738;
                            _18218 = _738;
                            _18219 = _738;
                            _18220 = _738;
                            _18221 = _738;
                            _18222 = _738;
                            _18223 = _738;
                            _18224 = _738;
                            _18863 = false;
                        }
                        _13348 = _18209;
                        _13349 = _18210;
                        _13350 = _18211;
                        _13351 = _18212;
                        _13352 = _18213;
                        _13353 = _18214;
                        _13354 = _18215;
                        _13355 = _18216;
                        _13356 = _18217;
                        _13357 = _18218;
                        _13358 = _18219;
                        _13359 = _18220;
                        _13360 = _18221;
                        _13361 = _18222;
                        _13362 = _18223;
                        _13363 = _18224;
                        _18841 = _18840;
                        _18128 = _18863;
                    }
                    uint _18143;
                    uint _18149;
                    uint _18155;
                    uint _18161;
                    bool _18849;
                    if (_18128)
                    {
                        uint _13364 = _10935 ? asuint(asfloat(uint4(_738, _738, _738, heap_ByteAddressBuffer(_10921).Load<uint>(((min(((_10917 ? (_10915 << 4u) : 0u) + 64u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w) : _13348;
                        bool _13368 = _200 ? false : (_202 ? false : (_10908 ? false : (!_10909)));
                        uint _13369 = 16383u & _13352;
                        uint _13371 = _13368 ? _13369 : _13364;
                        uint _13372 = _520 | _10865;
                        uint _13373 = _13368 ? _13372 : _13351;
                        uint _13374 = _13371 * 116u;
                        uint _13379 = asuint(asfloat(table_lists.Load<uint>((_208 >> 2u) * 4 + 0)));
                        uint _13387 = asuint(asfloat(view_shifts.Load<uint>((min((min(_13379, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _13388 = _13374 + _13387;
                        uint _13391 = min(_13379, NULL_SLOT);
                        uint _13399 = _13368 ? asuint(asfloat(heap_ByteAddressBuffer(_13391).Load<uint>((min(((_13388 < _13387) ? _13374 : _13388), 2147483584u) >> 2u) * 4 + 0))) : _13350;
                        uint _13402 = _13368 ? 0u : _13350;
                        uint _15721;
                        uint _15722;
                        uint _15723;
                        uint _15724;
                        uint _15725;
                        uint _15726;
                        bool _18132;
                        bool _18843;
                        if (_200 || (_202 || (_10908 || (_10909 || (!(0u == _13373))))))
                        {
                            _15721 = _13402;
                            _15722 = _13373;
                            _15723 = _13353;
                            _15724 = _13354;
                            _15725 = _13355;
                            _15726 = _13356;
                            _18843 = _18841;
                            _18132 = true;
                        }
                        else
                        {
                            uint _13415 = _91 & 4294967040u;
                            uint _13416 = _92 & 255u;
                            uint _13417 = _13415 | 48u;
                            uint _13455 = asuint(asfloat((1u)));
                            uint _13467 = uint((uint64_t(_91) | (uint64_t(_92 & 65535u) << 32ull)) >> 8ull);
                            uint _13470 = (_101 < 32u) ? 0u : (_101 - 32u);
                            uint _13478 = (countbits((_13470 >= 32u) ? 4294967295u : ((1u << (_13470 & 31u)) - 1u)) + countbits((_101 >= 32u) ? 4294967295u : ((1u << (_101 & 31u)) - 1u))) << 2u;
                            uint _13484;
                            uint _13490;
                            uint _13492;
                            uint _13496;
                            uint _13498;
                            uint _13500;
                            uint _13502;
                            uint _13504;
                            uint _13506;
                            uint _13508;
                            uint _13510;
                            uint _13512;
                            uint _13514;
                            uint _13516;
                            uint _13518;
                            uint _13520;
                            uint _13522;
                            uint _13524;
                            uint _13526;
                            uint _13528;
                            uint _13530;
                            uint _13532;
                            uint _13534;
                            uint _13536;
                            uint _13538;
                            uint _13540;
                            uint _13542;
                            uint _13544;
                            uint _13546;
                            uint _13548;
                            uint _13550;
                            uint _13486;
                            uint _13488;
                            uint _13494;
                            bool _18134;
                            bool _18842;
                            uint _13481 = 0u;
                            uint _13483 = 0u;
                            uint _13485 = 1176256512u;
                            uint _13487 = 1176256512u;
                            uint _13489 = 0u;
                            uint _13491 = 0u;
                            uint _13493 = 0u;
                            uint _13495 = _13478;
                            uint _13497 = _574;
                            uint _13499 = _882;
                            uint _13501 = _593;
                            uint _13503 = _887;
                            uint _13505 = 0u;
                            uint _13507 = _603;
                            uint _13509 = _13353;
                            uint _13511 = _13354;
                            uint _13513 = _13355;
                            uint _13515 = _13356;
                            uint _13517 = _892;
                            uint _13519 = _13455;
                            uint _13521 = _13467;
                            uint _13523 = 0u;
                            uint _13525 = _13455;
                            uint _13527 = _13357;
                            uint _13529 = 4294967295u;
                            uint _13531 = 4294967295u;
                            uint _13533 = 4294967295u;
                            uint _13535 = _13358;
                            uint _13537 = _13359;
                            uint _13539 = _13360;
                            uint _13541 = _13361;
                            uint _13543 = _13362;
                            uint _13545 = _13363;
                            uint _13547 = _10906;
                            uint _13549 = _10907;
                            bool _13551;
                            // site 5: the walk of console E 0x38f8 to X 0x4078, as a host ray query of structure view 2 (t250). Every
                            // value the code after X reads of the walk is given below; the walk's own registers keep their values at E.
                            _13492 = _13491;
                            _13510 = _13509;
                            _13512 = _13511;
                            _13514 = _13513;
                            _13516 = _13515;
                            _13486 = _13485;
                            _13494 = _13493;
                            _13488 = _13487;
                            _13528 = _13527;
                            {
                                _13528 = 0u;
                                float3 rq_origin = float3(asfloat(_13499), asfloat(_13503), asfloat(_13517));
                                float3 rq_direction = float3(asfloat(_13497), asfloat(_13501), asfloat(_13507));
                                float rq_tmax = asfloat(_13485);
                                if ((0.0f <= rq_tmax) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                {
                                    RayDesc rq_ray = { rq_origin, 0.0f, rq_direction, rq_tmax };
                                    RayQuery<RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq5;
                                    rq5.TraceRayInline(scene2, RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 255u, rq_ray);
                                    uint rq5_passes = 0u;
                                    while (rq5.Proceed())
                                    {
                                        // The walk's stop (console 0x3ab4-0x3adc): the count + 1, then s_cmp_le_u32 cap (+0x78), count;
                                        // at the cap the flag v49 is all ones and the walk leaves.
                                        rq5_passes += 1u;
                                        if (_1170 <= rq5_passes)
                                        {
                                            _13528 = 4294967295u;
                                            rq5.Abort();
                                            break;
                                        }
                                        if (rq5.CandidateType() != CANDIDATE_NON_OPAQUE_TRIANGLE)
                                        {
                                            continue;
                                        }
                                        uint _15474 = asuint(rq5.CandidateTriangleRayT());
                                        bool _13911 = true;
                                        bool _15440 = true;
                                        bool _15475 = false;
                                        bool _15478 = false;
                                        bool _15483 = false;
                                        float _15477 = asfloat(_15474);
                                        // the walk's 1 / den and candidate pointer, read only where a candidate is opaque
                                        uint _15446 = 0u;
                                        uint _13490 = 0u;
                                        bool _15494 = true;
                                        uint _15499 = 0u;
                                        uint _15510 = _13487 | _15474;
                                        uint _15518 = _15494 ? (_15499 ^ (_15494 ? ((_13911 && (_15440 && (_15475 ? false : (_15478 ? false : (_15483 ? false : (_15494 && rq5.CandidateTriangleFrontFace())))))) ? (_15494 ? 254u : _13490) : 255u) : _15446)) : _15446;
                                        bool _15525 = _13911 && (_15440 && (_15475 ? false : (_15478 ? false : (_15483 ? false : (_15494 && (254u == _15518))))));
                                        _13488 = _15494 ? (_15525 ? (_15494 ? asuint(((_15510 & 2147483647u) == 0u) ? asfloat(_15510) : min(asfloat(_13487), _15477)) : _13490) : _13487) : _13487;
                                        // J (the select after the minimum): a back face commits.
                                        if (!_15525)
                                        {
                                            rq5.CommitNonOpaqueTriangleHit();
                                        }
                                        _13487 = _13488;
                                    }
                                    _13488 = _13487;
                                    if (rq5.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                    {
                                        _13494 = 1u;
                                        _13486 = asuint(rq5.CommittedRayT());
                                    }
                                }
                            }
                            _18842 = false;
                            _18134 = true;
                            uint _18181;
                            uint _18182;
                            uint _18183;
                            uint _18184;
                            uint _18185;
                            uint _18186;
                            bool _18864;
                            if (_18134)
                            {
                                bool _15647 = 0u != _13494;
                                bool _15648 = 4294967295u == _13528;
                                uint _15653 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
                                bool _15655 = (_15653 >> 31u) != 0u;
                                uint _15659 = min((_15655 ? HEAP_VIEW_SLOT : _15653), NULL_SLOT);
                                float4 _15668 = asfloat(uint4(_738, _738, _738, heap_ByteAddressBuffer(_15659).Load<uint>(((min(((_15655 ? (_15653 << 4u) : 0u) + 448u), 2147483584u) >> 2u) + 3u) * 4 + 0)));
                                float _15669 = _15668.w;
                                bool _15670 = _15647 || _15648;
                                float _15671 = asfloat(_10867);
                                precise float _15672 = _15671 - _15669;
                                precise float _15675 = _15669 + _15671;
                                float _15679 = asfloat(_13486);
                                bool _15680 = asfloat(_15670 ? asuint(_15672) : _13492) < _15679;
                                float _15682 = asfloat(_13488);
                                bool _15683 = asfloat(_15670 ? asuint(_15675) : 0u) > _15682;
                                bool _15685 = _15680 && _15683;
                                uint _15718;
                                if (_15647 ? _15685 : (_15648 ? _15685 : true))
                                {
                                    _15718 = _15670 ? 4294967295u : 0u;
                                }
                                else
                                {
                                    uint _15692 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
                                    bool _15694 = (_15692 >> 31u) != 0u;
                                    uint _15698 = min((_15694 ? HEAP_VIEW_SLOT : _15692), NULL_SLOT);
                                    precise float _15710 = _15671 - asfloat(uint4(_738, _738, _738, heap_ByteAddressBuffer(_15698).Load<uint>(((min(((_15694 ? (_15692 << 4u) : 0u) + 480u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w;
                                    bool _15712 = (_15679 < _15682) && (_15679 >= _15710);
                                    bool _15714 = _15680 ? (_15683 ? false : _15712) : _15712;
                                    _15718 = (_15647 ? _15714 : (_15648 && _15714)) ? 4294967295u : 0u;
                                }
                                _18181 = uint(4294967295u == _15718);
                                _18182 = _13488;
                                _18183 = _13510;
                                _18184 = _13512;
                                _18185 = _13514;
                                _18186 = _13516;
                                _18864 = true;
                            }
                            else
                            {
                                _18181 = _738;
                                _18182 = _738;
                                _18183 = _738;
                                _18184 = _738;
                                _18185 = _738;
                                _18186 = _738;
                                _18864 = false;
                            }
                            _15721 = _18181;
                            _15722 = _18182;
                            _15723 = _18183;
                            _15724 = _18184;
                            _15725 = _18185;
                            _15726 = _18186;
                            _18843 = _18842;
                            _18132 = _18864;
                        }
                        uint _18142;
                        uint _18148;
                        uint _18154;
                        uint _18160;
                        bool _18848;
                        if (_18132)
                        {
                            uint _17035;
                            uint _17036;
                            uint _17037;
                            bool _18136;
                            bool _18847;
                            if (_200 || (_202 || (!_10910)))
                            {
                                _17035 = _887;
                                _17036 = _10867;
                                _17037 = _230 ? 0u : _15722;
                                _18847 = _18843;
                                _18136 = true;
                            }
                            else
                            {
                                uint _15735 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
                                uint _15736 = min(_15735, NULL_SLOT);
                                uint _15745 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15735, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _15746 = 1588u + _15745;
                                uint _15755 = 1592u + _15745;
                                uint _15764 = 1596u + _15745;
                                uint _15773 = 1600u + _15745;
                                float _15781 = asfloat(heap_ByteAddressBuffer(_15736).Load<uint>((min(((_15773 < _15745) ? 1600u : _15773), 2147483584u) >> 2u) * 4 + 0));
                                uint _15782 = 1680u + _15745;
                                float _15791 = asfloat(_10867);
                                float _15792 = mad(_15791, _864, _893);
                                float _15793 = mad(_15791, _868, _901);
                                float _15795 = mad(_15791, _872, _897);
                                float _15796 = mad(-0.25f, _864, _15792);
                                float _15799 = mad(-0.25f, _868, _15793);
                                float _15801 = mad(-0.25f, _872, _15795);
                                uint _15811;
                                uint _15813;
                                uint _15815;
                                uint _15817;
                                _15811 = 0u;
                                _15813 = asuint(mad(asfloat(heap_ByteAddressBuffer(_15736).Load<uint>((min(((_15782 < _15745) ? 1680u : _15782), 2147483584u) >> 2u) * 4 + 0)), _15801, asfloat(heap_ByteAddressBuffer(_15736).Load<uint>((min(((_15764 < _15745) ? 1596u : _15764), 2147483584u) >> 2u) * 4 + 0))));
                                _15815 = asuint(mad(_15781, _15799, asfloat(heap_ByteAddressBuffer(_15736).Load<uint>((min(((_15755 < _15745) ? 1592u : _15755), 2147483584u) >> 2u) * 4 + 0))));
                                _15817 = asuint(mad(_15781, _15796, asfloat(heap_ByteAddressBuffer(_15736).Load<uint>((min(((_15746 < _15745) ? 1588u : _15746), 2147483584u) >> 2u) * 4 + 0))));
                                uint _15861;
                                bool _18138;
                                bool _18844;
                                uint _15809 = 0u;
                                float _15819;
                                bool _15821;
                                float _15822;
                                bool _15824;
                                float _15825;
                                bool _15827;
                                uint _15828;
                                uint _15829;
                                uint _15830;
                                for (;;)
                                {
                                    _15819 = asfloat(_15817);
                                    _15821 = abs(_15819) >= 1.0f;
                                    _15822 = asfloat(_15815);
                                    _15824 = abs(_15822) >= 1.0f;
                                    _15825 = asfloat(_15813);
                                    _15827 = abs(_15825) >= 1.0f;
                                    _15828 = 2147483647u & _15817;
                                    _15829 = 2147483647u & _15815;
                                    _15830 = 2147483647u & _15813;
                                    uint _15835 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
                                    uint _15836 = min(_15835, NULL_SLOT);
                                    uint _15845 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15835, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _15846 = 1840u + _15845;
                                    _15861 = (_15821 || (_15824 || _15827)) ? (((asuint(asfloat(heap_ByteAddressBuffer(_15836).Load<uint>((min(((_15846 < _15845) ? 1840u : _15846), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _15811) ? 4294967295u : 0u) : 0u;
                                    if (4294967295u == _15861)
                                    {
                                        uint _15812 = _15811 + 1u;
                                        uint _16970 = _15812 << 4u;
                                        uint _16971 = _16970 + 1588u;
                                        uint _16972 = _16970 + 1680u;
                                        uint _16977 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
                                        uint _16978 = min(_16977, NULL_SLOT);
                                        uint _16987 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16977, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _16988 = _16971 + _16987;
                                        uint _16996 = _16971 + 4u;
                                        uint _16997 = _16996 + _16987;
                                        uint _17005 = _16971 + 8u;
                                        uint _17006 = _17005 + _16987;
                                        uint _17014 = _16971 + 12u;
                                        uint _17015 = _17014 + _16987;
                                        float _17022 = asfloat(heap_ByteAddressBuffer(_16978).Load<uint>((min(((_17015 < _16987) ? _17014 : _17015), 2147483584u) >> 2u) * 4 + 0));
                                        uint _17023 = _16972 + _16987;
                                        uint _15810 = _15809 + 1u;
                                        if (_15810 < 4096u)
                                        {
                                            _15809 = _15810;
                                            _15811 = _15812;
                                            _15813 = asuint(mad(asfloat(heap_ByteAddressBuffer(_16978).Load<uint>((min(((_17023 < _16987) ? _16972 : _17023), 2147483584u) >> 2u) * 4 + 0)), _15801, asfloat(heap_ByteAddressBuffer(_16978).Load<uint>((min(((_17006 < _16987) ? _17005 : _17006), 2147483584u) >> 2u) * 4 + 0))));
                                            _15815 = asuint(mad(_17022, _15799, asfloat(heap_ByteAddressBuffer(_16978).Load<uint>((min(((_16997 < _16987) ? _16996 : _16997), 2147483584u) >> 2u) * 4 + 0))));
                                            _15817 = asuint(mad(_17022, _15796, asfloat(heap_ByteAddressBuffer(_16978).Load<uint>((min(((_16988 < _16987) ? _16971 : _16988), 2147483584u) >> 2u) * 4 + 0))));
                                            continue;
                                        }
                                        else
                                        {
                                            _18844 = true;
                                            _18138 = false;
                                            break;
                                        }
                                    }
                                    else
                                    {
                                        _18844 = false;
                                        _18138 = true;
                                        break;
                                    }
                                }
                                uint _18167;
                                uint _18170;
                                uint _18173;
                                bool _18846;
                                bool _18867;
                                if (_18138)
                                {
                                    uint _15873 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
                                    uint _15874 = min(_15873, NULL_SLOT);
                                    uint _15883 = asuint(asfloat(view_shifts.Load<uint>((min((min(_15873, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _15884 = 1420u + _15883;
                                    uint _15893 = asuint(asfloat(heap_ByteAddressBuffer(_15874).Load<uint>((min(((_15884 < _15883) ? 1420u : _15884), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _15894 = 1424u + _15883;
                                    uint _15903 = asuint(asfloat(heap_ByteAddressBuffer(_15874).Load<uint>((min(((_15894 < _15883) ? 1424u : _15894), 2147483584u) >> 2u) * 4 + 0)));
                                    bool _15906 = (1.0f < asfloat(_15828)) ? false : ((1.0f < asfloat(_15829)) ? false : (!(1.0f < asfloat(_15830))));
                                    uint _15912 = _15906 ? asuint(mad(_15819, 0.5f, 0.5f)) : _15723;
                                    uint _15913 = _15906 ? 4294967295u : asuint(_15801);
                                    uint _15914 = _15906 ? 0u : _15828;
                                    uint _15915 = _15906 ? 4294967295u : asuint(_15799);
                                    uint _15916 = _15906 ? 4294967295u : asuint(_15796);
                                    float _15923 = asfloat(_15906 ? asuint(float(_15903)) : _15830);
                                    float _15924 = asfloat(_15906 ? asuint(mad(_15825, 0.5f, 0.5f)) : _15829);
                                    precise float _15929 = _15923 * _15924;
                                    uint _15935 = _15906 ? asuint(((_15923 == 0.0f) || (_15924 == 0.0f)) ? 0.0f : _15929) : _15829;
                                    float _15939 = asfloat(_15906 ? asuint(float(_15893)) : _15861);
                                    float _15940 = asfloat(_15912);
                                    uint _15946 = _15906 ? uint(int(asfloat(_15906 ? asuint(mad(_15923, _15924, -0.5f)) : _15813))) : _15813;
                                    float _15947 = asfloat(_15906 ? asuint(mad(_15822, 0.5f, 0.5f)) : _15830);
                                    precise float _15951 = _15939 * _15947;
                                    bool _15952 = _15939 == 0.0f;
                                    uint _15957 = _15906 ? asuint((_15952 || (_15947 == 0.0f)) ? 0.0f : _15951) : _15830;
                                    uint _15960 = _15906 ? uint(int(asfloat(_15906 ? asuint(mad(_15939, _15940, -0.5f)) : _15817))) : _15817;
                                    precise float _15961 = _15939 * _15940;
                                    uint _15966 = _15906 ? asuint((_15952 || (_15940 == 0.0f)) ? 0.0f : _15961) : _15861;
                                    uint _15969 = _15906 ? uint(int(asfloat(_15906 ? asuint(mad(_15939, _15947, -0.5f)) : _15815))) : _15815;
                                    uint _15985;
                                    uint _15987;
                                    uint _16239;
                                    uint _15975;
                                    uint _15977;
                                    uint _15979;
                                    uint _15981;
                                    uint _15989;
                                    uint _15970 = 0u;
                                    uint _15972 = 0u;
                                    uint _15974 = _15913;
                                    uint _15976 = _15915;
                                    uint _15978 = _15916;
                                    uint _15980 = _15914;
                                    uint _15982 = _15912;
                                    uint _15984 = _15724;
                                    uint _15986 = _15725;
                                    uint _15988 = _15726;
                                    uint _15983;
                                    bool _15991;
                                    bool _15993;
                                    bool _15994;
                                    for (;;)
                                    {
                                        _15991 = _15893 <= _15969;
                                        _15983 = _15906 ? ((_15972 >> 2u) + _15960) : _15982;
                                        _15993 = _15903 <= _15946;
                                        _15994 = _15893 <= _15983;
                                        uint _15999 = _15946 | _15983;
                                        uint _16001 = (_15906 && (_15991 ? false : (_15993 ? false : (!_15994)))) ? (_15999 | _15969) : _15984;
                                        bool _16002 = int(4294967295u) < int(_16001);
                                        uint _16070;
                                        uint _16071;
                                        uint _16072;
                                        uint _16073;
                                        uint _16074;
                                        uint _16075;
                                        uint _16076;
                                        if (_15906 ? (_15991 || (_15993 || (_15994 || (!_16002)))) : true)
                                        {
                                            _16070 = _15974;
                                            _16071 = _15976;
                                            _16072 = _15978;
                                            _16073 = _15980;
                                            _16074 = _16001;
                                            _16075 = _15986;
                                            _16076 = _15988;
                                        }
                                        else
                                        {
                                            precise float _16010 = 0.5f - asfloat(_15957);
                                            precise float _16013 = 0.5f - asfloat(_15966);
                                            precise float _16015 = 0.5f - asfloat(_15935);
                                            precise float _16016 = _16010 + float(int(_15969));
                                            precise float _16018 = _16013 + float(int(_15983));
                                            precise float _16019 = _16016 * _16016;
                                            bool _16020 = _16016 == 0.0f;
                                            precise float _16022 = _16015 + float(int(_15946));
                                            float _16025 = rsqrt(mad(_16022, _16022, mad(_16018, _16018, _16020 ? 0.0f : _16019)));
                                            precise float _16026 = _16025 * _16016;
                                            bool _16027 = _16025 == 0.0f;
                                            float _16029 = (_16027 || _16020) ? 0.0f : _16026;
                                            precise float _16030 = _16025 * _16018;
                                            float _16033 = (_16027 || (_16018 == 0.0f)) ? 0.0f : _16030;
                                            precise float _16035 = _16025 * _16022;
                                            float _16038 = (_16027 || (_16022 == 0.0f)) ? 0.0f : _16035;
                                            precise float _16040 = (-0.0f) - _868;
                                            precise float _16041 = _16040 * _16029;
                                            precise float _16046 = (-0.0f) - _864;
                                            precise float _16048 = (-0.0f) - _872;
                                            float _16050 = clamp(mad(_16038, _16048, mad(_16046, _16033, ((_16040 == 0.0f) || (_16029 == 0.0f)) ? 0.0f : _16041)), 0.0f, 1.0f);
                                            uint _16051 = asuint(_16050);
                                            float _16052 = asfloat(_15980);
                                            bool _16066 = _15906 && (_15991 ? false : (_15993 ? false : (_15994 ? false : (_16002 && (_16050 > _16052)))));
                                            _16070 = _16066 ? _15946 : _15974;
                                            _16071 = _16066 ? _15969 : _15976;
                                            _16072 = _16066 ? _15983 : _15978;
                                            _16073 = asuint((((_16051 | _15980) & 2147483647u) == 0u) ? asfloat(_16051 & _15980) : max(_16050, _16052));
                                            _16074 = _16051;
                                            _16075 = asuint(_16038);
                                            _16076 = asuint(_16033);
                                        }
                                        _15985 = _15906 ? (1u + _15946) : _16074;
                                        bool _16078 = _15903 <= _15985;
                                        uint _16083 = _15985 | _15983;
                                        uint _16085 = (_15906 && (_15991 ? false : (_15994 ? false : (!_16078)))) ? (_16083 | _15969) : _16075;
                                        bool _16086 = int(4294967295u) < int(_16085);
                                        uint _16153;
                                        uint _16154;
                                        uint _16155;
                                        uint _16156;
                                        uint _16157;
                                        uint _16158;
                                        if (_15906 ? (_15991 || (_15994 || (_16078 || (!_16086)))) : true)
                                        {
                                            _16153 = _16070;
                                            _16154 = _16071;
                                            _16155 = _16072;
                                            _16156 = _16073;
                                            _16157 = _16085;
                                            _16158 = _16076;
                                        }
                                        else
                                        {
                                            precise float _16094 = 0.5f - asfloat(_15957);
                                            precise float _16097 = 0.5f - asfloat(_15966);
                                            precise float _16099 = 0.5f - asfloat(_15935);
                                            precise float _16100 = _16094 + float(int(_15969));
                                            precise float _16102 = _16097 + float(int(_15983));
                                            precise float _16103 = _16100 * _16100;
                                            bool _16104 = _16100 == 0.0f;
                                            precise float _16106 = _16099 + float(int(_15985));
                                            float _16109 = rsqrt(mad(_16106, _16106, mad(_16102, _16102, _16104 ? 0.0f : _16103)));
                                            precise float _16110 = _16109 * _16100;
                                            bool _16111 = _16109 == 0.0f;
                                            float _16113 = (_16111 || _16104) ? 0.0f : _16110;
                                            precise float _16114 = _16109 * _16102;
                                            precise float _16118 = _16109 * _16106;
                                            float _16121 = (_16111 || (_16106 == 0.0f)) ? 0.0f : _16118;
                                            precise float _16123 = (-0.0f) - _868;
                                            precise float _16124 = _16123 * _16113;
                                            precise float _16129 = (-0.0f) - _864;
                                            precise float _16131 = (-0.0f) - _872;
                                            float _16133 = clamp(mad(_16121, _16131, mad(_16129, (_16111 || (_16102 == 0.0f)) ? 0.0f : _16114, ((_16123 == 0.0f) || (_16113 == 0.0f)) ? 0.0f : _16124)), 0.0f, 1.0f);
                                            uint _16134 = asuint(_16133);
                                            float _16135 = asfloat(_16073);
                                            bool _16149 = _15906 && (_15991 ? false : (_15994 ? false : (_16078 ? false : (_16086 && (_16133 > _16135)))));
                                            _16153 = _16149 ? _15985 : _16070;
                                            _16154 = _16149 ? _15969 : _16071;
                                            _16155 = _16149 ? _15983 : _16072;
                                            _16156 = asuint((((_16134 | _16073) & 2147483647u) == 0u) ? asfloat(_16134 & _16073) : max(_16133, _16135));
                                            _16157 = _16134;
                                            _16158 = asuint(_16121);
                                        }
                                        _15987 = _15906 ? (1u + _15969) : _16157;
                                        bool _16161 = _15893 <= _15987;
                                        bool _16162 = !_16161;
                                        uint _16167 = (_15906 && (_15993 ? false : (_15994 ? false : _16162))) ? (_15999 | _15987) : _16158;
                                        bool _16168 = int(4294967295u) < int(_16167);
                                        uint _16234;
                                        uint _16235;
                                        uint _16236;
                                        uint _16237;
                                        uint _16238;
                                        if (_15906 ? (_15993 || (_15994 || (_16161 || (!_16168)))) : true)
                                        {
                                            _16234 = _16153;
                                            _16235 = _16154;
                                            _16236 = _16155;
                                            _16237 = _16156;
                                            _16238 = _16167;
                                        }
                                        else
                                        {
                                            precise float _16176 = 0.5f - asfloat(_15957);
                                            precise float _16179 = 0.5f - asfloat(_15966);
                                            precise float _16181 = 0.5f - asfloat(_15935);
                                            precise float _16182 = _16176 + float(int(_15987));
                                            precise float _16184 = _16179 + float(int(_15983));
                                            precise float _16185 = _16182 * _16182;
                                            bool _16186 = _16182 == 0.0f;
                                            precise float _16188 = _16181 + float(int(_15946));
                                            float _16191 = rsqrt(mad(_16188, _16188, mad(_16184, _16184, _16186 ? 0.0f : _16185)));
                                            precise float _16192 = _16191 * _16182;
                                            bool _16193 = _16191 == 0.0f;
                                            float _16195 = (_16193 || _16186) ? 0.0f : _16192;
                                            precise float _16196 = _16191 * _16184;
                                            precise float _16200 = _16191 * _16188;
                                            precise float _16204 = (-0.0f) - _868;
                                            precise float _16205 = _16204 * _16195;
                                            precise float _16210 = (-0.0f) - _864;
                                            precise float _16212 = (-0.0f) - _872;
                                            float _16214 = clamp(mad((_16193 || (_16188 == 0.0f)) ? 0.0f : _16200, _16212, mad(_16210, (_16193 || (_16184 == 0.0f)) ? 0.0f : _16196, ((_16204 == 0.0f) || (_16195 == 0.0f)) ? 0.0f : _16205)), 0.0f, 1.0f);
                                            uint _16215 = asuint(_16214);
                                            float _16216 = asfloat(_16156);
                                            bool _16230 = _15906 && (_15993 ? false : (_15994 ? false : (_16161 ? false : (_16168 && (_16214 > _16216)))));
                                            _16234 = _16230 ? _15946 : _16153;
                                            _16235 = _16230 ? _15987 : _16154;
                                            _16236 = _16230 ? _15983 : _16155;
                                            _16237 = asuint((((_16215 | _16156) & 2147483647u) == 0u) ? asfloat(_16215 & _16156) : max(_16214, _16216));
                                            _16238 = _16215;
                                        }
                                        _16239 = (_15972 + 1u) + 1u;
                                        uint _16244 = (_15906 && (_15994 ? false : (_16078 ? false : _16162))) ? (_16083 | _15987) : _16238;
                                        bool _16245 = int(4294967295u) < int(_16244);
                                        if (_15906 ? (_15994 || (_16078 || (_16161 || (!_16245)))) : true)
                                        {
                                            _15975 = _16234;
                                            _15977 = _16235;
                                            _15979 = _16236;
                                            _15981 = _16237;
                                            _15989 = _16244;
                                        }
                                        else
                                        {
                                            precise float _16253 = 0.5f - asfloat(_15957);
                                            precise float _16256 = 0.5f - asfloat(_15966);
                                            precise float _16258 = 0.5f - asfloat(_15935);
                                            precise float _16259 = _16253 + float(int(_15987));
                                            precise float _16261 = _16256 + float(int(_15983));
                                            precise float _16262 = _16259 * _16259;
                                            bool _16263 = _16259 == 0.0f;
                                            precise float _16265 = _16258 + float(int(_15985));
                                            float _16268 = rsqrt(mad(_16265, _16265, mad(_16261, _16261, _16263 ? 0.0f : _16262)));
                                            precise float _16269 = _16268 * _16259;
                                            bool _16270 = _16268 == 0.0f;
                                            float _16272 = (_16270 || _16263) ? 0.0f : _16269;
                                            precise float _16273 = _16268 * _16261;
                                            precise float _16277 = _16268 * _16265;
                                            precise float _16281 = (-0.0f) - _868;
                                            precise float _16282 = _16281 * _16272;
                                            precise float _16287 = (-0.0f) - _864;
                                            precise float _16289 = (-0.0f) - _872;
                                            float _16291 = clamp(mad((_16270 || (_16265 == 0.0f)) ? 0.0f : _16277, _16289, mad(_16287, (_16270 || (_16261 == 0.0f)) ? 0.0f : _16273, ((_16281 == 0.0f) || (_16272 == 0.0f)) ? 0.0f : _16282)), 0.0f, 1.0f);
                                            uint _16292 = asuint(_16291);
                                            float _16293 = asfloat(_16237);
                                            bool _16307 = _15906 && (_15994 ? false : (_16078 ? false : (_16161 ? false : (_16245 && (_16291 > _16293)))));
                                            _15975 = _16307 ? _15985 : _16234;
                                            _15977 = _16307 ? _15987 : _16235;
                                            _15979 = _16307 ? _15983 : _16236;
                                            _15981 = asuint((((_16292 | _16237) & 2147483647u) == 0u) ? asfloat(_16292 & _16237) : max(_16291, _16293));
                                            _15989 = _16292;
                                        }
                                        uint _15973 = (_16239 + 1u) + 1u;
                                        uint _15971 = _15970 + 1u;
                                        if ((_15973 == 8u) || (_15971 >= 4096u))
                                        {
                                            break;
                                        }
                                        else
                                        {
                                            _15970 = _15971;
                                            _15972 = _15973;
                                            _15974 = _15975;
                                            _15976 = _15977;
                                            _15978 = _15979;
                                            _15980 = _15981;
                                            _15982 = _15983;
                                            _15984 = _15985;
                                            _15986 = _15987;
                                            _15988 = _15989;
                                            continue;
                                        }
                                    }
                                    uint _16345;
                                    uint _16346;
                                    uint _16347;
                                    uint _16348;
                                    uint _16349;
                                    uint _16350;
                                    if (_15906 ? (!(4294967295u != _15979)) : true)
                                    {
                                        _16345 = _15811;
                                        _16346 = _15975;
                                        _16347 = _15977;
                                        _16348 = _15979;
                                        _16349 = _15981;
                                        _16350 = _15946;
                                    }
                                    else
                                    {
                                        uint _16339 = _15975 + (((_15893 * uint(float(_15811))) * _15893) * _15903);
                                        uint _16341 = (_16339 + (_15903 * _15977)) + ((_15903 * _15979) * _15893);
                                        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min(_16341, 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                        _16345 = 64u;
                                        _16346 = 64u;
                                        _16347 = 64u;
                                        _16348 = 64u;
                                        _16349 = _16341;
                                        _16350 = _16339;
                                    }
                                    uint _16355 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
                                    bool _16357 = (_16355 >> 31u) != 0u;
                                    uint _16361 = min((_16357 ? HEAP_VIEW_SLOT : _16355), NULL_SLOT);
                                    precise float _16369 = _15791 + _709;
                                    uint _16370 = asuint(_16369);
                                    bool _16371 = 32.0f > _188;
                                    bool _16373 = asfloat(heap_ByteAddressBuffer(_16361).Load<uint>((min(((_16357 ? (_16355 << 4u) : 0u) + 160u), 2147483584u) >> 2u) * 4 + 0)) >= _16369;
                                    uint _16378 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
                                    uint _16379 = min(_16378, NULL_SLOT);
                                    uint _16388 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16378, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _16389 = 1200u + _16388;
                                    uint _16397 = 1204u + _16388;
                                    uint _16405 = 1208u + _16388;
                                    uint _16413 = 1212u + _16388;
                                    float _16420 = asfloat(heap_ByteAddressBuffer(_16379).Load<uint>((min(((_16413 < _16388) ? 1212u : _16413), 2147483584u) >> 2u) * 4 + 0));
                                    uint _16421 = 1292u + _16388;
                                    bool _16429 = _16371 && _16373;
                                    uint _16432 = _16429 ? asuint(mad(_16420, _15792, asfloat(heap_ByteAddressBuffer(_16379).Load<uint>((min(((_16389 < _16388) ? 1200u : _16389), 2147483584u) >> 2u) * 4 + 0)))) : _16346;
                                    uint _16435 = _16429 ? asuint(mad(_16420, _15793, asfloat(heap_ByteAddressBuffer(_16379).Load<uint>((min(((_16397 < _16388) ? 1204u : _16397), 2147483584u) >> 2u) * 4 + 0)))) : _707;
                                    uint _16438 = _16429 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_16379).Load<uint>((min(((_16421 < _16388) ? 1292u : _16421), 2147483584u) >> 2u) * 4 + 0)), _15795, asfloat(heap_ByteAddressBuffer(_16379).Load<uint>((min(((_16405 < _16388) ? 1208u : _16405), 2147483584u) >> 2u) * 4 + 0)))) : _16345;
                                    uint _16454;
                                    bool _16500;
                                    bool _18140;
                                    bool _18845;
                                    uint _16439 = 0u;
                                    uint _16441 = 0u;
                                    uint _16443 = _16435;
                                    uint _16445 = _16438;
                                    uint _16447 = _16432;
                                    uint _16449 = _16347;
                                    uint _16451 = _16348;
                                    uint _16453 = _16349;
                                    bool _16455 = _16429;
                                    bool _16457 = _16429;
                                    uint _16450;
                                    uint _16452;
                                    float _16459;
                                    float _16462;
                                    uint _16465;
                                    float _16466;
                                    bool _16471;
                                    for (;;)
                                    {
                                        _16459 = asfloat(_16447);
                                        _16462 = asfloat(_16443);
                                        _16450 = _16455 ? _16441 : _16449;
                                        _16465 = _16455 ? 0u : _16453;
                                        _16466 = asfloat(_16445);
                                        _16471 = _16455 && ((abs(_16459) > 1.0f) || ((abs(_16462) > 1.0f) || (abs(_16466) > 1.0f)));
                                        _16452 = _16455 ? (_16471 ? 4294967295u : 0u) : _16451;
                                        uint _16477 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
                                        uint _16478 = min(_16477, NULL_SLOT);
                                        uint _16487 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16477, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _16488 = 1836u + _16487;
                                        _16454 = _16471 ? (((asuint(asfloat(heap_ByteAddressBuffer(_16478).Load<uint>((min(((_16488 < _16487) ? 1836u : _16488), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _16441) ? 4294967295u : 0u) : _16465;
                                        _16500 = 4294967295u == _16454;
                                        if (_16455 ? (_16500 && _16457) : _16457)
                                        {
                                            uint _16442 = _16441 + 1u;
                                            uint _16902 = _16442 << 4u;
                                            uint _16903 = _16902 + 1200u;
                                            uint _16904 = _16902 + 1292u;
                                            uint _16909 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
                                            uint _16910 = min(_16909, NULL_SLOT);
                                            uint _16919 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16909, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _16920 = _16903 + _16919;
                                            uint _16928 = _16903 + 4u;
                                            uint _16929 = _16928 + _16919;
                                            uint _16937 = _16903 + 8u;
                                            uint _16938 = _16937 + _16919;
                                            uint _16946 = _16903 + 12u;
                                            uint _16947 = _16946 + _16919;
                                            float _16954 = asfloat(heap_ByteAddressBuffer(_16910).Load<uint>((min(((_16947 < _16919) ? _16946 : _16947), 2147483584u) >> 2u) * 4 + 0));
                                            uint _16955 = _16904 + _16919;
                                            bool _16456 = _16455 && _16500;
                                            uint _16440 = _16439 + 1u;
                                            bool _16458 = _16455 ? _16500 : true;
                                            if (_16440 < 4096u)
                                            {
                                                _16439 = _16440;
                                                _16441 = _16442;
                                                _16443 = _16456 ? asuint(mad(_16954, _15793, asfloat(heap_ByteAddressBuffer(_16910).Load<uint>((min(((_16929 < _16919) ? _16928 : _16929), 2147483584u) >> 2u) * 4 + 0)))) : _16443;
                                                _16445 = _16456 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_16910).Load<uint>((min(((_16955 < _16919) ? _16904 : _16955), 2147483584u) >> 2u) * 4 + 0)), _15795, asfloat(heap_ByteAddressBuffer(_16910).Load<uint>((min(((_16938 < _16919) ? _16937 : _16938), 2147483584u) >> 2u) * 4 + 0)))) : _16445;
                                                _16447 = _16456 ? asuint(mad(_16954, _15792, asfloat(heap_ByteAddressBuffer(_16910).Load<uint>((min(((_16920 < _16919) ? _16903 : _16920), 2147483584u) >> 2u) * 4 + 0)))) : _16447;
                                                _16449 = _16450;
                                                _16451 = _16452;
                                                _16453 = _16454;
                                                _16455 = _16456;
                                                _16457 = _16458;
                                                continue;
                                            }
                                            else
                                            {
                                                _18845 = true;
                                                _18140 = false;
                                                break;
                                            }
                                        }
                                        else
                                        {
                                            _18845 = false;
                                            _18140 = true;
                                            break;
                                        }
                                    }
                                    uint _18166;
                                    uint _18169;
                                    uint _18172;
                                    bool _18866;
                                    if (_18140)
                                    {
                                        uint _18165;
                                        uint _18168;
                                        uint _18171;
                                        if (_16371 ? (_16373 ? (4294967295u == _16452) : true) : true)
                                        {
                                            _18165 = asuint(_15793);
                                            _18168 = _16370;
                                            _18171 = _10870;
                                        }
                                        else
                                        {
                                            uint _16510 = asuint(asfloat(table_lists.Load<uint>((_365 >> 2u) * 4 + 0)));
                                            uint _16511 = min(_16510, NULL_SLOT);
                                            uint _16520 = asuint(asfloat(view_shifts.Load<uint>((min((min(_16510, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _16521 = 1032u + _16520;
                                            uint _16529 = asuint(asfloat(heap_ByteAddressBuffer(_16511).Load<uint>((min(((_16521 < _16520) ? 1032u : _16521), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _16530 = 1036u + _16520;
                                            uint _16539 = asuint(asfloat(heap_ByteAddressBuffer(_16511).Load<uint>((min(((_16530 < _16520) ? 1036u : _16530), 2147483584u) >> 2u) * 4 + 0)));
                                            uint _16544 = asuint(asfloat(table_lists.Load<uint>((_722 >> 2u) * 4 + 0)));
                                            bool _16546 = (_16544 >> 31u) != 0u;
                                            uint _16550 = min((_16546 ? HEAP_VIEW_SLOT : _16544), NULL_SLOT);
                                            float2 _16559 = asfloat(uint2(_738, heap_ByteAddressBuffer(_16550).Load<uint>(((min(((_16546 ? (_16544 << 4u) : 0u) + 112u), 2147483584u) >> 2u) + 1u) * 4 + 0)));
                                            float _16560 = _16559.y;
                                            uint _16561 = asuint(_16560);
                                            float _16562 = mad(_16466, 0.5f, 0.5f);
                                            uint _16567 = min((((_90 + 3776u) >> 5u) << 2u), 2147483584u);
                                            float _16569 = mad(_16459, 0.5f, 0.5f);
                                            uint _16570 = uint(float(_16450));
                                            float _16571 = float(_16539);
                                            float _16572 = float(_16529);
                                            precise float _16574 = _16571 * _16562;
                                            float _16578 = ((_16571 == 0.0f) || (_16562 == 0.0f)) ? 0.0f : _16574;
                                            float _16579 = mad(_16462, 0.5f, 0.5f);
                                            uint _16581 = uint(int(mad(_16571, _16562, -0.5f)));
                                            precise float _16583 = _16572 * _16579;
                                            bool _16584 = _16572 == 0.0f;
                                            float _16587 = (_16584 || (_16579 == 0.0f)) ? 0.0f : _16583;
                                            uint _16588 = uint(int(mad(_16572, _16569, -0.5f)));
                                            precise float _16589 = _16572 * _16569;
                                            float _16592 = (_16584 || (_16569 == 0.0f)) ? 0.0f : _16589;
                                            uint _16593 = uint(int(mad(_16572, _16579, -0.5f)));
                                            uint _16828;
                                            uint _16599;
                                            uint _16601;
                                            uint _16603;
                                            uint _16594 = 0u;
                                            uint _16596 = 0u;
                                            uint _16598 = _16454;
                                            uint _16600 = _16350;
                                            uint _16602 = _15935;
                                            bool _16605;
                                            uint _16606;
                                            bool _16607;
                                            bool _16608;
                                            for (;;)
                                            {
                                                _16605 = _16529 <= _16593;
                                                _16606 = (_16596 >> 2u) + _16588;
                                                _16607 = _16539 <= _16581;
                                                _16608 = _16529 <= _16606;
                                                uint _16612 = _16581 | _16606;
                                                uint _16680;
                                                uint _16681;
                                                if (_16605 || (_16607 || (_16608 || (!(int(4294967295u) < int((_16605 ? false : (_16607 ? false : (!_16608))) ? (_16612 | _16593) : _16598))))))
                                                {
                                                    _16680 = _16600;
                                                    _16681 = _16602;
                                                }
                                                else
                                                {
                                                    precise float _16621 = 0.5f - _16587;
                                                    precise float _16623 = 0.5f - _16592;
                                                    precise float _16624 = _16621 + float(int(_16593));
                                                    precise float _16626 = _16623 + float(int(_16606));
                                                    precise float _16627 = 0.5f - _16578;
                                                    precise float _16628 = _16624 * _16624;
                                                    bool _16629 = _16624 == 0.0f;
                                                    precise float _16631 = _16627 + float(int(_16581));
                                                    float _16634 = rsqrt(mad(_16631, _16631, mad(_16626, _16626, _16629 ? 0.0f : _16628)));
                                                    precise float _16635 = _16634 * _16624;
                                                    bool _16636 = _16634 == 0.0f;
                                                    float _16638 = (_16636 || _16629) ? 0.0f : _16635;
                                                    precise float _16639 = _16634 * _16626;
                                                    float _16642 = (_16636 || (_16626 == 0.0f)) ? 0.0f : _16639;
                                                    precise float _16644 = _16634 * _16631;
                                                    float _16647 = (_16636 || (_16631 == 0.0f)) ? 0.0f : _16644;
                                                    precise float _16649 = (-0.0f) - _868;
                                                    precise float _16650 = _16649 * _16638;
                                                    precise float _16655 = (-0.0f) - _864;
                                                    precise float _16657 = (-0.0f) - _872;
                                                    uint _18179;
                                                    uint _18180;
                                                    if (0.0f < clamp(mad(_16647, _16657, mad(_16655, _16642, ((_16649 == 0.0f) || (_16638 == 0.0f)) ? 0.0f : _16650)), 0.0f, 1.0f))
                                                    {
                                                        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_16567 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_16581 + (((_16529 * _16570) * _16529) * _16539)) + (_16539 * _16593)) + ((_16539 * _16606) * _16529)), 134217727u)] = _16560.xxxx;
                                                        _18179 = _16561;
                                                        _18180 = _16561;
                                                    }
                                                    else
                                                    {
                                                        _18179 = asuint(_16647);
                                                        _18180 = asuint(_16642);
                                                    }
                                                    _16680 = _18179;
                                                    _16681 = _18180;
                                                }
                                                uint _16682 = 1u + _16581;
                                                bool _16683 = _16539 <= _16682;
                                                uint _16687 = _16682 | _16606;
                                                uint _16754;
                                                if (_16605 || (_16608 || (_16683 || (!(int(4294967295u) < int((_16605 ? false : (_16608 ? false : (!_16683))) ? (_16687 | _16593) : _16680))))))
                                                {
                                                    _16754 = _16681;
                                                }
                                                else
                                                {
                                                    precise float _16696 = 0.5f - _16587;
                                                    precise float _16698 = 0.5f - _16592;
                                                    precise float _16699 = _16696 + float(int(_16593));
                                                    precise float _16701 = _16698 + float(int(_16606));
                                                    precise float _16702 = 0.5f - _16578;
                                                    precise float _16703 = _16699 * _16699;
                                                    bool _16704 = _16699 == 0.0f;
                                                    precise float _16706 = _16702 + float(int(_16682));
                                                    float _16709 = rsqrt(mad(_16706, _16706, mad(_16701, _16701, _16704 ? 0.0f : _16703)));
                                                    precise float _16710 = _16709 * _16699;
                                                    bool _16711 = _16709 == 0.0f;
                                                    float _16713 = (_16711 || _16704) ? 0.0f : _16710;
                                                    precise float _16714 = _16709 * _16701;
                                                    precise float _16718 = _16709 * _16706;
                                                    float _16721 = (_16711 || (_16706 == 0.0f)) ? 0.0f : _16718;
                                                    precise float _16723 = (-0.0f) - _868;
                                                    precise float _16724 = _16723 * _16713;
                                                    precise float _16729 = (-0.0f) - _864;
                                                    precise float _16731 = (-0.0f) - _872;
                                                    uint _18178;
                                                    if (0.0f < clamp(mad(_16721, _16731, mad(_16729, (_16711 || (_16701 == 0.0f)) ? 0.0f : _16714, ((_16723 == 0.0f) || (_16713 == 0.0f)) ? 0.0f : _16724)), 0.0f, 1.0f))
                                                    {
                                                        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_16567 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_16682 + (((_16529 * _16570) * _16529) * _16539)) + (_16539 * _16593)) + ((_16539 * _16606) * _16529)), 134217727u)] = _16560.xxxx;
                                                        _18178 = _16561;
                                                    }
                                                    else
                                                    {
                                                        _18178 = asuint(_16721);
                                                    }
                                                    _16754 = _18178;
                                                }
                                                uint _16755 = 1u + _16593;
                                                bool _16757 = _16529 <= _16755;
                                                bool _16758 = !_16757;
                                                uint _16762 = (_16607 ? false : (_16608 ? false : _16758)) ? (_16612 | _16755) : _16754;
                                                uint _16827;
                                                if (_16607 || (_16608 || (_16757 || (!(int(4294967295u) < int(_16762))))))
                                                {
                                                    _16827 = _16762;
                                                }
                                                else
                                                {
                                                    precise float _16769 = 0.5f - _16587;
                                                    precise float _16771 = 0.5f - _16592;
                                                    precise float _16772 = _16769 + float(int(_16755));
                                                    precise float _16774 = _16771 + float(int(_16606));
                                                    precise float _16775 = 0.5f - _16578;
                                                    precise float _16776 = _16772 * _16772;
                                                    bool _16777 = _16772 == 0.0f;
                                                    precise float _16779 = _16775 + float(int(_16581));
                                                    float _16782 = rsqrt(mad(_16779, _16779, mad(_16774, _16774, _16777 ? 0.0f : _16776)));
                                                    precise float _16783 = _16782 * _16772;
                                                    bool _16784 = _16782 == 0.0f;
                                                    float _16786 = (_16784 || _16777) ? 0.0f : _16783;
                                                    precise float _16787 = _16782 * _16774;
                                                    precise float _16791 = _16782 * _16779;
                                                    precise float _16795 = (-0.0f) - _868;
                                                    precise float _16796 = _16795 * _16786;
                                                    precise float _16801 = (-0.0f) - _864;
                                                    precise float _16803 = (-0.0f) - _872;
                                                    float _16805 = clamp(mad((_16784 || (_16779 == 0.0f)) ? 0.0f : _16791, _16803, mad(_16801, (_16784 || (_16774 == 0.0f)) ? 0.0f : _16787, ((_16795 == 0.0f) || (_16786 == 0.0f)) ? 0.0f : _16796)), 0.0f, 1.0f);
                                                    uint _18177;
                                                    if (0.0f < _16805)
                                                    {
                                                        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_16567 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_16581 + (((_16529 * _16570) * _16529) * _16539)) + (_16539 * _16755)) + ((_16539 * _16606) * _16529)), 134217727u)] = _16560.xxxx;
                                                        _18177 = _16561;
                                                    }
                                                    else
                                                    {
                                                        _18177 = asuint(_16805);
                                                    }
                                                    _16827 = _18177;
                                                }
                                                _16828 = (_16596 + 1u) + 1u;
                                                uint _16832 = (_16608 ? false : (_16683 ? false : _16758)) ? (_16687 | _16755) : _16827;
                                                if (_16608 || (_16683 || (_16757 || (!(int(4294967295u) < int(_16832))))))
                                                {
                                                    _16599 = _16682;
                                                    _16601 = _16755;
                                                    _16603 = _16832;
                                                }
                                                else
                                                {
                                                    precise float _16839 = 0.5f - _16587;
                                                    precise float _16841 = 0.5f - _16592;
                                                    precise float _16842 = _16839 + float(int(_16755));
                                                    precise float _16844 = _16841 + float(int(_16606));
                                                    precise float _16845 = 0.5f - _16578;
                                                    precise float _16846 = _16842 * _16842;
                                                    bool _16847 = _16842 == 0.0f;
                                                    precise float _16849 = _16845 + float(int(_16682));
                                                    float _16852 = rsqrt(mad(_16849, _16849, mad(_16844, _16844, _16847 ? 0.0f : _16846)));
                                                    precise float _16853 = _16852 * _16842;
                                                    bool _16854 = _16852 == 0.0f;
                                                    float _16856 = (_16854 || _16847) ? 0.0f : _16853;
                                                    precise float _16857 = _16852 * _16844;
                                                    precise float _16861 = _16852 * _16849;
                                                    precise float _16865 = (-0.0f) - _868;
                                                    precise float _16866 = _16865 * _16856;
                                                    precise float _16871 = (-0.0f) - _864;
                                                    precise float _16873 = (-0.0f) - _872;
                                                    float _16875 = clamp(mad((_16854 || (_16849 == 0.0f)) ? 0.0f : _16861, _16873, mad(_16871, (_16854 || (_16844 == 0.0f)) ? 0.0f : _16857, ((_16865 == 0.0f) || (_16856 == 0.0f)) ? 0.0f : _16866)), 0.0f, 1.0f);
                                                    uint _18174;
                                                    uint _18175;
                                                    uint _18176;
                                                    if (0.0f < _16875)
                                                    {
                                                        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_16567 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_16682 + (((_16529 * _16570) * _16529) * _16539)) + (_16539 * _16755)) + ((_16539 * _16606) * _16529)), 134217727u)] = _16560.xxxx;
                                                        _18174 = _16561;
                                                        _18175 = _16561;
                                                        _18176 = _16561;
                                                    }
                                                    else
                                                    {
                                                        _18174 = _16682;
                                                        _18175 = _16755;
                                                        _18176 = asuint(_16875);
                                                    }
                                                    _16599 = _18174;
                                                    _16601 = _18175;
                                                    _16603 = _18176;
                                                }
                                                uint _16597 = (_16828 + 1u) + 1u;
                                                uint _16595 = _16594 + 1u;
                                                if ((_16597 == 8u) || (_16595 >= 4096u))
                                                {
                                                    break;
                                                }
                                                else
                                                {
                                                    _16594 = _16595;
                                                    _16596 = _16597;
                                                    _16598 = _16599;
                                                    _16600 = _16601;
                                                    _16602 = _16603;
                                                    continue;
                                                }
                                            }
                                            _18165 = _16581;
                                            _18168 = _16370;
                                            _18171 = _10870;
                                        }
                                        _18166 = _18165;
                                        _18169 = _18168;
                                        _18172 = _18171;
                                        _18866 = true;
                                    }
                                    else
                                    {
                                        _18166 = _738;
                                        _18169 = _738;
                                        _18172 = _738;
                                        _18866 = false;
                                    }
                                    _18167 = _18166;
                                    _18170 = _18169;
                                    _18173 = _18172;
                                    _18846 = _18845;
                                    _18867 = _18866;
                                }
                                else
                                {
                                    _18167 = _738;
                                    _18170 = _738;
                                    _18173 = _738;
                                    _18846 = _18844;
                                    _18867 = false;
                                }
                                _17035 = _18167;
                                _17036 = _18170;
                                _17037 = _18173;
                                _18847 = _18846;
                                _18136 = _18867;
                            }
                            uint _18141;
                            uint _18147;
                            uint _18153;
                            uint _18159;
                            if (_18136)
                            {
                                float _17040 = asfloat(_10869);
                                precise float _17041 = 2047.0f * _17040;
                                float _17045 = asfloat(_10864);
                                precise float _17046 = 2047.0f * _17045;
                                uint _17137 = (_136 << 1u) + _136;
                                uint _17149 = min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                                heap_RWBuffer_float4(_17149)[min(_17137, 134217727u)] = asfloat((((_10860 << 27u) | ((0u != _13349) ? 32768u : 0u)) | (uint((_17045 == 0.0f) ? 0.0f : _17046) << 16u)) | (32767u & ((_17035 & 4294901760u) | (uint(asuint16(float16_t(asfloat(_17036)))) & 65535u)))).xxxx;
                                heap_RWBuffer_float4(_17149)[min((1u + _17137), 134217727u)] = asfloat(((130048u & (_10871 << 10u)) | (_10863 << 17u)) | (1023u & _10862)).xxxx;
                                heap_RWBuffer_float4(_17149)[min((2u + _17137), 134217727u)] = asfloat(((((((0u != _15721) ? 268435456u : 0u) | ((0u != _10868) ? 1073741824u : 0u)) | ((0u != _17037) ? 2147483648u : 0u)) | uint((_17040 == 0.0f) ? 0.0f : _17041)) | (268433408u & (_10866 << 11u))) | ((0u != _10865) ? 536870912u : 0u)).xxxx;
                                heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 320u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[_139] = asfloat(_10861).xxxx;
                                _18141 = _13368 ? ((_200 ? false : (_202 ? false : (_10908 ? false : (_10909 ? false : (4290772992u > _13399))))) ? _13371 : 65535u) : _13364;
                                _18147 = _13349;
                                _18153 = _15721;
                                _18159 = _17037;
                            }
                            else
                            {
                                _18141 = _738;
                                _18147 = _738;
                                _18153 = _738;
                                _18159 = _738;
                            }
                            _18142 = _18141;
                            _18148 = _18147;
                            _18154 = _18153;
                            _18160 = _18159;
                            _18848 = _18847;
                        }
                        else
                        {
                            _18142 = _738;
                            _18148 = _738;
                            _18154 = _738;
                            _18160 = _738;
                            _18848 = _18843;
                        }
                        _18143 = _18142;
                        _18149 = _18148;
                        _18155 = _18154;
                        _18161 = _18160;
                        _18849 = _18848;
                    }
                    else
                    {
                        _18143 = _738;
                        _18149 = _738;
                        _18155 = _738;
                        _18161 = _738;
                        _18849 = _18841;
                    }
                    _18144 = _18143;
                    _18150 = _18149;
                    _18156 = _18155;
                    _18162 = _18161;
                    _18850 = _18849;
                }
                else
                {
                    _18144 = _738;
                    _18150 = _738;
                    _18156 = _738;
                    _18162 = _738;
                    _18850 = _18839;
                }
                _18145 = _18144;
                _18151 = _18150;
                _18157 = _18156;
                _18163 = _18162;
                _18851 = _18850;
            }
            else
            {
                _18145 = _738;
                _18151 = _738;
                _18157 = _738;
                _18163 = _738;
                _18851 = _18831;
            }
            _18146 = _18145;
            _18152 = _18151;
            _18158 = _18157;
            _18164 = _18163;
            _18112 = _18851;
        }
        else
        {
            _18146 = _738;
            _18152 = _738;
            _18158 = _738;
            _18164 = _738;
            _18112 = _18827;
        }
        if (_18112)
        {
            return;
        }
        _17239 = _18146;
        _17240 = _18152;
        _17241 = _18158;
        _17242 = _18164;
    }
    bool _17243 = 65535u != _17239;
    if (_17243)
    {
        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min((_17243 ? ((_65 << 7u) + _81) : _81), 134217727u)] = float4(asfloat(_17239), asfloat(_17243 ? _17239 : _17240), asfloat(_17243 ? _17239 : _17241), asfloat(_17243 ? _17239 : _17242));
    }
    uint _17271 = _108 + (_101 >> 5u);
    _50[_17271] = WaveActiveBallot(true).x;
    GroupMemoryBarrierWithGroupSync();
    uint _17273 = _108 + 1u;
    GroupMemoryBarrierWithGroupSync();
    uint _17280 = min((((_87 + 192u) >> 5u) << 2u), 2147483584u);
    uint _17284;
    uint _17281 = 0u;
    uint _17283 = 1u;
    bool _17285;
    for (;;)
    {
        _17285 = 0u != _17283;
        uint _17286 = WaveReadLaneFirst(_17239);
        uint4 _17287 = WaveActiveBallot(_17285);
        uint _17288 = _17287.x;
        uint _17289 = _17287.y;
        bool _17293 = _17288 != 0u;
        bool _17295 = _17293 || (_17289 != 0u);
        uint _17299 = WaveReadLaneAt(_17239, _17295 ? (_17293 ? firstbitlow(_17288) : (firstbitlow(_17289) + 32u)) : WaveGetLaneIndex());
        _50[_17271] = uint(_17295);
        GroupMemoryBarrierWithGroupSync();
        uint _17302 = _50[_108];
        uint _17303 = _50[_17273];
        GroupMemoryBarrierWithGroupSync();
        _50[_17271] = _17295 ? _17299 : _17286;
        GroupMemoryBarrierWithGroupSync();
        uint _17304 = _50[_108];
        uint _17305 = _50[_17273];
        GroupMemoryBarrierWithGroupSync();
        uint _17309 = (_17302 != 0u) ? _17304 : ((_17303 != 0u) ? _17305 : _17304);
        bool _17310 = _17309 == _17239;
        bool _17312 = _17285 && (_17243 && _17310);
        _50[_17271] = WaveActiveSum(uint(_17312));
        GroupMemoryBarrierWithGroupSync();
        uint _17315 = _50[_108];
        uint _17316 = _50[_17273];
        GroupMemoryBarrierWithGroupSync();
        uint _17317 = _17315 + _17316;
        _50[_17271] = WaveActiveBallot(_17312).x;
        GroupMemoryBarrierWithGroupSync();
        uint _17327 = _50[_108];
        uint _17328 = _50[_17273];
        GroupMemoryBarrierWithGroupSync();
        uint _17330 = firstbitlow(_17328);
        uint _17338 = (_101 < 32u) ? 0u : (_101 - 32u);
        uint _17346 = _17312 ? (countbits((_17338 >= 32u) ? 4294967295u : ((1u << (_17338 & 31u)) - 1u)) + (_17312 ? countbits((_101 >= 32u) ? 4294967295u : ((1u << (_101 & 31u)) - 1u)) : 0u)) : 0u;
        uint _17375;
        if (_17285 ? (_17243 ? (_17310 ? (!(((_17327 != 0u) ? firstbitlow(_17327) : ((_17328 == 0u) ? _17330 : (_17330 + 32u))) == _17346)) : true) : true) : true)
        {
            _17375 = _17346;
        }
        else
        {
            uint _17352 = _17309 * 4u;
            uint _17357 = asuint(asfloat(table_lists.Load<uint>((_17280 >> 2u) * 4 + 0)));
            uint _17365 = asuint(asfloat(view_shifts.Load<uint>((min((min(_17357, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _17366 = _17352 + _17365;
            uint _17374;
            heap_RWByteAddressBuffer(min(_17357, NULL_SLOT)).InterlockedAdd((min(((_17366 < _17365) ? _17352 : _17366), 2147483584u) >> 2u) * 4 + 0, _17317, _17374);
            _17375 = _17317;
        }
        _17284 = _17285 ? (1u ^ (_17285 ? uint(_17285 && _17310) : _17375)) : _17375;
        _50[_17271] = WaveActiveBallot(0u != _17284).x;
        GroupMemoryBarrierWithGroupSync();
        uint _17383 = _50[_108];
        uint _17384 = _50[_17273];
        GroupMemoryBarrierWithGroupSync();
        uint _17282 = _17281 + 1u;
        if (((countbits(_17383) + countbits(_17384)) != 0u) && (_17282 < 4096u))
        {
            _17281 = _17282;
            _17283 = _17284;
            continue;
        }
        else
        {
            break;
        }
    }
}

[WaveSize(32)]
[numthreads(64, 1, 1)]
void main(SPIRV_Cross_Input stage_input)
{
    gl_WorkGroupID = stage_input.gl_WorkGroupID;
    comp_main();
}
