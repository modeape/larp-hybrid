// 17829ac71aab4e8d, compute: CS_RTDistantShadowTraceTemporalUpsample4X32_Tiled. For one pixel of
// each 2 x 2 of a tile, a ray from the pixel's position, moved off the surface and 4096 back along
// a uniform direction L, traced along L through one structure and, where it has no hit there,
// through a second.
//
// The layer's translation of the console program (its DXIL decompiled), with its
// bindings restored as the translation makes them (README "Bindings": heap views through
// ResourceDescriptorHeap typed as the translation's handles, at the slots the translation reads
// from the table lists, t252 space1; user data b0 space0 16 dwords, [WaveSize(32)]
// [numthreads(32, 1, 1)]) and these changes, each marked where it is:
// - the two walks of the console's ray-tracing structures (site 1 console 0x970-0x17D8, site 2
//   0x1A98-0x28F0) and the root load before each (header +48, 0x88C, 0x1A28) are host ray queries
//   of structure views 0 and 1, t248 and t249 space1 (17829ac71aab4e8d.compute.views);
// - each walk's candidate body (the record test and the projected alpha test) is kept inside its
//   query's Proceed() loop and commits there; its reads of the candidate's instance and triangle
//   are the query's candidate values, its two wave reads take the lane's own value and its
//   texture descriptor is indexed per lane (NonUniformResourceIndex), since on the host the lanes
//   in a body can be at different instances, where the console's walk had them all at one;
// - the reads after site 1 through the committed instance and triangle are the query's committed
//   values;
// - each candidate loop stops where its walk stops: the walk counts its passes per lane and ends a
//   lane with nothing committed when !(0xFFFF > count), a literal (site 1 v31 0x16FC, site 2 v30
//   0x281C); the loop counts its candidates and stops (Abort) at the same test. Neither X reads the
//   count (it is written there before any read), so a capped lane is a miss to the code after.
//   A pass of the console's walk is a node visit and a pass of the candidate loop is a candidate,
//   and a ray has at most as many candidates as node visits: so the host's stop never ends a ray
//   the console would not have ended, and it may let one go on that the console would have ended.
// - the title memory by address (t254, u253) and the group-shared memory, which only the walks
//   read and wrote, are not bound or declared.
// The rest is the translation as it came: every name is a number of the decompile.

#include "view_heap_layout.hlsli"

static uint _11989;
static bool _12032;

struct BindlessCBV_1_1_1
{
    float4 _m0[4096];
};

ByteAddressBuffer _39 : register(t252, space1);
// A table's constant view, by its dword of the table's list (t252): with the top bit set its constants lie in
// the heap view (the raw view of the title's graphics heap as the card reads it in place, at the view heap
// slot after the null slot that ends the title's slots) at the offset in its low 28 bits times 16; otherwise
// the dword is the slot of a raw view that begins at them. Row `row` of them (16 bytes).
float4 table_cbv(uint e, uint row)
{
    bool placed = (e >> 31u) != 0u;
    ByteAddressBuffer b = ResourceDescriptorHeap[min(placed ? HEAP_VIEW_SLOT : e, NULL_SLOT)];
    return asfloat(b.Load4((placed ? (e << 4u) : 0u) + (row << 4u)));
}
RWBuffer<float4> heap_rwbuf(uint i) { RWBuffer<float4> r = ResourceDescriptorHeap[i]; return r; }
RWTexture2D<float4> heap_rwtex2d(uint i) { RWTexture2D<float4> r = ResourceDescriptorHeap[i]; return r; }
// The host top levels of structure views 0 and 1 (17829ac71aab4e8d.compute.views: table slot 1
// +0x60, site 1; table slot 1 +0x20, site 2).
RaytracingAccelerationStructure scene0 : register(t248, space1);
RaytracingAccelerationStructure scene1 : register(t249, space1);

// The bytes (0, 4, 8 or 12) by which the raw view at each host view heap slot begins before the
// console's view (larp_shader::emit::SLOT_SHIFTS, t253 space1): added to every byte offset through a
// view from the heap, except where the sum passes 2^32, as the translation does.
ByteAddressBuffer view_shifts : register(t253, space1);
uint shifted(uint slot, uint off) { uint s = view_shifts.Load<uint>(min(slot, 2097151u) * 4); uint b = off + s; return b < s ? off : b; }
ByteAddressBuffer heap_srv_raw(uint i) { ByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
Texture2D<float4> heap_tex2d(uint i) { Texture2D<float4> r = ResourceDescriptorHeap[i]; return r; }

cbuffer _50_52 : register(b0, space0)
{
    float4 _52_m0[4] : packoffset(c0);
};

SamplerState _55 : register(s0, space0);
SamplerState _56 : register(s1, space0);

static uint3 gl_WorkGroupID;
static uint gl_LocalInvocationIndex;
struct SPIRV_Cross_Input
{
    uint3 gl_WorkGroupID : SV_GroupID;
    uint gl_LocalInvocationIndex : SV_GroupIndex;
};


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
    uint4 _73 = asuint(_52_m0[1u]);
    uint _78 = WaveReadLaneFirst(gl_LocalInvocationIndex);
    uint _84 = (_78 & 4294967264u) + WaveGetLaneIndex();
    uint _89 = _73.y;
    uint _91 = (((_84 / 8u) % 4u) << 3u) + (_84 % 8u);
    uint _99 = min((((_89 + 64u) >> 5u) << 2u), 2147483584u);
    uint _107 = min(asuint(asfloat(_39.Load<uint>((_99 >> 2u) * 4 + 0))), NULL_SLOT);
    uint _111 = _91 >> 2u;
    uint _117 = ((gl_WorkGroupID.x + _73.w) << 1u) | ((_111 >> 2u) & 1u);
    uint _137 = (asuint(table_cbv(asuint(asfloat(_39.Load<uint>((min((((_89 + 352u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), 0u)).x & 31u) << 3u;
    uint _147 = _73.x;
    uint4 _150 = asuint(_52_m0[2u]);
    uint _151 = _150.x;
    uint _153 = _150.z;
    uint _154 = _150.w;
    if (asuint(asfloat(heap_srv_raw(_107).Load<uint>(shifted(_107, (min((_137 | 4u), 2147483584u) >> 2u) * 4 + 0)))) > _117)
    {
        uint _164 = min(asuint(asfloat(_39.Load<uint>((_99 >> 2u) * 4 + 0))), NULL_SLOT);
        uint _176 = min((((_89 + 128u) >> 5u) << 2u), 2147483584u);
        uint _182 = min(asuint(asfloat(_39.Load<uint>((_176 >> 2u) * 4 + 0))), NULL_SLOT);
        uint _206 = min(68u, 2147483584u);
        float _211 = asfloat(heap_srv_raw(_182).Load<uint>(shifted(_182, (_206 >> 2u) * 4 + 0)));
        uint _212 = min(72u, 2147483584u);
        float _217 = asfloat(heap_srv_raw(_182).Load<uint>(shifted(_182, (_212 >> 2u) * 4 + 0)));
        uint _218 = min(76u, 2147483584u);
        float _223 = asfloat(heap_srv_raw(_182).Load<uint>(shifted(_182, (_218 >> 2u) * 4 + 0)));
        uint _224 = min(80u, 2147483584u);
        float _229 = asfloat(heap_srv_raw(_182).Load<uint>(shifted(_182, (_224 >> 2u) * 4 + 0)));
        float4 _232 = heap_rwbuf(min(asuint(asfloat(_39.Load<uint>((min((((_147 + 1920u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min((asuint(asfloat(heap_srv_raw(_164).Load<uint>(shifted(_164, (min(_137, 2147483584u) >> 2u) * 4 + 0)))) + _117), 134217727u)].xxxx;
        uint _234 = asuint(_232.x);
        uint _240 = ((_234 & 255u) << 4u) | (12u & (((_91 & 1u) | (6u & _111)) << 2u));
        uint _242 = (((_234 >> 8u) & 255u) << 4u) | (12u & (_91 << 1u));
        float _243 = float(_240);
        uint _244 = asuint(_243);
        float _245 = float(_242);
        uint _246 = asuint(_245);
        bool _247 = _211 > _243;
        bool _248 = _217 > _245;
        if (!(_247 ? (!_248) : true))
        {
            uint _256 = min((((_147 + 2240u) >> 5u) << 2u), 2147483584u);
            uint4 _267 = asuint(table_cbv(asuint(asfloat(_39.Load<uint>((_256 >> 2u) * 4 + 0))), 13u));
            uint _268 = _267.w;
            uint _270 = _268 >> 2u;
            uint _271 = _270 & 1u;
            uint _272 = (_268 + 1u) & 2u;
            uint _275 = (_268 << 1u) & 2u;
            uint _276 = _272 | _242;
            uint _278 = _275 | (_271 | _240);
            uint _280 = ((_270 + 1u) >> 1u) & 1u;
            uint _281 = _280 | _276;
            float _282 = float(_278);
            float _283 = float(_281);
            precise float _284 = 0.5f + _282;
            precise float _287 = 0.5f + _283;
            precise float _289 = _223 * _284;
            uint _290 = asuint(_289);
            precise float _291 = _229 * _287;
            uint _292 = asuint(_291);
            if (!((_211 <= _282) || ((_217 <= _283) || ((0.0f > _289) || (0.0f > _291)))))
            {
                uint _303 = min((((_89 + 224u) >> 5u) << 2u), 2147483584u);
                uint _309 = min(asuint(asfloat(_39.Load<uint>((_303 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _313 = 4094u & _278;
                uint _315 = 1u | _278;
                uint _316 = 1u | _276;
                uint _321 = min((((_147 + 320u) >> 5u) << 2u), 2147483584u);
                uint _327 = min(asuint(asfloat(_39.Load<uint>((_321 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _333 = min((((_147 + 800u) >> 5u) << 2u), 2147483584u);
                uint _334 = _234 >> 16u;
                float4 _338 = heap_tex2d(_309).Load(int3(uint2(_313, _276), 0u));
                float _341 = _338.x;
                uint _342 = asuint(_341);
                float4 _343 = heap_tex2d(_309).Load(int3(uint2(_315, _276), 0u));
                float _345 = _343.x;
                uint _346 = asuint(_345);
                float4 _347 = heap_tex2d(_309).Load(int3(uint2(_313, _316), 0u));
                float _349 = _347.x;
                uint _350 = asuint(_349);
                float4 _351 = heap_tex2d(_309).Load(int3(uint2(_315, _316), 0u));
                float _353 = _351.x;
                uint _354 = asuint(_353);
                uint _361 = asuint(asfloat(heap_srv_raw(_327).Load<uint>(shifted(_327, (min(1520u, 2147483584u) >> 2u) * 4 + 0))));
                uint _374 = 6u & _334;
                uint _381 = (_247 && (_248 && (8192u == (8196u & _334)))) ? 1014350479u : 1020054733u;
                bool _387 = 1u == (1u & (_361 ^ ((_276 ^ _278) >> 1u)));
                uint _388 = _240 >> 1u;
                uint _391 = (_247 && (_248 && _387)) ? 4286578687u : 2139095039u;
                uint _394 = _242 >> 1u;
                uint _398 = (_247 && (_248 && (0.0f == _341))) ? _391 : _342;
                uint _402 = (_247 && (_248 && (0.0f == _345))) ? _391 : _346;
                bool _403 = 6u == _374;
                float _404 = asfloat(_402);
                float _405 = asfloat(_398);
                bool _406 = _404 > _405;
                bool _411 = _387 ? (!_406) : true;
                bool _413 = _387 ? false : (_404 < _405);
                uint _417 = _411 ? (_413 ? _402 : _398) : _402;
                uint _419 = _275 >> 1u;
                bool _420 = _419 != 0u;
                uint _421 = _272 >> 1u;
                bool _422 = _421 != 0u;
                uint _423 = (_280 << 1u) | _271;
                uint _426 = (_247 && (_248 && (0.0f == _349))) ? _391 : _350;
                float _427 = asfloat(_426);
                float _428 = asfloat(_417);
                bool _429 = _427 > _428;
                bool _433 = _387 ? false : (_427 < _428);
                uint _438 = (_387 ? (!_429) : true) ? (_433 ? _426 : _417) : _426;
                uint _442 = (_247 && (_248 && (0.0f == _353))) ? _391 : _354;
                float _443 = asfloat(_442);
                float _444 = asfloat(_438);
                bool _445 = _443 > _444;
                bool _449 = _387 ? false : (_443 < _444);
                uint _450 = _449 ? 3u : ((_387 && _445) ? 3u : (_433 ? 2u : ((_387 && _429) ? 2u : (_413 ? 1u : (_411 ? 0u : ((_387 && _406) ? 1u : _374))))));
                uint _518;
                uint _519;
                uint _520;
                uint _521;
                uint _522;
                if (_423 != _450)
                {
                    precise float _459 = 1.0f / abs(asfloat((_387 ? (!_445) : true) ? (_449 ? _442 : _438) : _442));
                    precise float _474 = (-0.0f) - abs(asfloat((_247 && (_248 && (_423 == 3u))) ? _354 : ((_247 && (_248 && (_423 == 2u))) ? _350 : ((_247 && (_248 && (_423 == 1u))) ? _346 : _342))));
                    bool _479 = abs(mad(_474, _459, 1.0f)) >= asfloat(_381);
                    uint _484 = _479 ? ((_450 & 1u) | _313) : _278;
                    uint _487 = _479 ? ((_479 ? (_450 >> 1u) : _290) | _276) : _281;
                    precise float _495 = 0.5f + asfloat(_479 ? asuint(float(_484)) : _290);
                    precise float _499 = 0.5f + asfloat(_479 ? asuint(float(_487)) : _292);
                    float _502 = asfloat(_479 ? asuint(_495) : _290);
                    precise float _503 = _223 * _502;
                    float _510 = asfloat(_479 ? asuint(_499) : _292);
                    precise float _511 = _229 * _510;
                    _518 = _479 ? asuint(((_223 == 0.0f) || (_502 == 0.0f)) ? 0.0f : _503) : _290;
                    _519 = _484;
                    _520 = _487;
                    _521 = _479 ? asuint(((_229 == 0.0f) || (_510 == 0.0f)) ? 0.0f : _511) : _292;
                    _522 = _479 ? _450 : _423;
                }
                else
                {
                    _518 = _290;
                    _519 = _278;
                    _520 = _281;
                    _521 = _292;
                    _522 = _423;
                }
                float4 _531 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_147 + 1664u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_519, _520), 0u));
                float _533 = _531.y;
                float _534 = _531.z;
                float _535 = _531.w;
                uint _547 = asuint(heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_333 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_519, _520), 0u)).y);
                uint _554 = min(asuint(asfloat(_39.Load<uint>((_176 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _556 = min(8u, 2147483584u);
                float _560 = asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_556 >> 2u) * 4 + 0)));
                uint _561 = min(12u, 2147483584u);
                uint _566 = min(16u, 2147483584u);
                uint _571 = min(20u, 2147483584u);
                uint _577 = min(24u, 2147483584u);
                uint _583 = min(28u, 2147483584u);
                uint _589 = min(32u, 2147483584u);
                uint _595 = min(36u, 2147483584u);
                uint _605 = min((((_89 + 384u) >> 5u) << 2u), 2147483584u);
                uint _611 = asuint(asfloat(_39.Load<uint>((_605 >> 2u) * 4 + 0)));
                uint4 _615 = asuint(table_cbv(_611, 0u));
                uint _618 = _615.z;
                uint4 _621 = asuint(table_cbv(_611, 1u));
                uint _624 = _621.z;
                uint _625 = min(40u, 2147483584u);
                uint _631 = min(44u, 2147483584u);
                uint _637 = min(48u, 2147483584u);
                uint4 _645 = asuint(table_cbv(_611, 2u));
                uint _648 = _645.z;
                float _654 = mad(asfloat(_521), -2.0f, 1.0f);
                float _657 = mad(asfloat(_518), 2.0f, -1.0f);
                precise float _669 = asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_561 >> 2u) * 4 + 0))) + 1.0f;
                precise float _671 = _669 - asfloat((_247 && (_248 && (3u == _522))) ? _354 : ((_247 && (_248 && (2u == _522))) ? _350 : ((_247 && (_248 && (1u == _522))) ? _346 : _342)));
                precise float _673 = 1.0f / _671;
                float _674 = mad(asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_566 >> 2u) * 4 + 0))), _657, mad(asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_571 >> 2u) * 4 + 0))), _654, asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_577 >> 2u) * 4 + 0)))));
                precise float _675 = 255.0f * _533;
                precise float _679 = 255.0f * _534;
                precise float _682 = 255.0f * _535;
                uint _685 = 7u & _547;
                uint _687 = 3u & _547;
                uint _693 = (uint((_534 == 0.0f) ? 0.0f : _679) << 8u) | uint((_533 == 0.0f) ? 0.0f : _675);
                float _702 = mad(0.0004884005174972116947174072265625f, float(4095u & _693), -1.0f);
                float _704 = mad(0.0004884005174972116947174072265625f, float((((uint((_535 == 0.0f) ? 0.0f : _682) << 16u) | _693) >> 12u) & 4095u), -1.0f);
                precise float _706 = 1.0f - abs(_702);
                precise float _709 = _706 - abs(_704);
                precise float _710 = (-0.0f) - _709;
                float _717 = clamp(((asuint(_710) & 2147483647u) == 0u) ? _710 : max(_710, _710), 0.0f, 1.0f);
                precise float _720 = (-0.0f) - _717;
                precise float _723 = ((_247 && (_248 && (0.0f <= _704))) ? _720 : _717) + _704;
                precise float _728 = _723 * _723;
                bool _729 = _723 == 0.0f;
                precise float _731 = ((_247 && (_248 && (0.0f <= _702))) ? _720 : _717) + _702;
                precise float _738 = _560 * _673;
                float _742 = ((_560 == 0.0f) || (_673 == 0.0f)) ? 0.0f : _738;
                float _744 = mad(asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_583 >> 2u) * 4 + 0))), _657, mad(asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_589 >> 2u) * 4 + 0))), _654, asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_595 >> 2u) * 4 + 0)))));
                float _745 = rsqrt(mad(_709, _709, mad(_731, _731, _729 ? 0.0f : _728)));
                precise float _750 = (-0.0f) - _742;
                float _751 = (_247 && (_248 && ((2u == _685) || ((1u == _687) || (1u == (1u & (_547 >> 6u))))))) ? _750 : _742;
                uint _752 = asuint(_751);
                float _753 = mad(asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_625 >> 2u) * 4 + 0))), _657, mad(_654, asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_631 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_554).Load<uint>(shifted(_554, (_637 >> 2u) * 4 + 0)))));
                float _755 = abs(_751);
                precise float _756 = _755 * _674;
                bool _757 = _755 == 0.0f;
                float _760 = (_757 || (_674 == 0.0f)) ? 0.0f : _756;
                precise float _761 = _755 * _744;
                bool _762 = _744 == 0.0f;
                float _764 = (_757 || _762) ? 0.0f : _761;
                precise float _765 = _755 * _753;
                float _768 = (_757 || (_753 == 0.0f)) ? 0.0f : _765;
                precise float _769 = _731 * _745;
                bool _771 = _745 == 0.0f;
                float _773 = ((_731 == 0.0f) || _771) ? 0.0f : _769;
                precise float _775 = _723 * _745;
                float _777 = (_729 || _771) ? 0.0f : _775;
                precise float _779 = _745 * _709;
                float _782 = (_771 || (_709 == 0.0f)) ? 0.0f : _779;
                uint _783 = asuint(_782);
                uint _919;
                if (_403)
                {
                    uint _789 = asuint(asfloat(_39.Load<uint>((_605 >> 2u) * 4 + 0)));
                    uint4 _793 = asuint(table_cbv(_789, 13u));
                    uint4 _799 = asuint(table_cbv(_789, 14u));
                    uint4 _805 = asuint(table_cbv(_789, 15u));
                    uint4 _811 = asuint(table_cbv(_789, 9u));
                    uint4 _817 = asuint(table_cbv(_789, 10u));
                    uint4 _823 = asuint(table_cbv(_789, 11u));
                    float _826 = asfloat(_615.x);
                    precise float _827 = _826 * _760;
                    bool _829 = _760 == 0.0f;
                    float _832 = asfloat(_615.y);
                    precise float _833 = _832 * _760;
                    float _842 = mad(asfloat(_645.x), _768, mad(asfloat(_621.x), _764, ((_826 == 0.0f) || _829) ? 0.0f : _827));
                    float _844 = mad(asfloat(_645.y), _768, mad(asfloat(_621.y), _764, ((_832 == 0.0f) || _829) ? 0.0f : _833));
                    float _863 = abs(mad(asfloat(_811.x), _842, asfloat(_793.x)));
                    float _864 = abs(mad(asfloat(_811.y), _844, asfloat(_793.y)));
                    uint _866 = asuint(_863);
                    uint _867 = asuint(_864);
                    float _873 = (((_866 | _867) & 2147483647u) == 0u) ? asfloat(_866 & _867) : max(_863, _864);
                    float _875 = abs(mad(asfloat(_823.x), _842, asfloat(_805.x)));
                    float _876 = abs(mad(asfloat(_823.y), _844, asfloat(_805.y)));
                    uint _878 = asuint(_875);
                    uint _879 = asuint(_876);
                    float _885 = (((_878 | _879) & 2147483647u) == 0u) ? asfloat(_878 & _879) : max(_875, _876);
                    float _887 = abs(mad(asfloat(_817.x), _842, asfloat(_799.x)));
                    float _888 = abs(mad(asfloat(_817.y), _844, asfloat(_799.y)));
                    uint _890 = asuint(_887);
                    uint _891 = asuint(_888);
                    float _897 = (((_890 | _891) & 2147483647u) == 0u) ? asfloat(_890 & _891) : max(_887, _888);
                    uint _900 = asuint(_873) | asuint(_897);
                    float _904 = ((_900 & 2147483647u) == 0u) ? asfloat(_900) : min(_873, _897);
                    uint _907 = asuint(_904) | asuint(_885);
                    _919 = uint(_247 && (_248 && ((-1.0f) < mad(((_907 & 2147483647u) == 0u) ? asfloat(_907) : min(_904, _885), 16.666667938232421875f, -7.0f))));
                }
                else
                {
                    _919 = ((_334 & 65535u) >> 2u) & 1u;
                }
                float4 _928 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_147 + 960u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_519, _520), 0u));
                float _930 = _928.w;
                float _942 = asfloat(2147483647u & _752);
                precise float _943 = 8.0f * _942;
                float _946 = (_942 == 0.0f) ? 0.0f : _943;
                bool _949 = 1u < (4294967293u + _685);
                float _950 = asfloat(asuint(table_cbv(asuint(asfloat(_39.Load<uint>((_256 >> 2u) * 4 + 0))), 13u)).x);
                precise float _951 = _950 * _946;
                float _955 = ((_950 == 0.0f) || (_946 == 0.0f)) ? 0.0f : _951;
                uint _956 = asuint(_955);
                bool _957 = 1u != _687;
                float _966 = (((953267991u | _956) & 2147483647u) == 0u) ? asfloat(953267991u & _956) : max(9.9999997473787516355514526367188e-05f, _955);
                precise float _967 = 255.0f * _930;
                bool _972 = 5u == (31u & uint((_930 == 0.0f) ? 0.0f : _967));
                bool _974 = _949 && (_957 && _972);
                float _975 = asfloat(_624);
                precise float _976 = (-0.0f) - _975;
                precise float _977 = _976 * _777;
                bool _979 = _777 == 0.0f;
                float _984 = asfloat(_618);
                precise float _985 = (-0.0f) - _984;
                float _990 = asfloat(_648);
                precise float _991 = (-0.0f) - _990;
                bool _1002 = _247 && (_248 && (_949 && (_957 && (_972 && (0.0f > asfloat(_974 ? asuint(mad(_991, _782, asfloat(_974 ? asuint(mad(_985, _773, asfloat(_974 ? asuint(((_976 == 0.0f) || _979) ? 0.0f : _977) : _783))) : _783))) : _783))))));
                precise float _1003 = (-0.0f) - _773;
                precise float _1007 = (-0.0f) - _777;
                precise float _1011 = (-0.0f) - _782;
                uint _1014 = _974 ? asuint(_1002 ? _1011 : _782) : _783;
                bool _1015 = 0u != _919;
                uint _7882;
                uint _7883;
                uint _7884;
                if (_403 ? false : (!_1015))
                {
                    _7882 = 1065353216u;
                    _7883 = _1014;
                    _7884 = 1u;
                }
                else
                {
                    uint _1022 = min((((_147 + 256u) >> 5u) << 2u), 2147483584u);
                    float _1023 = asfloat(_974 ? asuint(_1002 ? _1007 : _777) : asuint(_777));
                    precise float _1024 = _975 * _1023;
                    bool _1025 = _975 == 0.0f;
                    bool _1029 = _403 || _1015;
                    float _1035 = asfloat(_974 ? asuint(_1002 ? _1003 : _773) : asuint(_773));
                    float _1037 = asfloat(_1014);
                    float _1039 = abs(mad(_990, _1037, mad(_984, _1035, (_1025 || (_1023 == 0.0f)) ? 0.0f : _1024)));
                    uint _1042 = asuint(_1039);
                    uint _1050 = _150.y & 65535u;
                    precise float _1060 = 1.0f / ((((1036831949u | _1042) & 2147483647u) == 0u) ? asfloat(1036831949u & _1042) : max(0.100000001490116119384765625f, _1039));
                    precise float _1062 = (-140.0f) + _942;
                    precise float _1064 = 0.20000000298023223876953125f * _1060;
                    precise float _1073 = 0.01666666753590106964111328125f * _1062;
                    float _1077 = clamp((_1062 == 0.0f) ? 0.0f : _1073, 0.0f, 1.0f);
                    precise float _1079 = 0.25f * _966;
                    float _1082 = (_966 == 0.0f) ? 0.0f : _1079;
                    uint _1122 = 1u; // the root (header +48, console 0x88C): constant 1
                    precise float _1124 = _1077 * _1077;
                    float _1126 = (_1077 == 0.0f) ? 0.0f : _1124;
                    precise float _1127 = (-2.0f) * _1077;
                    precise float _1128 = _1127 + 3.0f;
                    uint _1130 = asuint(_1128);
                    precise float _1134 = (-5.0f) * _1126;
                    uint _1145 = countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u));
                    float _1146 = mad(-4096.0f, _984, mad(_1082, _1035, _760));
                    uint _1148 = asuint(_1146);
                    float _1149 = mad(-4096.0f, _975, mad(_1082, _1023, _764));
                    float _1150 = mad(-4096.0f, _990, mad(_1082, _1037, _768));
                    precise float _1153 = mad(0.25f, _966, (_1060 == 0.0f) ? 0.0f : _1064) + mad((_1126 == 0.0f) ? 0.0f : _1134, _1128, 8.5f);
                    uint _1154 = asuint(_1153);
                    bool _1155 = int(_1122) > int(0u);
                    bool _1159 = _247 && (_248 && (_403 ? _1155 : (_1015 && _1155)));
                    uint4 _1160 = WaveActiveBallot(_1159);
                    uint _1161 = _1160.x;
                    bool _1162 = !_1155;
                    uint rq1_contribution = 0u;
                    uint rq1_geometry = 0u;
                    uint _4359;
                    uint _4360;
                    bool _11919;
                    bool _12155;
                    if (_403 ? _1162 : (_1015 ? _1162 : true))
                    {
                        _4359 = 0u;
                        _4360 = 0u;
                        _12155 = false;
                        _11919 = true;
                    }
                    else
                    {
                        // Site 1 (console E 0x970, X 0x17D8):
                        // the walk of structure view 0 (table slot 1 +0x60) as a host ray query.
                        // Ray as the walk's node tests take it: origin v19 v20 v21, direction L =
                        // (v17, v18, v22) = slot 1 +0x180 CB +0x8, +0x18, +0x28; t min v25 (the
                        // walk takes t >= v25, 0x1380), t max v30 = 4096 - v25 (t < v30, 0x1388).
                        // Flags 0x14: ACCEPT_FIRST_HIT_AND_END_SEARCH (a commit, opaque or from the
                        // body, takes the lane out of the walk, 0x170C-0x1754) and
                        // CULL_BACK_FACING_TRIANGLES (cull multiplier 1, 0x1084: 1 for an instance
                        // without flags, 0 with TRIANGLE_CULL_DISABLE, -1 with
                        // FRONT_COUNTERCLOCKWISE, D3D12's own use of the instance flags); no opacity flag:
                        // the opaque test is live (triangle +48 bit 0 | instance flags bits 2-3,
                        // 0x13B0-0x13D0), so the host decides from the geometry's and the instance's
                        // flags. Mask 0xA0 (instance +48 & 0xA0000000, 0xBC4). The walk's lanes are
                        // _1159 (the launch lanes of E's EXEC; the root is 1). A lane traces where the
                        // ray is valid (no NaN, 0 <= t min < t max). Outputs at X: v28 (triangle) and
                        // v29 (instance) committed ? 1 : 0; the reads after X through them are the
                        // committed values kept here. The 4096-step return of the translation's loop
                        // (_12155) is gone with the loop.
                        precise float _1167 = 4096.0f - _1082;
                        float3 rq1_origin = float3(_1146, _1149, _1150);
                        float3 rq1_direction = float3(_984, _975, _990);
                        bool rq1_hit = false;
                        if (_1159 && (0.0f <= _1082) && (_1082 < _1167) && !any(isnan(rq1_origin)) && !any(isnan(rq1_direction)))
                        {
                            uint rq1_count = 0u;
                            RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq1;
                            RayDesc rq1_ray = { rq1_origin, _1082, rq1_direction, _1167 };
                            rq1.TraceRayInline(scene0, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xA0u, rq1_ray);
                            while (rq1.Proceed())
                            {
                                // The walk's stop: it counts its passes (v31) and ends the lane with nothing committed when
                                // !(0xFFFF > count) (0x16FC); this loop counts its candidates and stops at the same test.
                                rq1_count += 1u;
                                if (!(65535u > rq1_count))
                                {
                                    rq1.Abort();
                                    break;
                                }
                                // The candidate body (console C 0x13D8 to J 0x15DC), for a non-opaque
                                // candidate. The candidate registers: t v48, triangle v33, instance
                                // s94 with its node offset s[12:13]. Its reads through them: instance
                                // +52 (0x140C) the contribution, instance +60 (0x1444) a base only,
                                // triangle +48 >> 8 (0x1474) the geometry index, instance +48 (0x150C)
                                // the InstanceID. Both pointers are not 0 for a candidate, so the
                                // geometry is read (the test at 0x13FC-0x1414). The walk's own tests
                                // of the candidate (t >= v25, t < t max, not a back face), folded
                                // into the body's decision by the translation, are the query's own
                                // (its t range and its cull flag with the instance's flags); at
                                // exactly t min or t max the two may differ, for
                                // opaque triangles as well.
                                float _3666 = rq1.CandidateTriangleRayT();
                                uint _3727 = rq1.CandidateInstanceContributionToHitGroupIndex(); // instance +52
                                uint _3830 = rq1.CandidateGeometryIndex(); // triangle +48 >> 8
                                bool _3669 = true;
                                bool _3670 = true;
                                bool _3672 = true;
                                uint _3831 = (16383u & asuint(asfloat(_3727))) + _3830;
                                uint _3832 = _3831 * 116u;
                                uint _3840 = min(asuint(asfloat(_39.Load<uint>((_1022 >> 2u) * 4 + 0))), NULL_SLOT);
                                bool _3849 = 0u == (32u & asuint(asfloat(heap_srv_raw(_3840).Load<uint>(shifted(_3840, (min((_3832 + 4u), 2147483584u) >> 2u) * 4 + 0)))));
                                uint _3869;
                                if (_3849)
                                {
                                    uint _3855 = min(asuint(asfloat(_39.Load<uint>((_1022 >> 2u) * 4 + 0))), NULL_SLOT);
                                    _3869 = (_3669 && (_3670 && (_3672 && (3u == (7u & asuint(asfloat(heap_srv_raw(_3855).Load<uint>(shifted(_3855, (min(_3832, 2147483584u) >> 2u) * 4 + 0))))))))) ? 4294967295u : 0u;
                                }
                                else
                                {
                                    _3869 = _3831;
                                }
                                uint _4143;
                                if (_3849)
                                {
                                    _4143 = _3869;
                                }
                                else
                                {
                                    float _3880 = mad(_984, _3666, _1146);
                                    uint _3915 = rq1.CandidateInstanceID(); // instance +48 (console 0x150C): InstanceID
                                    float _3922 = mad(_975, _3666, _1149);
                                    uint _3923 = ((_3915 >> 10u) & 8191u) * 68u;
                                    uint _3931 = min(asuint(asfloat(_39.Load<uint>((min((((_147 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                                    float _3948 = mad(_990, _3666, _1150);
                                    uint _3949 = ((asuint(asfloat(heap_srv_raw(_3931).Load<uint>(shifted(_3931, (min((_3923 + 60u), 2147483584u) >> 2u) * 4 + 0)))) >> 16u) + (1023u & _3915)) << 5u;
                                    uint _3955 = min(asuint(asfloat(_39.Load<uint>((min((((_147 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                                    float4 _4018 = heap_tex2d(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_srv_raw(_3931).Load<uint>(shifted(_3931, (min((_3923 + 48u), 2147483584u) >> 2u) * 4 + 0)))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(_55, float2(mad(asfloat(heap_srv_raw(_3955).Load<uint>(shifted(_3955, (min(_3949, 2147483584u) >> 2u) * 4 + 0))), _3880, mad(asfloat(heap_srv_raw(_3955).Load<uint>(shifted(_3955, (min((_3949 + 4u), 2147483584u) >> 2u) * 4 + 0))), _3922, mad(asfloat(heap_srv_raw(_3955).Load<uint>(shifted(_3955, (min((_3949 + 8u), 2147483584u) >> 2u) * 4 + 0))), _3948, asfloat(heap_srv_raw(_3955).Load<uint>(shifted(_3955, (min((_3949 + 12u), 2147483584u) >> 2u) * 4 + 0)))))), mad(asfloat(heap_srv_raw(_3955).Load<uint>(shifted(_3955, (min((_3949 + 16u), 2147483584u) >> 2u) * 4 + 0))), _3880, mad(asfloat(heap_srv_raw(_3955).Load<uint>(shifted(_3955, (min((_3949 + 20u), 2147483584u) >> 2u) * 4 + 0))), _3922, mad(asfloat(heap_srv_raw(_3955).Load<uint>(shifted(_3955, (min((_3949 + 24u), 2147483584u) >> 2u) * 4 + 0))), _3948, asfloat(heap_srv_raw(_3955).Load<uint>(shifted(_3955, (min((_3949 + 28u), 2147483584u) >> 2u) * 4 + 0))))))), 0.0f);
                                    uint _4021 = asuint(_4018.x);
                                    uint _4074 = asuint(_4018.y);
                                    uint _4127 = min(asuint(asfloat(_39.Load<uint>((_1022 >> 2u) * 4 + 0))), NULL_SLOT);
                                    uint _4135 = ((uint(asuint16(float16_t(asfloat(_4021)))) | (uint(asuint16(float16_t(asfloat(_4074)))) << 16u)) >> 16u) & 65535u;
                                    _4143 = (_3669 && (_3670 && (_3672 && (spvUnpackHalf2x16(_4135).x >= asfloat(heap_srv_raw(_4127).Load<uint>(shifted(_4127, (min(((_3869 * 116u) + 84u), 2147483584u) >> 2u) * 4 + 0))))))) ? 4294967295u : 0u;
                                }
                                // J (0x15DC): v46 == -1 commits; the commit ends the lane's search.
                                if (4294967295u == _4143)
                                {
                                    rq1.CommitNonOpaqueTriangleHit();
                                    rq1.Abort();
                                }
                            }
                            rq1_hit = rq1.CommittedStatus() == COMMITTED_TRIANGLE_HIT;
                            if (rq1_hit)
                            {
                                rq1_contribution = rq1.CommittedInstanceContributionToHitGroupIndex();
                                rq1_geometry = rq1.CommittedGeometryIndex();
                            }
                        }
                        _4359 = rq1_hit ? 1u : 0u;
                        _4360 = rq1_hit ? 1u : 0u;
                        _12155 = false;
                        _11919 = true;
                    }
                    bool _11917;
                    uint _11990;
                    uint _11993;
                    uint _11996;
                    if (_11919)
                    {
                        uint _4622;
                        uint _4623;
                        if (0u != _4359)
                        {
                            // The committed hit's instance +52 (console 0x1830) and triangle +48 >> 8
                            // (0x187C; read where v29 != 0, which holds on a hit).
                            uint _4411 = rq1_contribution;
                            uint _4507 = rq1_geometry;
                            uint _4514 = min(asuint(asfloat(_39.Load<uint>((_321 >> 2u) * 4 + 0))), NULL_SLOT);
                            uint _4517 = (16383u & (_4507 + asuint(asfloat(_4411)))) * 116u;
                            uint _4524 = min(asuint(asfloat(_39.Load<uint>((_1022 >> 2u) * 4 + 0))), NULL_SLOT);
                            uint _4619;
                            if (asuint(asfloat(heap_srv_raw(_4514).Load<uint>(shifted(_4514, (min(1808u, 2147483584u) >> 2u) * 4 + 0)))) == asuint(asfloat(heap_srv_raw(_4524).Load<uint>(shifted(_4524, (min((_4517 + 8u), 2147483584u) >> 2u) * 4 + 0)))))
                            {
                                uint _4547 = min(asuint(asfloat(_39.Load<uint>((_1022 >> 2u) * 4 + 0))), NULL_SLOT);
                                uint _4554 = asuint(asfloat(heap_srv_raw(_4547).Load<uint>(shifted(_4547, (min((_4517 + 88u), 2147483584u) >> 2u) * 4 + 0))));
                                uint _4559 = _4554 >> 9u;
                                uint _4560 = _4554 >> 18u;
                                float _4564 = float(510u & _4554);
                                float _4571 = float(510u & _4559);
                                float _4575 = exp2(float(int((_4554 >> 27u) - 24u)));
                                float _4576 = asfloat((1u == (1u & _4554)) ? 3212836864u : 1065353216u);
                                precise float _4577 = _4576 * _4564;
                                float _4581 = ((_4576 == 0.0f) || (_4564 == 0.0f)) ? 0.0f : _4577;
                                float _4584 = float(510u & _4560);
                                float _4585 = asfloat((1u == (1u & _4559)) ? 3212836864u : 1065353216u);
                                precise float _4586 = _4585 * _4571;
                                float _4590 = ((_4585 == 0.0f) || (_4571 == 0.0f)) ? 0.0f : _4586;
                                precise float _4592 = _4581 * _4575;
                                bool _4594 = _4575 == 0.0f;
                                float _4596 = ((_4581 == 0.0f) || _4594) ? 0.0f : _4592;
                                precise float _4597 = _4590 * _4575;
                                float _4600 = ((_4590 == 0.0f) || _4594) ? 0.0f : _4597;
                                float _4601 = asfloat((1u == (1u & _4560)) ? 3212836864u : 1065353216u);
                                precise float _4602 = _4601 * _4584;
                                float _4606 = ((_4601 == 0.0f) || (_4584 == 0.0f)) ? 0.0f : _4602;
                                precise float _4607 = _4596 * _4596;
                                precise float _4610 = _4606 * _4575;
                                float _4613 = ((_4606 == 0.0f) || _4594) ? 0.0f : _4610;
                                _4619 = (sqrt(mad(_4613, _4613, mad(_4600, _4600, (_4596 == 0.0f) ? 0.0f : _4607))) > _955) ? 4294967295u : 0u;
                            }
                            else
                            {
                                _4619 = 0u;
                            }
                            _4622 = uint(4294967295u == _4619);
                            _4623 = 4294967295u;
                        }
                        else
                        {
                            _4622 = 0u;
                            _4623 = 0u;
                        }
                        bool _4624 = 4294967295u == _4623;
                        uint _7836;
                        uint _7837;
                        uint _7838;
                        uint _7839;
                        uint _7840;
                        uint _7841;
                        bool _11935;
                        bool _12159;
                        if (_4624)
                        {
                            _7836 = _618;
                            _7837 = _1148;
                            _7838 = 953267991u;
                            _7839 = 953267991u;
                            _7840 = 0u;
                            _7841 = 953267991u;
                            _12159 = _12155;
                            _11935 = true;
                        }
                        else
                        {
                            precise float _4636 = 4096.0f - _1153;
                            uint _4637 = asuint(_4636);
                            uint _4680 = 1u; // the root (header +48, console 0x1A28): constant 1
                            bool _4681 = int(_4680) > int(0u);
                            uint4 _4682 = WaveActiveBallot(_4681);
                            uint _4683 = _4682.x;
                            uint _7816;
                            uint _7817;
                            bool _11937;
                            bool _12158;
                            if (_4681)
                            {
                                // Site 2 (console E 0x1A98, X 0x28F0), on the lanes of site 1 without a
                                // hit: the walk of structure view 1 (table slot 1 +0x20) as a host ray
                                // query. The same origin and direction; t min v24 (t >= v24, 0x24A8), t max
                                // v26 = 4096 - v24 (t < v26, 0x24B0). Flags 0x14 and mask 0xA0 as site 1
                                // (a commit ends the walk 0x282C-0x2874; cull multiplier 1, 0x21AC; mask
                                // 0x1CEC; the opaque test live, 0x24D8-0x24F4). The walk's lanes are every
                                // lane here (s_and_saveexec at 0x19A8; the root is 1). Outputs at X: v28
                                // (hit) committed ? 1 : 0, read by & 4 and != 0; v26 the committed t, else
                                // its value at E.
                                float3 rq2_origin = float3(_1146, _1149, _1150);
                                float3 rq2_direction = float3(_984, _975, _990);
                                bool rq2_hit = false;
                                float rq2_t = 0.0f;
                                if ((0.0f <= _1153) && (_1153 < _4636) && !any(isnan(rq2_origin)) && !any(isnan(rq2_direction)))
                                {
                                    uint rq2_count = 0u;
                                    RayQuery<RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq2;
                                    RayDesc rq2_ray = { rq2_origin, _1153, rq2_direction, _4636 };
                                    rq2.TraceRayInline(scene1, RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 0xA0u, rq2_ray);
                                    while (rq2.Proceed())
                                    {
                                        // The walk's stop: it counts its passes (v30) and ends the lane with nothing committed when
                                        // !(0xFFFF > count) (0x281C); this loop counts its candidates and stops at the same test.
                                        rq2_count += 1u;
                                        if (!(65535u > rq2_count))
                                        {
                                            rq2.Abort();
                                            break;
                                        }
                                        // The candidate body (console C 0x24FC to J 0x2704): candidate t v47,
                                        // triangle v32, instance s81 with its node offset s[12:13]; its reads
                                        // instance +52 (0x2534), +60 (0x256C, a base), triangle +48 >> 8
                                        // (0x259C), instance +48 (0x2634), as at site 1.
                                        float _7147 = rq2.CandidateTriangleRayT();
                                        uint _7207 = rq2.CandidateInstanceContributionToHitGroupIndex(); // instance +52
                                        uint _7309 = rq2.CandidateGeometryIndex(); // triangle +48 >> 8
                                        bool _7150 = true;
                                        bool _7151 = true;
                                        bool _7153 = true;
                                        uint _7310 = (16383u & asuint(asfloat(_7207))) + _7309;
                                        uint _7311 = _7310 * 116u;
                                        uint _7318 = min(asuint(asfloat(_39.Load<uint>((_1022 >> 2u) * 4 + 0))), NULL_SLOT);
                                        bool _7327 = 0u == (32u & asuint(asfloat(heap_srv_raw(_7318).Load<uint>(shifted(_7318, (min((_7311 + 4u), 2147483584u) >> 2u) * 4 + 0)))));
                                        uint _7347;
                                        if (_7327)
                                        {
                                            uint _7333 = min(asuint(asfloat(_39.Load<uint>((_1022 >> 2u) * 4 + 0))), NULL_SLOT);
                                            _7347 = (_7150 && (_7151 && (_7153 && (3u == (7u & asuint(asfloat(heap_srv_raw(_7333).Load<uint>(shifted(_7333, (min(_7311, 2147483584u) >> 2u) * 4 + 0))))))))) ? 4294967295u : 0u;
                                        }
                                        else
                                        {
                                            _7347 = _7310;
                                        }
                                        uint _7607;
                                        if (_7327)
                                        {
                                            _7607 = _7347;
                                        }
                                        else
                                        {
                                            float _7357 = mad(_984, _7147, _1146);
                                            uint _7392 = rq2.CandidateInstanceID(); // instance +48 (console 0x2634): InstanceID
                                            float _7397 = mad(_975, _7147, _1149);
                                            uint _7398 = ((_7392 >> 10u) & 8191u) * 68u;
                                            uint _7406 = min(asuint(asfloat(_39.Load<uint>((min((((_147 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                                            float _7423 = mad(_990, _7147, _1150);
                                            uint _7424 = ((asuint(asfloat(heap_srv_raw(_7406).Load<uint>(shifted(_7406, (min((_7398 + 60u), 2147483584u) >> 2u) * 4 + 0)))) >> 16u) + (1023u & _7392)) << 5u;
                                            uint _7430 = min(asuint(asfloat(_39.Load<uint>((min((((_147 + 672u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                                            float4 _7492 = heap_tex2d(NonUniformResourceIndex(min(min(((asuint(asfloat(heap_srv_raw(_7406).Load<uint>(shifted(_7406, (min((_7398 + 48u), 2147483584u) >> 2u) * 4 + 0)))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT))).SampleLevel(_55, float2(mad(asfloat(heap_srv_raw(_7430).Load<uint>(shifted(_7430, (min(_7424, 2147483584u) >> 2u) * 4 + 0))), _7357, mad(asfloat(heap_srv_raw(_7430).Load<uint>(shifted(_7430, (min((_7424 + 4u), 2147483584u) >> 2u) * 4 + 0))), _7397, mad(asfloat(heap_srv_raw(_7430).Load<uint>(shifted(_7430, (min((_7424 + 8u), 2147483584u) >> 2u) * 4 + 0))), _7423, asfloat(heap_srv_raw(_7430).Load<uint>(shifted(_7430, (min((_7424 + 12u), 2147483584u) >> 2u) * 4 + 0)))))), mad(asfloat(heap_srv_raw(_7430).Load<uint>(shifted(_7430, (min((_7424 + 16u), 2147483584u) >> 2u) * 4 + 0))), _7357, mad(asfloat(heap_srv_raw(_7430).Load<uint>(shifted(_7430, (min((_7424 + 20u), 2147483584u) >> 2u) * 4 + 0))), _7397, mad(asfloat(heap_srv_raw(_7430).Load<uint>(shifted(_7430, (min((_7424 + 24u), 2147483584u) >> 2u) * 4 + 0))), _7423, asfloat(heap_srv_raw(_7430).Load<uint>(shifted(_7430, (min((_7424 + 28u), 2147483584u) >> 2u) * 4 + 0))))))), 0.0f);
                                            uint _7495 = asuint(_7492.x);
                                            uint _7539 = asuint(_7492.y);
                                            uint _7591 = min(asuint(asfloat(_39.Load<uint>((_1022 >> 2u) * 4 + 0))), NULL_SLOT);
                                            uint _7599 = ((uint(asuint16(float16_t(asfloat(_7495)))) | (uint(asuint16(float16_t(asfloat(_7539)))) << 16u)) >> 16u) & 65535u;
                                            _7607 = (_7150 && (_7151 && (_7153 && (spvUnpackHalf2x16(_7599).x >= asfloat(heap_srv_raw(_7591).Load<uint>(shifted(_7591, (min(((_7347 * 116u) + 84u), 2147483584u) >> 2u) * 4 + 0))))))) ? 4294967295u : 0u;
                                        }
                                        // J (0x2704): v45 == -1 commits; the commit ends the lane's search.
                                        if (4294967295u == _7607)
                                        {
                                            rq2.CommitNonOpaqueTriangleHit();
                                            rq2.Abort();
                                        }
                                    }
                                    rq2_hit = rq2.CommittedStatus() == COMMITTED_TRIANGLE_HIT;
                                    rq2_t = rq2.CommittedRayT();
                                }
                                _7816 = rq2_hit ? asuint(rq2_t) : _4637;
                                _7817 = rq2_hit ? 1u : 0u;
                                _12158 = _12155;
                                _11937 = true;
                            }
                            else
                            {
                                _7816 = _4637;
                                _7817 = 0u;
                                _12158 = _12155;
                                _11937 = true;
                            }
                            uint _11997;
                            uint _11998;
                            uint _11999;
                            uint _12000;
                            uint _12001;
                            uint _12002;
                            bool _12163;
                            if (_11937)
                            {
                                uint _7822 = (0u != _7817) ? ((4u > (4u & _7817)) ? 1u : 2u) : 0u;
                                bool _7823 = 0u != _7822;
                                float _7825 = asfloat(_7816);
                                uint _7831 = asuint(mad(_984, _7825, _1146));
                                _11997 = _7822;
                                _11998 = _7823 ? _7831 : _1148;
                                _11999 = _7823 ? asuint(mad(_990, _7825, _1150)) : 953267991u;
                                _12000 = _7823 ? asuint(mad(_975, _7825, _1149)) : 953267991u;
                                _12001 = uint(_7823);
                                _12002 = _7823 ? _7831 : 953267991u;
                                _12163 = true;
                            }
                            else
                            {
                                _11997 = _11989;
                                _11998 = _11989;
                                _11999 = _11989;
                                _12000 = _11989;
                                _12001 = _11989;
                                _12002 = _11989;
                                _12163 = false;
                            }
                            _7836 = _11997;
                            _7837 = _11998;
                            _7838 = _11999;
                            _7839 = _12000;
                            _7840 = _12001;
                            _7841 = _12002;
                            _12159 = _12158;
                            _11935 = _12163;
                        }
                        uint _11988;
                        uint _11992;
                        uint _11995;
                        if (_11935)
                        {
                            bool _7842 = 0u != _7840;
                            bool _7843 = !_4624;
                            uint _11987;
                            uint _11991;
                            uint _11994;
                            if (_7842 ? false : _7843)
                            {
                                _11987 = 1065353216u;
                                _11991 = _1154;
                                _11994 = _4622;
                            }
                            else
                            {
                                bool _7846 = (0u == _7840) ? false : _7843;
                                bool _7848 = _7842 ? _7846 : (_4624 && _7846);
                                float _7849 = asfloat(_7841);
                                precise float _7850 = _7849 * _7849;
                                float _7855 = asfloat(_7839);
                                float _7860 = asfloat(_7838);
                                precise float _7870 = (-200.0f) + asfloat(_7848 ? asuint(sqrt(asfloat(_7848 ? asuint(mad(_7860, _7860, asfloat(_7848 ? asuint(mad(_7855, _7855, asfloat(_7848 ? asuint((_7849 == 0.0f) ? 0.0f : _7850) : _7837))) : _7837))) : _7837))) : _7836);
                                float _7874 = asfloat(_7848 ? asuint(_7870) : _7836);
                                precise float _7875 = (-0.01666666753590106964111328125f) * _7874;
                                _11987 = _7848 ? asuint(clamp((_7874 == 0.0f) ? 0.0f : _7875, 0.0f, 1.0f)) : 0u;
                                _11991 = _1154;
                                _11994 = _4622;
                            }
                            _11988 = _11987;
                            _11992 = _11991;
                            _11995 = _11994;
                        }
                        else
                        {
                            _11988 = _11989;
                            _11992 = _11989;
                            _11995 = _11989;
                        }
                        _11990 = _11988;
                        _11993 = _11992;
                        _11996 = _11995;
                        _11917 = _12159;
                    }
                    else
                    {
                        _11990 = _11989;
                        _11993 = _11989;
                        _11996 = _11989;
                        _11917 = _12155;
                    }
                    if (_11917)
                    {
                        return;
                    }
                    _7882 = _11990;
                    _7883 = _11993;
                    _7884 = _11996;
                }
                uint _7930;
                if (0u == _7884)
                {
                    uint _11986;
                    if (asuint(table_cbv(asuint(asfloat(_39.Load<uint>((_256 >> 2u) * 4 + 0))), 13u)).y != 0u)
                    {
                        _11986 = 0u;
                    }
                    else
                    {
                        uint4 _7912 = asuint(table_cbv(asuint(asfloat(_39.Load<uint>((min((((_89 + 448u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), 16u));
                        float _7916 = asfloat(_7912.x);
                        precise float _7917 = asfloat(_7912.y) - _7916;
                        precise float _7918 = _942 - _7916;
                        precise float _7919 = 1.0f / _7917;
                        precise float _7920 = _7918 * _7919;
                        _11986 = uint(int(mad(12.0f, clamp(((_7918 == 0.0f) || (_7919 == 0.0f)) ? 0.0f : _7920, 0.0f, 1.0f), 4.0f)));
                    }
                    _7930 = _11986;
                }
                else
                {
                    _7930 = 0u;
                }
                uint _7936 = min(asuint(asfloat(_39.Load<uint>((_303 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _7951 = 1u | _240;
                uint _7952 = 1u | _242;
                precise float _7953 = _744 * _777;
                uint _7961 = min(asuint(asfloat(_39.Load<uint>((_176 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _7999 = 1u & _361;
                bool _8001 = _7999 == 1u;
                float _8002 = asfloat(_381);
                precise float _8003 = 0.0350000001490116119384765625f - _8002;
                float _8006 = float(int(_7930));
                uint _8007 = asuint(_8006);
                uint _8011 = (WaveGetLaneIndex() & 3u) << 1u;
                uint _8015 = WaveGetLaneIndex() & 4294967292u;
                uint _8016 = _8015 | ((177u >> _8011) & 3u);
                uint _8017 = WaveReadLaneAt(_752, _8016);
                precise float _8019 = 1.0f - abs(mad(_753, _782, mad(_674, _773, (_762 || _979) ? 0.0f : _7953)));
                float4 _8020 = heap_tex2d(_7936).Load(int3(uint2(_240, _242), 0u));
                float _8022 = _8020.x;
                uint _8023 = asuint(_8022);
                float4 _8024 = heap_tex2d(_7936).Load(int3(uint2(_7951, _242), 0u));
                float _8026 = _8024.x;
                uint _8027 = asuint(_8026);
                float4 _8028 = heap_tex2d(_7936).Load(int3(uint2(_240, _7952), 0u));
                float _8030 = _8028.x;
                uint _8031 = asuint(_8030);
                float4 _8032 = heap_tex2d(_7936).Load(int3(uint2(_7951, _7952), 0u));
                float _8034 = _8032.x;
                uint _8035 = asuint(_8034);
                uint _8038 = (_247 && (_248 && _8001)) ? 4286578687u : 2139095039u;
                precise float _8039 = _8019 * _8019;
                float _8041 = (_8019 == 0.0f) ? 0.0f : _8039;
                uint _8045 = _8015 | ((27u >> _8011) & 3u);
                uint _8046 = WaveReadLaneAt(_7882, _8045);
                uint _8052 = WaveReadLaneAt(_7882, _8016);
                bool _8054 = _247 && (_248 && (3u == (7u & asuint(heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_333 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_519, _520), 0u)).y))));
                uint _8055 = uint(_8054);
                uint _8057 = _8054 ? 1092616192u : asuint(mad(5.0f, _8041, 1.0f));
                float _8061 = mad(asfloat(_8054 ? 1065353216u : asuint(_8041)), _8003, _8002);
                uint _8063 = WaveReadLaneAt(_8055, _8016) | _8055;
                uint _8064 = WaveReadLaneAt(_752, _8045);
                uint _8068 = _8015 | ((78u >> _8011) & 3u);
                uint _8069 = WaveReadLaneAt(_752, _8068);
                uint _8072 = (_247 && (_248 && (0.0f == _8022))) ? _8038 : _8023;
                uint _8074 = WaveReadLaneAt(_8063, _8068);
                uint _8077 = (_247 && (_248 && (0.0f == _8026))) ? _8038 : _8027;
                uint _8079 = WaveReadLaneAt(_7882, _8068);
                float _8080 = asfloat(_8077);
                float _8081 = asfloat(_8072);
                bool _8082 = _8080 > _8081;
                bool _8083 = 0u != (_8063 | _8074);
                bool _8088 = _8001 ? (!_8082) : true;
                bool _8090 = _8001 ? false : (_8080 < _8081);
                uint _8093 = _8088 ? (_8090 ? _8077 : _8072) : _8077;
                uint _8097 = (_247 && (_248 && (0.0f == _8030))) ? _8038 : _8031;
                float _8098 = asfloat(_8097);
                float _8099 = asfloat(_8093);
                bool _8100 = _8098 > _8099;
                bool _8104 = _8001 ? false : (_8098 < _8099);
                uint _8109 = (_8001 ? (!_8100) : true) ? (_8104 ? _8097 : _8093) : _8097;
                uint _8113 = (_247 && (_248 && (0.0f == _8034))) ? _8038 : _8035;
                float _8114 = asfloat(_8113);
                float _8115 = asfloat(_8109);
                bool _8116 = _8114 > _8115;
                bool _8120 = _8001 ? false : (_8114 < _8115);
                uint _8121 = _8120 ? 3u : ((_8001 && _8116) ? 3u : (_8104 ? 2u : ((_8001 && _8100) ? 2u : (_8090 ? 1u : (_8088 ? 0u : ((_8001 && _8082) ? 1u : asuint(_8003)))))));
                uint _8160;
                uint _8161;
                uint _8162;
                uint _8163;
                uint _8164;
                if (0u != _8121)
                {
                    precise float _8129 = 1.0f / abs(asfloat((_8001 ? (!_8116) : true) ? (_8120 ? _8113 : _8109) : _8113));
                    precise float _8131 = (-0.0f) - abs(_8022);
                    bool _8134 = abs(mad(_8131, _8129, 1.0f)) >= _8061;
                    uint _8140 = _8134 ? ((_8121 & 1u) | _240) : _240;
                    uint _8142 = _8134 ? ((_8134 ? (_8121 >> 1u) : _7883) | _242) : _242;
                    _8160 = _8140;
                    _8161 = _8142;
                    _8162 = _8134 ? asuint(float(_8140)) : _244;
                    _8163 = _8134 ? asuint(float(_8142)) : _246;
                    _8164 = _8134 ? ((_247 && (_248 && (_8134 && (3u == _8121)))) ? _8035 : (_8134 ? ((_247 && (_248 && (_8134 && (2u == _8121)))) ? _8031 : _8027) : _8027)) : _8023;
                }
                else
                {
                    _8160 = _240;
                    _8161 = _242;
                    _8162 = _244;
                    _8163 = _246;
                    _8164 = _8023;
                }
                uint _8170 = min(asuint(asfloat(_39.Load<uint>((_176 >> 2u) * 4 + 0))), NULL_SLOT);
                float _8176 = asfloat(heap_srv_raw(_8170).Load<uint>(shifted(_8170, (min(4u, 2147483584u) >> 2u) * 4 + 0)));
                float _8180 = asfloat(heap_srv_raw(_8170).Load<uint>(shifted(_8170, (_556 >> 2u) * 4 + 0)));
                float _8188 = asfloat(heap_srv_raw(_8170).Load<uint>(shifted(_8170, (_206 >> 2u) * 4 + 0)));
                float _8192 = asfloat(heap_srv_raw(_8170).Load<uint>(shifted(_8170, (_212 >> 2u) * 4 + 0)));
                float _8196 = asfloat(heap_srv_raw(_8170).Load<uint>(shifted(_8170, (_218 >> 2u) * 4 + 0)));
                float _8200 = asfloat(heap_srv_raw(_8170).Load<uint>(shifted(_8170, (_224 >> 2u) * 4 + 0)));
                uint _8209 = min(asuint(asfloat(_39.Load<uint>((min(((_89 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                uint _8215 = min((((_89 + 288u) >> 5u) << 2u), 2147483584u);
                uint _8235 = asuint(heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_333 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_8160, _8161), 0u)).y);
                bool _8236 = 0u != _7884;
                precise float _8238 = 0.5f + asfloat(_8162);
                precise float _8240 = 0.5f + asfloat(_8163);
                uint _8244 = (_247 && (_248 && _8236)) ? 0u : 1065353216u;
                precise float _8245 = asfloat(heap_srv_raw(_8170).Load<uint>(shifted(_8170, (_561 >> 2u) * 4 + 0))) + 1.0f;
                precise float _8246 = _8188 * 0.5f;
                float _8248 = (_8188 == 0.0f) ? 0.0f : _8246;
                float _8254 = asfloat(heap_srv_raw(_8209).Load<uint>(shifted(_8209, (min(272u, 2147483584u) >> 2u) * 4 + 0)));
                float _8260 = asfloat(heap_srv_raw(_8209).Load<uint>(shifted(_8209, (min(276u, 2147483584u) >> 2u) * 4 + 0)));
                float _8266 = asfloat(heap_srv_raw(_8209).Load<uint>(shifted(_8209, (min(280u, 2147483584u) >> 2u) * 4 + 0)));
                float4 _8267 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_8215 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_8160, _8161), 0u));
                precise float _8271 = _8192 * 0.5f;
                float _8273 = (_8192 == 0.0f) ? 0.0f : _8271;
                precise float _8275 = _8245 - asfloat(_8164);
                precise float _8276 = 1.0f / _8275;
                precise float _8277 = _8180 * _8276;
                bool _8278 = _8180 == 0.0f;
                float _8281 = (_8278 || (_8276 == 0.0f)) ? 0.0f : _8277;
                bool _8289 = (_419 | _421) == 0u;
                precise float _8294 = (-0.0f) - _8281;
                float _8295 = (_247 && (_248 && ((1u == (3u & _8235)) || ((2u == (7u & _8235)) || (1u == (1u & (_8235 >> 6u))))))) ? _8294 : _8281;
                precise float _8296 = _8267.y + _8240;
                precise float _8297 = _8267.x + _8238;
                precise float _8298 = _8200 * _8296;
                bool _8299 = _8200 == 0.0f;
                float _8302 = (_8299 || (_8296 == 0.0f)) ? 0.0f : _8298;
                precise float _8303 = _8196 * _8297;
                bool _8304 = _8196 == 0.0f;
                float _8307 = (_8304 || (_8297 == 0.0f)) ? 0.0f : _8303;
                float _8309 = mad(_8307, 2.0f, -1.0f);
                float _8310 = mad(_8200, _8296, _8302);
                bool _8313 = abs(mad(_8302, 2.0f, -1.0f)) < 1.0f;
                bool _8315 = abs(_8309) < 1.0f;
                uint _8832;
                uint _8833;
                uint _8834;
                uint _8835;
                if (_8313 ? (!_8315) : true)
                {
                    _8832 = _7882;
                    _8833 = _8244;
                    _8834 = asuint(_8310);
                    _8835 = 4294967295u;
                }
                else
                {
                    float _8335 = mad(_8248, _8307, -0.25f);
                    precise float _8337 = 1.0f + floor(mad(_8192, _8302, -0.5f));
                    precise float _8338 = 1.0f + floor(mad(_8188, _8307, -0.5f));
                    precise float _8339 = _8240 + _8240;
                    precise float _8340 = 1.0f - _8310;
                    precise float _8342 = _8200 * _8337;
                    precise float _8346 = _8196 * _8338;
                    float _8350 = mad(_8273, _8302, -0.25f);
                    precise float _8351 = (-0.0f) - _8339;
                    float _8352 = mad(_8351, _8200, 1.0f);
                    precise float _8353 = 1.0f + floor(_8335);
                    precise float _8354 = _8238 + _8238;
                    float4 _8359 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_89 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_56, float2((_8304 || (_8338 == 0.0f)) ? 0.0f : _8346, (_8299 || (_8337 == 0.0f)) ? 0.0f : _8342));
                    precise float _8378 = 1.0f / _8248;
                    float _8379 = mad(_8354, _8196, -1.0f);
                    precise float _8382 = 1.0f + floor(_8350);
                    precise float _8383 = 1.0f / _8273;
                    float _8385 = mad(asfloat(heap_srv_raw(_7961).Load<uint>(shifted(_7961, (_583 >> 2u) * 4 + 0))), _8379, mad(_8352, asfloat(heap_srv_raw(_7961).Load<uint>(shifted(_7961, (_589 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_7961).Load<uint>(shifted(_7961, (_595 >> 2u) * 4 + 0)))));
                    float _8386 = mad(asfloat(heap_srv_raw(_7961).Load<uint>(shifted(_7961, (_566 >> 2u) * 4 + 0))), _8379, mad(_8352, asfloat(heap_srv_raw(_7961).Load<uint>(shifted(_7961, (_571 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_7961).Load<uint>(shifted(_7961, (_577 >> 2u) * 4 + 0)))));
                    float _8387 = frac(_8335);
                    float _8389 = (_8387 >= 1.0f) ? 0.999999940395355224609375f : _8387;
                    precise float _8391 = _8353 * _8378;
                    float _8396 = mad(asfloat(heap_srv_raw(_7961).Load<uint>(shifted(_7961, (_625 >> 2u) * 4 + 0))), _8379, mad(_8352, asfloat(heap_srv_raw(_7961).Load<uint>(shifted(_7961, (_631 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_7961).Load<uint>(shifted(_7961, (_637 >> 2u) * 4 + 0)))));
                    precise float _8397 = _8382 * _8383;
                    float4 _8404 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_89 + 192u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_56, float2(((_8353 == 0.0f) || (_8378 == 0.0f)) ? 0.0f : _8391, ((_8382 == 0.0f) || (_8383 == 0.0f)) ? 0.0f : _8397));
                    uint _8406 = asuint(_8404.x);
                    uint _8408 = asuint(_8404.y);
                    uint _8410 = asuint(_8404.z);
                    uint _8412 = asuint(_8404.w);
                    uint _8418 = asuint(asfloat(_39.Load<uint>((_256 >> 2u) * 4 + 0)));
                    uint4 _8422 = asuint(table_cbv(_8418, 0u));
                    uint4 _8428 = asuint(table_cbv(_8418, 1u));
                    uint4 _8434 = asuint(table_cbv(_8418, 2u));
                    uint4 _8440 = asuint(table_cbv(_8418, 3u));
                    float _8454 = mad(asfloat(_8428.x), _8309, mad(asfloat(_8428.y), _8340, asfloat(_8428.z)));
                    float _8456 = mad(asfloat(_8422.x), _8309, mad(asfloat(_8422.y), _8340, asfloat(_8422.z)));
                    float _8458 = mad(asfloat(_8434.x), _8309, mad(asfloat(_8434.y), _8340, asfloat(_8434.z)));
                    float _8459 = abs(_8359.y);
                    precise float _8460 = _8454 * _8459;
                    bool _8461 = _8454 == 0.0f;
                    bool _8462 = _8459 == 0.0f;
                    float _8465 = abs(_8359.z);
                    precise float _8466 = _8454 * _8465;
                    bool _8467 = _8465 == 0.0f;
                    float _8470 = abs(_8359.w);
                    precise float _8471 = _8454 * _8470;
                    bool _8472 = _8470 == 0.0f;
                    float _8475 = abs(_8359.x);
                    precise float _8476 = _8454 * _8475;
                    bool _8477 = _8475 == 0.0f;
                    precise float _8480 = _8456 * _8465;
                    bool _8481 = _8456 == 0.0f;
                    precise float _8484 = _8456 * _8459;
                    float _8487 = abs(_8295);
                    precise float _8488 = (-0.0f) - ((_8461 || _8467) ? 0.0f : _8466);
                    precise float _8490 = (-0.0f) - ((_8461 || _8462) ? 0.0f : _8460);
                    precise float _8492 = _8458 * _8459;
                    bool _8493 = _8458 == 0.0f;
                    precise float _8496 = _8458 * _8465;
                    precise float _8499 = _8456 * _8475;
                    precise float _8502 = (-0.0f) - ((_8461 || _8477) ? 0.0f : _8476);
                    precise float _8504 = (-0.0f) - ((_8461 || _8472) ? 0.0f : _8471);
                    precise float _8506 = _8456 * _8470;
                    float _8509 = asfloat(_8440.y);
                    precise float _8510 = _8509 + mad(_8385, _8487, _8490);
                    precise float _8511 = _8509 + mad(_8385, _8487, _8488);
                    precise float _8512 = (-0.0f) - ((_8481 || _8462) ? 0.0f : _8484);
                    precise float _8514 = (-0.0f) - ((_8481 || _8467) ? 0.0f : _8480);
                    precise float _8516 = (-0.0f) - ((_8481 || _8477) ? 0.0f : _8499);
                    precise float _8518 = (-0.0f) - ((_8493 || _8467) ? 0.0f : _8496);
                    precise float _8520 = (-0.0f) - ((_8493 || _8462) ? 0.0f : _8492);
                    precise float _8522 = _8458 * _8470;
                    precise float _8525 = _8458 * _8475;
                    precise float _8528 = (-0.0f) - ((_8481 || _8472) ? 0.0f : _8506);
                    float _8530 = asfloat(_8440.x);
                    precise float _8531 = _8530 + mad(_8386, _8487, _8514);
                    precise float _8532 = _8511 * _8511;
                    bool _8533 = _8511 == 0.0f;
                    precise float _8535 = (-0.0f) - _8260;
                    precise float _8536 = _8535 * _8511;
                    bool _8537 = _8535 == 0.0f;
                    precise float _8540 = _8530 + mad(_8386, _8487, _8512);
                    precise float _8541 = _8510 * _8510;
                    bool _8542 = _8510 == 0.0f;
                    precise float _8544 = _8535 * _8510;
                    precise float _8547 = _8509 + mad(_8385, _8487, _8504);
                    precise float _8548 = _8509 + mad(_8385, _8487, _8502);
                    precise float _8549 = (-0.0f) - ((_8493 || _8477) ? 0.0f : _8525);
                    precise float _8551 = (-0.0f) - ((_8493 || _8472) ? 0.0f : _8522);
                    float _8553 = asfloat(_8440.z);
                    precise float _8554 = _8553 + mad(_8396, _8487, _8520);
                    precise float _8555 = (-0.0f) - _8254;
                    precise float _8558 = _8548 * _8548;
                    bool _8559 = _8548 == 0.0f;
                    precise float _8561 = _8530 + mad(_8386, _8487, _8516);
                    precise float _8562 = _8535 * _8548;
                    precise float _8565 = _8553 + mad(_8396, _8487, _8518);
                    precise float _8568 = _8547 * _8547;
                    bool _8569 = _8547 == 0.0f;
                    precise float _8571 = _8530 + mad(_8386, _8487, _8528);
                    precise float _8572 = _8535 * _8547;
                    precise float _8575 = 1.0f / _8192;
                    precise float _8576 = _8553 + mad(_8396, _8487, _8551);
                    precise float _8579 = _8553 + mad(_8396, _8487, _8549);
                    precise float _8583 = (-0.0f) - _8266;
                    float _8584 = mad(_8583, _8565, mad(_8555, _8531, (_8537 || _8533) ? 0.0f : _8536));
                    float _8586 = mad(_8583, _8554, mad(_8555, _8540, (_8537 || _8542) ? 0.0f : _8544));
                    precise float _8594 = _8487 * _8176;
                    float _8598 = ((_8487 == 0.0f) || (_8176 == 0.0f)) ? 0.0f : _8594;
                    precise float _8599 = (-0.0f) - _8584;
                    float _8602 = mad(_8583, _8579, mad(_8555, _8561, (_8537 || _8559) ? 0.0f : _8562));
                    precise float _8603 = (-0.0f) - _8586;
                    float _8606 = mad(_8583, _8576, mad(_8555, _8571, (_8537 || _8569) ? 0.0f : _8572));
                    precise float _8607 = _8598 * _8575;
                    float _8611 = ((_8598 == 0.0f) || (_8575 == 0.0f)) ? 0.0f : _8607;
                    precise float _8612 = (-0.0f) - _8602;
                    precise float _8616 = asfloat(_8057) * asfloat((_247 && (_248 && (_8313 && (_8315 && (0.0f > _8295))))) ? 1090519040u : 1111490560u);
                    precise float _8618 = (-0.0f) - _8606;
                    uint _8621 = (_8410 >> 8u) & 15u;
                    float _8622 = frac(_8350);
                    float _8624 = (_8622 >= 1.0f) ? 0.999999940395355224609375f : _8622;
                    precise float _8625 = _8616 * _8611;
                    float _8629 = ((_8616 == 0.0f) || (_8611 == 0.0f)) ? 0.0f : _8625;
                    uint _8632 = (_8408 >> 8u) & 15u;
                    uint _8634 = (_8406 >> 8u) & 15u;
                    uint _8636 = (_8412 >> 8u) & 15u;
                    precise float _8641 = 1.0f - _8624;
                    precise float _8642 = _8624 * _8389;
                    bool _8643 = _8624 == 0.0f;
                    bool _8644 = _8389 == 0.0f;
                    float _8646 = (_8643 || _8644) ? 0.0f : _8642;
                    precise float _8650 = _8641 * _8389;
                    bool _8651 = _8641 == 0.0f;
                    float _8653 = (_8651 || _8644) ? 0.0f : _8650;
                    precise float _8656 = 1.0f - _8389;
                    precise float _8670 = _8641 * _8656;
                    bool _8671 = _8656 == 0.0f;
                    float _8673 = (_8651 || _8671) ? 0.0f : _8670;
                    precise float _8674 = _8656 * _8624;
                    float _8676 = (_8671 || _8643) ? 0.0f : _8674;
                    float _8677 = asfloat((_247 && (_248 && (_8313 && (_8315 && ((0u != _8621) && (sqrt(mad(_8599, _8584, mad(_8565, _8565, mad(_8531, _8531, _8533 ? 0.0f : _8532)))) < _8629)))))) ? 1065353216u : 0u);
                    precise float _8678 = _8653 * _8677;
                    float _8682 = ((_8653 == 0.0f) || (_8677 == 0.0f)) ? 0.0f : _8678;
                    float _8689 = asfloat((_247 && (_248 && (_8313 && (_8315 && ((0u != _8632) && (sqrt(mad(_8603, _8586, mad(_8554, _8554, mad(_8540, _8540, _8542 ? 0.0f : _8541)))) < _8629)))))) ? 1065353216u : 0u);
                    precise float _8690 = _8646 * _8689;
                    float _8694 = ((_8646 == 0.0f) || (_8689 == 0.0f)) ? 0.0f : _8690;
                    float _8701 = asfloat((_247 && (_248 && (_8313 && (_8315 && ((0u != _8636) && (sqrt(mad(_8618, _8606, mad(_8576, _8576, mad(_8571, _8571, _8569 ? 0.0f : _8568)))) < _8629)))))) ? 1065353216u : 0u);
                    precise float _8703 = _8673 * _8701;
                    float _8707 = ((_8673 == 0.0f) || (_8701 == 0.0f)) ? 0.0f : _8703;
                    float _8708 = asfloat((_247 && (_248 && (_8313 && (_8315 && ((0u != _8634) && (sqrt(mad(_8612, _8602, mad(_8579, _8579, mad(_8561, _8561, _8559 ? 0.0f : _8558)))) < _8629)))))) ? 1065353216u : 0u);
                    precise float _8710 = _8676 * _8708;
                    float _8714 = ((_8676 == 0.0f) || (_8708 == 0.0f)) ? 0.0f : _8710;
                    precise float _8715 = mad(_8673, _8701, _8682) + mad(_8676, _8708, _8694);
                    uint _11982;
                    uint _11983;
                    uint _11984;
                    uint _11985;
                    if (9.9999997473787516355514526367188e-05f < _8715)
                    {
                        float _8718 = float(_8410 & 255u);
                        precise float _8719 = 1.0f / _8715;
                        float _8721 = float(_8412 & 255u);
                        float _8723 = float(_8408 & 255u);
                        float _8725 = float(_8621 & 255u);
                        precise float _8726 = 0.0039215688593685626983642578125f * _8718;
                        float _8729 = (_8718 == 0.0f) ? 0.0f : _8726;
                        float _8731 = float(_8406 & 255u);
                        precise float _8732 = 0.0039215688593685626983642578125f * _8721;
                        float _8734 = (_8721 == 0.0f) ? 0.0f : _8732;
                        precise float _8735 = 0.0039215688593685626983642578125f * _8723;
                        float _8737 = (_8723 == 0.0f) ? 0.0f : _8735;
                        precise float _8740 = _8729 * _8729;
                        float _8742 = (_8729 == 0.0f) ? 0.0f : _8740;
                        precise float _8743 = _8719 * _8682;
                        bool _8744 = _8719 == 0.0f;
                        float _8747 = (_8744 || (_8682 == 0.0f)) ? 0.0f : _8743;
                        precise float _8748 = _8734 * _8734;
                        precise float _8751 = _8719 * _8707;
                        float _8754 = (_8744 || (_8707 == 0.0f)) ? 0.0f : _8751;
                        precise float _8756 = 0.0039215688593685626983642578125f * _8731;
                        float _8758 = (_8731 == 0.0f) ? 0.0f : _8756;
                        precise float _8761 = _8725 * _8747;
                        bool _8763 = _8747 == 0.0f;
                        precise float _8766 = _8742 * _8747;
                        precise float _8770 = _8737 * _8737;
                        float _8772 = (_8737 == 0.0f) ? 0.0f : _8770;
                        precise float _8774 = _8719 * _8694;
                        float _8777 = (_8744 || (_8694 == 0.0f)) ? 0.0f : _8774;
                        precise float _8782 = _8758 * _8758;
                        float _8784 = (_8758 == 0.0f) ? 0.0f : _8782;
                        uint _8785 = asuint(_8784);
                        precise float _8786 = _8719 * _8714;
                        float _8789 = (_8744 || (_8714 == 0.0f)) ? 0.0f : _8786;
                        float _8792 = mad(float(_8634 & 255u), _8789, mad(float(_8632 & 255u), _8777, mad(float(_8636 & 255u), _8754, ((_8725 == 0.0f) || _8763) ? 0.0f : _8761)));
                        float _8794 = mad(_8784, _8789, mad(_8772, _8777, mad((_8734 == 0.0f) ? 0.0f : _8748, _8754, ((_8742 == 0.0f) || _8763) ? 0.0f : _8766)));
                        bool _8796 = _8236 || _8289;
                        precise float _8797 = 1.0f + _8792;
                        uint _8799 = _8796 ? asuint(_8797) : _8785;
                        precise float _8801 = asfloat(_7882) - _8794;
                        uint _8806 = _8799 | _8007;
                        uint _8812 = _8796 ? asuint(((_8806 & 2147483647u) == 0u) ? asfloat(_8806) : min(asfloat(_8799), _8006)) : asuint(_8792);
                        precise float _8824 = 1.0f / asfloat(_8796 ? asuint((((1065353216u | _8812) & 2147483647u) == 0u) ? asfloat(1065353216u & _8812) : max(1.0f, asfloat(_8812))) : _8785);
                        _11982 = _8796 ? asuint(mad(asfloat(_8796 ? asuint(_8824) : _8785), asfloat(_8796 ? asuint(_8801) : asuint(_8772)), _8794)) : asuint(_8794);
                        _11983 = _8812;
                        _11984 = asuint(_8754);
                        _11985 = 0u;
                    }
                    else
                    {
                        _11982 = _7882;
                        _11983 = _8244;
                        _11984 = _8636;
                        _11985 = 4294967295u;
                    }
                    _8832 = _11982;
                    _8833 = _11983;
                    _8834 = _11984;
                    _8835 = _11985;
                }
                bool _8836 = 4294967295u == _8835;
                bool _8837 = 0u != _7930;
                uint _8918;
                uint _8919;
                uint _8920;
                if (_8236 || (_8289 || (_8836 ? (!_8837) : true)))
                {
                    _8918 = _8832;
                    _8919 = _8833;
                    _8920 = _8834;
                }
                else
                {
                    precise float _8844 = 1.0f / abs(asfloat(_8017));
                    precise float _8845 = 1.0f / _942;
                    precise float _8848 = 1.0f / abs(asfloat(_8064));
                    float _8849 = abs(_8295);
                    precise float _8850 = (-0.0f) - _8849;
                    precise float _8855 = 1.0f / abs(asfloat(_8069));
                    float _8858 = abs(mad(_8850, _8844, 1.0f));
                    float _8859 = abs(mad(_8850, _8845, 1.0f));
                    uint _8863 = asuint(_8858) | asuint(_8859);
                    float _8867 = ((_8863 & 2147483647u) == 0u) ? asfloat(_8863) : min(_8858, _8859);
                    float _8871 = abs(mad(_8850, _8848, 1.0f));
                    uint _8874 = asuint(_8871) | asuint(_8867);
                    float _8878 = ((_8874 & 2147483647u) == 0u) ? asfloat(_8874) : min(_8871, _8867);
                    precise float _8886 = 0.001953125f * _8849;
                    float _8892 = abs(mad(_8850, _8855, 1.0f));
                    uint _8895 = asuint(_8892) | asuint(_8878);
                    _8918 = (_247 && (_248 && (_8836 && (_8837 && (_8892 < _8878))))) ? _8079 : ((_247 && (_248 && (_8836 && (_8837 && (_8871 < _8867))))) ? _8046 : ((_247 && (_248 && (_8836 && (_8837 && (_8858 < _8859))))) ? _8052 : _7882));
                    _8919 = (_247 && (_248 && (_8083 || (_8836 && (_8837 && ((((_8895 & 2147483647u) == 0u) ? asfloat(_8895) : min(_8892, _8878)) < _8061)))))) ? 1065353216u : asuint(clamp((_8849 == 0.0f) ? 0.0f : _8886, 0.0f, 1.0f));
                    _8920 = asuint(_8855);
                }
                precise float _8924 = 0.5f + asfloat(_8919);
                uint _8928 = min((((_89 + 320u) >> 5u) << 2u), 2147483584u);
                uint _8938 = uint(_8924);
                uint _8944 = (((15u < _8938) ? 15u : _8938) << 8u) | uint(mad(255.0f, sqrt(asfloat(_8918)), 0.5f));
                heap_rwtex2d(min(asuint(asfloat(_39.Load<uint>((_8928 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_388, _394)] = asfloat(_8944).xxxx;
                uint _8953 = min(asuint(asfloat(_39.Load<uint>((_303 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _8956 = 2u | _240;
                uint _8957 = 3u | _240;
                bool _8958 = _7999 == 0u;
                float4 _8959 = heap_tex2d(_8953).Load(int3(uint2(_8956, _242), 0u));
                float _8961 = _8959.x;
                uint _8962 = asuint(_8961);
                float4 _8963 = heap_tex2d(_8953).Load(int3(uint2(_8957, _242), 0u));
                float _8965 = _8963.x;
                uint _8966 = asuint(_8965);
                float4 _8967 = heap_tex2d(_8953).Load(int3(uint2(_8956, _7952), 0u));
                float _8969 = _8967.x;
                uint _8970 = asuint(_8969);
                float4 _8971 = heap_tex2d(_8953).Load(int3(uint2(_8957, _7952), 0u));
                float _8973 = _8971.x;
                uint _8974 = asuint(_8973);
                uint _8977 = (_247 && (_248 && _8958)) ? 4286578687u : 2139095039u;
                uint _8981 = (_247 && (_248 && (0.0f == _8961))) ? _8977 : _8962;
                uint _8985 = (_247 && (_248 && (0.0f == _8965))) ? _8977 : _8966;
                float _8986 = asfloat(_8985);
                float _8987 = asfloat(_8981);
                bool _8988 = _8986 > _8987;
                bool _8993 = _8958 ? (!_8988) : true;
                bool _8995 = _8958 ? false : (_8986 < _8987);
                uint _8998 = _8993 ? (_8995 ? _8985 : _8981) : _8985;
                uint _9002 = (_247 && (_248 && (0.0f == _8969))) ? _8977 : _8970;
                float _9003 = asfloat(_9002);
                float _9004 = asfloat(_8998);
                bool _9005 = _9003 > _9004;
                bool _9009 = _8958 ? false : (_9003 < _9004);
                uint _9014 = (_8958 ? (!_9005) : true) ? (_9009 ? _9002 : _8998) : _9002;
                uint _9018 = (_247 && (_248 && (0.0f == _8973))) ? _8977 : _8974;
                float _9019 = asfloat(_9018);
                float _9020 = asfloat(_9014);
                bool _9021 = _9019 > _9020;
                bool _9025 = _8958 ? false : (_9019 < _9020);
                uint _9026 = _9025 ? 3u : ((_8958 && _9021) ? 3u : (_9009 ? 2u : ((_8958 && _9005) ? 2u : (_8995 ? 1u : (_8993 ? 0u : ((_8958 && _8988) ? 1u : _8944))))));
                uint _9062;
                uint _9063;
                uint _9064;
                uint _9065;
                if (0u != _9026)
                {
                    precise float _9034 = 1.0f / abs(asfloat((_8958 ? (!_9021) : true) ? (_9025 ? _9018 : _9014) : _9018));
                    precise float _9036 = (-0.0f) - abs(_8961);
                    bool _9039 = abs(mad(_9036, _9034, 1.0f)) >= _8061;
                    uint _9047 = _9039 ? ((_9039 ? (_9026 >> 1u) : _246) | _242) : _242;
                    _9062 = _9039 ? asuint(float(_9047)) : _246;
                    _9063 = _9039 ? ((_247 && (_248 && (_9039 && (3u == _9026)))) ? _8974 : (_9039 ? ((_247 && (_248 && (_9039 && (2u == _9026)))) ? _8970 : _8966) : _8962)) : _8962;
                    _9064 = _9039 ? ((_9026 & 1u) | _8956) : _8956;
                    _9065 = _9047;
                }
                else
                {
                    _9062 = _246;
                    _9063 = _8962;
                    _9064 = _8956;
                    _9065 = _242;
                }
                uint _9085 = asuint(heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_333 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_9064, _9065), 0u)).y);
                precise float _9088 = _8245 - asfloat(_9063);
                precise float _9089 = 1.0f / _9088;
                float4 _9090 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_8215 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_9064, _9065), 0u));
                precise float _9097 = 0.5f + float(_9064);
                precise float _9099 = 0.5f + asfloat(_9062);
                precise float _9104 = _8180 * _9089;
                float _9107 = (_8278 || (_9089 == 0.0f)) ? 0.0f : _9104;
                precise float _9108 = _9090.x + _9097;
                precise float _9109 = _9090.y + _9099;
                bool _9110 = _421 == 0u;
                precise float _9115 = (-0.0f) - _9107;
                float _9116 = (_247 && (_248 && ((1u == (3u & _9085)) || ((2u == (7u & _9085)) || (1u == (1u & (_9085 >> 6u))))))) ? _9115 : _9107;
                precise float _9117 = _8196 * _9108;
                float _9120 = (_8304 || (_9108 == 0.0f)) ? 0.0f : _9117;
                precise float _9121 = _8200 * _9109;
                float _9124 = (_8299 || (_9109 == 0.0f)) ? 0.0f : _9121;
                float _9125 = mad(_9120, 2.0f, -1.0f);
                bool _9129 = abs(_9125) < 1.0f;
                bool _9131 = abs(mad(_9124, 2.0f, -1.0f)) < 1.0f;
                uint _9685;
                uint _9686;
                uint _9687;
                uint _9688;
                if (_9129 ? (!_9131) : true)
                {
                    _9685 = _8244;
                    _9686 = 4294967295u;
                    _9687 = _8920;
                    _9688 = _7882;
                }
                else
                {
                    float _9148 = mad(_8273, _9124, -0.25f);
                    precise float _9151 = 1.0f + floor(mad(_8188, _9120, -0.5f));
                    precise float _9152 = 1.0f + floor(mad(_8192, _9124, -0.5f));
                    float _9153 = mad(_8248, _9120, -0.25f);
                    precise float _9167 = _8196 * _9151;
                    precise float _9171 = _8200 * _9152;
                    precise float _9176 = 1.0f / _8248;
                    precise float _9177 = 1.0f + floor(_9148);
                    precise float _9178 = _9099 + _9099;
                    uint _9184 = asuint(asfloat(_39.Load<uint>((_256 >> 2u) * 4 + 0)));
                    uint4 _9188 = asuint(table_cbv(_9184, 0u));
                    uint4 _9194 = asuint(table_cbv(_9184, 1u));
                    uint4 _9200 = asuint(table_cbv(_9184, 2u));
                    uint4 _9206 = asuint(table_cbv(_9184, 3u));
                    float4 _9213 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_89 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_56, float2((_8304 || (_9151 == 0.0f)) ? 0.0f : _9167, (_8299 || (_9152 == 0.0f)) ? 0.0f : _9171));
                    precise float _9218 = 1.0f / _8273;
                    precise float _9219 = 1.0f + floor(_9153);
                    precise float _9220 = 1.0f - mad(_8200, _9109, _9124);
                    precise float _9221 = (-0.0f) - _9178;
                    float _9222 = mad(_9221, _8200, 1.0f);
                    uint _9228 = min(asuint(asfloat(_39.Load<uint>((_176 >> 2u) * 4 + 0))), NULL_SLOT);
                    precise float _9258 = _9219 * _9176;
                    precise float _9263 = _9097 + _9097;
                    precise float _9272 = 1.0f / _8192;
                    precise float _9273 = _9177 * _9218;
                    float _9279 = mad(_9263, _8196, -1.0f);
                    float _9280 = abs(_9116);
                    precise float _9281 = _9280 * _8176;
                    float _9285 = ((_9280 == 0.0f) || (_8176 == 0.0f)) ? 0.0f : _9281;
                    float4 _9288 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_89 + 192u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_56, float2(((_9219 == 0.0f) || (_9176 == 0.0f)) ? 0.0f : _9258, ((_9177 == 0.0f) || (_9218 == 0.0f)) ? 0.0f : _9273));
                    uint _9290 = asuint(_9288.x);
                    uint _9292 = asuint(_9288.y);
                    uint _9294 = asuint(_9288.z);
                    uint _9296 = asuint(_9288.w);
                    float _9297 = frac(_9148);
                    float _9299 = (_9297 >= 1.0f) ? 0.999999940395355224609375f : _9297;
                    float _9314 = frac(_9153);
                    float _9316 = (_9314 >= 1.0f) ? 0.999999940395355224609375f : _9314;
                    float _9318 = mad(asfloat(_9194.x), _9125, mad(asfloat(_9194.y), _9220, asfloat(_9194.z)));
                    float _9322 = mad(asfloat(_9188.x), _9125, mad(asfloat(_9188.y), _9220, asfloat(_9188.z)));
                    float _9324 = mad(asfloat(_9200.x), _9125, mad(asfloat(_9200.y), _9220, asfloat(_9200.z)));
                    precise float _9326 = _9285 * _9272;
                    float _9330 = ((_9285 == 0.0f) || (_9272 == 0.0f)) ? 0.0f : _9326;
                    precise float _9333 = asfloat(_8057) * asfloat((_247 && (_248 && (_9129 && (_9131 && (0.0f > _9116))))) ? 1090519040u : 1111490560u);
                    float _9334 = mad(asfloat(heap_srv_raw(_9228).Load<uint>(shifted(_9228, (_566 >> 2u) * 4 + 0))), _9279, mad(_9222, asfloat(heap_srv_raw(_9228).Load<uint>(shifted(_9228, (_571 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_9228).Load<uint>(shifted(_9228, (_577 >> 2u) * 4 + 0)))));
                    precise float _9335 = _9299 * _9316;
                    bool _9336 = _9299 == 0.0f;
                    bool _9337 = _9316 == 0.0f;
                    float _9339 = (_9336 || _9337) ? 0.0f : _9335;
                    float _9340 = mad(asfloat(heap_srv_raw(_9228).Load<uint>(shifted(_9228, (_583 >> 2u) * 4 + 0))), _9279, mad(_9222, asfloat(heap_srv_raw(_9228).Load<uint>(shifted(_9228, (_589 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_9228).Load<uint>(shifted(_9228, (_595 >> 2u) * 4 + 0)))));
                    float _9341 = mad(asfloat(heap_srv_raw(_9228).Load<uint>(shifted(_9228, (_625 >> 2u) * 4 + 0))), _9279, mad(_9222, asfloat(heap_srv_raw(_9228).Load<uint>(shifted(_9228, (_631 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_9228).Load<uint>(shifted(_9228, (_637 >> 2u) * 4 + 0)))));
                    precise float _9342 = _9333 * _9330;
                    float _9346 = ((_9333 == 0.0f) || (_9330 == 0.0f)) ? 0.0f : _9342;
                    precise float _9347 = 1.0f - _9299;
                    precise float _9348 = 1.0f - _9316;
                    precise float _9349 = _9347 * _9316;
                    bool _9350 = _9347 == 0.0f;
                    float _9352 = (_9350 || _9337) ? 0.0f : _9349;
                    precise float _9353 = _9347 * _9348;
                    bool _9354 = _9348 == 0.0f;
                    float _9356 = (_9350 || _9354) ? 0.0f : _9353;
                    precise float _9357 = _9348 * _9299;
                    float _9359 = (_9354 || _9336) ? 0.0f : _9357;
                    float _9360 = abs(_9213.z);
                    precise float _9361 = _9318 * _9360;
                    bool _9362 = _9318 == 0.0f;
                    bool _9363 = _9360 == 0.0f;
                    float _9366 = abs(_9213.y);
                    precise float _9367 = _9318 * _9366;
                    bool _9368 = _9366 == 0.0f;
                    float _9371 = abs(_9213.w);
                    precise float _9372 = _9322 * _9371;
                    bool _9373 = _9322 == 0.0f;
                    bool _9374 = _9371 == 0.0f;
                    precise float _9377 = _9318 * _9371;
                    precise float _9380 = _9324 * _9371;
                    bool _9381 = _9324 == 0.0f;
                    precise float _9384 = _9322 * _9360;
                    precise float _9387 = (-0.0f) - ((_9362 || _9363) ? 0.0f : _9361);
                    float _9389 = abs(_9213.x);
                    precise float _9390 = _9318 * _9389;
                    bool _9391 = _9389 == 0.0f;
                    precise float _9394 = _9322 * _9389;
                    precise float _9397 = _9322 * _9366;
                    precise float _9400 = (-0.0f) - ((_9362 || _9368) ? 0.0f : _9367);
                    precise float _9402 = (-0.0f) - ((_9362 || _9374) ? 0.0f : _9377);
                    precise float _9404 = _9324 * _9360;
                    precise float _9407 = (-0.0f) - ((_9373 || _9363) ? 0.0f : _9384);
                    float _9409 = asfloat(_9206.y);
                    precise float _9410 = _9409 + mad(_9340, _9280, _9387);
                    precise float _9411 = (-0.0f) - ((_9362 || _9391) ? 0.0f : _9390);
                    precise float _9413 = _9324 * _9366;
                    precise float _9416 = (-0.0f) - ((_9373 || _9368) ? 0.0f : _9397);
                    precise float _9418 = _9409 + mad(_9340, _9280, _9400);
                    precise float _9419 = (-0.0f) - ((_9381 || _9363) ? 0.0f : _9404);
                    precise float _9421 = (-0.0f) - ((_9373 || _9374) ? 0.0f : _9372);
                    precise float _9423 = _9409 + mad(_9340, _9280, _9402);
                    precise float _9424 = (-0.0f) - _8260;
                    precise float _9425 = _9424 * _9410;
                    bool _9426 = _9424 == 0.0f;
                    bool _9427 = _9410 == 0.0f;
                    float _9430 = asfloat(_9206.x);
                    precise float _9431 = _9430 + mad(_9334, _9280, _9407);
                    precise float _9432 = _9410 * _9410;
                    precise float _9434 = _9324 * _9389;
                    precise float _9437 = (-0.0f) - ((_9373 || _9391) ? 0.0f : _9394);
                    precise float _9439 = _9424 * _9418;
                    bool _9440 = _9418 == 0.0f;
                    precise float _9443 = _9430 + mad(_9334, _9280, _9416);
                    precise float _9444 = _9418 * _9418;
                    precise float _9446 = _9409 + mad(_9340, _9280, _9411);
                    precise float _9447 = (-0.0f) - ((_9381 || _9368) ? 0.0f : _9413);
                    precise float _9449 = (-0.0f) - ((_9381 || _9374) ? 0.0f : _9380);
                    precise float _9451 = _9430 + mad(_9334, _9280, _9421);
                    precise float _9452 = _9424 * _9423;
                    bool _9453 = _9423 == 0.0f;
                    precise float _9456 = _9423 * _9423;
                    float _9458 = asfloat(_9206.z);
                    precise float _9459 = _9458 + mad(_9341, _9280, _9419);
                    precise float _9460 = (-0.0f) - _8254;
                    precise float _9463 = (-0.0f) - ((_9381 || _9391) ? 0.0f : _9434);
                    precise float _9465 = _9430 + mad(_9334, _9280, _9437);
                    precise float _9466 = _9424 * _9446;
                    bool _9467 = _9446 == 0.0f;
                    precise float _9470 = _9446 * _9446;
                    precise float _9472 = _9458 + mad(_9341, _9280, _9447);
                    precise float _9475 = _9458 + mad(_9341, _9280, _9449);
                    precise float _9478 = (-0.0f) - _8266;
                    float _9479 = mad(_9478, _9459, mad(_9460, _9431, (_9426 || _9427) ? 0.0f : _9425));
                    precise float _9481 = _9458 + mad(_9341, _9280, _9463);
                    float _9484 = mad(_9478, _9472, mad(_9460, _9443, (_9426 || _9440) ? 0.0f : _9439));
                    float _9486 = mad(_9478, _9475, mad(_9460, _9451, (_9426 || _9453) ? 0.0f : _9452));
                    precise float _9488 = (-0.0f) - _9479;
                    float _9490 = mad(_9478, _9481, mad(_9460, _9465, (_9426 || _9467) ? 0.0f : _9466));
                    precise float _9492 = (-0.0f) - _9484;
                    precise float _9494 = (-0.0f) - _9486;
                    uint _9498 = (_9294 >> 8u) & 15u;
                    precise float _9499 = (-0.0f) - _9490;
                    uint _9502 = (_9292 >> 8u) & 15u;
                    uint _9504 = (_9296 >> 8u) & 15u;
                    uint _9508 = (_9290 >> 8u) & 15u;
                    float _9529 = asfloat((_247 && (_248 && (_9129 && (_9131 && ((0u != _9498) && (sqrt(mad(_9488, _9479, mad(_9459, _9459, mad(_9431, _9431, _9427 ? 0.0f : _9432)))) < _9346)))))) ? 1065353216u : 0u);
                    precise float _9530 = _9352 * _9529;
                    float _9534 = ((_9352 == 0.0f) || (_9529 == 0.0f)) ? 0.0f : _9530;
                    float _9542 = asfloat((_247 && (_248 && (_9129 && (_9131 && ((0u != _9502) && (sqrt(mad(_9492, _9484, mad(_9472, _9472, mad(_9443, _9443, _9440 ? 0.0f : _9444)))) < _9346)))))) ? 1065353216u : 0u);
                    precise float _9543 = _9339 * _9542;
                    float _9547 = ((_9339 == 0.0f) || (_9542 == 0.0f)) ? 0.0f : _9543;
                    float _9554 = asfloat((_247 && (_248 && (_9129 && (_9131 && ((0u != _9504) && (sqrt(mad(_9494, _9486, mad(_9475, _9475, mad(_9451, _9451, _9453 ? 0.0f : _9456)))) < _9346)))))) ? 1065353216u : 0u);
                    precise float _9556 = _9356 * _9554;
                    float _9560 = ((_9356 == 0.0f) || (_9554 == 0.0f)) ? 0.0f : _9556;
                    float _9561 = asfloat((_247 && (_248 && (_9129 && (_9131 && ((0u != _9508) && (sqrt(mad(_9499, _9490, mad(_9481, _9481, mad(_9465, _9465, _9467 ? 0.0f : _9470)))) < _9346)))))) ? 1065353216u : 0u);
                    precise float _9563 = _9359 * _9561;
                    float _9567 = ((_9359 == 0.0f) || (_9561 == 0.0f)) ? 0.0f : _9563;
                    precise float _9568 = mad(_9356, _9554, _9534) + mad(_9359, _9561, _9547);
                    uint _11978;
                    uint _11979;
                    uint _11980;
                    uint _11981;
                    if (9.9999997473787516355514526367188e-05f < _9568)
                    {
                        float _9571 = float(_9294 & 255u);
                        precise float _9572 = 1.0f / _9568;
                        float _9574 = float(_9296 & 255u);
                        float _9576 = float(_9292 & 255u);
                        precise float _9579 = 0.0039215688593685626983642578125f * _9571;
                        float _9581 = (_9571 == 0.0f) ? 0.0f : _9579;
                        float _9583 = float(_9498 & 255u);
                        precise float _9584 = 0.0039215688593685626983642578125f * _9574;
                        float _9586 = (_9574 == 0.0f) ? 0.0f : _9584;
                        float _9588 = float(_9290 & 255u);
                        precise float _9589 = 0.0039215688593685626983642578125f * _9576;
                        float _9591 = (_9576 == 0.0f) ? 0.0f : _9589;
                        precise float _9592 = _9581 * _9581;
                        float _9594 = (_9581 == 0.0f) ? 0.0f : _9592;
                        precise float _9595 = _9572 * _9534;
                        bool _9596 = _9572 == 0.0f;
                        float _9599 = (_9596 || (_9534 == 0.0f)) ? 0.0f : _9595;
                        precise float _9600 = _9586 * _9586;
                        precise float _9603 = _9572 * _9560;
                        float _9606 = (_9596 || (_9560 == 0.0f)) ? 0.0f : _9603;
                        precise float _9607 = 0.0039215688593685626983642578125f * _9588;
                        float _9609 = (_9588 == 0.0f) ? 0.0f : _9607;
                        precise float _9612 = _9583 * _9599;
                        bool _9614 = _9599 == 0.0f;
                        precise float _9617 = _9594 * _9599;
                        precise float _9621 = _9591 * _9591;
                        float _9623 = (_9591 == 0.0f) ? 0.0f : _9621;
                        precise float _9625 = _9572 * _9547;
                        float _9628 = (_9596 || (_9547 == 0.0f)) ? 0.0f : _9625;
                        float _9630 = float(_9508 & 255u);
                        precise float _9634 = _9609 * _9609;
                        float _9636 = (_9609 == 0.0f) ? 0.0f : _9634;
                        uint _9637 = asuint(_9636);
                        precise float _9638 = _9572 * _9567;
                        float _9641 = (_9596 || (_9567 == 0.0f)) ? 0.0f : _9638;
                        float _9644 = mad(_9630, _9641, mad(float(_9502 & 255u), _9628, mad(float(_9504 & 255u), _9606, ((_9583 == 0.0f) || _9614) ? 0.0f : _9612)));
                        uint _9645 = asuint(_9644);
                        float _9646 = mad(_9636, _9641, mad(_9623, _9628, mad((_9586 == 0.0f) ? 0.0f : _9600, _9606, ((_9594 == 0.0f) || _9614) ? 0.0f : _9617)));
                        bool _9649 = _8236 || (_420 && _9110);
                        precise float _9650 = 1.0f + _9644;
                        uint _9652 = _9649 ? asuint(_9650) : _9645;
                        precise float _9654 = asfloat(_7882) - _9646;
                        uint _9659 = _9652 | _8007;
                        uint _9665 = _9649 ? asuint(((_9659 & 2147483647u) == 0u) ? asfloat(_9659) : min(asfloat(_9652), _8006)) : _9645;
                        precise float _9677 = 1.0f / asfloat(_9649 ? asuint((((1065353216u | _9665) & 2147483647u) == 0u) ? asfloat(1065353216u & _9665) : max(1.0f, asfloat(_9665))) : _9637);
                        _11978 = _9665;
                        _11979 = 0u;
                        _11980 = asuint(_9630);
                        _11981 = _9649 ? asuint(mad(asfloat(_9649 ? asuint(_9677) : _9637), asfloat(_9649 ? asuint(_9654) : asuint(_9623)), _9646)) : asuint(_9646);
                    }
                    else
                    {
                        _11978 = _8244;
                        _11979 = 4294967295u;
                        _11980 = _9504;
                        _11981 = _7882;
                    }
                    _9685 = _11978;
                    _9686 = _11979;
                    _9687 = _11980;
                    _9688 = _11981;
                }
                bool _9689 = 4294967295u == _9686;
                bool _9690 = !_9689;
                uint _9777;
                uint _9778;
                uint _9779;
                if (_8236 || (_8837 ? (_420 ? (_9110 || _9690) : _9690) : true))
                {
                    _9777 = _9685;
                    _9778 = _9687;
                    _9779 = _9688;
                }
                else
                {
                    precise float _9695 = 1.0f / _942;
                    precise float _9698 = 1.0f / abs(asfloat(_8017));
                    precise float _9701 = 1.0f / abs(asfloat(_8064));
                    float _9702 = abs(_9116);
                    precise float _9703 = (-0.0f) - _9702;
                    precise float _9708 = 1.0f / abs(asfloat(_8069));
                    float _9710 = abs(mad(_9703, _9698, 1.0f));
                    float _9711 = abs(mad(_9703, _9695, 1.0f));
                    uint _9715 = asuint(_9710) | asuint(_9711);
                    float _9719 = ((_9715 & 2147483647u) == 0u) ? asfloat(_9715) : min(_9710, _9711);
                    float _9723 = abs(mad(_9703, _9701, 1.0f));
                    uint _9726 = asuint(_9723) | asuint(_9719);
                    float _9730 = ((_9726 & 2147483647u) == 0u) ? asfloat(_9726) : min(_9723, _9719);
                    bool _9732 = _9689 && (_9710 < _9711);
                    uint _9738 = (_247 && (_248 && (_8837 && (_420 ? (_9110 ? false : _9732) : _9732)))) ? _8052 : _7882;
                    precise float _9740 = 0.001953125f * _9702;
                    float _9745 = abs(mad(_9703, _9708, 1.0f));
                    uint _9748 = asuint(_9745) | asuint(_9730);
                    bool _9754 = _9689 && (_9723 < _9719);
                    bool _9762 = _9689 && (_9745 < _9730);
                    bool _9769 = _9689 && ((((_9748 & 2147483647u) == 0u) ? asfloat(_9748) : min(_9745, _9730)) < _8061);
                    _9777 = (_247 && (_248 && (_8083 || (_8837 && (_420 ? (_9110 ? false : _9769) : _9769))))) ? 1065353216u : asuint(clamp((_9702 == 0.0f) ? 0.0f : _9740, 0.0f, 1.0f));
                    _9778 = _9738;
                    _9779 = (_247 && (_248 && (_8837 && (_420 ? (_9110 ? false : _9762) : _9762)))) ? _8079 : ((_247 && (_248 && (_8837 && (_420 ? (_9110 ? false : _9754) : _9754)))) ? _8046 : _9738);
                }
                precise float _9783 = 0.5f + asfloat(_9777);
                uint _9792 = uint(_9783);
                uint _9798 = (((15u < _9792) ? 15u : _9792) << 8u) | uint(mad(255.0f, sqrt(asfloat(_9779)), 0.5f));
                uint _9799 = 1u | _388;
                heap_rwtex2d(min(asuint(asfloat(_39.Load<uint>((_8928 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_9799, _394)] = asfloat(_9798).xxxx;
                uint _9808 = min(asuint(asfloat(_39.Load<uint>((_303 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _9811 = 2u | _242;
                uint _9812 = 3u | _242;
                float4 _9813 = heap_tex2d(_9808).Load(int3(uint2(_240, _9811), 0u));
                float _9815 = _9813.x;
                uint _9816 = asuint(_9815);
                float4 _9817 = heap_tex2d(_9808).Load(int3(uint2(_7951, _9811), 0u));
                float _9819 = _9817.x;
                uint _9820 = asuint(_9819);
                float4 _9821 = heap_tex2d(_9808).Load(int3(uint2(_240, _9812), 0u));
                float _9823 = _9821.x;
                uint _9824 = asuint(_9823);
                float4 _9825 = heap_tex2d(_9808).Load(int3(uint2(_7951, _9812), 0u));
                float _9827 = _9825.x;
                uint _9828 = asuint(_9827);
                uint _9832 = (_247 && (_248 && (0.0f == _9815))) ? _8977 : _9816;
                uint _9836 = (_247 && (_248 && (0.0f == _9819))) ? _8977 : _9820;
                float _9837 = asfloat(_9836);
                float _9838 = asfloat(_9832);
                bool _9839 = _9837 > _9838;
                bool _9844 = _8958 ? (!_9839) : true;
                bool _9846 = _8958 ? false : (_9837 < _9838);
                uint _9849 = _9844 ? (_9846 ? _9836 : _9832) : _9836;
                uint _9853 = (_247 && (_248 && (0.0f == _9823))) ? _8977 : _9824;
                float _9854 = asfloat(_9853);
                float _9855 = asfloat(_9849);
                bool _9856 = _9854 > _9855;
                bool _9860 = _8958 ? false : (_9854 < _9855);
                uint _9865 = (_8958 ? (!_9856) : true) ? (_9860 ? _9853 : _9849) : _9853;
                uint _9869 = (_247 && (_248 && (0.0f == _9827))) ? _8977 : _9828;
                float _9870 = asfloat(_9869);
                float _9871 = asfloat(_9865);
                bool _9872 = _9870 > _9871;
                bool _9876 = _8958 ? false : (_9870 < _9871);
                uint _9877 = _9876 ? 3u : ((_8958 && _9872) ? 3u : (_9860 ? 2u : ((_8958 && _9856) ? 2u : (_9846 ? 1u : (_9844 ? 0u : ((_8958 && _9839) ? 1u : _9798))))));
                uint _9913;
                uint _9914;
                uint _9915;
                uint _9916;
                if (0u != _9877)
                {
                    precise float _9885 = 1.0f / abs(asfloat((_8958 ? (!_9872) : true) ? (_9876 ? _9869 : _9865) : _9869));
                    precise float _9887 = (-0.0f) - abs(_9815);
                    bool _9890 = abs(mad(_9887, _9885, 1.0f)) >= _8061;
                    uint _9896 = _9890 ? ((_9877 & 1u) | _240) : _240;
                    _9913 = _9896;
                    _9914 = _9890 ? asuint(float(_9896)) : _244;
                    _9915 = _9890 ? ((_247 && (_248 && (_9890 && (3u == _9877)))) ? _9828 : (_9890 ? ((_247 && (_248 && (_9890 && (2u == _9877)))) ? _9824 : _9820) : _9778)) : _9816;
                    _9916 = _9890 ? ((_9890 ? (_9877 >> 1u) : _9816) | _9811) : _9811;
                }
                else
                {
                    _9913 = _240;
                    _9914 = _244;
                    _9915 = _9816;
                    _9916 = _9811;
                }
                uint _9936 = asuint(heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_333 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_9913, _9916), 0u)).y);
                precise float _9938 = 0.5f + asfloat(_9914);
                float4 _9939 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_8215 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_9913, _9916), 0u));
                precise float _9944 = _8245 - asfloat(_9915);
                precise float _9946 = 1.0f / _9944;
                precise float _9947 = 0.5f + float(_9916);
                precise float _9948 = _8180 * _9946;
                float _9951 = (_8278 || (_9946 == 0.0f)) ? 0.0f : _9948;
                bool _9959 = _419 == 0u;
                precise float _9964 = (-0.0f) - _9951;
                float _9965 = (_247 && (_248 && ((1u == (3u & _9936)) || ((2u == (7u & _9936)) || (1u == (1u & (_9936 >> 6u))))))) ? _9964 : _9951;
                precise float _9966 = _9939.x + _9938;
                precise float _9967 = _9939.y + _9947;
                precise float _9968 = _8196 * _9966;
                float _9971 = (_8304 || (_9966 == 0.0f)) ? 0.0f : _9968;
                precise float _9972 = _8200 * _9967;
                float _9975 = (_8299 || (_9967 == 0.0f)) ? 0.0f : _9972;
                float _9976 = mad(_9971, 2.0f, -1.0f);
                bool _9980 = abs(_9976) < 1.0f;
                bool _9982 = abs(mad(_9975, 2.0f, -1.0f)) < 1.0f;
                uint _10535;
                uint _10536;
                uint _10537;
                if (_9980 ? (!_9982) : true)
                {
                    _10535 = _8244;
                    _10536 = 4294967295u;
                    _10537 = _7882;
                }
                else
                {
                    float _9999 = mad(_8248, _9971, -0.25f);
                    precise float _10002 = 1.0f + floor(mad(_8188, _9971, -0.5f));
                    precise float _10003 = 1.0f + floor(mad(_8192, _9975, -0.5f));
                    float _10004 = mad(_8273, _9975, -0.25f);
                    precise float _10018 = _8196 * _10002;
                    precise float _10022 = _8200 * _10003;
                    precise float _10027 = 1.0f / _8248;
                    precise float _10028 = 1.0f + floor(_9999);
                    precise float _10029 = 1.0f - mad(_8200, _9967, _9975);
                    precise float _10030 = _9947 + _9947;
                    float4 _10034 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_89 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_56, float2((_8304 || (_10002 == 0.0f)) ? 0.0f : _10018, (_8299 || (_10003 == 0.0f)) ? 0.0f : _10022));
                    precise float _10039 = 1.0f / _8273;
                    precise float _10040 = 1.0f + floor(_10004);
                    uint _10046 = asuint(asfloat(_39.Load<uint>((_256 >> 2u) * 4 + 0)));
                    uint4 _10050 = asuint(table_cbv(_10046, 0u));
                    uint4 _10056 = asuint(table_cbv(_10046, 1u));
                    uint4 _10062 = asuint(table_cbv(_10046, 2u));
                    uint4 _10068 = asuint(table_cbv(_10046, 3u));
                    precise float _10072 = (-0.0f) - _10030;
                    float _10073 = mad(_10072, _8200, 1.0f);
                    uint _10079 = min(asuint(asfloat(_39.Load<uint>((_176 >> 2u) * 4 + 0))), NULL_SLOT);
                    precise float _10097 = _10028 * _10027;
                    precise float _10114 = 1.0f / _8192;
                    precise float _10116 = _10040 * _10039;
                    precise float _10121 = _9938 + _9938;
                    float _10122 = abs(_9965);
                    precise float _10123 = _10122 * _8176;
                    float _10127 = ((_10122 == 0.0f) || (_8176 == 0.0f)) ? 0.0f : _10123;
                    float _10136 = frac(_10004);
                    float _10138 = (_10136 >= 1.0f) ? 0.999999940395355224609375f : _10136;
                    float4 _10141 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_89 + 192u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_56, float2(((_10028 == 0.0f) || (_10027 == 0.0f)) ? 0.0f : _10097, ((_10040 == 0.0f) || (_10039 == 0.0f)) ? 0.0f : _10116));
                    uint _10143 = asuint(_10141.x);
                    uint _10145 = asuint(_10141.y);
                    uint _10147 = asuint(_10141.z);
                    uint _10149 = asuint(_10141.w);
                    float _10150 = mad(_10121, _8196, -1.0f);
                    precise float _10156 = _10127 * _10114;
                    float _10160 = ((_10127 == 0.0f) || (_10114 == 0.0f)) ? 0.0f : _10156;
                    float _10161 = frac(_9999);
                    float _10163 = (_10161 >= 1.0f) ? 0.999999940395355224609375f : _10161;
                    precise float _10169 = asfloat(_8057) * asfloat((_247 && (_248 && (_9980 && (_9982 && (0.0f > _9965))))) ? 1090519040u : 1111490560u);
                    float _10178 = mad(asfloat(_10056.x), _9976, mad(asfloat(_10056.y), _10029, asfloat(_10056.z)));
                    precise float _10179 = _10169 * _10160;
                    float _10183 = ((_10169 == 0.0f) || (_10160 == 0.0f)) ? 0.0f : _10179;
                    precise float _10184 = 1.0f - _10138;
                    precise float _10185 = 1.0f - _10163;
                    float _10188 = mad(asfloat(_10050.x), _9976, mad(asfloat(_10050.y), _10029, asfloat(_10050.z)));
                    float _10190 = mad(asfloat(_10062.x), _9976, mad(asfloat(_10062.y), _10029, asfloat(_10062.z)));
                    float _10191 = mad(asfloat(heap_srv_raw(_10079).Load<uint>(shifted(_10079, (_583 >> 2u) * 4 + 0))), _10150, mad(_10073, asfloat(heap_srv_raw(_10079).Load<uint>(shifted(_10079, (_589 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_10079).Load<uint>(shifted(_10079, (_595 >> 2u) * 4 + 0)))));
                    precise float _10192 = _10184 * _10163;
                    bool _10193 = _10184 == 0.0f;
                    bool _10194 = _10163 == 0.0f;
                    float _10196 = (_10193 || _10194) ? 0.0f : _10192;
                    precise float _10197 = _10184 * _10185;
                    bool _10198 = _10185 == 0.0f;
                    float _10200 = (_10193 || _10198) ? 0.0f : _10197;
                    precise float _10202 = _10138 * _10163;
                    bool _10203 = _10138 == 0.0f;
                    float _10205 = (_10203 || _10194) ? 0.0f : _10202;
                    precise float _10206 = _10185 * _10138;
                    float _10208 = (_10198 || _10203) ? 0.0f : _10206;
                    float _10209 = mad(asfloat(heap_srv_raw(_10079).Load<uint>(shifted(_10079, (_566 >> 2u) * 4 + 0))), _10150, mad(_10073, asfloat(heap_srv_raw(_10079).Load<uint>(shifted(_10079, (_571 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_10079).Load<uint>(shifted(_10079, (_577 >> 2u) * 4 + 0)))));
                    float _10210 = mad(asfloat(heap_srv_raw(_10079).Load<uint>(shifted(_10079, (_625 >> 2u) * 4 + 0))), _10150, mad(_10073, asfloat(heap_srv_raw(_10079).Load<uint>(shifted(_10079, (_631 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_10079).Load<uint>(shifted(_10079, (_637 >> 2u) * 4 + 0)))));
                    float _10211 = abs(_10034.z);
                    precise float _10212 = _10178 * _10211;
                    bool _10213 = _10178 == 0.0f;
                    bool _10214 = _10211 == 0.0f;
                    float _10217 = abs(_10034.y);
                    precise float _10218 = _10178 * _10217;
                    bool _10219 = _10217 == 0.0f;
                    float _10222 = abs(_10034.w);
                    precise float _10223 = _10188 * _10222;
                    bool _10224 = _10188 == 0.0f;
                    bool _10225 = _10222 == 0.0f;
                    precise float _10228 = _10178 * _10222;
                    precise float _10231 = _10190 * _10222;
                    bool _10232 = _10190 == 0.0f;
                    precise float _10235 = _10188 * _10211;
                    precise float _10238 = (-0.0f) - ((_10213 || _10214) ? 0.0f : _10212);
                    float _10240 = abs(_10034.x);
                    precise float _10241 = _10178 * _10240;
                    bool _10242 = _10240 == 0.0f;
                    precise float _10245 = _10188 * _10240;
                    precise float _10248 = _10188 * _10217;
                    precise float _10251 = (-0.0f) - ((_10213 || _10219) ? 0.0f : _10218);
                    precise float _10253 = (-0.0f) - ((_10213 || _10225) ? 0.0f : _10228);
                    precise float _10255 = _10190 * _10211;
                    precise float _10258 = (-0.0f) - ((_10224 || _10214) ? 0.0f : _10235);
                    float _10260 = asfloat(_10068.y);
                    precise float _10261 = _10260 + mad(_10191, _10122, _10238);
                    precise float _10262 = (-0.0f) - ((_10213 || _10242) ? 0.0f : _10241);
                    precise float _10264 = _10190 * _10217;
                    precise float _10267 = (-0.0f) - ((_10224 || _10219) ? 0.0f : _10248);
                    precise float _10269 = _10260 + mad(_10191, _10122, _10251);
                    precise float _10270 = (-0.0f) - ((_10232 || _10214) ? 0.0f : _10255);
                    precise float _10272 = (-0.0f) - ((_10224 || _10225) ? 0.0f : _10223);
                    precise float _10274 = _10260 + mad(_10191, _10122, _10253);
                    precise float _10275 = (-0.0f) - _8260;
                    precise float _10276 = _10275 * _10261;
                    bool _10277 = _10275 == 0.0f;
                    bool _10278 = _10261 == 0.0f;
                    float _10281 = asfloat(_10068.x);
                    precise float _10282 = _10281 + mad(_10209, _10122, _10258);
                    precise float _10283 = _10261 * _10261;
                    precise float _10285 = _10190 * _10240;
                    precise float _10288 = (-0.0f) - ((_10224 || _10242) ? 0.0f : _10245);
                    precise float _10290 = _10275 * _10269;
                    bool _10291 = _10269 == 0.0f;
                    precise float _10294 = _10281 + mad(_10209, _10122, _10267);
                    precise float _10295 = _10269 * _10269;
                    precise float _10297 = _10260 + mad(_10191, _10122, _10262);
                    precise float _10298 = (-0.0f) - ((_10232 || _10219) ? 0.0f : _10264);
                    precise float _10300 = (-0.0f) - ((_10232 || _10225) ? 0.0f : _10231);
                    precise float _10302 = _10281 + mad(_10209, _10122, _10272);
                    precise float _10303 = _10275 * _10274;
                    bool _10304 = _10274 == 0.0f;
                    precise float _10307 = _10274 * _10274;
                    float _10309 = asfloat(_10068.z);
                    precise float _10310 = _10309 + mad(_10210, _10122, _10270);
                    precise float _10311 = (-0.0f) - _8254;
                    precise float _10314 = (-0.0f) - ((_10232 || _10242) ? 0.0f : _10285);
                    precise float _10316 = _10281 + mad(_10209, _10122, _10288);
                    precise float _10317 = _10275 * _10297;
                    bool _10318 = _10297 == 0.0f;
                    precise float _10321 = _10297 * _10297;
                    precise float _10323 = _10309 + mad(_10210, _10122, _10298);
                    precise float _10326 = _10309 + mad(_10210, _10122, _10300);
                    precise float _10329 = (-0.0f) - _8266;
                    float _10330 = mad(_10329, _10310, mad(_10311, _10282, (_10277 || _10278) ? 0.0f : _10276));
                    precise float _10332 = _10309 + mad(_10210, _10122, _10314);
                    float _10335 = mad(_10329, _10323, mad(_10311, _10294, (_10277 || _10291) ? 0.0f : _10290));
                    float _10337 = mad(_10329, _10326, mad(_10311, _10302, (_10277 || _10304) ? 0.0f : _10303));
                    precise float _10339 = (-0.0f) - _10330;
                    float _10341 = mad(_10329, _10332, mad(_10311, _10316, (_10277 || _10318) ? 0.0f : _10317));
                    precise float _10343 = (-0.0f) - _10335;
                    precise float _10345 = (-0.0f) - _10337;
                    uint _10349 = (_10147 >> 8u) & 15u;
                    precise float _10350 = (-0.0f) - _10341;
                    uint _10353 = (_10145 >> 8u) & 15u;
                    uint _10355 = (_10149 >> 8u) & 15u;
                    uint _10359 = (_10143 >> 8u) & 15u;
                    float _10381 = asfloat((_247 && (_248 && (_9980 && (_9982 && ((0u != _10349) && (sqrt(mad(_10339, _10330, mad(_10310, _10310, mad(_10282, _10282, _10278 ? 0.0f : _10283)))) < _10183)))))) ? 1065353216u : 0u);
                    precise float _10382 = _10196 * _10381;
                    float _10386 = ((_10196 == 0.0f) || (_10381 == 0.0f)) ? 0.0f : _10382;
                    float _10393 = asfloat((_247 && (_248 && (_9980 && (_9982 && ((0u != _10353) && (sqrt(mad(_10343, _10335, mad(_10323, _10323, mad(_10294, _10294, _10291 ? 0.0f : _10295)))) < _10183)))))) ? 1065353216u : 0u);
                    precise float _10394 = _10205 * _10393;
                    float _10398 = ((_10205 == 0.0f) || (_10393 == 0.0f)) ? 0.0f : _10394;
                    float _10405 = asfloat((_247 && (_248 && (_9980 && (_9982 && ((0u != _10355) && (sqrt(mad(_10345, _10337, mad(_10326, _10326, mad(_10302, _10302, _10304 ? 0.0f : _10307)))) < _10183)))))) ? 1065353216u : 0u);
                    precise float _10407 = _10200 * _10405;
                    float _10411 = ((_10200 == 0.0f) || (_10405 == 0.0f)) ? 0.0f : _10407;
                    float _10412 = asfloat((_247 && (_248 && (_9980 && (_9982 && ((0u != _10359) && (sqrt(mad(_10350, _10341, mad(_10332, _10332, mad(_10316, _10316, _10318 ? 0.0f : _10321)))) < _10183)))))) ? 1065353216u : 0u);
                    precise float _10414 = _10208 * _10412;
                    float _10418 = ((_10208 == 0.0f) || (_10412 == 0.0f)) ? 0.0f : _10414;
                    precise float _10419 = mad(_10200, _10405, _10386) + mad(_10208, _10412, _10398);
                    uint _11975;
                    uint _11976;
                    uint _11977;
                    if (9.9999997473787516355514526367188e-05f < _10419)
                    {
                        float _10422 = float(_10147 & 255u);
                        precise float _10423 = 1.0f / _10419;
                        float _10425 = float(_10149 & 255u);
                        float _10427 = float(_10145 & 255u);
                        precise float _10430 = 0.0039215688593685626983642578125f * _10422;
                        float _10432 = (_10422 == 0.0f) ? 0.0f : _10430;
                        float _10434 = float(_10349 & 255u);
                        precise float _10435 = 0.0039215688593685626983642578125f * _10425;
                        float _10437 = (_10425 == 0.0f) ? 0.0f : _10435;
                        float _10439 = float(_10143 & 255u);
                        precise float _10440 = 0.0039215688593685626983642578125f * _10427;
                        float _10442 = (_10427 == 0.0f) ? 0.0f : _10440;
                        precise float _10443 = _10432 * _10432;
                        float _10445 = (_10432 == 0.0f) ? 0.0f : _10443;
                        precise float _10446 = _10423 * _10386;
                        bool _10447 = _10423 == 0.0f;
                        float _10450 = (_10447 || (_10386 == 0.0f)) ? 0.0f : _10446;
                        precise float _10451 = _10437 * _10437;
                        precise float _10454 = _10423 * _10411;
                        float _10457 = (_10447 || (_10411 == 0.0f)) ? 0.0f : _10454;
                        precise float _10460 = 0.0039215688593685626983642578125f * _10439;
                        float _10462 = (_10439 == 0.0f) ? 0.0f : _10460;
                        precise float _10463 = _10434 * _10450;
                        bool _10465 = _10450 == 0.0f;
                        precise float _10468 = _10445 * _10450;
                        precise float _10472 = _10442 * _10442;
                        float _10474 = (_10442 == 0.0f) ? 0.0f : _10472;
                        precise float _10476 = _10423 * _10398;
                        float _10479 = (_10447 || (_10398 == 0.0f)) ? 0.0f : _10476;
                        precise float _10484 = _10462 * _10462;
                        precise float _10487 = _10423 * _10418;
                        float _10490 = (_10447 || (_10418 == 0.0f)) ? 0.0f : _10487;
                        uint _10491 = asuint(_10490);
                        float _10494 = mad(float(_10359 & 255u), _10490, mad(float(_10353 & 255u), _10479, mad(float(_10355 & 255u), _10457, ((_10434 == 0.0f) || _10465) ? 0.0f : _10463)));
                        uint _10495 = asuint(_10494);
                        float _10496 = mad((_10462 == 0.0f) ? 0.0f : _10484, _10490, mad(_10474, _10479, mad((_10437 == 0.0f) ? 0.0f : _10451, _10457, ((_10445 == 0.0f) || _10465) ? 0.0f : _10468)));
                        bool _10499 = _8236 || (_9959 && _422);
                        precise float _10500 = 1.0f + _10494;
                        uint _10502 = _10499 ? asuint(_10500) : _10495;
                        precise float _10504 = asfloat(_7882) - _10496;
                        uint _10509 = _10502 | _8007;
                        uint _10515 = _10499 ? asuint(((_10509 & 2147483647u) == 0u) ? asfloat(_10509) : min(asfloat(_10502), _8006)) : _10495;
                        precise float _10527 = 1.0f / asfloat(_10499 ? asuint((((1065353216u | _10515) & 2147483647u) == 0u) ? asfloat(1065353216u & _10515) : max(1.0f, asfloat(_10515))) : _10491);
                        _11975 = _10515;
                        _11976 = 0u;
                        _11977 = _10499 ? asuint(mad(asfloat(_10499 ? asuint(_10527) : _10491), asfloat(_10499 ? asuint(_10504) : asuint(_10474)), _10496)) : asuint(_10496);
                    }
                    else
                    {
                        _11975 = _8244;
                        _11976 = 4294967295u;
                        _11977 = _7882;
                    }
                    _10535 = _11975;
                    _10536 = _11976;
                    _10537 = _11977;
                }
                bool _10538 = 4294967295u == _10536;
                bool _10539 = !_10538;
                uint _10626;
                uint _10627;
                if (_8236 || (_8837 ? (_9959 ? (_422 || _10539) : _10539) : true))
                {
                    _10626 = _10535;
                    _10627 = _10537;
                }
                else
                {
                    precise float _10544 = 1.0f / _942;
                    precise float _10547 = 1.0f / abs(asfloat(_8017));
                    precise float _10550 = 1.0f / abs(asfloat(_8064));
                    float _10551 = abs(_9965);
                    precise float _10552 = (-0.0f) - _10551;
                    precise float _10556 = 1.0f / abs(asfloat(_8069));
                    float _10559 = abs(mad(_10552, _10547, 1.0f));
                    float _10560 = abs(mad(_10552, _10544, 1.0f));
                    uint _10564 = asuint(_10559) | asuint(_10560);
                    float _10568 = ((_10564 & 2147483647u) == 0u) ? asfloat(_10564) : min(_10559, _10560);
                    float _10572 = abs(mad(_10552, _10550, 1.0f));
                    uint _10575 = asuint(_10572) | asuint(_10568);
                    float _10579 = ((_10575 & 2147483647u) == 0u) ? asfloat(_10575) : min(_10572, _10568);
                    bool _10581 = _10538 && (_10559 < _10560);
                    precise float _10589 = 0.001953125f * _10551;
                    float _10594 = abs(mad(_10552, _10556, 1.0f));
                    uint _10597 = asuint(_10594) | asuint(_10579);
                    bool _10603 = _10538 && (_10572 < _10568);
                    bool _10611 = _10538 && (_10594 < _10579);
                    bool _10618 = _10538 && ((((_10597 & 2147483647u) == 0u) ? asfloat(_10597) : min(_10594, _10579)) < _8061);
                    _10626 = (_247 && (_248 && (_8083 || (_8837 && (_9959 ? (_422 ? false : _10618) : _10618))))) ? 1065353216u : asuint(clamp((_10551 == 0.0f) ? 0.0f : _10589, 0.0f, 1.0f));
                    _10627 = (_247 && (_248 && (_8837 && (_9959 ? (_422 ? false : _10611) : _10611)))) ? _8079 : ((_247 && (_248 && (_8837 && (_9959 ? (_422 ? false : _10603) : _10603)))) ? _8046 : ((_247 && (_248 && (_8837 && (_9959 ? (_422 ? false : _10581) : _10581)))) ? _8052 : _7882));
                }
                precise float _10631 = 0.5f + asfloat(_10626);
                uint _10640 = 1u | _394;
                uint _10641 = uint(_10631);
                uint _10644 = (15u < _10641) ? 15u : _10641;
                heap_rwtex2d(min(asuint(asfloat(_39.Load<uint>((_8928 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_388, _10640)] = asfloat((_10644 << 8u) | uint(mad(255.0f, sqrt(asfloat(_10627)), 0.5f))).xxxx;
                uint _10656 = min(asuint(asfloat(_39.Load<uint>((_303 >> 2u) * 4 + 0))), NULL_SLOT);
                float4 _10659 = heap_tex2d(_10656).Load(int3(uint2(_8956, _9811), 0u));
                float _10661 = _10659.x;
                uint _10662 = asuint(_10661);
                float4 _10663 = heap_tex2d(_10656).Load(int3(uint2(_8957, _9811), 0u));
                float _10665 = _10663.x;
                uint _10666 = asuint(_10665);
                float4 _10667 = heap_tex2d(_10656).Load(int3(uint2(_8956, _9812), 0u));
                float _10669 = _10667.x;
                uint _10670 = asuint(_10669);
                float4 _10671 = heap_tex2d(_10656).Load(int3(uint2(_8957, _9812), 0u));
                float _10673 = _10671.x;
                uint _10674 = asuint(_10673);
                uint _10678 = (_247 && (_248 && (0.0f == _10661))) ? _8038 : _10662;
                uint _10682 = (_247 && (_248 && (0.0f == _10665))) ? _8038 : _10666;
                float _10683 = asfloat(_10682);
                float _10684 = asfloat(_10678);
                bool _10685 = _10683 > _10684;
                bool _10690 = _8001 ? (!_10685) : true;
                bool _10692 = _8001 ? false : (_10683 < _10684);
                uint _10695 = _10690 ? (_10692 ? _10682 : _10678) : _10682;
                uint _10699 = (_247 && (_248 && (0.0f == _10669))) ? _8038 : _10670;
                float _10700 = asfloat(_10699);
                float _10701 = asfloat(_10695);
                bool _10702 = _10700 > _10701;
                bool _10706 = _8001 ? false : (_10700 < _10701);
                uint _10711 = (_8001 ? (!_10702) : true) ? (_10706 ? _10699 : _10695) : _10699;
                uint _10715 = (_247 && (_248 && (0.0f == _10673))) ? _8038 : _10674;
                float _10716 = asfloat(_10715);
                float _10717 = asfloat(_10711);
                bool _10718 = _10716 > _10717;
                bool _10722 = _8001 ? false : (_10716 < _10717);
                uint _10723 = _10722 ? 3u : ((_8001 && _10718) ? 3u : (_10706 ? 2u : ((_8001 && _10702) ? 2u : (_10692 ? 1u : (_10690 ? 0u : ((_8001 && _10685) ? 1u : _9812))))));
                uint _10756;
                uint _10757;
                uint _10758;
                if (0u != _10723)
                {
                    precise float _10731 = 1.0f / abs(asfloat((_8001 ? (!_10718) : true) ? (_10722 ? _10715 : _10711) : _10715));
                    precise float _10733 = (-0.0f) - abs(_10661);
                    bool _10736 = abs(mad(_10733, _10731, 1.0f)) >= _8061;
                    _10756 = _10736 ? ((_247 && (_248 && (_10736 && (3u == _10723)))) ? _10674 : (_10736 ? ((_247 && (_248 && (_10736 && (2u == _10723)))) ? _10670 : _10666) : _10644)) : _10662;
                    _10757 = _10736 ? ((_10723 & 1u) | _8956) : _8956;
                    _10758 = _10736 ? ((_10736 ? (_10723 >> 1u) : _10662) | _9811) : _9811;
                }
                else
                {
                    _10756 = _10662;
                    _10757 = _8956;
                    _10758 = _9811;
                }
                precise float _10770 = _8245 - asfloat(_10756);
                precise float _10771 = 0.5f + float(_10757);
                precise float _10772 = 0.5f + float(_10758);
                precise float _10773 = 1.0f / _10770;
                precise float _10774 = _8180 * _10773;
                float _10777 = (_8278 || (_10773 == 0.0f)) ? 0.0f : _10774;
                float4 _10778 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_8215 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_10757, _10758), 0u));
                uint _10793 = asuint(heap_tex2d(min(asuint(asfloat(_39.Load<uint>((_333 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_10757, _10758), 0u)).y);
                precise float _10794 = _10778.x + _10771;
                precise float _10795 = _10778.y + _10772;
                precise float _10797 = _8196 * _10794;
                float _10800 = (_8304 || (_10794 == 0.0f)) ? 0.0f : _10797;
                precise float _10803 = _8200 * _10795;
                float _10806 = (_8299 || (_10795 == 0.0f)) ? 0.0f : _10803;
                float _10808 = mad(_10800, 2.0f, -1.0f);
                bool _10814 = abs(_10808) < 1.0f;
                bool _10816 = abs(mad(_10806, 2.0f, -1.0f)) < 1.0f;
                precise float _10821 = (-0.0f) - _10777;
                float _10822 = (_247 && (_248 && ((1u == (3u & _10793)) || ((2u == (7u & _10793)) || (1u == (1u & (_10793 >> 6u))))))) ? _10821 : _10777;
                uint _11376;
                uint _11377;
                uint _11378;
                if (_10814 ? (!_10816) : true)
                {
                    _11376 = 4294967295u;
                    _11377 = _8244;
                    _11378 = _7882;
                }
                else
                {
                    precise float _10840 = 1.0f / _8248;
                    float _10841 = mad(_8248, _10800, -0.25f);
                    float _10844 = mad(_8273, _10806, -0.25f);
                    precise float _10845 = 1.0f + floor(mad(_8188, _10800, -0.5f));
                    precise float _10846 = 1.0f + floor(mad(_8192, _10806, -0.5f));
                    precise float _10859 = _8196 * _10845;
                    precise float _10863 = _8200 * _10846;
                    precise float _10867 = 1.0f / _8273;
                    precise float _10870 = _10772 + _10772;
                    uint _10876 = asuint(asfloat(_39.Load<uint>((_256 >> 2u) * 4 + 0)));
                    uint4 _10880 = asuint(table_cbv(_10876, 0u));
                    uint4 _10886 = asuint(table_cbv(_10876, 1u));
                    uint4 _10892 = asuint(table_cbv(_10876, 2u));
                    uint4 _10898 = asuint(table_cbv(_10876, 3u));
                    float4 _10905 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_89 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_56, float2((_8304 || (_10845 == 0.0f)) ? 0.0f : _10859, (_8299 || (_10846 == 0.0f)) ? 0.0f : _10863));
                    precise float _10910 = 1.0f + floor(_10841);
                    precise float _10911 = 1.0f + floor(_10844);
                    precise float _10912 = (-0.0f) - _10870;
                    float _10913 = mad(_10912, _8200, 1.0f);
                    uint _10919 = min(asuint(asfloat(_39.Load<uint>((_176 >> 2u) * 4 + 0))), NULL_SLOT);
                    precise float _10949 = _10910 * _10840;
                    precise float _10954 = _10911 * _10867;
                    precise float _10967 = 1.0f / _8192;
                    float4 _10971 = heap_tex2d(min(asuint(asfloat(_39.Load<uint>((min((((_89 + 192u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).GatherRed(_56, float2(((_10910 == 0.0f) || (_10840 == 0.0f)) ? 0.0f : _10949, ((_10911 == 0.0f) || (_10867 == 0.0f)) ? 0.0f : _10954));
                    uint _10973 = asuint(_10971.x);
                    uint _10975 = asuint(_10971.y);
                    uint _10977 = asuint(_10971.z);
                    uint _10979 = asuint(_10971.w);
                    precise float _10980 = 1.0f - mad(_8200, _10795, _10806);
                    precise float _10981 = _10771 + _10771;
                    float _10982 = abs(_10822);
                    precise float _10983 = _10982 * _8176;
                    float _10987 = ((_10982 == 0.0f) || (_8176 == 0.0f)) ? 0.0f : _10983;
                    float _11002 = mad(_10981, _8196, -1.0f);
                    precise float _11005 = asfloat(_8057) * asfloat((_247 && (_248 && (_10814 && (_10816 && (0.0f > _10822))))) ? 1090519040u : 1111490560u);
                    float _11006 = frac(_10844);
                    float _11008 = (_11006 >= 1.0f) ? 0.999999940395355224609375f : _11006;
                    float _11009 = frac(_10841);
                    float _11011 = (_11009 >= 1.0f) ? 0.999999940395355224609375f : _11009;
                    precise float _11012 = _10987 * _10967;
                    float _11016 = ((_10987 == 0.0f) || (_10967 == 0.0f)) ? 0.0f : _11012;
                    float _11019 = mad(asfloat(_10880.x), _10808, mad(asfloat(_10880.y), _10980, asfloat(_10880.z)));
                    float _11022 = mad(asfloat(_10886.x), _10808, mad(asfloat(_10886.y), _10980, asfloat(_10886.z)));
                    precise float _11023 = _11005 * _11016;
                    float _11027 = ((_11005 == 0.0f) || (_11016 == 0.0f)) ? 0.0f : _11023;
                    precise float _11028 = 1.0f - _11008;
                    precise float _11029 = 1.0f - _11011;
                    float _11032 = mad(asfloat(_10892.x), _10808, mad(asfloat(_10892.y), _10980, asfloat(_10892.z)));
                    float _11033 = mad(asfloat(heap_srv_raw(_10919).Load<uint>(shifted(_10919, (_566 >> 2u) * 4 + 0))), _11002, mad(_10913, asfloat(heap_srv_raw(_10919).Load<uint>(shifted(_10919, (_571 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_10919).Load<uint>(shifted(_10919, (_577 >> 2u) * 4 + 0)))));
                    float _11034 = mad(asfloat(heap_srv_raw(_10919).Load<uint>(shifted(_10919, (_583 >> 2u) * 4 + 0))), _11002, mad(_10913, asfloat(heap_srv_raw(_10919).Load<uint>(shifted(_10919, (_589 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_10919).Load<uint>(shifted(_10919, (_595 >> 2u) * 4 + 0)))));
                    precise float _11035 = _11028 * _11011;
                    bool _11036 = _11028 == 0.0f;
                    bool _11037 = _11011 == 0.0f;
                    float _11039 = (_11036 || _11037) ? 0.0f : _11035;
                    precise float _11040 = _11028 * _11029;
                    bool _11041 = _11029 == 0.0f;
                    float _11043 = (_11036 || _11041) ? 0.0f : _11040;
                    precise float _11044 = _11029 * _11008;
                    bool _11045 = _11008 == 0.0f;
                    float _11047 = (_11041 || _11045) ? 0.0f : _11044;
                    precise float _11048 = _11008 * _11011;
                    float _11050 = (_11045 || _11037) ? 0.0f : _11048;
                    float _11051 = mad(asfloat(heap_srv_raw(_10919).Load<uint>(shifted(_10919, (_625 >> 2u) * 4 + 0))), _11002, mad(_10913, asfloat(heap_srv_raw(_10919).Load<uint>(shifted(_10919, (_631 >> 2u) * 4 + 0))), asfloat(heap_srv_raw(_10919).Load<uint>(shifted(_10919, (_637 >> 2u) * 4 + 0)))));
                    float _11052 = abs(_10905.z);
                    precise float _11053 = _11019 * _11052;
                    bool _11054 = _11019 == 0.0f;
                    bool _11055 = _11052 == 0.0f;
                    precise float _11058 = _11022 * _11052;
                    bool _11059 = _11022 == 0.0f;
                    precise float _11062 = _11032 * _11052;
                    bool _11063 = _11032 == 0.0f;
                    float _11066 = abs(_10905.w);
                    precise float _11067 = _11019 * _11066;
                    bool _11068 = _11066 == 0.0f;
                    precise float _11071 = _11022 * _11066;
                    precise float _11074 = _11032 * _11066;
                    precise float _11077 = (-0.0f) - ((_11054 || _11055) ? 0.0f : _11053);
                    float _11079 = abs(_10905.y);
                    precise float _11080 = _11022 * _11079;
                    bool _11081 = _11079 == 0.0f;
                    precise float _11084 = (-0.0f) - ((_11059 || _11055) ? 0.0f : _11058);
                    precise float _11086 = (-0.0f) - ((_11063 || _11055) ? 0.0f : _11062);
                    float _11088 = abs(_10905.x);
                    precise float _11089 = _11019 * _11088;
                    bool _11090 = _11088 == 0.0f;
                    precise float _11093 = _11022 * _11088;
                    precise float _11096 = _11019 * _11079;
                    precise float _11099 = (-0.0f) - ((_11059 || _11081) ? 0.0f : _11080);
                    precise float _11101 = (-0.0f) - ((_11059 || _11068) ? 0.0f : _11071);
                    float _11103 = asfloat(_10898.y);
                    precise float _11104 = _11103 + mad(_11034, _10982, _11084);
                    precise float _11105 = (-0.0f) - ((_11054 || _11068) ? 0.0f : _11067);
                    precise float _11107 = _11032 * _11079;
                    precise float _11110 = (-0.0f) - ((_11059 || _11090) ? 0.0f : _11093);
                    precise float _11112 = (-0.0f) - ((_11054 || _11081) ? 0.0f : _11096);
                    precise float _11114 = (-0.0f) - ((_11054 || _11090) ? 0.0f : _11089);
                    precise float _11116 = _11103 + mad(_11034, _10982, _11099);
                    precise float _11117 = _11103 + mad(_11034, _10982, _11101);
                    precise float _11118 = (-0.0f) - _8260;
                    precise float _11119 = _11118 * _11104;
                    bool _11120 = _11118 == 0.0f;
                    bool _11121 = _11104 == 0.0f;
                    float _11124 = asfloat(_10898.x);
                    precise float _11125 = _11124 + mad(_11033, _10982, _11077);
                    precise float _11126 = _11104 * _11104;
                    precise float _11128 = (-0.0f) - ((_11063 || _11081) ? 0.0f : _11107);
                    precise float _11130 = _11032 * _11088;
                    precise float _11133 = _11118 * _11116;
                    bool _11134 = _11116 == 0.0f;
                    precise float _11137 = _11124 + mad(_11033, _10982, _11112);
                    precise float _11138 = _11116 * _11116;
                    precise float _11140 = _11103 + mad(_11034, _10982, _11110);
                    precise float _11141 = (-0.0f) - ((_11063 || _11068) ? 0.0f : _11074);
                    precise float _11143 = _11124 + mad(_11033, _10982, _11105);
                    precise float _11144 = _11118 * _11117;
                    bool _11145 = _11117 == 0.0f;
                    precise float _11148 = _11117 * _11117;
                    float _11150 = asfloat(_10898.z);
                    precise float _11151 = _11150 + mad(_11051, _10982, _11086);
                    precise float _11152 = (-0.0f) - _8254;
                    precise float _11155 = (-0.0f) - ((_11063 || _11090) ? 0.0f : _11130);
                    precise float _11157 = _11118 * _11140;
                    bool _11158 = _11140 == 0.0f;
                    precise float _11161 = _11124 + mad(_11033, _10982, _11114);
                    precise float _11162 = _11140 * _11140;
                    precise float _11164 = _11150 + mad(_11051, _10982, _11128);
                    precise float _11167 = _11150 + mad(_11051, _10982, _11141);
                    precise float _11170 = (-0.0f) - _8266;
                    float _11171 = mad(_11170, _11151, mad(_11152, _11125, (_11120 || _11121) ? 0.0f : _11119));
                    precise float _11173 = _11150 + mad(_11051, _10982, _11155);
                    float _11176 = mad(_11170, _11164, mad(_11152, _11137, (_11120 || _11134) ? 0.0f : _11133));
                    float _11178 = mad(_11170, _11167, mad(_11152, _11143, (_11120 || _11145) ? 0.0f : _11144));
                    precise float _11180 = (-0.0f) - _11171;
                    float _11182 = mad(_11170, _11173, mad(_11152, _11161, (_11120 || _11158) ? 0.0f : _11157));
                    precise float _11184 = (-0.0f) - _11176;
                    precise float _11186 = (-0.0f) - _11178;
                    uint _11190 = (_10977 >> 8u) & 15u;
                    precise float _11191 = (-0.0f) - _11182;
                    uint _11194 = (_10975 >> 8u) & 15u;
                    uint _11196 = (_10979 >> 8u) & 15u;
                    uint _11200 = (_10973 >> 8u) & 15u;
                    float _11221 = asfloat((_247 && (_248 && (_10814 && (_10816 && ((0u != _11190) && (sqrt(mad(_11180, _11171, mad(_11151, _11151, mad(_11125, _11125, _11121 ? 0.0f : _11126)))) < _11027)))))) ? 1065353216u : 0u);
                    precise float _11222 = _11039 * _11221;
                    float _11226 = ((_11039 == 0.0f) || (_11221 == 0.0f)) ? 0.0f : _11222;
                    float _11234 = asfloat((_247 && (_248 && (_10814 && (_10816 && ((0u != _11194) && (sqrt(mad(_11184, _11176, mad(_11164, _11164, mad(_11137, _11137, _11134 ? 0.0f : _11138)))) < _11027)))))) ? 1065353216u : 0u);
                    precise float _11235 = _11050 * _11234;
                    float _11239 = ((_11050 == 0.0f) || (_11234 == 0.0f)) ? 0.0f : _11235;
                    float _11246 = asfloat((_247 && (_248 && (_10814 && (_10816 && ((0u != _11196) && (sqrt(mad(_11186, _11178, mad(_11167, _11167, mad(_11143, _11143, _11145 ? 0.0f : _11148)))) < _11027)))))) ? 1065353216u : 0u);
                    precise float _11247 = _11043 * _11246;
                    float _11251 = ((_11043 == 0.0f) || (_11246 == 0.0f)) ? 0.0f : _11247;
                    float _11253 = asfloat((_247 && (_248 && (_10814 && (_10816 && ((0u != _11200) && (sqrt(mad(_11191, _11182, mad(_11173, _11173, mad(_11161, _11161, _11158 ? 0.0f : _11162)))) < _11027)))))) ? 1065353216u : 0u);
                    precise float _11255 = _11047 * _11253;
                    float _11259 = ((_11047 == 0.0f) || (_11253 == 0.0f)) ? 0.0f : _11255;
                    precise float _11260 = mad(_11043, _11246, _11226) + mad(_11047, _11253, _11239);
                    uint _11972;
                    uint _11973;
                    uint _11974;
                    if (9.9999997473787516355514526367188e-05f < _11260)
                    {
                        float _11263 = float(_10977 & 255u);
                        precise float _11264 = 1.0f / _11260;
                        float _11266 = float(_10979 & 255u);
                        float _11268 = float(_10975 & 255u);
                        precise float _11271 = 0.0039215688593685626983642578125f * _11263;
                        float _11273 = (_11263 == 0.0f) ? 0.0f : _11271;
                        float _11275 = float(_11190 & 255u);
                        precise float _11276 = 0.0039215688593685626983642578125f * _11266;
                        float _11278 = (_11266 == 0.0f) ? 0.0f : _11276;
                        float _11280 = float(_10973 & 255u);
                        precise float _11281 = 0.0039215688593685626983642578125f * _11268;
                        float _11283 = (_11268 == 0.0f) ? 0.0f : _11281;
                        precise float _11284 = _11273 * _11273;
                        float _11286 = (_11273 == 0.0f) ? 0.0f : _11284;
                        precise float _11287 = _11264 * _11226;
                        bool _11288 = _11264 == 0.0f;
                        float _11291 = (_11288 || (_11226 == 0.0f)) ? 0.0f : _11287;
                        precise float _11292 = _11278 * _11278;
                        precise float _11295 = _11264 * _11251;
                        float _11298 = (_11288 || (_11251 == 0.0f)) ? 0.0f : _11295;
                        precise float _11299 = _11264 * _11239;
                        float _11302 = (_11288 || (_11239 == 0.0f)) ? 0.0f : _11299;
                        precise float _11305 = _11275 * _11291;
                        bool _11307 = _11291 == 0.0f;
                        precise float _11310 = _11286 * _11291;
                        precise float _11314 = 0.0039215688593685626983642578125f * _11280;
                        float _11316 = (_11280 == 0.0f) ? 0.0f : _11314;
                        precise float _11317 = _11283 * _11283;
                        float _11321 = float(_11200 & 255u);
                        precise float _11325 = _11316 * _11316;
                        precise float _11328 = _11264 * _11259;
                        float _11331 = (_11288 || (_11259 == 0.0f)) ? 0.0f : _11328;
                        uint _11332 = asuint(_11331);
                        float _11335 = mad(_11321, _11331, mad(float(_11194 & 255u), _11302, mad(float(_11196 & 255u), _11298, ((_11275 == 0.0f) || _11307) ? 0.0f : _11305)));
                        uint _11336 = asuint(_11335);
                        float _11337 = mad((_11316 == 0.0f) ? 0.0f : _11325, _11331, mad((_11283 == 0.0f) ? 0.0f : _11317, _11302, mad((_11278 == 0.0f) ? 0.0f : _11292, _11298, ((_11286 == 0.0f) || _11307) ? 0.0f : _11310)));
                        bool _11340 = _8236 || (_420 && _422);
                        precise float _11341 = 1.0f + _11335;
                        uint _11343 = _11340 ? asuint(_11341) : _11336;
                        precise float _11345 = asfloat(_7882) - _11337;
                        uint _11350 = _11343 | _8007;
                        uint _11356 = _11340 ? asuint(((_11350 & 2147483647u) == 0u) ? asfloat(_11350) : min(asfloat(_11343), _8006)) : _11336;
                        precise float _11368 = 1.0f / asfloat(_11340 ? asuint((((1065353216u | _11356) & 2147483647u) == 0u) ? asfloat(1065353216u & _11356) : max(1.0f, asfloat(_11356))) : _11332);
                        _11972 = 0u;
                        _11973 = _11356;
                        _11974 = _11340 ? asuint(mad(asfloat(_11340 ? asuint(_11368) : _11332), asfloat(_11340 ? asuint(_11345) : asuint(_11321)), _11337)) : asuint(_11337);
                    }
                    else
                    {
                        _11972 = 4294967295u;
                        _11973 = _8244;
                        _11974 = _7882;
                    }
                    _11376 = _11972;
                    _11377 = _11973;
                    _11378 = _11974;
                }
                bool _11379 = 4294967295u == _11376;
                bool _11380 = !_11379;
                uint _11467;
                uint _11468;
                if (_8236 || (_8837 ? (_420 ? (_422 || _11380) : _11380) : true))
                {
                    _11467 = _11377;
                    _11468 = _11378;
                }
                else
                {
                    precise float _11387 = 1.0f / abs(asfloat(_8017));
                    precise float _11388 = 1.0f / _942;
                    precise float _11391 = 1.0f / abs(asfloat(_8064));
                    float _11392 = abs(_10822);
                    precise float _11393 = (-0.0f) - _11392;
                    precise float _11397 = 1.0f / abs(asfloat(_8069));
                    float _11400 = abs(mad(_11393, _11387, 1.0f));
                    float _11401 = abs(mad(_11393, _11388, 1.0f));
                    uint _11405 = asuint(_11400) | asuint(_11401);
                    float _11409 = ((_11405 & 2147483647u) == 0u) ? asfloat(_11405) : min(_11400, _11401);
                    float _11413 = abs(mad(_11393, _11391, 1.0f));
                    uint _11416 = asuint(_11413) | asuint(_11409);
                    float _11420 = ((_11416 & 2147483647u) == 0u) ? asfloat(_11416) : min(_11413, _11409);
                    bool _11422 = _11379 && (_11400 < _11401);
                    float _11430 = abs(mad(_11393, _11397, 1.0f));
                    uint _11433 = asuint(_11430) | asuint(_11420);
                    bool _11439 = _11379 && (_11413 < _11409);
                    precise float _11447 = 0.001953125f * _11392;
                    bool _11452 = _11379 && (_11430 < _11420);
                    bool _11459 = _11379 && ((((_11433 & 2147483647u) == 0u) ? asfloat(_11433) : min(_11430, _11420)) < _8061);
                    _11467 = (_247 && (_248 && (_8083 || (_8837 && (_420 ? (_422 ? false : _11459) : _11459))))) ? 1065353216u : asuint(clamp((_11392 == 0.0f) ? 0.0f : _11447, 0.0f, 1.0f));
                    _11468 = (_247 && (_248 && (_8837 && (_420 ? (_422 ? false : _11452) : _11452)))) ? _8079 : ((_247 && (_248 && (_8837 && (_420 ? (_422 ? false : _11439) : _11439)))) ? _8046 : ((_247 && (_248 && (_8837 && (_420 ? (_422 ? false : _11422) : _11422)))) ? _8052 : _7882));
                }
                precise float _11472 = 0.5f + asfloat(_11467);
                uint _11481 = uint(_11472);
                heap_rwtex2d(min(asuint(asfloat(_39.Load<uint>((_8928 >> 2u) * 4 + 0))), NULL_SLOT))[uint2(_9799, _10640)] = asfloat((((15u < _11481) ? 15u : _11481) << 8u) | uint(mad(255.0f, sqrt(asfloat(_11468)), 0.5f))).xxxx;
            }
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
