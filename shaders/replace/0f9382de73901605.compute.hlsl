// 0f9382de73901605, compute: ScreenProbes_TraceRays_BVH_Shared_ShaderBinning. Its console code is f76abe011ea678b3's (the
// listings differ only in the container's words at 0x00-0x14), and this file is that program's replacement.
// The screen probes' rays through the scene's ray-tracing structure: one walk per probe ray whose candidate body is the
// shader-binning record lookup (site 1), then two walks with a facing body (sites 2 and 3).
//
// The layer's translation of the console program turned into HLSL with its walks left in (bindings as the translation
// makes them, README "Bindings"; [WaveSize(32)] [numthreads(64, 1, 1)]: the console's wave of 64 as two host waves,
// whose exchanges through group-shared words 1024 to 1026 and their barriers are the translation's), with these
// changes, each marked where it is (`// site N`; offsets are the console listing's):
// - site 1, the walk from E 0x868 to X 0x12f0: a host ray query of structure view 0 (t248, the view at +0x20 of the
//   table at root parameter 1, 0f9382de73901605.compute.views), RAY_FLAG_CULL_BACK_FACING_TRIANGLES (the walk's
//   cull multiplier 1 at 0xd90, with the instance's own facing flags), instance mask 0xda (0xc14), t min 0, and the ray
//   the code holds at E (origin P + 1e-4 * direction, the probe direction, t max). Its candidate body, the record
//   lookup (0xea4-0x117c), runs in the Proceed loop for each non-opaque candidate and commits where its decision does
//   (v62 == -1, 0x117c); it reads the candidate's t and, through the candidate's pointers (1 here), the instance's
//   +48 (InstanceID), +52 (contribution to the hit group index), +60 (0) and the triangle's +48 (geometry index << 8)
//   and +52/+56 (primitive index), each the query's candidate value. The code after X reads of the walk: the
//   committed triangle and instance pointers (1 on a hit, 0 on a miss), t (the committed t, else t max at E), the hit
//   kind (0xFE front, 0xFF back), the barycentrics I and J (bary.x, bary.y), the cap flag (the stop, below), and the
//   body's running values (v16/v20, v22, v29/v30, v38/v40), which the body carries from candidate to candidate as the
//   walk does; its loads through the committed pointers are the committed hit's instance +52 (contribution), +60 (0),
//   +112 (InstanceIndex) and triangle +48 (geometry index << 8), +52/+56 (primitive index).
// - sites 2 and 3, the walks from E 0x1678 to X 0x1e00 and from E 0x1fc8 to X 0x2750, for the lanes that enter
//   them: host ray queries of structure view 1 (t249, +0x80 of the same table), RAY_FLAG_FORCE_NON_OPAQUE (cull
//   multiplier 0 at 0x1b98 / 0x24e8, force field 8 at 0x1b9c / 0x24ec), instance mask 0xff (instance +48 > 0xffffff,
//   0x1a2c / 0x237c), t min 0, origin P, the probe direction, t max 10000. Each facing body (C 0x1c9c / 0x25ec) runs in
//   the Proceed loop for every candidate: it keeps the least t of the front faces met (v25 / v27) and commits back
//   faces (J, the select at 0x1cb0 / 0x2600); the instance's winding bit it XORs into the facing is 0 and the facing
//   is the query's CandidateTriangleFrontFace, which holds the instance's flip. The code after X reads the committed
//   triangle pointer (1 / 0), t (the committed t, else 10000), the front-face least t and the cap flag (the stop,
//   below); it loads nothing through the walk's pointers.
// - The stop, the same at the three sites: the console's walk counts its passes in a scalar register (site 1 s69 from
//   0x818, site 2 s56 from 0x164c, site 3 s27 from 0x1f9c), adds 1 each pass and, when the cap is at most the count
//   (`s_cmp_le_u32` s68, count at 0xa2c / 0x1840 / 0x2190), leaves with its cap flag all ones (v44 / v46 / v48, else
//   0). The cap s68 is the dword at +0x78 of the pass constants (the view at +0x180 of the table at root parameter 1,
//   loaded at 0x5a4), which the title sets to 0xFFFF; here it is _1165, the program's own load of that dword. Each
//   Proceed loop counts the candidates it is entered for from 0 and, before the body runs for one, adds 1 and tests
//   _1165 <= the count; at the cap it sets the site's flag (_1499 / _5042 / _7532) to all ones, ends the query
//   (Abort) and leaves, the committed hit as it stands. The code after X reads the flag as the console's does; it
//   does not read the count. The console's count is one for the wave of 64, but every lane enters the walk at E with
//   the others and only leaves it, one pass a round for each lane still in, so for a lane still walking the wave's
//   count is the lane's own pass count; the host's count is the lane's own, in either of the two host waves. A pass
//   of the console's walk is a node visit and a pass of the candidate loop is a candidate, and a ray meets at most
//   as many candidates as it visits nodes: the host's stop never ends a ray the console's would not have ended; it
//   may let one go on that the console's would have ended.
// - The walks' other registers keep their values at E: followed per lane through the console code from each X, with
//   the other walks as queries, no lane reads one before writing it.
// - The root loads before the walks (header +48) are gone; so are the walks' group-shared stacks and the six LDS
//   meetings between the program's first exchange and its last exchanges, which ordered only the stacks; with the
//   walks goes the translation's bound on their loops (4096 passes).
// - Title memory by address (t254, u253), which only the walks and the loads through their pointers read, is not
//   declared (the host still binds it): no memory_copy_* read is left. The stores are the translation's.
// Not established: that the host's facing (CandidateTriangleFrontFace and the back-face cull) is the console's
// (the sign of the walk's triangle-test denominator, the instance's winding bit); that the ray flags the walks'
// multipliers select are those named above, which rests on the 9ac4b1d124bf5473 reading of the same code.
// Not established either: that no running value of the record body at site 1 takes the candidate's instance
// address, which the body still computes from the view's address words and the candidate's pointers (1): the
// compiler finds that address reaching the running values through the body's if-converted selects, in arms the
// candidate's own conditions were not followed through to rule out. The walk's other registers reach the bodies
// only in arms the candidate does not take (the compiled body does not depend on them).

#include "view_heap_layout.hlsli"

static uint _737;

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);
// The host top level of structure view 0 (the table at root parameter 1, +0x20: site 1).
RaytracingAccelerationStructure scene0 : register(t248, space1);
// The host top level of structure view 1 (the table at root parameter 1, +0x80: sites 2 and 3).
RaytracingAccelerationStructure scene1 : register(t249, space1);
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
    uint _106 = 1024u + ((_100 >> 6u) << 1u);
    uint _11312;
    uint _11313;
    uint _11314;
    uint _11315;
    if (_65 == 4294967295u)
    {
        _11312 = 65535u;
        _11313 = 0u;
        _11314 = 0u;
        _11315 = 0u;
    }
    else
    {
        uint _134 = (_65 << 7u) + _81;
        uint _135 = _65 * 12u;
        uint _137 = min(_134, 134217727u);
        uint _141 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_90 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(_137).x);
        uint _151 = asuint(asfloat(table_lists.Load<uint>((min((((_87 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _152 = min(_151, NULL_SLOT);
        uint _163 = asuint(asfloat(view_shifts.Load<uint>((min((min(_151, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _169 = _135 + _163;
        uint _177 = asuint(asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_169 < _163) ? _135 : _169), 2147483584u) >> 2u) * 4 + 0)));
        uint _178 = _135 + 4u;
        uint _179 = _178 + _163;
        float _186 = asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_179 < _163) ? _178 : _179), 2147483584u) >> 2u) * 4 + 0));
        uint _187 = _135 + 8u;
        uint _189 = _187 + _163;
        bool _198 = !(_186 >= 0.0f);
        bool _200 = 1073741823u < _141;
        uint _206 = min((((_90 + 608u) >> 5u) << 2u), 2147483584u);
        uint _211 = min((((_90 + 896u) >> 5u) << 2u), 2147483584u);
        uint _221 = asuint(asfloat(table_lists.Load<uint>((min((((_87 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _222 = min(_221, NULL_SLOT);
        uint _231 = asuint(asfloat(view_shifts.Load<uint>((min((min(_221, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        bool _237 = _198 ? false : (!_200);
        precise float _252 = 0.5f + asfloat(_237 ? asuint(float((_177 >> 13u) & 8191u)) : 0u);
        precise float _260 = 0.5f + asfloat(_237 ? asuint(float(_177 & 8191u)) : 0u);
        uint _271 = _237 ? asuint(mad(0.0002441704273223876953125f, asfloat(_237 ? asuint(float(_237 ? (8191u & _141) : 0u)) : 0u), -1.0f)) : _141;
        uint _275 = _237 ? asuint(mad(0.0002441704273223876953125f, asfloat(_237 ? asuint(float(_237 ? ((_141 >> 13u) & 8191u) : _141)) : 0u), -1.0f)) : 0u;
        uint _276 = 40u + _231;
        uint _285 = 44u + _231;
        uint _294 = 48u + _231;
        uint _303 = 76u + _231;
        float _311 = asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_303 < _231) ? 76u : _303), 2147483584u) >> 2u) * 4 + 0));
        uint _312 = 80u + _231;
        float _320 = asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_312 < _231) ? 80u : _312), 2147483584u) >> 2u) * 4 + 0));
        uint _321 = 16u + _231;
        uint _330 = 20u + _231;
        uint _339 = 24u + _231;
        uint _348 = 28u + _231;
        uint _357 = 32u + _231;
        uint _365 = 36u + _231;
        float _374 = asfloat(_271);
        precise float _376 = 1.0f - abs(_374);
        uint _382 = _237 ? (2147483647u & _271) : 0u;
        float _387 = asfloat(_275);
        precise float _389 = asfloat(_237 ? asuint(_376) : 0u) - abs(_387);
        float _392 = asfloat(_237 ? asuint(_389) : 0u);
        precise float _394 = 1.0f - abs(_392);
        precise float _397 = _320 + _320;
        precise float _400 = _311 + _311;
        precise float _404 = (-0.0f) - asfloat(_237 ? asuint(_397) : 0u);
        float _415 = asfloat(_237 ? asuint(mad(_404, asfloat(_237 ? asuint(_252) : 0u), 1.0f)) : 0u);
        float _425 = asfloat(_237 ? asuint(mad(asfloat(_237 ? asuint(_400) : 4294967295u), asfloat(_237 ? asuint(_260) : 0u), -1.0f)) : 0u);
        float _438 = asfloat(_237 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_321 < _231) ? 16u : _321), 2147483584u) >> 2u) * 4 + 0)), _425, asfloat(_237 ? asuint(mad(_415, asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_330 < _231) ? 20u : _330), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_339 < _231) ? 24u : _339), 2147483584u) >> 2u) * 4 + 0)))) : 0u))) : 0u);
        precise float _439 = _186 * _438;
        bool _440 = _186 == 0.0f;
        float _446 = asfloat(_237 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_348 < _231) ? 28u : _348), 2147483584u) >> 2u) * 4 + 0)), _425, asfloat(_237 ? asuint(mad(_415, asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_357 < _231) ? 32u : _357), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_365 < _231) ? 36u : _365), 2147483584u) >> 2u) * 4 + 0)))) : 4294967295u))) : 4294967295u);
        precise float _447 = _186 * _446;
        float _453 = asfloat(_237 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_276 < _231) ? 40u : _276), 2147483584u) >> 2u) * 4 + 0)), _425, asfloat(_237 ? asuint(mad(_415, asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_285 < _231) ? 44u : _285), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_222).Load<uint>((min(((_294 < _231) ? 48u : _294), 2147483584u) >> 2u) * 4 + 0)))) : 4294967295u))) : 4294967295u);
        precise float _454 = _186 * _453;
        uint _460 = _237 ? 0u : 4294967295u;
        float _461 = asfloat(_237 ? asuint(_394) : 0u);
        bool _466 = _198 ? false : (_200 ? false : ((0.0f < _461) || (0.0f > _461)));
        precise float _467 = 1.0f / _461;
        precise float _472 = asfloat(_237 ? (2147483647u & _275) : 31u) - asfloat(_382);
        uint _479 = _466 ? asuint(mad(asfloat(_466 ? asuint(_472) : _382), asfloat(_466 ? asuint(_467) : _460), 1.0f)) : _382;
        float _480 = asfloat(_479);
        precise float _481 = 0.785398185253143310546875f * _480;
        uint _486 = _466 ? asuint((_480 == 0.0f) ? 0.0f : _481) : _460;
        float _487 = asfloat(_486);
        precise float _488 = 0.15915493667125701904296875f * _487;
        precise float _494 = (-0.0f) - _461;
        uint _510 = _177 >> 26u;
        bool _512 = (asuint(asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_189 < _163) ? _187 : _189), 2147483584u) >> 2u) * 4 + 0))) & 117440512u) == 50331648u;
        precise float _515 = (-0.0f) - asfloat(_237 ? asuint(trunc(asfloat(_237 ? asuint((_487 == 0.0f) ? 0.0f : _488) : 31u))) : 31u);
        bool _520 = (_510 & 4u) == 0u;
        float _521 = asfloat(_237 ? asuint(mad(_487, 0.15915493667125701904296875f, _515)) : 31u);
        precise float _523 = _521 - round(_521);
        float _525 = (_521 == 0.0f) ? _521 : _523;
        precise float _526 = _525 * 6.283185482025146484375f;
        float _529 = abs(_525);
        uint _534 = _237 ? asuint((_529 == 0.25f) ? 0.0f : cos(_526)) : _486;
        float _535 = asfloat(_237 ? asuint(sqrt(asfloat(_237 ? asuint(mad(_494, _461, 2.0f)) : _479))) : _479);
        precise float _536 = _535 * _461;
        uint _545 = _237 ? asuint(mad(_494, _461, 1.0f)) : 0u;
        uint _550 = _237 ? asuint((_529 == 0.5f) ? 0.0f : sin(_526)) : 31u;
        uint _552 = _237 ? (2147483647u & _534) : 4294967295u;
        precise float _558 = (-0.0f) - abs(asfloat(_534));
        float _565 = asfloat(_237 ? asuint((_198 ? false : (_200 ? false : (0.0f > _374))) ? _558 : asfloat(_552)) : _141);
        float _566 = asfloat(_237 ? asuint(((_535 == 0.0f) || (_461 == 0.0f)) ? 0.0f : _536) : _479);
        precise float _567 = _565 * _566;
        bool _569 = _566 == 0.0f;
        uint _573 = _237 ? asuint(((_565 == 0.0f) || _569) ? 0.0f : _567) : _141;
        precise float _579 = (-0.0f) - abs(asfloat(_550));
        uint _584 = _237 ? (2147483647u & _545) : 31u;
        float _586 = asfloat(_237 ? asuint((_198 ? false : (_200 ? false : (0.0f > _387))) ? _579 : asfloat(_237 ? (2147483647u & _550) : _486)) : 0u);
        precise float _587 = _586 * _566;
        uint _592 = _237 ? asuint(((_586 == 0.0f) || _569) ? 0.0f : _587) : 0u;
        precise float _599 = (-0.0f) - abs(asfloat(_545));
        uint _602 = _237 ? asuint((_198 ? false : (_200 ? false : (0.0f > _392))) ? _599 : asfloat(_584)) : 0u;
        uint _685;
        uint _686;
        uint _687;
        if (_198 ? false : (_200 ? false : (_512 ? (!_520) : true)))
        {
            _685 = _545;
            _686 = _237 ? 0u : _479;
            _687 = _584;
        }
        else
        {
            uint _623 = _237 ? asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 64u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(_137).x) : 0u;
            uint _633 = asuint(asfloat(table_lists.Load<uint>((min((((_87 + 384u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _635 = (_633 >> 31u) != 0u;
            uint _640 = min((_635 ? HEAP_VIEW_SLOT : _633), NULL_SLOT);
            uint _645 = min(((_635 ? (_633 << 4u) : 0u) + 272u), 2147483584u) >> 2u;
            float4 _658 = asfloat(uint4(heap_ByteAddressBuffer(_640).Load<uint>(_645 * 4 + 0), heap_ByteAddressBuffer(_640).Load<uint>((_645 + 1u) * 4 + 0), heap_ByteAddressBuffer(_640).Load<uint>((_645 + 2u) * 4 + 0), heap_ByteAddressBuffer(_640).Load<uint>((_645 + 3u) * 4 + 0)));
            float _659 = _658.x;
            precise float _663 = _658.y - _659;
            float _666 = asfloat(_623);
            uint _670 = _237 ? asuint(clamp(mad(_666, _658.z, _658.w), 0.0f, 1.0f)) : 31u;
            uint _675 = _237 ? asuint(mad(asfloat(_237 ? asuint(_663) : _479), asfloat(_670), _659)) : _479;
            uint _678 = _675 | _623;
            _685 = _623;
            _686 = _237 ? asuint(((_678 & 2147483647u) == 0u) ? asfloat(_678) : min(asfloat(_675), _666)) : _479;
            _687 = _670;
        }
        uint _688 = _237 ? 1034147594u : _685;
        uint _694 = _237 ? 0u : _687;
        uint _700 = _237 ? ((_198 ? false : (_200 ? false : (_512 && _520))) ? _688 : 1017370378u) : _685;
        uint _705 = (_198 ? false : (_200 ? false : ((119u < _81) && ((1u & _510) == 1u)))) ? _700 : _686;
        uint _706 = _237 ? _705 : _685;
        float _708 = asfloat(_706);
        bool _711 = _198 ? false : (_200 ? false : (0.0f == _708));
        float _712 = asfloat(_237 ? asuint((_440 || (_446 == 0.0f)) ? 0.0f : _447) : 0u);
        precise float _713 = _712 * _712;
        bool _714 = _712 == 0.0f;
        uint _721 = min((((_87 + 384u) >> 5u) << 2u), 2147483584u);
        uint _726 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
        bool _728 = (_726 >> 31u) != 0u;
        uint _732 = min((_728 ? HEAP_VIEW_SLOT : _726), NULL_SLOT);
        float _746 = asfloat(_237 ? asuint((_440 || (_438 == 0.0f)) ? 0.0f : _439) : 0u);
        float _751 = asfloat(_237 ? asuint((_440 || (_453 == 0.0f)) ? 0.0f : _454) : 0u);
        uint _759 = _711 ? asuint(rsqrt(asfloat(_711 ? asuint(mad(_751, _751, asfloat(_711 ? asuint(mad(_746, _746, asfloat(_711 ? asuint(_714 ? 0.0f : _713) : _694))) : _694))) : _694))) : 3212836864u;
        float _761 = asfloat(_759);
        precise float _762 = _746 * _761;
        bool _764 = _761 == 0.0f;
        precise float _769 = _712 * _761;
        uint _773 = _711 ? asuint((_714 || _764) ? 0.0f : _769) : _552;
        precise float _774 = _751 * _761;
        uint _779 = _711 ? asuint(((_751 == 0.0f) || _764) ? 0.0f : _774) : 0u;
        float _780 = asfloat(_711 ? asuint(((_746 == 0.0f) || _764) ? 0.0f : _762) : _694);
        precise float _781 = (-0.0f) - asfloat(uint2(_737, heap_ByteAddressBuffer(_732).Load<uint>(((min(((_728 ? (_726 << 4u) : 0u) + 96u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y;
        precise float _782 = _780 * _781;
        bool _784 = _781 == 0.0f;
        uint _788 = _711 ? asuint(((_780 == 0.0f) || _784) ? 0.0f : _782) : (_237 ? 0u : _486);
        float _789 = asfloat(_773);
        precise float _790 = _789 * _781;
        uint _795 = _711 ? asuint(((_789 == 0.0f) || _784) ? 0.0f : _790) : (_237 ? 0u : _686);
        float _796 = asfloat(_779);
        precise float _797 = _796 * _781;
        uint _802 = _711 ? asuint(((_796 == 0.0f) || _784) ? 0.0f : _797) : _694;
        uint _807 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
        uint _808 = min(_807, NULL_SLOT);
        uint _817 = asuint(asfloat(view_shifts.Load<uint>((min((min(_807, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _818 = 1200u + _817;
        uint _827 = 1204u + _817;
        uint _836 = 1208u + _817;
        uint _845 = 1212u + _817;
        float _853 = asfloat(heap_ByteAddressBuffer(_808).Load<uint>((min(((_845 < _817) ? 1212u : _845), 2147483584u) >> 2u) * 4 + 0));
        uint _854 = 1292u + _817;
        float _863 = asfloat(_573);
        float _867 = asfloat(_592);
        float _871 = asfloat(_602);
        precise float _879 = asfloat(_237 ? asuint(mad(_708, _863, _746)) : 0u) + asfloat(_788);
        uint _881 = _237 ? asuint(_879) : 0u;
        precise float _884 = asfloat(_237 ? asuint(mad(_708, _867, _712)) : 0u) + asfloat(_795);
        uint _886 = _237 ? asuint(_884) : 0u;
        precise float _889 = asfloat(_237 ? asuint(mad(_708, _871, _751)) : 0u) + asfloat(_802);
        uint _891 = _237 ? asuint(_889) : 0u;
        float _892 = asfloat(_881);
        float _896 = asfloat(_891);
        float _900 = asfloat(_886);
        uint _910;
        uint _912;
        uint _914;
        _910 = _237 ? asuint(mad(_853, _892, asfloat(heap_ByteAddressBuffer(_808).Load<uint>((min(((_818 < _817) ? 1200u : _818), 2147483584u) >> 2u) * 4 + 0)))) : _802;
        _912 = _237 ? asuint(mad(_853, _900, asfloat(heap_ByteAddressBuffer(_808).Load<uint>((min(((_827 < _817) ? 1204u : _827), 2147483584u) >> 2u) * 4 + 0)))) : _788;
        _914 = _237 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_808).Load<uint>((min(((_854 < _817) ? 1292u : _854), 2147483584u) >> 2u) * 4 + 0)), _896, asfloat(heap_ByteAddressBuffer(_808).Load<uint>((min(((_836 < _817) ? 1208u : _836), 2147483584u) >> 2u) * 4 + 0)))) : _773;
        uint _917;
        bool _963;
        bool _11925;
        bool _12284;
        uint _904 = 0u;
        uint _906 = 0u;
        uint _908 = _795;
        uint _916 = _779;
        bool _918 = _237;
        bool _920 = _237;
        uint _909;
        float _922;
        bool _924;
        float _925;
        bool _927;
        float _928;
        bool _930;
        uint _931;
        for (;;)
        {
            _922 = asfloat(_910);
            _924 = abs(_922) > 1.0f;
            _925 = asfloat(_912);
            _927 = abs(_925) > 1.0f;
            _928 = asfloat(_914);
            _930 = abs(_928) > 1.0f;
            _909 = _918 ? _906 : _908;
            _931 = _918 ? 0u : _916;
            uint _936 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
            uint _937 = min(_936, NULL_SLOT);
            uint _946 = asuint(asfloat(view_shifts.Load<uint>((min((min(_936, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _947 = 1836u + _946;
            _917 = (_918 && (_924 || (_927 || _930))) ? (((asuint(asfloat(heap_ByteAddressBuffer(_937).Load<uint>((min(((_947 < _946) ? 1836u : _947), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _906) ? 4294967295u : 0u) : _931;
            _963 = 4294967295u == _917;
            if (_918 ? (_963 && _920) : _920)
            {
                uint _907 = _906 + 1u;
                uint _11244 = _907 << 4u;
                uint _11245 = _11244 + 1200u;
                uint _11246 = _11244 + 1292u;
                uint _11251 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
                uint _11252 = min(_11251, NULL_SLOT);
                uint _11261 = asuint(asfloat(view_shifts.Load<uint>((min((min(_11251, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                uint _11262 = _11245 + _11261;
                uint _11270 = _11245 + 4u;
                uint _11271 = _11270 + _11261;
                uint _11279 = _11245 + 8u;
                uint _11280 = _11279 + _11261;
                uint _11288 = _11245 + 12u;
                uint _11289 = _11288 + _11261;
                float _11296 = asfloat(heap_ByteAddressBuffer(_11252).Load<uint>((min(((_11289 < _11261) ? _11288 : _11289), 2147483584u) >> 2u) * 4 + 0));
                uint _11297 = _11246 + _11261;
                bool _919 = _918 && _963;
                uint _905 = _904 + 1u;
                bool _921 = _918 ? _963 : true;
                if (_905 < 4096u)
                {
                    _904 = _905;
                    _906 = _907;
                    _908 = _909;
                    _910 = _919 ? asuint(mad(_11296, _892, asfloat(heap_ByteAddressBuffer(_11252).Load<uint>((min(((_11262 < _11261) ? _11245 : _11262), 2147483584u) >> 2u) * 4 + 0)))) : _910;
                    _912 = _919 ? asuint(mad(_11296, _900, asfloat(heap_ByteAddressBuffer(_11252).Load<uint>((min(((_11271 < _11261) ? _11270 : _11271), 2147483584u) >> 2u) * 4 + 0)))) : _912;
                    _914 = _919 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_11252).Load<uint>((min(((_11297 < _11261) ? _11246 : _11297), 2147483584u) >> 2u) * 4 + 0)), _896, asfloat(heap_ByteAddressBuffer(_11252).Load<uint>((min(((_11280 < _11261) ? _11279 : _11280), 2147483584u) >> 2u) * 4 + 0)))) : _914;
                    _916 = _917;
                    _918 = _919;
                    _920 = _921;
                    continue;
                }
                else
                {
                    _12284 = true;
                    _11925 = false;
                    break;
                }
            }
            else
            {
                _12284 = false;
                _11925 = true;
                break;
            }
        }
        bool _11923;
        uint _11948;
        uint _11953;
        uint _11958;
        uint _11963;
        if (_11925)
        {
            uint _968 = _237 ? asuint(mad(_922, 0.5f, 0.5f)) : _910;
            uint _971 = _237 ? asuint(mad(_925, 0.5f, 0.5f)) : _912;
            uint _974 = _237 ? asuint(mad(_928, 0.5f, 0.5f)) : _914;
            float _975 = asfloat(_968);
            bool _976 = 1.0f < _975;
            float _977 = asfloat(_971);
            bool _978 = 1.0f < _977;
            float _979 = asfloat(_974);
            bool _980 = 1.0f < _979;
            uint _985 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
            bool _987 = (_985 >> 31u) != 0u;
            uint _991 = min((_987 ? HEAP_VIEW_SLOT : _985), NULL_SLOT);
            bool _1014 = (0.0f <= _977) && ((0.0f <= _975) && ((0.0f <= _979) && ((_510 & 8u) != 0u)));
            bool _1019 = _198 ? false : (_200 ? false : (_976 ? false : (_978 ? false : (_980 ? false : _1014))));
            uint _1027 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
            uint _1028 = min(_1027, NULL_SLOT);
            uint _1037 = asuint(asfloat(view_shifts.Load<uint>((min((min(_1027, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _1038 = 1032u + _1037;
            uint _1052 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
            bool _1054 = (_1052 >> 31u) != 0u;
            uint _1058 = min((_1054 ? HEAP_VIEW_SLOT : _1052), NULL_SLOT);
            float _1065 = asfloat(heap_ByteAddressBuffer(_1058).Load<uint>((min(((_1054 ? (_1052 << 4u) : 0u) + 160u), 2147483584u) >> 2u) * 4 + 0));
            uint _1071 = 1052u + (_1019 ? ((_1019 ? uint(int(asfloat(_1019 ? asuint(float(_909)) : _909))) : _909) << 4u) : _909);
            uint _1073 = _1071 + _1037;
            precise float _1086 = 3.4641015529632568359375f * _1065;
            uint _1091 = _1019 ? asuint((_1065 == 0.0f) ? 0.0f : _1086) : _971;
            precise float _1093 = 1.0f / asfloat(_1019 ? asuint(float(asuint(asfloat(heap_ByteAddressBuffer(_1028).Load<uint>((min(((_1038 < _1037) ? 1032u : _1038), 2147483584u) >> 2u) * 4 + 0))))) : _968);
            uint _1095 = _1019 ? asuint(_1093) : _968;
            float _1096 = asfloat(_1091);
            float _1097 = asfloat(_1019 ? asuint(asfloat(heap_ByteAddressBuffer(_1028).Load<uint>((min(((_1073 < _1037) ? _1071 : _1073), 2147483584u) >> 2u) * 4 + 0))) : _909);
            precise float _1098 = _1096 * _1097;
            uint _1104 = _1019 ? asuint(((_1096 == 0.0f) || (_1097 == 0.0f)) ? 0.0f : _1098) : _909;
            float _1105 = asfloat(_1104);
            float _1106 = asfloat(_1095);
            precise float _1107 = _1105 * _1106;
            uint _1141;
            if (_198 || (_200 || (_976 || (_978 || (_980 || _1014)))))
            {
                _1141 = _1019 ? asuint(((_1105 == 0.0f) || (_1106 == 0.0f)) ? 0.0f : _1107) : ((_198 ? false : (_200 ? false : (_976 || (_978 || _980)))) ? asuint(asfloat(uint2(_737, heap_ByteAddressBuffer(_991).Load<uint>(((min(((_987 ? (_985 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) : 65535u);
            }
            else
            {
                uint _1123 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
                bool _1125 = (_1123 >> 31u) != 0u;
                uint _1129 = min((_1125 ? HEAP_VIEW_SLOT : _1123), NULL_SLOT);
                _1141 = asuint(asfloat(uint2(_737, heap_ByteAddressBuffer(_1129).Load<uint>(((min(((_1125 ? (_1123 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y);
            }
            uint _1146 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
            bool _1148 = (_1146 >> 31u) != 0u;
            uint _1152 = min((_1148 ? HEAP_VIEW_SLOT : _1146), NULL_SLOT);
            uint _1165 = asuint(asfloat(uint3(_737, _737, heap_ByteAddressBuffer(_1152).Load<uint>(((min(((_1148 ? (_1146 << 4u) : 0u) + 112u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z);
            uint _1168 = (_881 >> 23u) & 255u;
            bool _1174 = _1168 == 255u;
            bool _1175 = (_881 & 8388607u) == 0u;
            uint _1181 = _1174 ? 9u : ((_1168 == 0u) ? (_1175 ? 6u : 7u) : 8u);
            uint _1190 = ((!_1175) && _1174) ? uint((_881 & 4194304u) != 0u) : (((_881 >> 31u) != 0u) ? (11u - _1181) : _1181);
            bool _1193 = ((3u >> _1190) & 1u) != 0u;
            uint _1195 = (_886 >> 23u) & 255u;
            bool _1199 = _1195 == 255u;
            bool _1200 = (_886 & 8388607u) == 0u;
            uint _1205 = _1199 ? 9u : ((_1195 == 0u) ? (_1200 ? 6u : 7u) : 8u);
            uint _1212 = ((!_1200) && _1199) ? uint((_886 & 4194304u) != 0u) : (((_886 >> 31u) != 0u) ? (11u - _1205) : _1205);
            bool _1215 = ((3u >> _1212) & 1u) != 0u;
            uint _1219 = (_891 >> 23u) & 255u;
            bool _1223 = _1219 == 255u;
            bool _1224 = (_891 & 8388607u) == 0u;
            uint _1229 = _1223 ? 9u : ((_1219 == 0u) ? (_1224 ? 6u : 7u) : 8u);
            uint _1236 = ((!_1224) && _1223) ? uint((_891 & 4194304u) != 0u) : (((_891 >> 31u) != 0u) ? (11u - _1229) : _1229);
            bool _1239 = ((3u >> _1236) & 1u) != 0u;
            uint _1243 = _237 ? 4294967295u : _914;
            bool _1256 = _198 ? false : (_200 ? false : (_1193 ? false : (_1215 ? false : (!_1239))));
            uint _4824;
            uint _4825;
            uint _4826;
            uint _4827;
            uint _4828;
            uint _4829;
            uint _4830;
            uint _4831;
            uint _4832;
            uint _4833;
            uint _4834;
            uint _4835;
            uint _4836;
            uint _4837;
            uint _4838;
            uint _4839;
            uint _4840;
            uint _4841;
            uint _4842;
            uint _4843;
            uint _4844;
            uint _4845;
            uint _4846;
            uint _4847;
            uint _4848;
            uint _4849;
            uint _4850;
            uint _4851;
            uint _4852;
            uint _4853;
            uint _4854;
            uint _4855;
            uint _4856;
            uint _4857;
            uint _4858;
            uint _4859;
            uint _4860;
            uint _4861;
            uint _4862;
            uint _4863;
            uint _4864;
            uint _4865;
            uint _4866;
            uint _4867;
            uint _4868;
            uint _4869;
            uint _4870;
            bool _11927;
            bool _12288;
            if (_198 || (_200 || (_1193 || (_1215 || (_1239 || ((((516u >> _1212) & 1u) != 0u) || ((((516u >> _1190) & 1u) != 0u) || (((516u >> _1236) & 1u) != 0u))))))))
            {
                _4824 = _1256 ? 0u : (_237 ? 0u : _1104);
                _4825 = _1256 ? 31u : (_237 ? 31u : _1095);
                _4826 = _1256 ? 4294967295u : (_237 ? 4294967295u : _1091);
                _4827 = _1256 ? 4294967295u : _1243;
                _4828 = _1256 ? 0u : (_237 ? 0u : _917);
                _4829 = 0u;
                _4830 = 4294967295u;
                _4831 = _1256 ? 3212836864u : (_237 ? 3212836864u : _759);
                _4832 = 0u;
                _4833 = 0u;
                _4834 = 0u;
                _4835 = 0u;
                _4836 = _1141;
                _4837 = 0u;
                _4838 = 0u;
                _4839 = 0u;
                _4840 = 0u;
                _4841 = 0u;
                _4842 = 0u;
                _4843 = 0u;
                _4844 = _1256 ? 4294967295u : (_237 ? 4294967295u : 0u);
                _4845 = 0u;
                _4846 = 0u;
                _4847 = 0u;
                _4848 = 0u;
                _4849 = 0u;
                _4850 = 0u;
                _4851 = 0u;
                _4852 = 0u;
                _4853 = 0u;
                _4854 = 0u;
                _4855 = 0u;
                _4856 = 0u;
                _4857 = 0u;
                _4858 = 0u;
                _4859 = 0u;
                _4860 = 0u;
                _4861 = 0u;
                _4862 = 0u;
                _4863 = 0u;
                _4864 = 0u;
                _4865 = 0u;
                _4866 = 0u;
                _4867 = 0u;
                _4868 = 0u;
                _4869 = 0u;
                _4870 = 0u;
                _12288 = _12284;
                _11927 = true;
            }
            else
            {
                uint _1275 = (_592 >> 23u) & 255u;
                bool _1279 = _1275 == 255u;
                bool _1280 = (_592 & 8388607u) == 0u;
                uint _1285 = _1279 ? 9u : ((_1275 == 0u) ? (_1280 ? 6u : 7u) : 8u);
                uint _1292 = ((!_1280) && _1279) ? uint((_592 & 4194304u) != 0u) : (((_592 >> 31u) != 0u) ? (11u - _1285) : _1285);
                uint _1297 = (_573 >> 23u) & 255u;
                bool _1301 = _1297 == 255u;
                bool _1302 = (_573 & 8388607u) == 0u;
                uint _1307 = _1301 ? 9u : ((_1297 == 0u) ? (_1302 ? 6u : 7u) : 8u);
                uint _1314 = ((!_1302) && _1301) ? uint((_573 & 4194304u) != 0u) : (((_573 >> 31u) != 0u) ? (11u - _1307) : _1307);
                uint _1319 = (_602 >> 23u) & 255u;
                bool _1323 = _1319 == 255u;
                bool _1324 = (_602 & 8388607u) == 0u;
                uint _1329 = _1323 ? 9u : ((_1319 == 0u) ? (_1324 ? 6u : 7u) : 8u);
                uint _1336 = ((!_1324) && _1323) ? uint((_602 & 4194304u) != 0u) : (((_602 >> 31u) != 0u) ? (11u - _1329) : _1329);
                uint _12075;
                uint _12079;
                uint _12083;
                uint _12087;
                uint _12091;
                uint _12095;
                uint _12099;
                uint _12103;
                uint _12107;
                uint _12111;
                uint _12115;
                uint _12119;
                uint _12123;
                uint _12127;
                uint _12131;
                uint _12135;
                uint _12139;
                uint _12143;
                uint _12147;
                uint _12151;
                uint _12155;
                uint _12159;
                uint _12163;
                uint _12167;
                uint _12171;
                uint _12175;
                uint _12179;
                uint _12183;
                uint _12187;
                uint _12191;
                uint _12195;
                uint _12199;
                uint _12203;
                uint _12207;
                uint _12211;
                uint _12215;
                uint _12219;
                uint _12223;
                uint _12227;
                uint _12231;
                uint _12235;
                uint _12239;
                uint _12243;
                uint _12247;
                uint _12251;
                uint _12255;
                uint _12259;
                bool _12287;
                bool _12303;
                if ((((3u >> _1292) & 1u) != 0u) || ((((3u >> _1314) & 1u) != 0u) || (((3u >> _1336) & 1u) != 0u)))
                {
                    _12075 = 0u;
                    _12079 = 31u;
                    _12083 = 4294967295u;
                    _12087 = 4294967295u;
                    _12091 = 0u;
                    _12095 = 0u;
                    _12099 = 4294967295u;
                    _12103 = 3212836864u;
                    _12107 = 0u;
                    _12111 = 0u;
                    _12115 = 0u;
                    _12119 = 0u;
                    _12123 = _1141;
                    _12127 = 0u;
                    _12131 = 0u;
                    _12135 = 0u;
                    _12139 = 0u;
                    _12143 = 0u;
                    _12147 = 0u;
                    _12151 = 0u;
                    _12155 = 4294967295u;
                    _12159 = 0u;
                    _12163 = 0u;
                    _12167 = 0u;
                    _12171 = 0u;
                    _12175 = 0u;
                    _12179 = 0u;
                    _12183 = 0u;
                    _12187 = 0u;
                    _12191 = 0u;
                    _12195 = 0u;
                    _12199 = 0u;
                    _12203 = 0u;
                    _12207 = 0u;
                    _12211 = 0u;
                    _12215 = 0u;
                    _12219 = 0u;
                    _12223 = 0u;
                    _12227 = 0u;
                    _12231 = 0u;
                    _12235 = 0u;
                    _12239 = 0u;
                    _12243 = 0u;
                    _12247 = 0u;
                    _12251 = 0u;
                    _12255 = 0u;
                    _12259 = 0u;
                    _12287 = _12284;
                    _12303 = true;
                }
                else
                {
                    uint _12074;
                    uint _12078;
                    uint _12082;
                    uint _12086;
                    uint _12090;
                    uint _12094;
                    uint _12098;
                    uint _12102;
                    uint _12106;
                    uint _12110;
                    uint _12114;
                    uint _12118;
                    uint _12122;
                    uint _12126;
                    uint _12130;
                    uint _12134;
                    uint _12138;
                    uint _12142;
                    uint _12146;
                    uint _12150;
                    uint _12154;
                    uint _12158;
                    uint _12162;
                    uint _12166;
                    uint _12170;
                    uint _12174;
                    uint _12178;
                    uint _12182;
                    uint _12186;
                    uint _12190;
                    uint _12194;
                    uint _12198;
                    uint _12202;
                    uint _12206;
                    uint _12210;
                    uint _12214;
                    uint _12218;
                    uint _12222;
                    uint _12226;
                    uint _12230;
                    uint _12234;
                    uint _12238;
                    uint _12242;
                    uint _12246;
                    uint _12250;
                    uint _12254;
                    uint _12258;
                    bool _12286;
                    bool _12302;
                    if ((((516u >> _1292) & 1u) != 0u) || ((((516u >> _1314) & 1u) != 0u) || (((516u >> _1336) & 1u) != 0u)))
                    {
                        _12074 = 0u;
                        _12078 = 31u;
                        _12082 = 4294967295u;
                        _12086 = 4294967295u;
                        _12090 = 0u;
                        _12094 = 0u;
                        _12098 = 4294967295u;
                        _12102 = 3212836864u;
                        _12106 = 0u;
                        _12110 = 0u;
                        _12114 = 0u;
                        _12118 = 0u;
                        _12122 = _1141;
                        _12126 = 0u;
                        _12130 = 0u;
                        _12134 = 0u;
                        _12138 = 0u;
                        _12142 = 0u;
                        _12146 = 0u;
                        _12150 = 0u;
                        _12154 = 4294967295u;
                        _12158 = 0u;
                        _12162 = 0u;
                        _12166 = 0u;
                        _12170 = 0u;
                        _12174 = 0u;
                        _12178 = 0u;
                        _12182 = 0u;
                        _12186 = 0u;
                        _12190 = 0u;
                        _12194 = 0u;
                        _12198 = 0u;
                        _12202 = 0u;
                        _12206 = 0u;
                        _12210 = 0u;
                        _12214 = 0u;
                        _12218 = 0u;
                        _12222 = 0u;
                        _12226 = 0u;
                        _12230 = 0u;
                        _12234 = 0u;
                        _12238 = 0u;
                        _12242 = 0u;
                        _12246 = 0u;
                        _12250 = 0u;
                        _12254 = 0u;
                        _12258 = 0u;
                        _12286 = _12284;
                        _12302 = true;
                    }
                    else
                    {
                        float _1355 = mad(9.9999997473787516355514526367188e-05f, _863, _892);
                        uint _1357 = asuint(_1355);
                        float _1358 = mad(9.9999997473787516355514526367188e-05f, _867, _900);
                        uint _1359 = asuint(_1358);
                        float _1360 = mad(9.9999997473787516355514526367188e-05f, _871, _896);
                        uint _1361 = asuint(_1360);
                        uint _1362 = (0.0f <= asfloat(_1141)) ? _1141 : 1176256512u;
                        uint _1364 = _93 & 4294967040u;
                        uint _1366 = _97 & 255u;
                        uint _1367 = _1364 | 48u;
                        uint _1377 = uint((uint64_t(_93) | (uint64_t(_97 & 65535u) << 32ull)) >> 8ull);
                        uint _1416 = asuint(asfloat((1u)));
                        uint _1425 = (_101 < 32u) ? 0u : (_101 - 32u);
                        uint _1433 = (countbits((_1425 >= 32u) ? 4294967295u : ((1u << (_1425 & 31u)) - 1u)) + countbits((_101 >= 32u) ? 4294967295u : ((1u << (_101 & 31u)) - 1u))) << 2u;
                        uint _1439;
                        uint _1445;
                        uint _1447;
                        uint _1449;
                        uint _1453;
                        uint _1457;
                        uint _1459;
                        uint _1477;
                        uint _1479;
                        uint _1481;
                        uint _1483;
                        uint _1485;
                        uint _1489;
                        uint _1493;
                        uint _1495;
                        uint _1497;
                        uint _1499;
                        uint _1501;
                        uint _1503;
                        uint _1505;
                        uint _1507;
                        uint _1509;
                        uint _1511;
                        uint _1513;
                        uint _1515;
                        uint _1517;
                        uint _1519;
                        uint _1521;
                        uint _4298;
                        uint _1441;
                        uint _1443;
                        uint _1451;
                        uint _1455;
                        uint _1461;
                        uint _1463;
                        uint _1465;
                        uint _1467;
                        uint _1469;
                        uint _1471;
                        uint _1473;
                        uint _1475;
                        uint _1487;
                        uint _1491;
                        uint _1523;
                        uint _1525;
                        uint _1527;
                        uint _1529;
                        uint _1531;
                        uint _1533;
                        uint _1535;
                        bool _11929;
                        bool _12285;
                        uint _1436 = 0u;
                        uint _1438 = 0u;
                        uint _1440 = 0u;
                        uint _1442 = 1176256512u;
                        uint _1444 = 0u;
                        uint _1446 = 0u;
                        uint _1448 = 0u;
                        uint _1450 = 31u;
                        uint _1452 = _1433;
                        uint _1454 = 1176256512u;
                        uint _1456 = _1357;
                        uint _1458 = _1359;
                        uint _1460 = _1362;
                        uint _1462 = 0u;
                        uint _1464 = 0u;
                        uint _1466 = 0u;
                        uint _1468 = 1176256512u;
                        uint _1470 = 0u;
                        uint _1472 = 0u;
                        uint _1474 = 0u;
                        uint _1476 = 4294967295u;
                        uint _1478 = 0u;
                        uint _1480 = 0u;
                        uint _1482 = 0u;
                        uint _1484 = _1361;
                        uint _1486 = 1176256512u;
                        uint _1488 = _573;
                        uint _1490 = 0u;
                        uint _1492 = _592;
                        uint _1494 = _602;
                        uint _1496 = _1416;
                        uint _1498 = 0u;
                        uint _1500 = _1377;
                        uint _1502 = 0u;
                        uint _1504 = _1416;
                        uint _1506 = 0u;
                        uint _1508 = 0u;
                        uint _1510 = 0u;
                        uint _1512 = 0u;
                        uint _1514 = 0u;
                        uint _1516 = 4294967295u;
                        uint _1518 = 4294967295u;
                        uint _1520 = 4294967295u;
                        uint _1522 = 0u;
                        uint _1524 = 0u;
                        uint _1526 = 0u;
                        uint _1528 = 0u;
                        uint _1530 = 0u;
                        uint _1532 = 0u;
                        uint _1534 = 0u;
                        bool _1536;
                        // site 1: the walk of console E 0x868 (head 0x860, back edge 0x12ec only) to X 0x12f0, as a host ray query of
                        // structure view 0 (t248). Every value the code after X reads of the walk is given below; the walk's own
                        // registers keep their values at E (the code after X does not read them).
                        _1479 = _1478;
                        _1481 = _1480;
                        _1483 = _1482;
                        _1485 = _1484;
                        _1489 = _1488;
                        _1493 = _1492;
                        _1495 = _1494;
                        _1497 = _1496;
                        _1501 = _1500;
                        _1503 = _1502;
                        _1505 = _1504;
                        _1507 = _1506;
                        _1509 = _1508;
                        _1511 = _1510;
                        _1513 = _1512;
                        _1515 = _1514;
                        _1517 = _1516;
                        _1519 = _1518;
                        _1521 = _1520;
                        _1523 = _1522;
                        _1525 = _1524;
                        _1527 = _1526;
                        _4298 = 0u;
                        _1443 = _1442; _1451 = _1450; _1455 = _1454; _1469 = _1468; _1471 = _1470; _1487 = _1486; _1491 = _1490;
                        _1461 = _1460; _1463 = _1462; _1465 = _1464; _1467 = _1466; _1473 = _1472; _1475 = _1474;
                        _1499 = 0u;
                        uint rq1_contribution = 0u;
                        uint rq1_geometry = 0u;
                        uint rq1_instance_index = 0u;
                        uint rq1_primitive = 0u;
                        {
                            float3 rq_origin = float3(asfloat(_1456), asfloat(_1458), asfloat(_1484));
                            float3 rq_direction = float3(asfloat(_1488), asfloat(_1492), asfloat(_1494));
                            float rq_tmax = asfloat(_1460);
                            if ((0.0f <= rq_tmax) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayDesc rq_ray = { rq_origin, 0.0f, rq_direction, rq_tmax };
                                RayQuery<RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq1;
                                rq1.TraceRayInline(scene0, RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 218u, rq_ray);
                                uint rq1_passes = 0u;
                                while (rq1.Proceed())
                                {
                                    // The walk's stop (console 0xa24-0xa4c): the count + 1, then s_cmp_le_u32 cap (+0x78), count;
                                    // at the cap the flag v44 is all ones and the walk leaves.
                                    rq1_passes += 1u;
                                    if (_1165 <= rq1_passes)
                                    {
                                        _1499 = 4294967295u;
                                        rq1.Abort();
                                        break;
                                    }
                                    if (rq1.CandidateType() != CANDIDATE_NON_OPAQUE_TRIANGLE)
                                    {
                                        continue;
                                    }
                                    // The candidate as the walk gives it to the body (console C 0xea4, after the opaque test 0xe9c):
                                    // a triangle node (_1904, _3488) that passed the triangle test (_3524 culled, _3527 t < 0, _3532
                                    // t >= t max), not opaque (_3566); its t (v46); its triangle and instance pointers (v17, v18): 1.
                                    bool _1904 = true;
                                    bool _3488 = true;
                                    bool _3524 = false;
                                    bool _3527 = false;
                                    bool _3532 = false;
                                    uint _3523 = asuint(rq1.CandidateTriangleRayT());
                                    float _3526 = asfloat(_3523);
                                    _1445 = 1u;
                                    _1447 = 1u;
                                    // the opaque test's value (triangle +48 bit 0 | the force bits), read only where a candidate is opaque
                                    uint _3551 = 0u;
                                    bool _3566 = true;
                                    bool _3570 = 0u != _1445;
                                    uint _3571 = _3566 ? 0u : _1528;
                                    uint64_t _3576 = (uint64_t(_3566 ? (_1447 >> 3u) : _1447) | (uint64_t(_3566 ? 0u : _1445) << 32ull)) << 6ull;
                                    uint _3580 = _3566 ? uint(_3576) : _1447;
                                    uint _3582 = _3580 + _1364;
                                    uint _3584 = _3566 ? _3582 : _1447;
                                    uint _3594 = _3566 ? ((_1366 + (_3566 ? uint(_3576 >> 32ull) : _1445)) + uint(_1904 && (_3488 && (_3524 ? false : (_3527 ? false : (_3532 ? false : (_3566 && (_3582 < _3580)))))))) : _3551;
                                    bool _3595 = 0u != _1447;
                                    uint _3597 = _3566 ? (52u | _3584) : _1445;
                                    uint _3600 = (_3594 & 255u) << 16u;
                                    uint _3633 = (rq1.CandidateInstanceContributionToHitGroupIndex());
                                    bool _3641 = _3566 && (_3570 && _3595);
                                    uint _3642 = 60u | _3584;
                                    uint _3643 = _3641 ? _3642 : _3571;
                                    uint _3645 = _1445 >> 3u;
                                    uint _3683 = (0u);
                                    uint64_t _3692 = (uint64_t(_3641 ? _3645 : _1532) | (uint64_t(_3641 ? 0u : _1534) << 32ull)) << 6ull;
                                    uint _3696 = _3641 ? uint(_3692) : _1532;
                                    uint _3697 = _3641 ? uint(_3692 >> 32ull) : _1534;
                                    uint64_t _3702 = (uint64_t(_3641 ? asuint(asfloat(_3683)) : _3571) | (uint64_t(_3641 ? 0u : _1530) << 32ull)) << 8ull;
                                    uint _3706 = _3641 ? uint(_3702) : _3571;
                                    uint _3708 = _3706 + _3696;
                                    uint _3722 = _3641 ? (((_3641 ? uint(_3702 >> 32ull) : _1530) + _3697) + uint(_1904 && (_3488 && (_3524 ? false : (_3527 ? false : (_3532 ? false : (_3566 && (_3570 && (_3595 && (_3708 < _3706)))))))))) : _1530;
                                    uint _3724 = _3641 ? (48u | (_3641 ? _3708 : _3571)) : _3571;
                                    uint _3760 = (rq1.CandidateGeometryIndex() << 8u);
                                    uint _3765 = _3641 ? ((_3641 ? asuint(asfloat(_3760)) : _3571) >> 8u) : _3571;
                                    uint _3767 = _3566 ? (_3765 + (_3566 ? (16777215u & (_3566 ? asuint(asfloat(_3633)) : _1445)) : _1445)) : _3722;
                                    uint _3768 = _3767 * 116u;
                                    uint _3773 = asuint(asfloat(table_lists.Load<uint>((_206 >> 2u) * 4 + 0)));
                                    uint _3781 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3773, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _3782 = _3768 + _3781;
                                    uint _3785 = min(_3773, NULL_SLOT);
                                    uint _3793 = _3566 ? asuint(asfloat(heap_ByteAddressBuffer(_3785).Load<uint>((min(((_3782 < _3781) ? _3768 : _3782), 2147483584u) >> 2u) * 4 + 0))) : _1445;
                                    uint _3796 = _3566 ? (4096u & _3793) : _3765;
                                    bool _3797 = 0u == _3796;
                                    bool _3798 = _3566 && _3797;
                                    uint _3801 = _3798 ? (2048u & _3793) : _3796;
                                    bool _3802 = 0u == _3801;
                                    uint _3807 = (_3566 && (_3797 && _3802)) ? (245760u & _3793) : _3801;
                                    bool _3808 = 0u == _3807;
                                    bool _3811 = _3566 && (_3797 && (_3802 && _3808));
                                    uint _3817 = _3811 ? _1450 : _3767;
                                    uint _3819 = _3811 ? (1u & (_3811 ? (_3793 >> 9u) : _3793)) : _3793;
                                    bool _3820 = 1u == _3819;
                                    bool _3825 = _3566 && (_3797 && (_3802 && (_3808 && ((_3526 < asfloat(_1442)) && _3820))));
                                    uint _3827 = _3825 ? (48u | _3584) : _3807;
                                    uint _3829 = _3825 ? _3523 : (_3811 ? _1442 : _3697);
                                    uint _3865 = (rq1.CandidateInstanceID());
                                    uint _3868 = _3825 ? asuint(asfloat(_3865)) : _3819;
                                    uint _3871 = _3825 ? (1023u & _3868) : _3817;
                                    uint _3872 = _3811 ? _1486 : _3868;
                                    bool _3889 = _3566 && (_3797 && (_3802 && (!_3808)));
                                    uint _3892 = _3889 ? (131072u & _3872) : (_3811 ? ((_1904 ? (_3488 ? (_3524 || (_3527 || (_3532 || (_3566 ? (_3797 ? (_3802 ? (_3808 ? (!_3820) : true) : true) : true) : true)))) : true) : true) ? 4294967295u : 0u) : _3696);
                                    uint _3897 = _3889 ? ((_3892 << 14u) | _1490) : (_3811 ? _1490 : _3827);
                                    bool _3899 = _3526 < asfloat(_1486);
                                    bool _3900 = 0u == _3892;
                                    bool _3904 = _3797 && (_3802 && (_3808 ? false : (_3899 && _3900)));
                                    bool _3905 = _3566 && _3904;
                                    uint _3906 = _3905 ? 4294967295u : (_3889 ? _1486 : _3872);
                                    bool _3909 = _3566 && (_3570 && (_3595 && _3904));
                                    uint _3910 = _3909 ? _3642 : _3906;
                                    uint _3951 = _3909 ? (7u & _1445) : _3594;
                                    uint64_t _3957 = (uint64_t(_3909 ? _3645 : _3892) | (uint64_t(_3909 ? 0u : _3829) << 32ull)) << 6ull;
                                    uint _3962 = _3909 ? uint(_3957 >> 32ull) : _3829;
                                    uint _3966 = _3909 ? ((_3951 << 2u) + 52u) : _1440;
                                    uint _3981 = _3909 ? ((_1904 && (_3488 && (_3524 ? false : (_3527 ? false : (_3532 ? false : (_3566 && (_3570 && (_3595 && (_3797 && (_3802 && (_3808 ? false : (_3899 && (_3900 && (2u > _3951)))))))))))))) ? _3966 : 52u) : _3594;
                                    uint _3982 = _3981 + (_3909 ? uint(_3957) : _3892);
                                    uint _3984 = _3909 ? _3982 : _3594;
                                    uint _4000 = _3909 ? (_3962 + uint(_1904 && (_3488 && (_3524 ? false : (_3527 ? false : (_3532 ? false : (_3566 && (_3570 && (_3595 && (_3797 && (_3802 && (_3808 ? false : (_3899 && (_3900 && (_3982 < _3981))))))))))))))) : _3892;
                                    uint64_t _4005 = (uint64_t(_3909 ? asuint(asfloat((0u))) : _3584) | (uint64_t(_3909 ? 0u : _3906) << 32ull)) << 8ull;
                                    uint _4011 = _3984 + (_3909 ? uint(_4005) : _3584);
                                    uint _4013 = _3909 ? _4011 : _3584;
                                    uint _4069 = _3909 ? asuint(asfloat((rq1.CandidatePrimitiveIndex()))) : _3906;
                                    uint _4075 = _3905 ? ((_3897 & 2147483648u) | _3871) : _4069;
                                    uint _4078 = _3905 ? (2147450880u & (_3905 ? (_4069 << 15u) : _4013)) : _4013;
                                    bool _4095 = _3566 && (_3797 && (_3802 ? false : (_3526 < asfloat(_1468))));
                                    uint _4097 = _4095 ? (48u | _4078) : ((_3566 && (_3797 && (_3802 && (_3808 ? false : _3899)))) ? _3523 : _4075);
                                    bool _4144 = _3566 && (_3797 && (!_3802));
                                    uint _4145 = _4144 ? _1490 : (_3905 ? ((_4075 | _4078) | 16384u) : _3897);
                                    uint _4146 = _4144 ? _1486 : _4097;
                                    uint _4147 = _4144 ? _1450 : (_3889 ? _1450 : _3871);
                                    uint _4148 = _4144 ? _1442 : (_3889 ? _1442 : _3962);
                                    bool _4155 = _3566 && (!_3797);
                                    uint _4158 = _1454 | _3523;
                                    uint _4165 = _4155 ? 0u : (_4144 ? 0u : (_3889 ? 0u : _4000));
                                    bool _4172 = _1904 && (_3488 && (_3524 ? false : (_3527 ? false : (_3532 ? false : (_3566 && (4294967295u == _4165))))));
                                    _1443 = _3798 ? _4148 : _1442;
                                    _1451 = _3798 ? _4147 : _1450;
                                    _1455 = _4155 ? asuint(((_4158 & 2147483647u) == 0u) ? asfloat(_4158) : min(asfloat(_1454), _3526)) : _1454;
                                    _1469 = _4095 ? _3523 : _1468;
                                    _1471 = _4095 ? (1u + (_4095 ? (1023u & (_4095 ? asuint(asfloat((rq1.CandidateInstanceID()))) : _1468)) : _1468)) : _1470;
                                    _1487 = _3798 ? _4146 : _1486;
                                    _1491 = _3798 ? _4145 : _1490;
                                    // J (console 0x117c): v62 == -1 commits.
                                    if (_4172)
                                    {
                                        rq1.CommitNonOpaqueTriangleHit();
                                    }
                                    _1442 = _1443; _1450 = _1451; _1454 = _1455; _1468 = _1469; _1470 = _1471; _1486 = _1487; _1490 = _1491;
                                }
                                _1443 = _1442; _1451 = _1450; _1455 = _1454; _1469 = _1468; _1471 = _1470; _1487 = _1486; _1491 = _1490;
                                if (rq1.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                {
                                    _1467 = 1u;
                                    _1475 = 1u;
                                    _1461 = asuint(rq1.CommittedRayT());
                                    _1463 = rq1.CommittedTriangleFrontFace() ? 254u : 255u;
                                    _1465 = asuint(rq1.CommittedTriangleBarycentrics().x);
                                    _1473 = asuint(rq1.CommittedTriangleBarycentrics().y);
                                    rq1_contribution = rq1.CommittedInstanceContributionToHitGroupIndex();
                                    rq1_geometry = rq1.CommittedGeometryIndex();
                                    rq1_instance_index = rq1.CommittedInstanceIndex();
                                    rq1_primitive = rq1.CommittedPrimitiveIndex();
                                }
                            }
                        }
                        _12285 = false;
                        _11929 = true;
                        uint _12073;
                        uint _12077;
                        uint _12081;
                        uint _12085;
                        uint _12089;
                        uint _12093;
                        uint _12097;
                        uint _12101;
                        uint _12105;
                        uint _12109;
                        uint _12113;
                        uint _12117;
                        uint _12121;
                        uint _12125;
                        uint _12129;
                        uint _12133;
                        uint _12137;
                        uint _12141;
                        uint _12145;
                        uint _12149;
                        uint _12153;
                        uint _12157;
                        uint _12161;
                        uint _12165;
                        uint _12169;
                        uint _12173;
                        uint _12177;
                        uint _12181;
                        uint _12185;
                        uint _12189;
                        uint _12193;
                        uint _12197;
                        uint _12201;
                        uint _12205;
                        uint _12209;
                        uint _12213;
                        uint _12217;
                        uint _12221;
                        uint _12225;
                        uint _12229;
                        uint _12233;
                        uint _12237;
                        uint _12241;
                        uint _12245;
                        uint _12249;
                        uint _12253;
                        uint _12257;
                        bool _12301;
                        if (_11929)
                        {
                            float _4302 = asfloat(_1461);
                            uint _4305 = (asfloat(_1443) <= _4302) ? _1451 : 31u;
                            uint _4310 = uint(asfloat(_1455) <= _4302);
                            uint _4313 = (asfloat(_1487) < _4302) ? _1491 : 0u;
                            bool _4314 = 0u != _1467;
                            bool _4316 = 4294967295u == _1499;
                            bool _4317 = 0u != (_4314 ? ((4u > (4u & _1467)) ? 1u : 2u) : 0u);
                            uint _12072;
                            uint _12076;
                            uint _12080;
                            uint _12084;
                            uint _12088;
                            uint _12092;
                            uint _12096;
                            uint _12100;
                            uint _12104;
                            uint _12108;
                            uint _12112;
                            uint _12116;
                            uint _12120;
                            uint _12124;
                            uint _12128;
                            uint _12132;
                            uint _12136;
                            uint _12140;
                            uint _12144;
                            uint _12148;
                            uint _12152;
                            uint _12156;
                            uint _12160;
                            uint _12164;
                            uint _12168;
                            uint _12172;
                            uint _12176;
                            uint _12180;
                            uint _12184;
                            uint _12188;
                            uint _12192;
                            uint _12196;
                            uint _12200;
                            uint _12204;
                            uint _12208;
                            uint _12212;
                            uint _12216;
                            uint _12220;
                            uint _12224;
                            uint _12228;
                            uint _12232;
                            uint _12236;
                            uint _12240;
                            uint _12244;
                            uint _12248;
                            uint _12252;
                            uint _12256;
                            if (_4316 ? false : (!_4317))
                            {
                                _12072 = _4313;
                                _12076 = _4305;
                                _12080 = 4294967295u;
                                _12084 = 4294967295u;
                                _12088 = 0u;
                                _12092 = 0u;
                                _12096 = 4294967295u;
                                _12100 = 3212836864u;
                                _12104 = 0u;
                                _12108 = 0u;
                                _12112 = 0u;
                                _12116 = _4310;
                                _12120 = _1461;
                                _12124 = _1463;
                                _12128 = _1465;
                                _12132 = _1467;
                                _12136 = _1469;
                                _12140 = _1471;
                                _12144 = _1473;
                                _12148 = _1475;
                                _12152 = 4294967295u;
                                _12156 = _1479;
                                _12160 = _1481;
                                _12164 = _1483;
                                _12168 = _1485;
                                _12172 = _1487;
                                _12176 = _1489;
                                _12180 = _1491;
                                _12184 = _1493;
                                _12188 = _1495;
                                _12192 = _1497;
                                _12196 = _1499;
                                _12200 = _1501;
                                _12204 = _4298;
                                _12208 = _1503;
                                _12212 = _1505;
                                _12216 = _1507;
                                _12220 = _1509;
                                _12224 = _1511;
                                _12228 = _1513;
                                _12232 = _1515;
                                _12236 = _1517;
                                _12240 = _1519;
                                _12244 = _1521;
                                _12248 = _1523;
                                _12252 = _1525;
                                _12256 = _1527;
                            }
                            else
                            {
                                uint64_t _4322 = uint64_t(_1475 >> 3u) << 6ull;
                                uint _4323 = uint(_4322);
                                uint _4325 = uint(_4322 >> 32ull);
                                uint _4326 = _4323 + _1364;
                                bool _4327 = _4326 < _4323;
                                uint _4330 = _1366 + _4325;
                                uint _4332 = _4330 + uint(_4316 ? _4327 : (_4317 && _4327));
                                bool _4333 = 0u != _1475;
                                uint _4334 = 52u | _4326;
                                uint _4337 = (_4332 & 255u) << 16u;
                                uint _4369 = (rq1_contribution);
                                bool _4373 = _4314 && _4333;
                                bool _4375 = _4316 ? _4373 : (_4317 && _4373);
                                uint _4376 = 60u | _4326;
                                uint _4377 = _4375 ? _4376 : 0u;
                                uint _4379 = _1467 >> 3u;
                                uint _4417 = (0u);
                                uint64_t _4425 = (uint64_t(_4375 ? _4379 : 4294967295u) | (uint64_t(_4375 ? 0u : _4334) << 32ull)) << 6ull;
                                uint _4429 = _4375 ? uint(_4425) : 4294967295u;
                                uint _4430 = _4375 ? uint(_4425 >> 32ull) : _4334;
                                uint64_t _4432 = uint64_t(_4375 ? asuint(asfloat(_4417)) : 0u) << 8ull;
                                uint _4436 = _4375 ? uint(_4432) : 0u;
                                uint _4438 = _4436 + _4429;
                                bool _4442 = _4314 && (_4333 && (_4438 < _4436));
                                uint _4450 = _4375 ? (48u | (_4375 ? _4438 : 0u)) : 0u;
                                uint _4486 = (rq1_geometry << 8u);
                                uint _4491 = _4375 ? ((_4375 ? asuint(asfloat(_4486)) : 0u) >> 8u) : 0u;
                                uint _4495 = (_4316 ? _4316 : (_4317 && _4316)) ? 1023u : 0u;
                                bool _4496 = !_4316;
                                bool _4498 = _4314 && (_4333 && _4496);
                                bool _4500 = _4316 ? _4498 : (_4317 && _4498);
                                uint _4501 = _4500 ? _4376 : _4495;
                                uint64_t _4549 = (uint64_t(_4500 ? _4379 : _4429) | (uint64_t(_4500 ? 0u : _4430) << 32ull)) << 6ull;
                                uint64_t _4559 = (uint64_t(_4500 ? asuint(asfloat((0u))) : _4495) | (uint64_t(_4500 ? 0u : _4491) << 32ull)) << 8ull;
                                uint _4563 = _4500 ? uint(_4559) : _4495;
                                uint _4565 = _4563 + (_4500 ? uint(_4549) : 0u);
                                bool _4570 = _4314 && (_4333 && (_4316 ? false : (_4565 < _4563)));
                                uint _4578 = _4500 ? (48u | (_4500 ? _4565 : _4495)) : _4495;
                                uint _4614 = (rq1_geometry << 8u);
                                uint _4620 = 7u & _1467;
                                uint _4621 = _1364 | 112u;
                                bool _4623 = _4316 ? _4496 : (_4317 && _4496);
                                uint _4624 = _4621 + _4323;
                                uint _4626 = _4623 ? _4624 : 4294967295u;
                                uint _4632 = _4623 ? (_4330 + uint(_4316 ? false : (_4317 && (_4316 ? false : (_4624 < _4621))))) : 0u;
                                uint _4668 = (rq1_instance_index);
                                uint _4674 = _4500 ? _4376 : 3212836864u;
                                uint64_t _4723 = (uint64_t(_4500 ? _4379 : 4294967295u) | (uint64_t(_4500 ? 0u : 3212836864u) << 32ull)) << 6ull;
                                bool _4731 = _4314 && (_4333 && (_4316 ? false : (2u > _4620)));
                                uint _4735 = _4500 ? ((_4316 ? _4731 : (_4317 && _4731)) ? (_4500 ? ((_4620 << 2u) + 52u) : _4332) : 52u) : _4332;
                                uint _4736 = _4735 + (_4500 ? uint(_4723) : 4294967295u);
                                uint _4738 = _4500 ? _4736 : 4294967295u;
                                bool _4741 = _4314 && (_4333 && (_4316 ? false : (_4736 < _4735)));
                                uint _4746 = _4500 ? ((_4500 ? uint(_4723 >> 32ull) : 3212836864u) + uint(_4316 ? _4741 : (_4317 && _4741))) : 3212836864u;
                                uint64_t _4751 = (uint64_t(_4500 ? asuint(asfloat((0u))) : _4632) | (uint64_t(_4500 ? 0u : _4326) << 32ull)) << 8ull;
                                uint _4757 = _4738 + (_4500 ? uint(_4751) : _4632);
                                uint _4759 = _4500 ? _4757 : _4632;
                                bool _4762 = _4314 && (_4333 && (_4316 ? false : (_4757 < _4738)));
                                precise float _4810 = 9.9999997473787516355514526367188e-05f + _4302;
                                _12072 = _4313;
                                _12076 = _4305;
                                _12080 = _4500 ? ((_4500 ? asuint(asfloat(_4614)) : _4495) >> 8u) : _4495;
                                _12084 = _4623 ? (65535u & (_4623 ? asuint(asfloat(_4668)) : 4294967295u)) : 4294967295u;
                                _12088 = _4623 ? ((_4316 ? false : (_4317 && (_4316 ? false : (asfloat(_1469) <= _4302)))) ? _1471 : 0u) : _4759;
                                _12092 = _1473;
                                _12096 = _4500 ? asuint(asfloat((rq1_primitive))) : 4294967295u;
                                _12100 = _4623 ? asuint(_4810) : _4746;
                                _12104 = _1465;
                                _12108 = _4623 ? uint(_4316 ? false : (_4317 && (_4316 ? false : (254u == _1463)))) : 0u;
                                _12112 = 1u;
                                _12116 = _4310;
                                _12120 = _1461;
                                _12124 = _1463;
                                _12128 = _1465;
                                _12132 = _1467;
                                _12136 = _1469;
                                _12140 = _1471;
                                _12144 = _1473;
                                _12148 = _1475;
                                _12152 = _4491 + (16777215u & asuint(asfloat(_4369)));
                                _12156 = _4323;
                                _12160 = _4325;
                                _12164 = _1483;
                                _12168 = _1485;
                                _12172 = _1487;
                                _12176 = _1489;
                                _12180 = _1491;
                                _12184 = _1493;
                                _12188 = _1495;
                                _12192 = _1497;
                                _12196 = _1499;
                                _12200 = _1501;
                                _12204 = _4298;
                                _12208 = _1503;
                                _12212 = _1505;
                                _12216 = _1507;
                                _12220 = _1509;
                                _12224 = _1511;
                                _12228 = _1513;
                                _12232 = _1515;
                                _12236 = _1517;
                                _12240 = _1519;
                                _12244 = _1521;
                                _12248 = _1523;
                                _12252 = _1525;
                                _12256 = _1527;
                            }
                            _12073 = _12072;
                            _12077 = _12076;
                            _12081 = _12080;
                            _12085 = _12084;
                            _12089 = _12088;
                            _12093 = _12092;
                            _12097 = _12096;
                            _12101 = _12100;
                            _12105 = _12104;
                            _12109 = _12108;
                            _12113 = _12112;
                            _12117 = _12116;
                            _12121 = _12120;
                            _12125 = _12124;
                            _12129 = _12128;
                            _12133 = _12132;
                            _12137 = _12136;
                            _12141 = _12140;
                            _12145 = _12144;
                            _12149 = _12148;
                            _12153 = _12152;
                            _12157 = _12156;
                            _12161 = _12160;
                            _12165 = _12164;
                            _12169 = _12168;
                            _12173 = _12172;
                            _12177 = _12176;
                            _12181 = _12180;
                            _12185 = _12184;
                            _12189 = _12188;
                            _12193 = _12192;
                            _12197 = _12196;
                            _12201 = _12200;
                            _12205 = _12204;
                            _12209 = _12208;
                            _12213 = _12212;
                            _12217 = _12216;
                            _12221 = _12220;
                            _12225 = _12224;
                            _12229 = _12228;
                            _12233 = _12232;
                            _12237 = _12236;
                            _12241 = _12240;
                            _12245 = _12244;
                            _12249 = _12248;
                            _12253 = _12252;
                            _12257 = _12256;
                            _12301 = true;
                        }
                        else
                        {
                            _12073 = _737;
                            _12077 = _737;
                            _12081 = _737;
                            _12085 = _737;
                            _12089 = _737;
                            _12093 = _737;
                            _12097 = _737;
                            _12101 = _737;
                            _12105 = _737;
                            _12109 = _737;
                            _12113 = _737;
                            _12117 = _737;
                            _12121 = _737;
                            _12125 = _737;
                            _12129 = _737;
                            _12133 = _737;
                            _12137 = _737;
                            _12141 = _737;
                            _12145 = _737;
                            _12149 = _737;
                            _12153 = _737;
                            _12157 = _737;
                            _12161 = _737;
                            _12165 = _737;
                            _12169 = _737;
                            _12173 = _737;
                            _12177 = _737;
                            _12181 = _737;
                            _12185 = _737;
                            _12189 = _737;
                            _12193 = _737;
                            _12197 = _737;
                            _12201 = _737;
                            _12205 = _737;
                            _12209 = _737;
                            _12213 = _737;
                            _12217 = _737;
                            _12221 = _737;
                            _12225 = _737;
                            _12229 = _737;
                            _12233 = _737;
                            _12237 = _737;
                            _12241 = _737;
                            _12245 = _737;
                            _12249 = _737;
                            _12253 = _737;
                            _12257 = _737;
                            _12301 = false;
                        }
                        _12074 = _12073;
                        _12078 = _12077;
                        _12082 = _12081;
                        _12086 = _12085;
                        _12090 = _12089;
                        _12094 = _12093;
                        _12098 = _12097;
                        _12102 = _12101;
                        _12106 = _12105;
                        _12110 = _12109;
                        _12114 = _12113;
                        _12118 = _12117;
                        _12122 = _12121;
                        _12126 = _12125;
                        _12130 = _12129;
                        _12134 = _12133;
                        _12138 = _12137;
                        _12142 = _12141;
                        _12146 = _12145;
                        _12150 = _12149;
                        _12154 = _12153;
                        _12158 = _12157;
                        _12162 = _12161;
                        _12166 = _12165;
                        _12170 = _12169;
                        _12174 = _12173;
                        _12178 = _12177;
                        _12182 = _12181;
                        _12186 = _12185;
                        _12190 = _12189;
                        _12194 = _12193;
                        _12198 = _12197;
                        _12202 = _12201;
                        _12206 = _12205;
                        _12210 = _12209;
                        _12214 = _12213;
                        _12218 = _12217;
                        _12222 = _12221;
                        _12226 = _12225;
                        _12230 = _12229;
                        _12234 = _12233;
                        _12238 = _12237;
                        _12242 = _12241;
                        _12246 = _12245;
                        _12250 = _12249;
                        _12254 = _12253;
                        _12258 = _12257;
                        _12286 = _12285;
                        _12302 = _12301;
                    }
                    _12075 = _12074;
                    _12079 = _12078;
                    _12083 = _12082;
                    _12087 = _12086;
                    _12091 = _12090;
                    _12095 = _12094;
                    _12099 = _12098;
                    _12103 = _12102;
                    _12107 = _12106;
                    _12111 = _12110;
                    _12115 = _12114;
                    _12119 = _12118;
                    _12123 = _12122;
                    _12127 = _12126;
                    _12131 = _12130;
                    _12135 = _12134;
                    _12139 = _12138;
                    _12143 = _12142;
                    _12147 = _12146;
                    _12151 = _12150;
                    _12155 = _12154;
                    _12159 = _12158;
                    _12163 = _12162;
                    _12167 = _12166;
                    _12171 = _12170;
                    _12175 = _12174;
                    _12179 = _12178;
                    _12183 = _12182;
                    _12187 = _12186;
                    _12191 = _12190;
                    _12195 = _12194;
                    _12199 = _12198;
                    _12203 = _12202;
                    _12207 = _12206;
                    _12211 = _12210;
                    _12215 = _12214;
                    _12219 = _12218;
                    _12223 = _12222;
                    _12227 = _12226;
                    _12231 = _12230;
                    _12235 = _12234;
                    _12239 = _12238;
                    _12243 = _12242;
                    _12247 = _12246;
                    _12251 = _12250;
                    _12255 = _12254;
                    _12259 = _12258;
                    _12287 = _12286;
                    _12303 = _12302;
                }
                _4824 = _12075;
                _4825 = _12079;
                _4826 = _12083;
                _4827 = _12087;
                _4828 = _12091;
                _4829 = _12095;
                _4830 = _12099;
                _4831 = _12103;
                _4832 = _12107;
                _4833 = _12111;
                _4834 = _12115;
                _4835 = _12119;
                _4836 = _12123;
                _4837 = _12127;
                _4838 = _12131;
                _4839 = _12135;
                _4840 = _12139;
                _4841 = _12143;
                _4842 = _12147;
                _4843 = _12151;
                _4844 = _12155;
                _4845 = _12159;
                _4846 = _12163;
                _4847 = _12167;
                _4848 = _12171;
                _4849 = _12175;
                _4850 = _12179;
                _4851 = _12183;
                _4852 = _12187;
                _4853 = _12191;
                _4854 = _12195;
                _4855 = _12199;
                _4856 = _12203;
                _4857 = _12207;
                _4858 = _12211;
                _4859 = _12215;
                _4860 = _12219;
                _4861 = _12223;
                _4862 = _12227;
                _4863 = _12231;
                _4864 = _12235;
                _4865 = _12239;
                _4866 = _12243;
                _4867 = _12247;
                _4868 = _12251;
                _4869 = _12255;
                _4870 = _12259;
                _12288 = _12287;
                _11927 = _12303;
            }
            uint _11947;
            uint _11952;
            uint _11957;
            uint _11962;
            bool _12299;
            if (_11927)
            {
                bool _4871 = 0u == _4834;
                bool _4872 = 1023u == _4826;
                bool _4873 = 0u != _4834;
                uint _4878 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
                bool _4880 = (_4878 >> 31u) != 0u;
                uint _4884 = min((_4880 ? HEAP_VIEW_SLOT : _4878), NULL_SLOT);
                bool _4896 = _4871 || _4872;
                bool _4898 = _198 ? false : (_200 ? false : _4896);
                uint _4899 = _4898 ? 0u : _4837;
                uint _7312;
                uint _7313;
                uint _7314;
                uint _7315;
                uint _7316;
                uint _7317;
                uint _7318;
                uint _7319;
                uint _7320;
                uint _7321;
                uint _7322;
                uint _7323;
                uint _7324;
                uint _7325;
                uint _7326;
                uint _7327;
                uint _7328;
                uint _7329;
                uint _7330;
                uint _7331;
                uint _7332;
                uint _7333;
                uint _7334;
                uint _7335;
                uint _7336;
                uint _7337;
                uint _7338;
                uint _7339;
                uint _7340;
                uint _7341;
                uint _7342;
                uint _7343;
                uint _7344;
                uint _7345;
                bool _11931;
                bool _12290;
                if (_198 ? false : (_200 ? false : (_520 ? false : _4896)))
                {
                    _7312 = _4835;
                    _7313 = _4836;
                    _7314 = _4899;
                    _7315 = _4838;
                    _7316 = _4839;
                    _7317 = _4840;
                    _7318 = _4841;
                    _7319 = _4842;
                    _7320 = _4843;
                    _7321 = _4844;
                    _7322 = _4845;
                    _7323 = _4846;
                    _7324 = _4847;
                    _7325 = _4848;
                    _7326 = _4849;
                    _7327 = _4850;
                    _7328 = _4851;
                    _7329 = _4852;
                    _7330 = _4853;
                    _7331 = _4854;
                    _7332 = _4855;
                    _7333 = _4856;
                    _7334 = _4857;
                    _7335 = _4858;
                    _7336 = _4859;
                    _7337 = _4860;
                    _7338 = _4861;
                    _7339 = _4862;
                    _7340 = _4863;
                    _7341 = _4864;
                    _7342 = _4865;
                    _7343 = _4866;
                    _7344 = _4867;
                    _7345 = _4868;
                    _12290 = _12288;
                    _11931 = true;
                }
                else
                {
                    uint _4903 = _91 & 4294967040u;
                    uint _4904 = _92 & 255u;
                    uint _4907 = _4898 ? (_4903 | 48u) : _4835;
                    uint _4908 = _4898 ? 4294967295u : _4858;
                    uint _4947 = asuint(asfloat((1u)));
                    uint _4948 = _4898 ? _4947 : _4852;
                    uint _4961 = uint((uint64_t(_91) | (uint64_t(_92 & 65535u) << 32ull)) >> 8ull);
                    uint _4962 = _4898 ? 0u : _4855;
                    uint _4963 = _4898 ? _4961 : _4853;
                    uint _4964 = _4898 ? 4294967295u : _4860;
                    uint _4967 = (_101 < 32u) ? 0u : (_101 - 32u);
                    uint _4976 = _4898 ? 1176256512u : _4835;
                    uint _4977 = _4898 ? 4294967295u : _4859;
                    uint _4978 = _4898 ? 0u : _4839;
                    uint _4979 = _4898 ? 0u : _4838;
                    uint _4981 = _4898 ? ((_4898 ? (countbits((_4967 >= 32u) ? 4294967295u : ((1u << (_4967 & 31u)) - 1u)) + (_4898 ? countbits((_101 >= 32u) ? 4294967295u : ((1u << (_101 & 31u)) - 1u)) : _4835)) : _4836) << 2u) : _4840;
                    uint _4982 = _4898 ? 1176256512u : _4836;
                    uint _4983 = _4898 ? _573 : _4841;
                    uint _4984 = _4898 ? _592 : _4843;
                    uint _4985 = _4898 ? _602 : _4846;
                    uint _4986 = _4898 ? _881 : _4842;
                    uint _4987 = _4898 ? _886 : _4844;
                    uint _4988 = _4898 ? _891 : _4851;
                    uint _4989 = _4898 ? 0u : _4845;
                    uint _4992 = _4898 ? _4947 : _4856;
                    uint _4996;
                    uint _5002;
                    uint _5004;
                    uint _5008;
                    uint _5010;
                    uint _5012;
                    uint _5014;
                    uint _5016;
                    uint _5018;
                    uint _5020;
                    uint _5022;
                    uint _5024;
                    uint _5026;
                    uint _5028;
                    uint _5030;
                    uint _5032;
                    uint _5034;
                    uint _5036;
                    uint _5038;
                    uint _5040;
                    uint _5042;
                    uint _5044;
                    uint _5046;
                    uint _5048;
                    uint _5050;
                    uint _5052;
                    uint _5054;
                    uint _5056;
                    uint _5058;
                    uint _5060;
                    uint _5062;
                    uint _5064;
                    bool _7212;
                    uint _4998;
                    uint _5000;
                    uint _5006;
                    bool _11933;
                    bool _12289;
                    uint _4993 = 0u;
                    uint _4995 = 0u;
                    uint _4997 = _4976;
                    uint _4999 = _4982;
                    uint _5001 = _4899;
                    uint _5003 = _4979;
                    uint _5005 = _4978;
                    uint _5007 = _4981;
                    uint _5009 = _4983;
                    uint _5011 = _4986;
                    uint _5013 = _4984;
                    uint _5015 = _4987;
                    uint _5017 = _4989;
                    uint _5019 = _4985;
                    uint _5021 = _4847;
                    uint _5023 = _4848;
                    uint _5025 = _4849;
                    uint _5027 = _4850;
                    uint _5029 = _4988;
                    uint _5031 = _4948;
                    uint _5033 = _4963;
                    uint _5035 = _4854;
                    uint _5037 = _4962;
                    uint _5039 = _4992;
                    uint _5041 = _4857;
                    uint _5043 = _4908;
                    uint _5045 = _4977;
                    uint _5047 = _4964;
                    uint _5049 = _4861;
                    uint _5051 = _4862;
                    uint _5053 = _4863;
                    uint _5055 = _4864;
                    uint _5057 = _4865;
                    uint _5059 = _4866;
                    uint _5061 = _4867;
                    uint _5063 = _4868;
                    bool _5065 = _4898;
                    bool _5067 = _4898;
                    uint _5069;
                    bool _5070;
                    // site 2: the walk of console E 0x1678 (head 0x1670, back edge 0x1dfc only) to X 0x1e00, as a host ray
                    // query of structure view 1 (t249), for the lanes that enter it (_4898). The lanes that do not keep every
                    // register as it was; the others the outputs below, and the walk's own registers their values at E.
                    _5002 = _5001;
                    _5004 = _5003;
                    _5008 = _5007;
                    _5010 = _5009;
                    _5012 = _5011;
                    _5014 = _5013;
                    _5016 = _5015;
                    _5018 = _5017;
                    _5020 = _5019;
                    _5022 = _5021;
                    _5024 = _5023;
                    _5026 = _5025;
                    _5028 = _5027;
                    _5030 = _5029;
                    _5032 = _5031;
                    _5034 = _5033;
                    _5036 = _5035;
                    _5038 = _5037;
                    _5040 = _5039;
                    _5044 = _5043;
                    _5046 = _5045;
                    _5048 = _5047;
                    _5050 = _5049;
                    _5052 = _5051;
                    _5054 = _5053;
                    _5056 = _5055;
                    _5058 = _5057;
                    _5060 = _5059;
                    _5062 = _5061;
                    _5064 = _5063;
                    _4998 = _4997;
                    _5006 = _5005;
                    _5000 = _4999;
                    _5042 = _5041;
                    if (_4898)
                    {
                        _5042 = 0u;
                        float3 rq_origin = float3(asfloat(_5011), asfloat(_5015), asfloat(_5029));
                        float3 rq_direction = float3(asfloat(_5009), asfloat(_5013), asfloat(_5019));
                        float rq_tmax = asfloat(_4997);
                        if ((0.0f <= rq_tmax) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                        {
                            RayDesc rq_ray = { rq_origin, 0.0f, rq_direction, rq_tmax };
                            RayQuery<RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq2;
                            rq2.TraceRayInline(scene1, RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 255u, rq_ray);
                            uint rq2_passes = 0u;
                            while (rq2.Proceed())
                            {
                                // The walk's stop (console 0x1834-0x1860): the count + 1, then s_cmp_le_u32 cap (+0x78), count;
                                // at the cap the flag v46 is all ones and the walk leaves.
                                rq2_passes += 1u;
                                if (_1165 <= rq2_passes)
                                {
                                    _5042 = 4294967295u;
                                    rq2.Abort();
                                    break;
                                }
                                if (rq2.CandidateType() != CANDIDATE_NON_OPAQUE_TRIANGLE)
                                {
                                    continue;
                                }
                                uint _7031 = asuint(rq2.CandidateTriangleRayT());
                                bool _5065 = true;
                                bool _5452 = true;
                                bool _6995 = true;
                                bool _7032 = false;
                                bool _7035 = false;
                                bool _7041 = false;
                                float _7034 = asfloat(_7031);
                                // the walk's 1 / den, read only where a candidate is opaque
                                uint _7002 = 0u;
                                bool _7053 = true;
                                uint _7058 = 0u;
                                uint _7070 = _4999 | _7031;
                                uint _7078 = _7053 ? (_7058 ^ (_7053 ? ((_5065 && (_5452 && (_6995 && (_7032 ? false : (_7035 ? false : (_7041 ? false : (_7053 && rq2.CandidateTriangleFrontFace()))))))) ? (_7053 ? 254u : _5002) : 255u) : _7002)) : _7002;
                                bool _7086 = _5065 && (_5452 && (_6995 && (_7032 ? false : (_7035 ? false : (_7041 ? false : (_7053 && (254u == _7078)))))));
                                _5000 = _7053 ? (_7086 ? (_7053 ? asuint(((_7070 & 2147483647u) == 0u) ? asfloat(_7070) : min(asfloat(_4999), _7034)) : _5002) : _4999) : _4999;
                                // J (the select after the minimum): a back face commits.
                                if (!_7086)
                                {
                                    rq2.CommitNonOpaqueTriangleHit();
                                }
                                _4999 = _5000;
                            }
                            _5000 = _4999;
                            if (rq2.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                            {
                                _5006 = 1u;
                                _4998 = asuint(rq2.CommittedRayT());
                            }
                        }
                    }
                    _12289 = false;
                    _11933 = true;
                    uint _12014;
                    uint _12015;
                    uint _12016;
                    uint _12017;
                    uint _12018;
                    uint _12019;
                    uint _12020;
                    uint _12021;
                    uint _12022;
                    uint _12023;
                    uint _12024;
                    uint _12025;
                    uint _12026;
                    uint _12027;
                    uint _12028;
                    uint _12029;
                    uint _12030;
                    uint _12031;
                    uint _12032;
                    uint _12033;
                    uint _12034;
                    uint _12035;
                    uint _12036;
                    uint _12037;
                    uint _12038;
                    uint _12039;
                    uint _12040;
                    uint _12041;
                    uint _12042;
                    uint _12043;
                    uint _12044;
                    uint _12045;
                    uint _12046;
                    uint _12047;
                    bool _12304;
                    if (_11933)
                    {
                        bool _7215 = 0u != _5006;
                        bool _7216 = 4294967295u == _5042;
                        uint _7217 = _4898 ? 0u : _5004;
                        uint _7218 = _4898 ? 0u : _5002;
                        uint _7223 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
                        bool _7225 = (_7223 >> 31u) != 0u;
                        uint _7228 = _7225 ? (_7223 << 4u) : 0u;
                        uint _7229 = min((_7225 ? HEAP_VIEW_SLOT : _7223), NULL_SLOT);
                        float4 _7239 = asfloat(uint4(_737, _737, _737, heap_ByteAddressBuffer(_7229).Load<uint>(((min((_7228 + 448u), 2147483584u) >> 2u) + 3u) * 4 + 0)));
                        float _7240 = _7239.w;
                        float _7251 = asfloat(_4998);
                        float _7252 = asfloat(_5000);
                        bool _7254 = _7215 || _7216;
                        bool _7258 = _198 ? false : (_200 ? false : (_4871 ? _7254 : (_4872 && _7254)));
                        precise float _7259 = 0.001000000047497451305389404296875f + _7240;
                        precise float _7263 = 0.001000000047497451305389404296875f - _7240;
                        uint _7265 = _7258 ? asuint(_7263) : _5006;
                        precise float _7266 = 0.001000000047497451305389404296875f - asfloat(uint4(_737, _737, _737, heap_ByteAddressBuffer(_7229).Load<uint>(((min((_7228 + 480u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w;
                        bool _7270 = asfloat(_7258 ? asuint(_7259) : _7218) > _7252;
                        bool _7272 = asfloat(_7265) < _7251;
                        bool _7274 = _7251 >= asfloat(_7258 ? asuint(_7266) : _7217);
                        bool _7276 = _7215 ? _7274 : (_7216 && _7274);
                        uint _7282 = _7258 ? uint(_198 ? false : (_200 ? false : (_4871 ? _7276 : (_4872 && _7276)))) : _7218;
                        bool _7286 = (_7251 < _7252) ? (_7270 ? (_7272 || _7274) : _7274) : (_7270 && _7272);
                        bool _7288 = _7215 ? _7286 : (_7216 && _7286);
                        uint _7294 = _7258 ? ((_198 ? false : (_200 ? false : (_4871 ? _7288 : (_4872 && _7288)))) ? 4294967295u : 0u) : _7217;
                        bool _7295 = 4294967295u == _7294;
                        bool _7303 = _7295 && (0u != _7282);
                        _12014 = _4898 ? uint(_198 ? false : (_200 ? false : (_4871 ? _7303 : (_4872 && _7303)))) : _4998;
                        _12015 = _5000;
                        _12016 = _4898 ? uint(_198 ? false : (_200 ? false : (_4871 ? _7295 : (_4872 && _7295)))) : _7282;
                        _12017 = _7294;
                        _12018 = _7265;
                        _12019 = _5008;
                        _12020 = _5010;
                        _12021 = _5012;
                        _12022 = _5014;
                        _12023 = _5016;
                        _12024 = _5018;
                        _12025 = _5020;
                        _12026 = _5022;
                        _12027 = _5024;
                        _12028 = _5026;
                        _12029 = _5028;
                        _12030 = _5030;
                        _12031 = _5032;
                        _12032 = _5034;
                        _12033 = _5036;
                        _12034 = _5038;
                        _12035 = _5040;
                        _12036 = _5042;
                        _12037 = _5044;
                        _12038 = _5046;
                        _12039 = _5048;
                        _12040 = _5050;
                        _12041 = _5052;
                        _12042 = _5054;
                        _12043 = _5056;
                        _12044 = _5058;
                        _12045 = _5060;
                        _12046 = _5062;
                        _12047 = _5064;
                        _12304 = true;
                    }
                    else
                    {
                        _12014 = _737;
                        _12015 = _737;
                        _12016 = _737;
                        _12017 = _737;
                        _12018 = _737;
                        _12019 = _737;
                        _12020 = _737;
                        _12021 = _737;
                        _12022 = _737;
                        _12023 = _737;
                        _12024 = _737;
                        _12025 = _737;
                        _12026 = _737;
                        _12027 = _737;
                        _12028 = _737;
                        _12029 = _737;
                        _12030 = _737;
                        _12031 = _737;
                        _12032 = _737;
                        _12033 = _737;
                        _12034 = _737;
                        _12035 = _737;
                        _12036 = _737;
                        _12037 = _737;
                        _12038 = _737;
                        _12039 = _737;
                        _12040 = _737;
                        _12041 = _737;
                        _12042 = _737;
                        _12043 = _737;
                        _12044 = _737;
                        _12045 = _737;
                        _12046 = _737;
                        _12047 = _737;
                        _12304 = false;
                    }
                    _7312 = _12014;
                    _7313 = _12015;
                    _7314 = _12016;
                    _7315 = _12017;
                    _7316 = _12018;
                    _7317 = _12019;
                    _7318 = _12020;
                    _7319 = _12021;
                    _7320 = _12022;
                    _7321 = _12023;
                    _7322 = _12024;
                    _7323 = _12025;
                    _7324 = _12026;
                    _7325 = _12027;
                    _7326 = _12028;
                    _7327 = _12029;
                    _7328 = _12030;
                    _7329 = _12031;
                    _7330 = _12032;
                    _7331 = _12033;
                    _7332 = _12034;
                    _7333 = _12035;
                    _7334 = _12036;
                    _7335 = _12037;
                    _7336 = _12038;
                    _7337 = _12039;
                    _7338 = _12040;
                    _7339 = _12041;
                    _7340 = _12042;
                    _7341 = _12043;
                    _7342 = _12044;
                    _7343 = _12045;
                    _7344 = _12046;
                    _7345 = _12047;
                    _12290 = _12289;
                    _11931 = _12304;
                }
                uint _11946;
                uint _11951;
                uint _11956;
                uint _11961;
                bool _12298;
                if (_11931)
                {
                    uint _7346 = _4898 ? asuint(asfloat(uint4(_737, _737, _737, heap_ByteAddressBuffer(_4884).Load<uint>(((min(((_4880 ? (_4878 << 4u) : 0u) + 64u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w) : _7313;
                    bool _7348 = _4871 ? false : (!_4872);
                    bool _7350 = _198 ? false : (_200 ? false : _7348);
                    uint _7351 = 16383u & _7321;
                    uint _7353 = _7350 ? _7351 : _7346;
                    uint _7354 = _7353 * 116u;
                    uint _7359 = asuint(asfloat(table_lists.Load<uint>((_206 >> 2u) * 4 + 0)));
                    uint _7367 = asuint(asfloat(view_shifts.Load<uint>((min((min(_7359, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _7368 = _7354 + _7367;
                    uint _7371 = min(_7359, NULL_SLOT);
                    uint _7379 = _7350 ? asuint(asfloat(heap_ByteAddressBuffer(_7371).Load<uint>((min(((_7368 < _7367) ? _7354 : _7368), 2147483584u) >> 2u) * 4 + 0))) : _7314;
                    uint _7382 = _7350 ? 0u : _7314;
                    uint _9795;
                    uint _9796;
                    uint _9797;
                    uint _9798;
                    uint _9799;
                    uint _9800;
                    uint _9801;
                    bool _11935;
                    bool _12292;
                    if (_198 ? false : (_200 ? false : (_520 ? false : _7348)))
                    {
                        _9795 = _7382;
                        _9796 = _7315;
                        _9797 = _7316;
                        _9798 = _7326;
                        _9799 = _7327;
                        _9800 = _7328;
                        _9801 = _7329;
                        _12292 = _12290;
                        _11935 = true;
                    }
                    else
                    {
                        uint _7392 = _91 & 4294967040u;
                        uint _7393 = _92 & 255u;
                        uint _7396 = _7350 ? (_7392 | 48u) : _7314;
                        uint _7397 = _7350 ? 0u : _7316;
                        uint _7398 = _7350 ? 4294967295u : _7337;
                        uint _7437 = asuint(asfloat((1u)));
                        uint _7438 = _7350 ? _7437 : _7331;
                        uint _7451 = uint((uint64_t(_91) | (uint64_t(_92 & 65535u) << 32ull)) >> 8ull);
                        uint _7452 = _7350 ? 0u : _7334;
                        uint _7453 = _7350 ? _7451 : _7332;
                        uint _7454 = _7350 ? 4294967295u : _7339;
                        uint _7457 = (_101 < 32u) ? 0u : (_101 - 32u);
                        uint _7466 = _7350 ? 1176256512u : _7314;
                        uint _7467 = _7350 ? 4294967295u : _7338;
                        uint _7468 = _7350 ? 0u : _7318;
                        uint _7469 = _7350 ? 0u : _7317;
                        uint _7471 = _7350 ? ((_7350 ? (countbits((_7457 >= 32u) ? 4294967295u : ((1u << (_7457 & 31u)) - 1u)) + (_7350 ? countbits((_101 >= 32u) ? 4294967295u : ((1u << (_101 & 31u)) - 1u)) : _7314)) : _7315) << 2u) : _7319;
                        uint _7472 = _7350 ? 1176256512u : _7315;
                        uint _7473 = _7350 ? _573 : _7320;
                        uint _7474 = _7350 ? _592 : _7322;
                        uint _7475 = _7350 ? _602 : _7325;
                        uint _7476 = _7350 ? _881 : _7321;
                        uint _7477 = _7350 ? _886 : _7323;
                        uint _7478 = _7350 ? _891 : _7330;
                        uint _7479 = _7350 ? 0u : _7324;
                        uint _7482 = _7350 ? _7437 : _7335;
                        uint _7486;
                        uint _7492;
                        uint _7494;
                        uint _7498;
                        uint _7500;
                        uint _7502;
                        uint _7504;
                        uint _7506;
                        uint _7508;
                        uint _7510;
                        uint _7512;
                        uint _7514;
                        uint _7516;
                        uint _7518;
                        uint _7520;
                        uint _7522;
                        uint _7524;
                        uint _7526;
                        uint _7528;
                        uint _7530;
                        uint _7532;
                        uint _7534;
                        uint _7536;
                        uint _7538;
                        uint _7540;
                        uint _7542;
                        uint _7544;
                        uint _7546;
                        uint _7548;
                        uint _7550;
                        uint _7552;
                        uint _7554;
                        bool _9702;
                        uint _7488;
                        uint _7490;
                        uint _7496;
                        bool _11937;
                        bool _12291;
                        uint _7483 = 0u;
                        uint _7485 = 0u;
                        uint _7487 = _7466;
                        uint _7489 = _7472;
                        uint _7491 = _7397;
                        uint _7493 = _7469;
                        uint _7495 = _7468;
                        uint _7497 = _7471;
                        uint _7499 = _7473;
                        uint _7501 = _7476;
                        uint _7503 = _7474;
                        uint _7505 = _7477;
                        uint _7507 = _7479;
                        uint _7509 = _7475;
                        uint _7511 = _7326;
                        uint _7513 = _7327;
                        uint _7515 = _7328;
                        uint _7517 = _7329;
                        uint _7519 = _7478;
                        uint _7521 = _7438;
                        uint _7523 = _7453;
                        uint _7525 = _7333;
                        uint _7527 = _7452;
                        uint _7529 = _7482;
                        uint _7531 = _7336;
                        uint _7533 = _7398;
                        uint _7535 = _7467;
                        uint _7537 = _7454;
                        uint _7539 = _7340;
                        uint _7541 = _7341;
                        uint _7543 = _7342;
                        uint _7545 = _7343;
                        uint _7547 = _7344;
                        uint _7549 = _7345;
                        uint _7551 = _4869;
                        uint _7553 = _4870;
                        bool _7555 = _7350;
                        bool _7557 = _7350;
                        uint _7559;
                        bool _7560;
                        // site 3: the walk of console E 0x1fc8 (head 0x1fc0, back edge 0x274c only) to X 0x2750, as a host ray
                        // query of structure view 1 (t249), for the lanes that enter it (_7350). The lanes that do not keep every
                        // register as it was; the others the outputs below, and the walk's own registers their values at E.
                        _7492 = _7491;
                        _7494 = _7493;
                        _7512 = _7511;
                        _7514 = _7513;
                        _7516 = _7515;
                        _7518 = _7517;
                        _7488 = _7487;
                        _7496 = _7495;
                        _7490 = _7489;
                        _7532 = _7531;
                        if (_7350)
                        {
                            _7532 = 0u;
                            float3 rq_origin = float3(asfloat(_7501), asfloat(_7505), asfloat(_7519));
                            float3 rq_direction = float3(asfloat(_7499), asfloat(_7503), asfloat(_7509));
                            float rq_tmax = asfloat(_7487);
                            if ((0.0f <= rq_tmax) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                            {
                                RayDesc rq_ray = { rq_origin, 0.0f, rq_direction, rq_tmax };
                                RayQuery<RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq3;
                                rq3.TraceRayInline(scene1, RAY_FLAG_FORCE_NON_OPAQUE | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 255u, rq_ray);
                                uint rq3_passes = 0u;
                                while (rq3.Proceed())
                                {
                                    // The walk's stop (console 0x2184-0x21b0): the count + 1, then s_cmp_le_u32 cap (+0x78), count;
                                    // at the cap the flag v48 is all ones and the walk leaves.
                                    rq3_passes += 1u;
                                    if (_1165 <= rq3_passes)
                                    {
                                        _7532 = 4294967295u;
                                        rq3.Abort();
                                        break;
                                    }
                                    if (rq3.CandidateType() != CANDIDATE_NON_OPAQUE_TRIANGLE)
                                    {
                                        continue;
                                    }
                                    uint _9521 = asuint(rq3.CandidateTriangleRayT());
                                    bool _7555 = true;
                                    bool _7942 = true;
                                    bool _9485 = true;
                                    bool _9522 = false;
                                    bool _9525 = false;
                                    bool _9531 = false;
                                    float _9524 = asfloat(_9521);
                                    // the walk's 1 / den, read only where a candidate is opaque
                                    uint _9492 = 0u;
                                    bool _9543 = true;
                                    uint _9548 = 0u;
                                    uint _9560 = _7489 | _9521;
                                    uint _9568 = _9543 ? (_9548 ^ (_9543 ? ((_7555 && (_7942 && (_9485 && (_9522 ? false : (_9525 ? false : (_9531 ? false : (_9543 && rq3.CandidateTriangleFrontFace()))))))) ? (_9543 ? 254u : _7492) : 255u) : _9492)) : _9492;
                                    bool _9576 = _7555 && (_7942 && (_9485 && (_9522 ? false : (_9525 ? false : (_9531 ? false : (_9543 && (254u == _9568)))))));
                                    _7490 = _9543 ? (_9576 ? (_9543 ? asuint(((_9560 & 2147483647u) == 0u) ? asfloat(_9560) : min(asfloat(_7489), _9524)) : _7492) : _7489) : _7489;
                                    // J (the select after the minimum): a back face commits.
                                    if (!_9576)
                                    {
                                        rq3.CommitNonOpaqueTriangleHit();
                                    }
                                    _7489 = _7490;
                                }
                                _7490 = _7489;
                                if (rq3.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                {
                                    _7496 = 1u;
                                    _7488 = asuint(rq3.CommittedRayT());
                                }
                            }
                        }
                        _12291 = false;
                        _11937 = true;
                        uint _11983;
                        uint _11984;
                        uint _11985;
                        uint _11986;
                        uint _11987;
                        uint _11988;
                        uint _11989;
                        bool _12305;
                        if (_11937)
                        {
                            bool _9705 = 0u != _7496;
                            bool _9706 = 4294967295u == _7532;
                            uint _9707 = _7350 ? 0u : _7492;
                            uint _9712 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
                            bool _9714 = (_9712 >> 31u) != 0u;
                            uint _9718 = min((_9714 ? HEAP_VIEW_SLOT : _9712), NULL_SLOT);
                            float4 _9727 = asfloat(uint4(_737, _737, _737, heap_ByteAddressBuffer(_9718).Load<uint>(((min(((_9714 ? (_9712 << 4u) : 0u) + 448u), 2147483584u) >> 2u) + 3u) * 4 + 0)));
                            float _9728 = _9727.w;
                            bool _9733 = _198 ? false : (_200 ? false : (_4871 ? false : (_4872 ? false : (_9705 || _9706))));
                            float _9734 = asfloat(_4831);
                            precise float _9735 = _9734 - _9728;
                            precise float _9738 = _9728 + _9734;
                            float _9742 = asfloat(_7488);
                            bool _9743 = asfloat(_9733 ? asuint(_9735) : _7494) < _9742;
                            float _9745 = asfloat(_7490);
                            bool _9746 = asfloat(_9733 ? asuint(_9738) : _9707) > _9745;
                            bool _9748 = _9743 && _9746;
                            uint _9785;
                            if (_198 || (_200 || (_4871 || (_4872 || (_9705 ? _9748 : (_9706 ? _9748 : true))))))
                            {
                                _9785 = _9733 ? 4294967295u : _9707;
                            }
                            else
                            {
                                uint _9759 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
                                bool _9761 = (_9759 >> 31u) != 0u;
                                uint _9765 = min((_9761 ? HEAP_VIEW_SLOT : _9759), NULL_SLOT);
                                precise float _9777 = _9734 - asfloat(uint4(_737, _737, _737, heap_ByteAddressBuffer(_9765).Load<uint>(((min(((_9761 ? (_9759 << 4u) : 0u) + 480u), 2147483584u) >> 2u) + 3u) * 4 + 0))).w;
                                bool _9779 = (_9742 < _9745) && (_9742 >= _9777);
                                bool _9781 = _9743 ? (_9746 ? false : _9779) : _9779;
                                _9785 = (_9705 ? _9781 : (_9706 && _9781)) ? 4294967295u : 0u;
                            }
                            _11983 = _7350 ? uint(_198 ? false : (_200 ? false : (_4871 ? false : (_4872 ? false : (4294967295u == _9785))))) : _7488;
                            _11984 = _7490;
                            _11985 = _9785;
                            _11986 = _7512;
                            _11987 = _7514;
                            _11988 = _7516;
                            _11989 = _7518;
                            _12305 = true;
                        }
                        else
                        {
                            _11983 = _737;
                            _11984 = _737;
                            _11985 = _737;
                            _11986 = _737;
                            _11987 = _737;
                            _11988 = _737;
                            _11989 = _737;
                            _12305 = false;
                        }
                        _9795 = _11983;
                        _9796 = _11984;
                        _9797 = _11985;
                        _9798 = _11986;
                        _9799 = _11987;
                        _9800 = _11988;
                        _9801 = _11989;
                        _12292 = _12291;
                        _11935 = _12305;
                    }
                    uint _11945;
                    uint _11950;
                    uint _11955;
                    uint _11960;
                    bool _12297;
                    if (_11935)
                    {
                        uint _11111;
                        uint _11112;
                        uint _11113;
                        uint _11114;
                        bool _11939;
                        bool _12296;
                        if (_198 || (_200 || (!_4873)))
                        {
                            _11111 = _886;
                            _11112 = _4831;
                            _11113 = _237 ? 0u : _9796;
                            _11114 = _9797;
                            _12296 = _12292;
                            _11939 = true;
                        }
                        else
                        {
                            uint _9810 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
                            uint _9811 = min(_9810, NULL_SLOT);
                            uint _9820 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9810, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _9821 = 1588u + _9820;
                            uint _9830 = 1592u + _9820;
                            uint _9839 = 1596u + _9820;
                            uint _9848 = 1600u + _9820;
                            float _9856 = asfloat(heap_ByteAddressBuffer(_9811).Load<uint>((min(((_9848 < _9820) ? 1600u : _9848), 2147483584u) >> 2u) * 4 + 0));
                            uint _9857 = 1680u + _9820;
                            float _9866 = asfloat(_4831);
                            float _9867 = mad(_9866, _863, _892);
                            float _9868 = mad(_9866, _867, _900);
                            float _9870 = mad(_9866, _871, _896);
                            float _9871 = mad(-0.25f, _863, _9867);
                            float _9874 = mad(-0.25f, _867, _9868);
                            float _9876 = mad(-0.25f, _871, _9870);
                            uint _9886;
                            uint _9888;
                            uint _9890;
                            uint _9892;
                            _9886 = 0u;
                            _9888 = asuint(mad(asfloat(heap_ByteAddressBuffer(_9811).Load<uint>((min(((_9857 < _9820) ? 1680u : _9857), 2147483584u) >> 2u) * 4 + 0)), _9876, asfloat(heap_ByteAddressBuffer(_9811).Load<uint>((min(((_9839 < _9820) ? 1596u : _9839), 2147483584u) >> 2u) * 4 + 0))));
                            _9890 = asuint(mad(_9856, _9874, asfloat(heap_ByteAddressBuffer(_9811).Load<uint>((min(((_9830 < _9820) ? 1592u : _9830), 2147483584u) >> 2u) * 4 + 0))));
                            _9892 = asuint(mad(_9856, _9871, asfloat(heap_ByteAddressBuffer(_9811).Load<uint>((min(((_9821 < _9820) ? 1588u : _9821), 2147483584u) >> 2u) * 4 + 0))));
                            uint _9936;
                            bool _11941;
                            bool _12293;
                            uint _9884 = 0u;
                            float _9894;
                            bool _9896;
                            float _9897;
                            bool _9899;
                            float _9900;
                            bool _9902;
                            uint _9903;
                            uint _9904;
                            uint _9905;
                            for (;;)
                            {
                                _9894 = asfloat(_9892);
                                _9896 = abs(_9894) >= 1.0f;
                                _9897 = asfloat(_9890);
                                _9899 = abs(_9897) >= 1.0f;
                                _9900 = asfloat(_9888);
                                _9902 = abs(_9900) >= 1.0f;
                                _9903 = 2147483647u & _9892;
                                _9904 = 2147483647u & _9890;
                                _9905 = 2147483647u & _9888;
                                uint _9910 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
                                uint _9911 = min(_9910, NULL_SLOT);
                                uint _9920 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9910, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _9921 = 1840u + _9920;
                                _9936 = (_9896 || (_9899 || _9902)) ? (((asuint(asfloat(heap_ByteAddressBuffer(_9911).Load<uint>((min(((_9921 < _9920) ? 1840u : _9921), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _9886) ? 4294967295u : 0u) : 0u;
                                if (4294967295u == _9936)
                                {
                                    uint _9887 = _9886 + 1u;
                                    uint _11046 = _9887 << 4u;
                                    uint _11047 = _11046 + 1588u;
                                    uint _11048 = _11046 + 1680u;
                                    uint _11053 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
                                    uint _11054 = min(_11053, NULL_SLOT);
                                    uint _11063 = asuint(asfloat(view_shifts.Load<uint>((min((min(_11053, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _11064 = _11047 + _11063;
                                    uint _11072 = _11047 + 4u;
                                    uint _11073 = _11072 + _11063;
                                    uint _11081 = _11047 + 8u;
                                    uint _11082 = _11081 + _11063;
                                    uint _11090 = _11047 + 12u;
                                    uint _11091 = _11090 + _11063;
                                    float _11098 = asfloat(heap_ByteAddressBuffer(_11054).Load<uint>((min(((_11091 < _11063) ? _11090 : _11091), 2147483584u) >> 2u) * 4 + 0));
                                    uint _11099 = _11048 + _11063;
                                    uint _9885 = _9884 + 1u;
                                    if (_9885 < 4096u)
                                    {
                                        _9884 = _9885;
                                        _9886 = _9887;
                                        _9888 = asuint(mad(asfloat(heap_ByteAddressBuffer(_11054).Load<uint>((min(((_11099 < _11063) ? _11048 : _11099), 2147483584u) >> 2u) * 4 + 0)), _9876, asfloat(heap_ByteAddressBuffer(_11054).Load<uint>((min(((_11082 < _11063) ? _11081 : _11082), 2147483584u) >> 2u) * 4 + 0))));
                                        _9890 = asuint(mad(_11098, _9874, asfloat(heap_ByteAddressBuffer(_11054).Load<uint>((min(((_11073 < _11063) ? _11072 : _11073), 2147483584u) >> 2u) * 4 + 0))));
                                        _9892 = asuint(mad(_11098, _9871, asfloat(heap_ByteAddressBuffer(_11054).Load<uint>((min(((_11064 < _11063) ? _11047 : _11064), 2147483584u) >> 2u) * 4 + 0))));
                                        continue;
                                    }
                                    else
                                    {
                                        _12293 = true;
                                        _11941 = false;
                                        break;
                                    }
                                }
                                else
                                {
                                    _12293 = false;
                                    _11941 = true;
                                    break;
                                }
                            }
                            uint _11966;
                            uint _11969;
                            uint _11972;
                            uint _11975;
                            bool _12295;
                            bool _12308;
                            if (_11941)
                            {
                                uint _9948 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
                                uint _9949 = min(_9948, NULL_SLOT);
                                uint _9958 = asuint(asfloat(view_shifts.Load<uint>((min((min(_9948, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _9959 = 1420u + _9958;
                                uint _9968 = asuint(asfloat(heap_ByteAddressBuffer(_9949).Load<uint>((min(((_9959 < _9958) ? 1420u : _9959), 2147483584u) >> 2u) * 4 + 0)));
                                uint _9969 = 1424u + _9958;
                                uint _9978 = asuint(asfloat(heap_ByteAddressBuffer(_9949).Load<uint>((min(((_9969 < _9958) ? 1424u : _9969), 2147483584u) >> 2u) * 4 + 0)));
                                bool _9981 = (1.0f < asfloat(_9903)) ? false : ((1.0f < asfloat(_9904)) ? false : (!(1.0f < asfloat(_9905))));
                                uint _9987 = _9981 ? asuint(mad(_9894, 0.5f, 0.5f)) : _9798;
                                uint _9988 = _9981 ? 4294967295u : asuint(_9876);
                                uint _9989 = _9981 ? 0u : _9903;
                                uint _9990 = _9981 ? 4294967295u : asuint(_9874);
                                uint _9991 = _9981 ? 4294967295u : asuint(_9871);
                                float _9998 = asfloat(_9981 ? asuint(float(_9978)) : _9905);
                                float _9999 = asfloat(_9981 ? asuint(mad(_9900, 0.5f, 0.5f)) : _9904);
                                precise float _10004 = _9998 * _9999;
                                uint _10010 = _9981 ? asuint(((_9998 == 0.0f) || (_9999 == 0.0f)) ? 0.0f : _10004) : _9904;
                                float _10014 = asfloat(_9981 ? asuint(float(_9968)) : _9936);
                                float _10015 = asfloat(_9987);
                                uint _10021 = _9981 ? uint(int(asfloat(_9981 ? asuint(mad(_9998, _9999, -0.5f)) : _9888))) : _9888;
                                float _10022 = asfloat(_9981 ? asuint(mad(_9897, 0.5f, 0.5f)) : _9905);
                                precise float _10026 = _10014 * _10022;
                                bool _10027 = _10014 == 0.0f;
                                uint _10032 = _9981 ? asuint((_10027 || (_10022 == 0.0f)) ? 0.0f : _10026) : _9905;
                                uint _10035 = _9981 ? uint(int(asfloat(_9981 ? asuint(mad(_10014, _10015, -0.5f)) : _9892))) : _9892;
                                precise float _10036 = _10014 * _10015;
                                uint _10041 = _9981 ? asuint((_10027 || (_10015 == 0.0f)) ? 0.0f : _10036) : _9936;
                                uint _10044 = _9981 ? uint(int(asfloat(_9981 ? asuint(mad(_10014, _10022, -0.5f)) : _9890))) : _9890;
                                uint _10060;
                                uint _10062;
                                uint _10314;
                                uint _10050;
                                uint _10052;
                                uint _10054;
                                uint _10056;
                                uint _10064;
                                uint _10045 = 0u;
                                uint _10047 = 0u;
                                uint _10049 = _9988;
                                uint _10051 = _9990;
                                uint _10053 = _9991;
                                uint _10055 = _9989;
                                uint _10057 = _9987;
                                uint _10059 = _9799;
                                uint _10061 = _9800;
                                uint _10063 = _9801;
                                uint _10058;
                                bool _10066;
                                bool _10068;
                                bool _10069;
                                for (;;)
                                {
                                    _10066 = _9968 <= _10044;
                                    _10058 = _9981 ? ((_10047 >> 2u) + _10035) : _10057;
                                    _10068 = _9978 <= _10021;
                                    _10069 = _9968 <= _10058;
                                    uint _10074 = _10021 | _10058;
                                    uint _10076 = (_9981 && (_10066 ? false : (_10068 ? false : (!_10069)))) ? (_10074 | _10044) : _10059;
                                    bool _10077 = int(4294967295u) < int(_10076);
                                    uint _10145;
                                    uint _10146;
                                    uint _10147;
                                    uint _10148;
                                    uint _10149;
                                    uint _10150;
                                    uint _10151;
                                    if (_9981 ? (_10066 || (_10068 || (_10069 || (!_10077)))) : true)
                                    {
                                        _10145 = _10049;
                                        _10146 = _10051;
                                        _10147 = _10053;
                                        _10148 = _10055;
                                        _10149 = _10076;
                                        _10150 = _10061;
                                        _10151 = _10063;
                                    }
                                    else
                                    {
                                        precise float _10085 = 0.5f - asfloat(_10032);
                                        precise float _10088 = 0.5f - asfloat(_10041);
                                        precise float _10090 = 0.5f - asfloat(_10010);
                                        precise float _10091 = _10085 + float(int(_10044));
                                        precise float _10093 = _10088 + float(int(_10058));
                                        precise float _10094 = _10091 * _10091;
                                        bool _10095 = _10091 == 0.0f;
                                        precise float _10097 = _10090 + float(int(_10021));
                                        float _10100 = rsqrt(mad(_10097, _10097, mad(_10093, _10093, _10095 ? 0.0f : _10094)));
                                        precise float _10101 = _10100 * _10091;
                                        bool _10102 = _10100 == 0.0f;
                                        float _10104 = (_10102 || _10095) ? 0.0f : _10101;
                                        precise float _10105 = _10100 * _10093;
                                        float _10108 = (_10102 || (_10093 == 0.0f)) ? 0.0f : _10105;
                                        precise float _10110 = _10100 * _10097;
                                        float _10113 = (_10102 || (_10097 == 0.0f)) ? 0.0f : _10110;
                                        precise float _10115 = (-0.0f) - _867;
                                        precise float _10116 = _10115 * _10104;
                                        precise float _10121 = (-0.0f) - _863;
                                        precise float _10123 = (-0.0f) - _871;
                                        float _10125 = clamp(mad(_10113, _10123, mad(_10121, _10108, ((_10115 == 0.0f) || (_10104 == 0.0f)) ? 0.0f : _10116)), 0.0f, 1.0f);
                                        uint _10126 = asuint(_10125);
                                        float _10127 = asfloat(_10055);
                                        bool _10141 = _9981 && (_10066 ? false : (_10068 ? false : (_10069 ? false : (_10077 && (_10125 > _10127)))));
                                        _10145 = _10141 ? _10021 : _10049;
                                        _10146 = _10141 ? _10044 : _10051;
                                        _10147 = _10141 ? _10058 : _10053;
                                        _10148 = asuint((((_10126 | _10055) & 2147483647u) == 0u) ? asfloat(_10126 & _10055) : max(_10125, _10127));
                                        _10149 = _10126;
                                        _10150 = asuint(_10113);
                                        _10151 = asuint(_10108);
                                    }
                                    _10060 = _9981 ? (1u + _10021) : _10149;
                                    bool _10153 = _9978 <= _10060;
                                    uint _10158 = _10060 | _10058;
                                    uint _10160 = (_9981 && (_10066 ? false : (_10069 ? false : (!_10153)))) ? (_10158 | _10044) : _10150;
                                    bool _10161 = int(4294967295u) < int(_10160);
                                    uint _10228;
                                    uint _10229;
                                    uint _10230;
                                    uint _10231;
                                    uint _10232;
                                    uint _10233;
                                    if (_9981 ? (_10066 || (_10069 || (_10153 || (!_10161)))) : true)
                                    {
                                        _10228 = _10145;
                                        _10229 = _10146;
                                        _10230 = _10147;
                                        _10231 = _10148;
                                        _10232 = _10160;
                                        _10233 = _10151;
                                    }
                                    else
                                    {
                                        precise float _10169 = 0.5f - asfloat(_10032);
                                        precise float _10172 = 0.5f - asfloat(_10041);
                                        precise float _10174 = 0.5f - asfloat(_10010);
                                        precise float _10175 = _10169 + float(int(_10044));
                                        precise float _10177 = _10172 + float(int(_10058));
                                        precise float _10178 = _10175 * _10175;
                                        bool _10179 = _10175 == 0.0f;
                                        precise float _10181 = _10174 + float(int(_10060));
                                        float _10184 = rsqrt(mad(_10181, _10181, mad(_10177, _10177, _10179 ? 0.0f : _10178)));
                                        precise float _10185 = _10184 * _10175;
                                        bool _10186 = _10184 == 0.0f;
                                        float _10188 = (_10186 || _10179) ? 0.0f : _10185;
                                        precise float _10189 = _10184 * _10177;
                                        precise float _10193 = _10184 * _10181;
                                        float _10196 = (_10186 || (_10181 == 0.0f)) ? 0.0f : _10193;
                                        precise float _10198 = (-0.0f) - _867;
                                        precise float _10199 = _10198 * _10188;
                                        precise float _10204 = (-0.0f) - _863;
                                        precise float _10206 = (-0.0f) - _871;
                                        float _10208 = clamp(mad(_10196, _10206, mad(_10204, (_10186 || (_10177 == 0.0f)) ? 0.0f : _10189, ((_10198 == 0.0f) || (_10188 == 0.0f)) ? 0.0f : _10199)), 0.0f, 1.0f);
                                        uint _10209 = asuint(_10208);
                                        float _10210 = asfloat(_10148);
                                        bool _10224 = _9981 && (_10066 ? false : (_10069 ? false : (_10153 ? false : (_10161 && (_10208 > _10210)))));
                                        _10228 = _10224 ? _10060 : _10145;
                                        _10229 = _10224 ? _10044 : _10146;
                                        _10230 = _10224 ? _10058 : _10147;
                                        _10231 = asuint((((_10209 | _10148) & 2147483647u) == 0u) ? asfloat(_10209 & _10148) : max(_10208, _10210));
                                        _10232 = _10209;
                                        _10233 = asuint(_10196);
                                    }
                                    _10062 = _9981 ? (1u + _10044) : _10232;
                                    bool _10236 = _9968 <= _10062;
                                    bool _10237 = !_10236;
                                    uint _10242 = (_9981 && (_10068 ? false : (_10069 ? false : _10237))) ? (_10074 | _10062) : _10233;
                                    bool _10243 = int(4294967295u) < int(_10242);
                                    uint _10309;
                                    uint _10310;
                                    uint _10311;
                                    uint _10312;
                                    uint _10313;
                                    if (_9981 ? (_10068 || (_10069 || (_10236 || (!_10243)))) : true)
                                    {
                                        _10309 = _10228;
                                        _10310 = _10229;
                                        _10311 = _10230;
                                        _10312 = _10231;
                                        _10313 = _10242;
                                    }
                                    else
                                    {
                                        precise float _10251 = 0.5f - asfloat(_10032);
                                        precise float _10254 = 0.5f - asfloat(_10041);
                                        precise float _10256 = 0.5f - asfloat(_10010);
                                        precise float _10257 = _10251 + float(int(_10062));
                                        precise float _10259 = _10254 + float(int(_10058));
                                        precise float _10260 = _10257 * _10257;
                                        bool _10261 = _10257 == 0.0f;
                                        precise float _10263 = _10256 + float(int(_10021));
                                        float _10266 = rsqrt(mad(_10263, _10263, mad(_10259, _10259, _10261 ? 0.0f : _10260)));
                                        precise float _10267 = _10266 * _10257;
                                        bool _10268 = _10266 == 0.0f;
                                        float _10270 = (_10268 || _10261) ? 0.0f : _10267;
                                        precise float _10271 = _10266 * _10259;
                                        precise float _10275 = _10266 * _10263;
                                        precise float _10279 = (-0.0f) - _867;
                                        precise float _10280 = _10279 * _10270;
                                        precise float _10285 = (-0.0f) - _863;
                                        precise float _10287 = (-0.0f) - _871;
                                        float _10289 = clamp(mad((_10268 || (_10263 == 0.0f)) ? 0.0f : _10275, _10287, mad(_10285, (_10268 || (_10259 == 0.0f)) ? 0.0f : _10271, ((_10279 == 0.0f) || (_10270 == 0.0f)) ? 0.0f : _10280)), 0.0f, 1.0f);
                                        uint _10290 = asuint(_10289);
                                        float _10291 = asfloat(_10231);
                                        bool _10305 = _9981 && (_10068 ? false : (_10069 ? false : (_10236 ? false : (_10243 && (_10289 > _10291)))));
                                        _10309 = _10305 ? _10021 : _10228;
                                        _10310 = _10305 ? _10062 : _10229;
                                        _10311 = _10305 ? _10058 : _10230;
                                        _10312 = asuint((((_10290 | _10231) & 2147483647u) == 0u) ? asfloat(_10290 & _10231) : max(_10289, _10291));
                                        _10313 = _10290;
                                    }
                                    _10314 = (_10047 + 1u) + 1u;
                                    uint _10319 = (_9981 && (_10069 ? false : (_10153 ? false : _10237))) ? (_10158 | _10062) : _10313;
                                    bool _10320 = int(4294967295u) < int(_10319);
                                    if (_9981 ? (_10069 || (_10153 || (_10236 || (!_10320)))) : true)
                                    {
                                        _10050 = _10309;
                                        _10052 = _10310;
                                        _10054 = _10311;
                                        _10056 = _10312;
                                        _10064 = _10319;
                                    }
                                    else
                                    {
                                        precise float _10328 = 0.5f - asfloat(_10032);
                                        precise float _10331 = 0.5f - asfloat(_10041);
                                        precise float _10333 = 0.5f - asfloat(_10010);
                                        precise float _10334 = _10328 + float(int(_10062));
                                        precise float _10336 = _10331 + float(int(_10058));
                                        precise float _10337 = _10334 * _10334;
                                        bool _10338 = _10334 == 0.0f;
                                        precise float _10340 = _10333 + float(int(_10060));
                                        float _10343 = rsqrt(mad(_10340, _10340, mad(_10336, _10336, _10338 ? 0.0f : _10337)));
                                        precise float _10344 = _10343 * _10334;
                                        bool _10345 = _10343 == 0.0f;
                                        float _10347 = (_10345 || _10338) ? 0.0f : _10344;
                                        precise float _10348 = _10343 * _10336;
                                        precise float _10352 = _10343 * _10340;
                                        precise float _10356 = (-0.0f) - _867;
                                        precise float _10357 = _10356 * _10347;
                                        precise float _10362 = (-0.0f) - _863;
                                        precise float _10364 = (-0.0f) - _871;
                                        float _10366 = clamp(mad((_10345 || (_10340 == 0.0f)) ? 0.0f : _10352, _10364, mad(_10362, (_10345 || (_10336 == 0.0f)) ? 0.0f : _10348, ((_10356 == 0.0f) || (_10347 == 0.0f)) ? 0.0f : _10357)), 0.0f, 1.0f);
                                        uint _10367 = asuint(_10366);
                                        float _10368 = asfloat(_10312);
                                        bool _10382 = _9981 && (_10069 ? false : (_10153 ? false : (_10236 ? false : (_10320 && (_10366 > _10368)))));
                                        _10050 = _10382 ? _10060 : _10309;
                                        _10052 = _10382 ? _10062 : _10310;
                                        _10054 = _10382 ? _10058 : _10311;
                                        _10056 = asuint((((_10367 | _10312) & 2147483647u) == 0u) ? asfloat(_10367 & _10312) : max(_10366, _10368));
                                        _10064 = _10367;
                                    }
                                    uint _10048 = (_10314 + 1u) + 1u;
                                    uint _10046 = _10045 + 1u;
                                    if ((_10048 == 8u) || (_10046 >= 4096u))
                                    {
                                        break;
                                    }
                                    else
                                    {
                                        _10045 = _10046;
                                        _10047 = _10048;
                                        _10049 = _10050;
                                        _10051 = _10052;
                                        _10053 = _10054;
                                        _10055 = _10056;
                                        _10057 = _10058;
                                        _10059 = _10060;
                                        _10061 = _10062;
                                        _10063 = _10064;
                                        continue;
                                    }
                                }
                                uint _10420;
                                uint _10421;
                                uint _10422;
                                uint _10423;
                                uint _10424;
                                uint _10425;
                                if (_9981 ? (!(4294967295u != _10054)) : true)
                                {
                                    _10420 = _9886;
                                    _10421 = _10050;
                                    _10422 = _10052;
                                    _10423 = _10054;
                                    _10424 = _10056;
                                    _10425 = _10021;
                                }
                                else
                                {
                                    uint _10414 = _10050 + (((_9968 * uint(float(_9886))) * _9968) * _9978);
                                    uint _10416 = (_10414 + (_9978 * _10052)) + ((_9978 * _10054) * _9968);
                                    heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min(_10416, 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                    _10420 = 64u;
                                    _10421 = 64u;
                                    _10422 = 64u;
                                    _10423 = 64u;
                                    _10424 = _10416;
                                    _10425 = _10414;
                                }
                                uint _10430 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
                                bool _10432 = (_10430 >> 31u) != 0u;
                                uint _10436 = min((_10432 ? HEAP_VIEW_SLOT : _10430), NULL_SLOT);
                                precise float _10444 = _9866 + _708;
                                uint _10445 = asuint(_10444);
                                bool _10446 = 32.0f > _186;
                                bool _10448 = asfloat(heap_ByteAddressBuffer(_10436).Load<uint>((min(((_10432 ? (_10430 << 4u) : 0u) + 160u), 2147483584u) >> 2u) * 4 + 0)) >= _10444;
                                uint _10453 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
                                uint _10454 = min(_10453, NULL_SLOT);
                                uint _10463 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10453, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _10464 = 1200u + _10463;
                                uint _10472 = 1204u + _10463;
                                uint _10480 = 1208u + _10463;
                                uint _10488 = 1212u + _10463;
                                float _10495 = asfloat(heap_ByteAddressBuffer(_10454).Load<uint>((min(((_10488 < _10463) ? 1212u : _10488), 2147483584u) >> 2u) * 4 + 0));
                                uint _10496 = 1292u + _10463;
                                bool _10504 = _10446 && _10448;
                                uint _10510 = _10504 ? asuint(mad(_10495, _9868, asfloat(heap_ByteAddressBuffer(_10454).Load<uint>((min(((_10472 < _10463) ? 1204u : _10472), 2147483584u) >> 2u) * 4 + 0)))) : _706;
                                uint _10513 = _10504 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_10454).Load<uint>((min(((_10496 < _10463) ? 1292u : _10496), 2147483584u) >> 2u) * 4 + 0)), _9870, asfloat(heap_ByteAddressBuffer(_10454).Load<uint>((min(((_10480 < _10463) ? 1208u : _10480), 2147483584u) >> 2u) * 4 + 0)))) : _10420;
                                uint _10522;
                                _10522 = _10504 ? asuint(mad(_10495, _9867, asfloat(heap_ByteAddressBuffer(_10454).Load<uint>((min(((_10464 < _10463) ? 1200u : _10464), 2147483584u) >> 2u) * 4 + 0)))) : _10421;
                                uint _10529;
                                bool _10575;
                                bool _11943;
                                bool _12294;
                                uint _10514 = 0u;
                                uint _10516 = 0u;
                                uint _10518 = _10510;
                                uint _10520 = _10513;
                                uint _10524 = _10422;
                                uint _10526 = _10423;
                                uint _10528 = _10424;
                                bool _10530 = _10504;
                                bool _10532 = _10504;
                                uint _10525;
                                uint _10527;
                                float _10534;
                                float _10537;
                                uint _10540;
                                float _10541;
                                bool _10546;
                                for (;;)
                                {
                                    _10534 = asfloat(_10522);
                                    _10537 = asfloat(_10518);
                                    _10525 = _10530 ? _10516 : _10524;
                                    _10540 = _10530 ? 0u : _10528;
                                    _10541 = asfloat(_10520);
                                    _10546 = _10530 && ((abs(_10534) > 1.0f) || ((abs(_10537) > 1.0f) || (abs(_10541) > 1.0f)));
                                    _10527 = _10530 ? (_10546 ? 4294967295u : 0u) : _10526;
                                    uint _10552 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
                                    uint _10553 = min(_10552, NULL_SLOT);
                                    uint _10562 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10552, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _10563 = 1836u + _10562;
                                    _10529 = _10546 ? (((asuint(asfloat(heap_ByteAddressBuffer(_10553).Load<uint>((min(((_10563 < _10562) ? 1836u : _10563), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _10516) ? 4294967295u : 0u) : _10540;
                                    _10575 = 4294967295u == _10529;
                                    if (_10530 ? (_10575 && _10532) : _10532)
                                    {
                                        uint _10517 = _10516 + 1u;
                                        uint _10978 = _10517 << 4u;
                                        uint _10979 = _10978 + 1200u;
                                        uint _10980 = _10978 + 1292u;
                                        uint _10985 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
                                        uint _10986 = min(_10985, NULL_SLOT);
                                        uint _10995 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10985, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _10996 = _10979 + _10995;
                                        uint _11004 = _10979 + 4u;
                                        uint _11005 = _11004 + _10995;
                                        uint _11013 = _10979 + 8u;
                                        uint _11014 = _11013 + _10995;
                                        uint _11022 = _10979 + 12u;
                                        uint _11023 = _11022 + _10995;
                                        float _11030 = asfloat(heap_ByteAddressBuffer(_10986).Load<uint>((min(((_11023 < _10995) ? _11022 : _11023), 2147483584u) >> 2u) * 4 + 0));
                                        uint _11031 = _10980 + _10995;
                                        bool _10531 = _10530 && _10575;
                                        uint _10515 = _10514 + 1u;
                                        bool _10533 = _10530 ? _10575 : true;
                                        if (_10515 < 4096u)
                                        {
                                            _10514 = _10515;
                                            _10516 = _10517;
                                            _10518 = _10531 ? asuint(mad(_11030, _9868, asfloat(heap_ByteAddressBuffer(_10986).Load<uint>((min(((_11005 < _10995) ? _11004 : _11005), 2147483584u) >> 2u) * 4 + 0)))) : _10518;
                                            _10520 = _10531 ? asuint(mad(asfloat(heap_ByteAddressBuffer(_10986).Load<uint>((min(((_11031 < _10995) ? _10980 : _11031), 2147483584u) >> 2u) * 4 + 0)), _9870, asfloat(heap_ByteAddressBuffer(_10986).Load<uint>((min(((_11014 < _10995) ? _11013 : _11014), 2147483584u) >> 2u) * 4 + 0)))) : _10520;
                                            _10522 = _10531 ? asuint(mad(_11030, _9867, asfloat(heap_ByteAddressBuffer(_10986).Load<uint>((min(((_10996 < _10995) ? _10979 : _10996), 2147483584u) >> 2u) * 4 + 0)))) : _10522;
                                            _10524 = _10525;
                                            _10526 = _10527;
                                            _10528 = _10529;
                                            _10530 = _10531;
                                            _10532 = _10533;
                                            continue;
                                        }
                                        else
                                        {
                                            _12294 = true;
                                            _11943 = false;
                                            break;
                                        }
                                    }
                                    else
                                    {
                                        _12294 = false;
                                        _11943 = true;
                                        break;
                                    }
                                }
                                uint _11965;
                                uint _11968;
                                uint _11971;
                                uint _11974;
                                bool _12307;
                                if (_11943)
                                {
                                    uint _11964;
                                    uint _11967;
                                    uint _11970;
                                    uint _11973;
                                    if (_10446 ? (_10448 ? (4294967295u == _10527) : true) : true)
                                    {
                                        _11964 = asuint(_9868);
                                        _11967 = _10445;
                                        _11970 = _4834;
                                        _11973 = _10522;
                                    }
                                    else
                                    {
                                        uint _10585 = asuint(asfloat(table_lists.Load<uint>((_211 >> 2u) * 4 + 0)));
                                        uint _10586 = min(_10585, NULL_SLOT);
                                        uint _10595 = asuint(asfloat(view_shifts.Load<uint>((min((min(_10585, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _10596 = 1032u + _10595;
                                        uint _10604 = asuint(asfloat(heap_ByteAddressBuffer(_10586).Load<uint>((min(((_10596 < _10595) ? 1032u : _10596), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _10605 = 1036u + _10595;
                                        uint _10614 = asuint(asfloat(heap_ByteAddressBuffer(_10586).Load<uint>((min(((_10605 < _10595) ? 1036u : _10605), 2147483584u) >> 2u) * 4 + 0)));
                                        uint _10619 = asuint(asfloat(table_lists.Load<uint>((_721 >> 2u) * 4 + 0)));
                                        bool _10621 = (_10619 >> 31u) != 0u;
                                        uint _10625 = min((_10621 ? HEAP_VIEW_SLOT : _10619), NULL_SLOT);
                                        float2 _10634 = asfloat(uint2(_737, heap_ByteAddressBuffer(_10625).Load<uint>(((min(((_10621 ? (_10619 << 4u) : 0u) + 112u), 2147483584u) >> 2u) + 1u) * 4 + 0)));
                                        float _10635 = _10634.y;
                                        uint _10636 = asuint(_10635);
                                        float _10637 = mad(_10541, 0.5f, 0.5f);
                                        uint _10642 = min((((_90 + 3776u) >> 5u) << 2u), 2147483584u);
                                        float _10644 = mad(_10534, 0.5f, 0.5f);
                                        uint _10645 = uint(float(_10525));
                                        float _10646 = float(_10614);
                                        float _10647 = float(_10604);
                                        precise float _10649 = _10646 * _10637;
                                        float _10653 = ((_10646 == 0.0f) || (_10637 == 0.0f)) ? 0.0f : _10649;
                                        float _10654 = mad(_10537, 0.5f, 0.5f);
                                        uint _10656 = uint(int(mad(_10646, _10637, -0.5f)));
                                        precise float _10658 = _10647 * _10654;
                                        bool _10659 = _10647 == 0.0f;
                                        float _10662 = (_10659 || (_10654 == 0.0f)) ? 0.0f : _10658;
                                        uint _10663 = uint(int(mad(_10647, _10644, -0.5f)));
                                        precise float _10664 = _10647 * _10644;
                                        float _10667 = (_10659 || (_10644 == 0.0f)) ? 0.0f : _10664;
                                        uint _10668 = uint(int(mad(_10647, _10654, -0.5f)));
                                        uint _10903;
                                        uint _10674;
                                        uint _10676;
                                        uint _10678;
                                        uint _10669 = 0u;
                                        uint _10671 = 0u;
                                        uint _10673 = _10529;
                                        uint _10675 = _10425;
                                        uint _10677 = _10010;
                                        bool _10680;
                                        uint _10681;
                                        bool _10682;
                                        bool _10683;
                                        for (;;)
                                        {
                                            _10680 = _10604 <= _10668;
                                            _10681 = (_10671 >> 2u) + _10663;
                                            _10682 = _10614 <= _10656;
                                            _10683 = _10604 <= _10681;
                                            uint _10687 = _10656 | _10681;
                                            uint _10755;
                                            uint _10756;
                                            if (_10680 || (_10682 || (_10683 || (!(int(4294967295u) < int((_10680 ? false : (_10682 ? false : (!_10683))) ? (_10687 | _10668) : _10673))))))
                                            {
                                                _10755 = _10675;
                                                _10756 = _10677;
                                            }
                                            else
                                            {
                                                precise float _10696 = 0.5f - _10662;
                                                precise float _10698 = 0.5f - _10667;
                                                precise float _10699 = _10696 + float(int(_10668));
                                                precise float _10701 = _10698 + float(int(_10681));
                                                precise float _10702 = 0.5f - _10653;
                                                precise float _10703 = _10699 * _10699;
                                                bool _10704 = _10699 == 0.0f;
                                                precise float _10706 = _10702 + float(int(_10656));
                                                float _10709 = rsqrt(mad(_10706, _10706, mad(_10701, _10701, _10704 ? 0.0f : _10703)));
                                                precise float _10710 = _10709 * _10699;
                                                bool _10711 = _10709 == 0.0f;
                                                float _10713 = (_10711 || _10704) ? 0.0f : _10710;
                                                precise float _10714 = _10709 * _10701;
                                                float _10717 = (_10711 || (_10701 == 0.0f)) ? 0.0f : _10714;
                                                precise float _10719 = _10709 * _10706;
                                                float _10722 = (_10711 || (_10706 == 0.0f)) ? 0.0f : _10719;
                                                precise float _10724 = (-0.0f) - _867;
                                                precise float _10725 = _10724 * _10713;
                                                precise float _10730 = (-0.0f) - _863;
                                                precise float _10732 = (-0.0f) - _871;
                                                uint _11981;
                                                uint _11982;
                                                if (0.0f < clamp(mad(_10722, _10732, mad(_10730, _10717, ((_10724 == 0.0f) || (_10713 == 0.0f)) ? 0.0f : _10725)), 0.0f, 1.0f))
                                                {
                                                    heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_10642 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_10656 + (((_10604 * _10645) * _10604) * _10614)) + (_10614 * _10668)) + ((_10614 * _10681) * _10604)), 134217727u)] = _10635.xxxx;
                                                    _11981 = _10636;
                                                    _11982 = _10636;
                                                }
                                                else
                                                {
                                                    _11981 = asuint(_10722);
                                                    _11982 = asuint(_10717);
                                                }
                                                _10755 = _11981;
                                                _10756 = _11982;
                                            }
                                            uint _10757 = 1u + _10656;
                                            bool _10758 = _10614 <= _10757;
                                            uint _10762 = _10757 | _10681;
                                            uint _10829;
                                            if (_10680 || (_10683 || (_10758 || (!(int(4294967295u) < int((_10680 ? false : (_10683 ? false : (!_10758))) ? (_10762 | _10668) : _10755))))))
                                            {
                                                _10829 = _10756;
                                            }
                                            else
                                            {
                                                precise float _10771 = 0.5f - _10662;
                                                precise float _10773 = 0.5f - _10667;
                                                precise float _10774 = _10771 + float(int(_10668));
                                                precise float _10776 = _10773 + float(int(_10681));
                                                precise float _10777 = 0.5f - _10653;
                                                precise float _10778 = _10774 * _10774;
                                                bool _10779 = _10774 == 0.0f;
                                                precise float _10781 = _10777 + float(int(_10757));
                                                float _10784 = rsqrt(mad(_10781, _10781, mad(_10776, _10776, _10779 ? 0.0f : _10778)));
                                                precise float _10785 = _10784 * _10774;
                                                bool _10786 = _10784 == 0.0f;
                                                float _10788 = (_10786 || _10779) ? 0.0f : _10785;
                                                precise float _10789 = _10784 * _10776;
                                                precise float _10793 = _10784 * _10781;
                                                float _10796 = (_10786 || (_10781 == 0.0f)) ? 0.0f : _10793;
                                                precise float _10798 = (-0.0f) - _867;
                                                precise float _10799 = _10798 * _10788;
                                                precise float _10804 = (-0.0f) - _863;
                                                precise float _10806 = (-0.0f) - _871;
                                                uint _11980;
                                                if (0.0f < clamp(mad(_10796, _10806, mad(_10804, (_10786 || (_10776 == 0.0f)) ? 0.0f : _10789, ((_10798 == 0.0f) || (_10788 == 0.0f)) ? 0.0f : _10799)), 0.0f, 1.0f))
                                                {
                                                    heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_10642 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_10757 + (((_10604 * _10645) * _10604) * _10614)) + (_10614 * _10668)) + ((_10614 * _10681) * _10604)), 134217727u)] = _10635.xxxx;
                                                    _11980 = _10636;
                                                }
                                                else
                                                {
                                                    _11980 = asuint(_10796);
                                                }
                                                _10829 = _11980;
                                            }
                                            uint _10830 = 1u + _10668;
                                            bool _10832 = _10604 <= _10830;
                                            bool _10833 = !_10832;
                                            uint _10837 = (_10682 ? false : (_10683 ? false : _10833)) ? (_10687 | _10830) : _10829;
                                            uint _10902;
                                            if (_10682 || (_10683 || (_10832 || (!(int(4294967295u) < int(_10837))))))
                                            {
                                                _10902 = _10837;
                                            }
                                            else
                                            {
                                                precise float _10844 = 0.5f - _10662;
                                                precise float _10846 = 0.5f - _10667;
                                                precise float _10847 = _10844 + float(int(_10830));
                                                precise float _10849 = _10846 + float(int(_10681));
                                                precise float _10850 = 0.5f - _10653;
                                                precise float _10851 = _10847 * _10847;
                                                bool _10852 = _10847 == 0.0f;
                                                precise float _10854 = _10850 + float(int(_10656));
                                                float _10857 = rsqrt(mad(_10854, _10854, mad(_10849, _10849, _10852 ? 0.0f : _10851)));
                                                precise float _10858 = _10857 * _10847;
                                                bool _10859 = _10857 == 0.0f;
                                                float _10861 = (_10859 || _10852) ? 0.0f : _10858;
                                                precise float _10862 = _10857 * _10849;
                                                precise float _10866 = _10857 * _10854;
                                                precise float _10870 = (-0.0f) - _867;
                                                precise float _10871 = _10870 * _10861;
                                                precise float _10876 = (-0.0f) - _863;
                                                precise float _10878 = (-0.0f) - _871;
                                                float _10880 = clamp(mad((_10859 || (_10854 == 0.0f)) ? 0.0f : _10866, _10878, mad(_10876, (_10859 || (_10849 == 0.0f)) ? 0.0f : _10862, ((_10870 == 0.0f) || (_10861 == 0.0f)) ? 0.0f : _10871)), 0.0f, 1.0f);
                                                uint _11979;
                                                if (0.0f < _10880)
                                                {
                                                    heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_10642 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_10656 + (((_10604 * _10645) * _10604) * _10614)) + (_10614 * _10830)) + ((_10614 * _10681) * _10604)), 134217727u)] = _10635.xxxx;
                                                    _11979 = _10636;
                                                }
                                                else
                                                {
                                                    _11979 = asuint(_10880);
                                                }
                                                _10902 = _11979;
                                            }
                                            _10903 = (_10671 + 1u) + 1u;
                                            uint _10907 = (_10683 ? false : (_10758 ? false : _10833)) ? (_10762 | _10830) : _10902;
                                            if (_10683 || (_10758 || (_10832 || (!(int(4294967295u) < int(_10907))))))
                                            {
                                                _10674 = _10757;
                                                _10676 = _10830;
                                                _10678 = _10907;
                                            }
                                            else
                                            {
                                                precise float _10914 = 0.5f - _10662;
                                                precise float _10916 = 0.5f - _10667;
                                                precise float _10917 = _10914 + float(int(_10830));
                                                precise float _10919 = _10916 + float(int(_10681));
                                                precise float _10920 = 0.5f - _10653;
                                                precise float _10921 = _10917 * _10917;
                                                bool _10922 = _10917 == 0.0f;
                                                precise float _10924 = _10920 + float(int(_10757));
                                                float _10927 = rsqrt(mad(_10924, _10924, mad(_10919, _10919, _10922 ? 0.0f : _10921)));
                                                precise float _10928 = _10927 * _10917;
                                                bool _10929 = _10927 == 0.0f;
                                                float _10931 = (_10929 || _10922) ? 0.0f : _10928;
                                                precise float _10932 = _10927 * _10919;
                                                precise float _10936 = _10927 * _10924;
                                                precise float _10940 = (-0.0f) - _867;
                                                precise float _10941 = _10940 * _10931;
                                                precise float _10946 = (-0.0f) - _863;
                                                precise float _10948 = (-0.0f) - _871;
                                                float _10950 = clamp(mad((_10929 || (_10924 == 0.0f)) ? 0.0f : _10936, _10948, mad(_10946, (_10929 || (_10919 == 0.0f)) ? 0.0f : _10932, ((_10940 == 0.0f) || (_10931 == 0.0f)) ? 0.0f : _10941)), 0.0f, 1.0f);
                                                uint _11976;
                                                uint _11977;
                                                uint _11978;
                                                if (0.0f < _10950)
                                                {
                                                    heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((_10642 >> 2u) * 4 + 0))), NULL_SLOT))[min((((_10757 + (((_10604 * _10645) * _10604) * _10614)) + (_10614 * _10830)) + ((_10614 * _10681) * _10604)), 134217727u)] = _10635.xxxx;
                                                    _11976 = _10636;
                                                    _11977 = _10636;
                                                    _11978 = _10636;
                                                }
                                                else
                                                {
                                                    _11976 = _10757;
                                                    _11977 = _10830;
                                                    _11978 = asuint(_10950);
                                                }
                                                _10674 = _11976;
                                                _10676 = _11977;
                                                _10678 = _11978;
                                            }
                                            uint _10672 = (_10903 + 1u) + 1u;
                                            uint _10670 = _10669 + 1u;
                                            if ((_10672 == 8u) || (_10670 >= 4096u))
                                            {
                                                break;
                                            }
                                            else
                                            {
                                                _10669 = _10670;
                                                _10671 = _10672;
                                                _10673 = _10674;
                                                _10675 = _10676;
                                                _10677 = _10678;
                                                continue;
                                            }
                                        }
                                        _11964 = _10656;
                                        _11967 = _10445;
                                        _11970 = _4834;
                                        _11973 = _10663;
                                    }
                                    _11965 = _11964;
                                    _11968 = _11967;
                                    _11971 = _11970;
                                    _11974 = _11973;
                                    _12307 = true;
                                }
                                else
                                {
                                    _11965 = _737;
                                    _11968 = _737;
                                    _11971 = _737;
                                    _11974 = _737;
                                    _12307 = false;
                                }
                                _11966 = _11965;
                                _11969 = _11968;
                                _11972 = _11971;
                                _11975 = _11974;
                                _12295 = _12294;
                                _12308 = _12307;
                            }
                            else
                            {
                                _11966 = _737;
                                _11969 = _737;
                                _11972 = _737;
                                _11975 = _737;
                                _12295 = _12293;
                                _12308 = false;
                            }
                            _11111 = _11966;
                            _11112 = _11969;
                            _11113 = _11972;
                            _11114 = _11975;
                            _12296 = _12295;
                            _11939 = _12308;
                        }
                        uint _11944;
                        uint _11949;
                        uint _11954;
                        uint _11959;
                        if (_11939)
                        {
                            float _11119 = asfloat(_4829);
                            precise float _11120 = 2047.0f * _11119;
                            float _11185 = asfloat(_4832);
                            precise float _11186 = 2047.0f * _11185;
                            uint _11210 = (_134 << 1u) + _134;
                            uint _11222 = min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 288u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                            heap_RWBuffer_float4(_11222)[min(_11210, 134217727u)] = asfloat((((_4825 << 27u) | ((0u != _7312) ? 32768u : 0u)) | (uint((_11119 == 0.0f) ? 0.0f : _11120) << 16u)) | (32767u & ((_11111 & 4294901760u) | (uint(asuint16(float16_t(asfloat(_11112)))) & 65535u)))).xxxx;
                            heap_RWBuffer_float4(_11222)[min((1u + _11210), 134217727u)] = asfloat(((130048u & (_4828 << 10u)) | (_4827 << 17u)) | (1023u & _4826)).xxxx;
                            heap_RWBuffer_float4(_11222)[min((2u + _11210), 134217727u)] = asfloat((((((0u != _9795) ? 268435456u : 0u) | ((0u != _4833) ? 1073741824u : 0u)) | ((0u != _11113) ? 2147483648u : 0u)) | uint((_11185 == 0.0f) ? 0.0f : _11186)) | (268433408u & (_4830 << 11u))).xxxx;
                            heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 320u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[_137] = asfloat(_4824).xxxx;
                            _11944 = _7350 ? ((_198 ? false : (_200 ? false : (_4871 ? false : (_4872 ? false : (4290772992u > _7379))))) ? _7353 : 65535u) : _7346;
                            _11949 = _11210;
                            _11954 = _11113;
                            _11959 = _11114;
                        }
                        else
                        {
                            _11944 = _737;
                            _11949 = _737;
                            _11954 = _737;
                            _11959 = _737;
                        }
                        _11945 = _11944;
                        _11950 = _11949;
                        _11955 = _11954;
                        _11960 = _11959;
                        _12297 = _12296;
                    }
                    else
                    {
                        _11945 = _737;
                        _11950 = _737;
                        _11955 = _737;
                        _11960 = _737;
                        _12297 = _12292;
                    }
                    _11946 = _11945;
                    _11951 = _11950;
                    _11956 = _11955;
                    _11961 = _11960;
                    _12298 = _12297;
                }
                else
                {
                    _11946 = _737;
                    _11951 = _737;
                    _11956 = _737;
                    _11961 = _737;
                    _12298 = _12290;
                }
                _11947 = _11946;
                _11952 = _11951;
                _11957 = _11956;
                _11962 = _11961;
                _12299 = _12298;
            }
            else
            {
                _11947 = _737;
                _11952 = _737;
                _11957 = _737;
                _11962 = _737;
                _12299 = _12288;
            }
            _11948 = _11947;
            _11953 = _11952;
            _11958 = _11957;
            _11963 = _11962;
            _11923 = _12299;
        }
        else
        {
            _11948 = _737;
            _11953 = _737;
            _11958 = _737;
            _11963 = _737;
            _11923 = _12284;
        }
        if (_11923)
        {
            return;
        }
        _11312 = _11948;
        _11313 = _11953;
        _11314 = _11958;
        _11315 = _11963;
    }
    bool _11316 = 65535u != _11312;
    if (_11316)
    {
        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_87 + 256u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min((_11316 ? ((_65 << 7u) + _81) : _81), 134217727u)] = float4(asfloat(_11312), asfloat(_11316 ? _11312 : _11313), asfloat(_11316 ? _11312 : _11314), asfloat(_11316 ? _11312 : _11315));
    }
    uint _11344 = _106 + (_101 >> 5u);
    _50[_11344] = WaveActiveBallot(true).x;
    GroupMemoryBarrierWithGroupSync();
    uint _11346 = _106 + 1u;
    GroupMemoryBarrierWithGroupSync();
    uint _11353 = min((((_87 + 192u) >> 5u) << 2u), 2147483584u);
    uint _11357;
    uint _11354 = 0u;
    uint _11356 = 1u;
    bool _11358;
    for (;;)
    {
        _11358 = 0u != _11356;
        uint _11359 = WaveReadLaneFirst(_11312);
        uint4 _11360 = WaveActiveBallot(_11358);
        uint _11361 = _11360.x;
        uint _11362 = _11360.y;
        bool _11366 = _11361 != 0u;
        bool _11368 = _11366 || (_11362 != 0u);
        uint _11372 = WaveReadLaneAt(_11312, _11368 ? (_11366 ? firstbitlow(_11361) : (firstbitlow(_11362) + 32u)) : WaveGetLaneIndex());
        _50[_11344] = uint(_11368);
        GroupMemoryBarrierWithGroupSync();
        uint _11375 = _50[_106];
        uint _11376 = _50[_11346];
        GroupMemoryBarrierWithGroupSync();
        _50[_11344] = _11368 ? _11372 : _11359;
        GroupMemoryBarrierWithGroupSync();
        uint _11377 = _50[_106];
        uint _11378 = _50[_11346];
        GroupMemoryBarrierWithGroupSync();
        uint _11382 = (_11375 != 0u) ? _11377 : ((_11376 != 0u) ? _11378 : _11377);
        bool _11383 = _11382 == _11312;
        bool _11385 = _11358 && (_11316 && _11383);
        _50[_11344] = WaveActiveSum(uint(_11385));
        GroupMemoryBarrierWithGroupSync();
        uint _11388 = _50[_106];
        uint _11389 = _50[_11346];
        GroupMemoryBarrierWithGroupSync();
        uint _11390 = _11388 + _11389;
        _50[_11344] = WaveActiveBallot(_11385).x;
        GroupMemoryBarrierWithGroupSync();
        uint _11400 = _50[_106];
        uint _11401 = _50[_11346];
        GroupMemoryBarrierWithGroupSync();
        uint _11403 = firstbitlow(_11401);
        uint _11411 = (_101 < 32u) ? 0u : (_101 - 32u);
        uint _11419 = _11385 ? (countbits((_11411 >= 32u) ? 4294967295u : ((1u << (_11411 & 31u)) - 1u)) + (_11385 ? countbits((_101 >= 32u) ? 4294967295u : ((1u << (_101 & 31u)) - 1u)) : 0u)) : 0u;
        uint _11448;
        if (_11358 ? (_11316 ? (_11383 ? (!(((_11400 != 0u) ? firstbitlow(_11400) : ((_11401 == 0u) ? _11403 : (_11403 + 32u))) == _11419)) : true) : true) : true)
        {
            _11448 = _11419;
        }
        else
        {
            uint _11425 = _11382 * 4u;
            uint _11430 = asuint(asfloat(table_lists.Load<uint>((_11353 >> 2u) * 4 + 0)));
            uint _11438 = asuint(asfloat(view_shifts.Load<uint>((min((min(_11430, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _11439 = _11425 + _11438;
            uint _11447;
            heap_RWByteAddressBuffer(min(_11430, NULL_SLOT)).InterlockedAdd((min(((_11439 < _11438) ? _11425 : _11439), 2147483584u) >> 2u) * 4 + 0, _11390, _11447);
            _11448 = _11390;
        }
        _11357 = _11358 ? (1u ^ (_11358 ? uint(_11358 && _11383) : _11448)) : _11448;
        _50[_11344] = WaveActiveBallot(0u != _11357).x;
        GroupMemoryBarrierWithGroupSync();
        uint _11456 = _50[_106];
        uint _11457 = _50[_11346];
        GroupMemoryBarrierWithGroupSync();
        uint _11355 = _11354 + 1u;
        if (((countbits(_11456) + countbits(_11457)) != 0u) && (_11355 < 4096u))
        {
            _11354 = _11355;
            _11356 = _11357;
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
