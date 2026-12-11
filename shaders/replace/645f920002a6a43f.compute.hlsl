
// 645f920002a6a43f, compute: DeferredGather_Mixed_Wave32. Per pixel one ray from the pixel's position, moved 1e-4
// along the direction, along a direction decoded from the pixel's octahedral word; its closest hit (instance index,
// geometry, primitive, barycentrics, facing, t) or its miss is written as a three-dword record for the deferred
// gather.
//
// The layer's translation of the console program without a table entry, its walk left in, turned into HLSL
// (dxil-spirv, then SPIRV-Cross) with its bindings restored as the
// translation makes them (README "Bindings": heap views through ResourceDescriptorHeap typed as the translation's
// handles, with this host's view heap clamps, null slot 999999; user data b0 space0, 12 dwords; [WaveSize(32)]
// [numthreads(32, 1, 1)]), with these changes. Every other name is a number of the decompile. Offsets below are of the
// console code's listing.
//
// - Site 1 (`// site 1`): the walk of the console's structure (64-bit form, node test 0x984; E 0x708, X 0xea8),
//   with the root load before it (header +48, 0x6b4) and its stack's first entry (the LDS write at 0x6d0), is one
//   host ray query of structure view 0, t248 space1 (645f920002a6a43f.compute.views: the table at root parameter
//   1, dword 8, the console's s_load_dwordx4 s[0:3] at table +0x20, 0x610), with the ray the code holds at E:
//   origin v28, v29, v30 (the position plus 1e-4 times the direction, 0x62c-0x660), direction v31, v32, v33,
//   t max v17 (10000 where it is negative, 0x644), t min 0 (the walk's test 0 <= t, 0xcfc).
//   Flags RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_CULL_BACK_FACING_TRIANGLES (17): the cull multiplier at 0xc5c is 1, the
//   opacity bits are the constant 1 (0xc60) and the triangle path (0xcb0-0xd68) commits without an opaque test; a
//   commit does not end the walk (closest hit). Mask 0xc0 (instance +48 above 0x3fffffff, 0xaec).
//   The ray is traced where it is valid (no NaN among origin and direction, t min <= t max), as the translator's
//   substitution does; elsewhere a miss.
//   What the code after X reads of what the walk wrote, and what it became:
//   - v21, the committed triangle's pointer (0 at E): 1 on a hit, 0 on a miss; read as `!= 0` (0xeb8) and as
//     the address of the triangle loads below, which become fields.
//   - v22, the committed instance's pointer (0 at E): 1 on a hit, 0 on a miss; read as `!= 0` (0xef0) and as
//     the address of the instance loads below.
//   - v17, the walk's t max that each commit shortens: CommittedRayT() on a hit, else its value at E; the code
//     writes t + 1e-4 (0x1048).
//   - v18, the hit kind (0xfe front, 0xff back: the denominator's sign xor the instance's counter-clockwise bit,
//     0xd28-0xd5c): 0xfe where CommittedTriangleFrontFace() (whose front face holds the instance's winding),
//     else 0xff, on a hit; 0, its value at E, on a miss. Read as `== 0xfe` (0x1040).
//   - v19, v20, the barycentrics I and J over the denominator (0xd40, 0xd44; 0 at E):
//     CommittedTriangleBarycentrics().x and .y on a hit, 0 on a miss (0x105c, 0x1060).
//   - The loads through the committed pointers (0xf44-0x1034): instance +60 (the bottom level's base, 0xf44
//     and 0xfe8): 0, only a base of the triangle loads; triangle +48 >> 8 (0xf74, 0xf80): CommittedGeometryIndex();
//     instance +112 (0xfbc, & 0xffff at 0xfcc): CommittedInstanceIndex(); triangle +52 or +56 by the pointer's
//     kind (0x1034): CommittedPrimitiveIndex(). Their address arithmetic goes with them.
//   - v37, all ones where the walk stopped at its iteration cap (s32 counts iterations against s13, the dword at
//     +0x78 of the constant buffer at table +0x100, `s_cmp_le_u32 s13, s32` 0x8c8): 0. The code after X takes a
//     capped ray as a hit (0xebc) and writes a sentinel record: geometry 0x3ff, instance index and primitive all
//     ones, t -1, no facing (0xf0c, 0xf88-0xf98). A host query has no iteration cap: it gives the closest hit or
//     the miss of every ray, so the sentinel is never written and a ray the console would cap gets its record
//     of that hit or miss. The cap is the console walk's bound on node visits of the console's tree; the host
//     structure is another tree whose traversal is not counted, so no count of the console's can be given, and
//     the hit the query gives is the one the console walk would find without its cap.
//   The other registers the walk wrote are not read after X.
// - The walk's group-shared stack (_50) goes with the walk; the program reads no title memory by address:
//   memory_pages (t254) and memory_faults (u253) are not declared (README "Ray tracing": they stay bound), and no
//   memory_copy_* read is left.
// - The stores are the translation's: the typed stores at 0x1550 and 0x1a98 and the three-dword record
//   (0x1b88-0x1b98).
//
// Not established: the value of the title's cap (a run-time constant) and so how many rays the console writes as
// capped; what the deferred gather does with a sentinel record.

#include "view_heap_layout.hlsli"

static uint _192;

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);
cbuffer _44_46 : register(b0, space0)
{
    float4 _46_m0[3] : packoffset(c0);
};


// The host top level of structure view 0 (the table at root parameter 1, dword 8; site 1).
RaytracingAccelerationStructure scene0 : register(t248, space1);


ByteAddressBuffer heap_ByteAddressBuffer(uint i) { ByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
RWBuffer<float4> heap_RWBuffer_float4(uint i) { RWBuffer<float4> r = ResourceDescriptorHeap[i]; return r; }
Texture2D<float4> heap_Texture2D_float4(uint i) { Texture2D<float4> r = ResourceDescriptorHeap[i]; return r; }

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
    uint _63 = WaveReadLaneFirst(gl_LocalInvocationIndex);
    uint _68 = (_63 & 4294967264u) + WaveGetLaneIndex();
    uint4 _78 = asuint(_46_m0[1u]);
    uint _79 = _78.y;
    uint _81 = (gl_WorkGroupID.x << 3u) + (_68 % 8u);
    uint _84 = (gl_WorkGroupID.y << 2u) + ((_68 / 8u) % 4u);
    float _85 = float(_81);
    float _86 = float(_84);
    uint _93 = min((((_79 + 256u) >> 5u) << 2u), 2147483584u);
    uint _100 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
    bool _104 = (_100 >> 31u) != 0u;
    uint _109 = min((_104 ? HEAP_VIEW_SLOT : _100), NULL_SLOT);
    uint _114 = min((_104 ? (_100 << 4u) : 0u), 2147483584u) >> 2u;
    float4 _127 = asfloat(uint4(heap_ByteAddressBuffer(_109).Load<uint>(_114 * 4 + 0), heap_ByteAddressBuffer(_109).Load<uint>((_114 + 1u) * 4 + 0), heap_ByteAddressBuffer(_109).Load<uint>((_114 + 2u) * 4 + 0), heap_ByteAddressBuffer(_109).Load<uint>((_114 + 3u) * 4 + 0)));
    float _128 = _127.x;
    uint _135 = _78.x;
    uint4 _138 = asuint(_46_m0[2u]);
    uint _139 = _138.x;
    uint _140 = _138.y;
    if (!((_128 <= _85) || (_127.y <= _86)))
    {
        uint _146 = min((((_79 + 64u) >> 5u) << 2u), 2147483584u);
        uint _151 = asuint(asfloat(table_lists.Load<uint>((_146 >> 2u) * 4 + 0)));
        uint _152 = min(_151, NULL_SLOT);
        uint _162 = asuint(asfloat(view_shifts.Load<uint>((min((min(_151, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        precise float _168 = 0.5f + _86;
        precise float _170 = 0.5f + _85;
        uint _180 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
        bool _182 = (_180 >> 31u) != 0u;
        uint _186 = min((_182 ? HEAP_VIEW_SLOT : _180), NULL_SLOT);
        precise float _202 = _127.w * _168;
        precise float _203 = _127.z * _170;
        uint _204 = 40u + _162;
        uint _213 = 44u + _162;
        uint _222 = 48u + _162;
        uint _231 = 68u + _162;
        uint _240 = 72u + _162;
        uint _249 = 76u + _162;
        float _257 = asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_249 < _162) ? 76u : _249), 2147483584u) >> 2u) * 4 + 0));
        uint _258 = 80u + _162;
        float _266 = asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_258 < _162) ? 80u : _258), 2147483584u) >> 2u) * 4 + 0));
        uint _267 = 16u + _162;
        uint _276 = 20u + _162;
        uint _285 = 24u + _162;
        uint _294 = 28u + _162;
        uint _303 = 32u + _162;
        uint _312 = 36u + _162;
        precise float _323 = asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_240 < _162) ? 72u : _240), 2147483584u) >> 2u) * 4 + 0)) * _202;
        precise float _324 = asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_231 < _162) ? 68u : _231), 2147483584u) >> 2u) * 4 + 0)) * _203;
        precise float _325 = _257 + _257;
        uint _326 = uint(int(_323));
        uint _327 = uint(int(_324));
        precise float _328 = _266 + _266;
        precise float _331 = 0.5f + float(_326);
        precise float _332 = (-0.0f) - _328;
        float _334 = mad(_332, _331, 1.0f);
        precise float _336 = 0.5f + float(_327);
        float _338 = mad(_325, _336, -1.0f);
        float _342 = mad(asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_294 < _162) ? 28u : _294), 2147483584u) >> 2u) * 4 + 0)), _338, mad(_334, asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_303 < _162) ? 32u : _303), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_312 < _162) ? 36u : _312), 2147483584u) >> 2u) * 4 + 0))));
        float _344 = mad(asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_267 < _162) ? 16u : _267), 2147483584u) >> 2u) * 4 + 0)), _338, mad(_334, asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_276 < _162) ? 20u : _276), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_285 < _162) ? 24u : _285), 2147483584u) >> 2u) * 4 + 0))));
        float _345 = mad(asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_204 < _162) ? 40u : _204), 2147483584u) >> 2u) * 4 + 0)), _338, mad(_334, asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_213 < _162) ? 44u : _213), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_222 < _162) ? 48u : _222), 2147483584u) >> 2u) * 4 + 0))));
        uint _384;
        if ((asuint(asfloat(uint2(_192, heap_ByteAddressBuffer(_186).Load<uint>(((min(((_182 ? (_180 << 4u) : 0u) + 320u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) & 1u) == 0u)
        {
            _384 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_135 + 2752u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_327, _326), 0u)).x);
        }
        else
        {
            _384 = 2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_135 + 3008u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_327, _326), 0u)).x);
        }
        uint _396 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_79 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_81, _84), 0u)).x);
        uint _4423;
        uint _4424;
        uint _4425;
        uint _4426;
        uint _4427;
        uint _4428;
        uint _4429;
        uint _4430;
        uint _4431;
        if (4294967295u != _396)
        {
            uint _403 = asuint(asfloat(table_lists.Load<uint>((_146 >> 2u) * 4 + 0)));
            uint _404 = min(_403, NULL_SLOT);
            uint _413 = asuint(asfloat(view_shifts.Load<uint>((min((min(_403, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _414 = 8u + _413;
            float _421 = asfloat(heap_ByteAddressBuffer(_404).Load<uint>((min(((_414 < _413) ? 8u : _414), 2147483584u) >> 2u) * 4 + 0));
            uint _422 = 12u + _413;
            float _433 = mad(spvUnpackHalf2x16(_396).x, 2.0f, -1.0f);
            float _439 = mad(spvUnpackHalf2x16(_396 >> 16u).x, 2.0f, -1.0f);
            precise float _442 = 1.0f - abs(_433);
            precise float _444 = asfloat(heap_ByteAddressBuffer(_404).Load<uint>((min(((_422 < _413) ? 12u : _422), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
            precise float _446 = _444 - asfloat(_384);
            precise float _448 = _442 - abs(_439);
            precise float _450 = 1.0f / _446;
            precise float _452 = 1.0f - abs(_448);
            precise float _453 = _421 * _450;
            float _458 = ((_421 == 0.0f) || (_450 == 0.0f)) ? 0.0f : _453;
            precise float _460 = _458 * _344;
            bool _461 = _458 == 0.0f;
            float _464 = (_461 || (_344 == 0.0f)) ? 0.0f : _460;
            uint _465 = asuint(_464);
            precise float _466 = _458 * _342;
            float _469 = (_461 || (_342 == 0.0f)) ? 0.0f : _466;
            uint _470 = asuint(_469);
            precise float _471 = _458 * _345;
            float _474 = (_461 || (_345 == 0.0f)) ? 0.0f : _471;
            uint _475 = asuint(_474);
            bool _478 = (0.0f < _452) || (0.0f > _452);
            precise float _479 = 1.0f / _452;
            precise float _484 = asfloat(2147483647u & asuint(_439)) - asfloat(2147483647u & asuint(_433));
            float _492 = asfloat(_478 ? asuint(mad(asfloat(_478 ? asuint(_484) : asuint(_345)), asfloat(_478 ? asuint(_479) : asuint(_458)), 1.0f)) : 0u);
            precise float _493 = 0.785398185253143310546875f * _492;
            precise float _512 = (-0.0f) - _452;
            float _513 = mad(_512, _452, 1.0f);
            float4 _516 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_79 + 128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_81, _84), 0u));
            float _518 = _516.x;
            float _519 = asfloat(_478 ? asuint((_492 == 0.0f) ? 0.0f : _493) : 0u);
            precise float _520 = 0.15915493667125701904296875f * _519;
            uint _528 = min((((_135 + 896u) >> 5u) << 2u), 2147483584u);
            uint _533 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
            uint _534 = min(_533, NULL_SLOT);
            uint _543 = asuint(asfloat(view_shifts.Load<uint>((min((min(_533, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            float _546 = sqrt(mad(_512, _452, 2.0f));
            precise float _547 = (-0.0f) - trunc((_519 == 0.0f) ? 0.0f : _520);
            float _548 = mad(_519, 0.15915493667125701904296875f, _547);
            precise float _550 = _548 - round(_548);
            float _552 = (_548 == 0.0f) ? _548 : _550;
            precise float _553 = _552 * 6.283185482025146484375f;
            float _556 = abs(_552);
            float _559 = (_556 == 0.25f) ? 0.0f : cos(_553);
            precise float _561 = _546 * _452;
            float _565 = ((_546 == 0.0f) || (_452 == 0.0f)) ? 0.0f : _561;
            float _568 = (_556 == 0.5f) ? 0.0f : sin(_553);
            uint _570 = 1200u + _543;
            uint _579 = 1204u + _543;
            uint _588 = 1208u + _543;
            uint _597 = 1212u + _543;
            float _605 = asfloat(heap_ByteAddressBuffer(_534).Load<uint>((min(((_597 < _543) ? 1212u : _597), 2147483584u) >> 2u) * 4 + 0));
            uint _606 = 1292u + _543;
            precise float _618 = (-0.0f) - abs(_559);
            float _619 = (0.0f > _433) ? _618 : asfloat(2147483647u & asuint(_559));
            precise float _623 = _619 * _565;
            bool _625 = _565 == 0.0f;
            float _627 = ((_619 == 0.0f) || _625) ? 0.0f : _623;
            uint _628 = asuint(_627);
            precise float _631 = (-0.0f) - abs(_568);
            float _632 = (0.0f > _439) ? _631 : asfloat(2147483647u & asuint(_568));
            precise float _634 = _632 * _565;
            float _637 = ((_632 == 0.0f) || _625) ? 0.0f : _634;
            uint _638 = asuint(_637);
            precise float _641 = (-0.0f) - abs(_513);
            float _642 = (0.0f > _448) ? _641 : asfloat(2147483647u & asuint(_513));
            uint _643 = asuint(_642);
            float _644 = mad(_518, _627, _464);
            uint _645 = asuint(_644);
            float _646 = mad(_518, _642, _474);
            uint _647 = asuint(_646);
            float _648 = mad(_518, _637, _469);
            uint _649 = asuint(_648);
            uint _651 = asuint(mad(_605, _644, asfloat(heap_ByteAddressBuffer(_534).Load<uint>((min(((_570 < _543) ? 1200u : _570), 2147483584u) >> 2u) * 4 + 0))));
            uint _653 = asuint(mad(asfloat(heap_ByteAddressBuffer(_534).Load<uint>((min(((_606 < _543) ? 1292u : _606), 2147483584u) >> 2u) * 4 + 0)), _646, asfloat(heap_ByteAddressBuffer(_534).Load<uint>((min(((_588 < _543) ? 1208u : _588), 2147483584u) >> 2u) * 4 + 0))));
            uint _655 = asuint(mad(_605, _648, asfloat(heap_ByteAddressBuffer(_534).Load<uint>((min(((_579 < _543) ? 1204u : _579), 2147483584u) >> 2u) * 4 + 0))));
            uint _658;
            _658 = 0u;
            bool _4917;
            bool _5159;
            uint _656 = 0u;
            uint _660 = _651;
            uint _662 = _655;
            uint _664 = _653;
            float _666;
            float _669;
            float _672;
            bool _678;
            for (;;)
            {
                _666 = asfloat(_660);
                _669 = asfloat(_662);
                _672 = asfloat(_664);
                _678 = (abs(_666) > 1.0f) ? false : ((abs(_669) > 1.0f) ? false : (!(abs(_672) > 1.0f)));
                uint _707;
                if (_678)
                {
                    _707 = 0u;
                }
                else
                {
                    uint _683 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                    uint _684 = min(_683, NULL_SLOT);
                    uint _693 = asuint(asfloat(view_shifts.Load<uint>((min((min(_683, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _694 = 1836u + _693;
                    _707 = ((asuint(asfloat(heap_ByteAddressBuffer(_684).Load<uint>((min(((_694 < _693) ? 1836u : _694), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _658) ? 4294967295u : 0u;
                }
                if (4294967295u == _707)
                {
                    uint _659 = _658 + 1u;
                    uint _4607 = _659 << 4u;
                    uint _4608 = _4607 + 1200u;
                    uint _4609 = _4607 + 1292u;
                    uint _4614 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                    uint _4615 = min(_4614, NULL_SLOT);
                    uint _4624 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4614, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _4625 = _4608 + _4624;
                    uint _4633 = _4608 + 4u;
                    uint _4634 = _4633 + _4624;
                    uint _4642 = _4608 + 8u;
                    uint _4643 = _4642 + _4624;
                    uint _4651 = _4608 + 12u;
                    uint _4652 = _4651 + _4624;
                    float _4659 = asfloat(heap_ByteAddressBuffer(_4615).Load<uint>((min(((_4652 < _4624) ? _4651 : _4652), 2147483584u) >> 2u) * 4 + 0));
                    uint _4660 = _4609 + _4624;
                    uint _657 = _656 + 1u;
                    if (_657 < 4096u)
                    {
                        _656 = _657;
                        _658 = _659;
                        _660 = asuint(mad(_4659, _644, asfloat(heap_ByteAddressBuffer(_4615).Load<uint>((min(((_4625 < _4624) ? _4608 : _4625), 2147483584u) >> 2u) * 4 + 0))));
                        _662 = asuint(mad(_4659, _648, asfloat(heap_ByteAddressBuffer(_4615).Load<uint>((min(((_4634 < _4624) ? _4633 : _4634), 2147483584u) >> 2u) * 4 + 0))));
                        _664 = asuint(mad(asfloat(heap_ByteAddressBuffer(_4615).Load<uint>((min(((_4660 < _4624) ? _4609 : _4660), 2147483584u) >> 2u) * 4 + 0)), _646, asfloat(heap_ByteAddressBuffer(_4615).Load<uint>((min(((_4643 < _4624) ? _4642 : _4643), 2147483584u) >> 2u) * 4 + 0))));
                        continue;
                    }
                    else
                    {
                        _5159 = true;
                        _4917 = false;
                        break;
                    }
                }
                else
                {
                    _5159 = false;
                    _4917 = true;
                    break;
                }
            }
            bool _4915;
            uint _4932;
            uint _4937;
            uint _4942;
            uint _4947;
            uint _4952;
            uint _4957;
            uint _4962;
            uint _4967;
            uint _4972;
            if (_4917)
            {
                float _709 = mad(_669, 0.5f, 0.5f);
                float _710 = mad(_666, 0.5f, 0.5f);
                float _711 = mad(_672, 0.5f, 0.5f);
                bool _712 = 1.0f < _709;
                bool _713 = 1.0f < _710;
                bool _714 = 1.0f < _711;
                uint _741;
                if (_712 ? false : (_713 ? false : (!_714)))
                {
                    _741 = 0u;
                }
                else
                {
                    uint _722 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
                    bool _724 = (_722 >> 31u) != 0u;
                    uint _728 = min((_724 ? HEAP_VIEW_SLOT : _722), NULL_SLOT);
                    _741 = asuint(asfloat(uint2(_192, heap_ByteAddressBuffer(_728).Load<uint>(((min(((_724 ? (_722 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y);
                }
                uint _848;
                if (_712 || (_713 || _714))
                {
                    _848 = _741;
                }
                else
                {
                    bool _744 = 0.0f > _710;
                    bool _745 = 0.0f > _709;
                    bool _746 = 0.0f > _711;
                    uint _772;
                    if (_744 ? false : (_745 ? false : (!_746)))
                    {
                        _772 = _741;
                    }
                    else
                    {
                        uint _754 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
                        bool _756 = (_754 >> 31u) != 0u;
                        uint _760 = min((_756 ? HEAP_VIEW_SLOT : _754), NULL_SLOT);
                        _772 = asuint(asfloat(uint2(_192, heap_ByteAddressBuffer(_760).Load<uint>(((min(((_756 ? (_754 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y);
                    }
                    uint _5158;
                    if (_744 || (_745 || _746))
                    {
                        _5158 = _772;
                    }
                    else
                    {
                        uint _780 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                        uint _781 = min(_780, NULL_SLOT);
                        uint _790 = asuint(asfloat(view_shifts.Load<uint>((min((min(_780, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _791 = 1032u + _790;
                        uint _805 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
                        bool _807 = (_805 >> 31u) != 0u;
                        uint _811 = min((_807 ? HEAP_VIEW_SLOT : _805), NULL_SLOT);
                        float _818 = asfloat(heap_ByteAddressBuffer(_811).Load<uint>((min(((_807 ? (_805 << 4u) : 0u) + 160u), 2147483584u) >> 2u) * 4 + 0));
                        uint _821 = 1052u + (uint(int(float(_658))) << 4u);
                        uint _823 = _821 + _790;
                        float _830 = asfloat(heap_ByteAddressBuffer(_781).Load<uint>((min(((_823 < _790) ? _821 : _823), 2147483584u) >> 2u) * 4 + 0));
                        precise float _832 = 3.4641015529632568359375f * _818;
                        float _835 = (_818 == 0.0f) ? 0.0f : _832;
                        precise float _836 = 1.0f / float(asuint(asfloat(heap_ByteAddressBuffer(_781).Load<uint>((min(((_791 < _790) ? 1032u : _791), 2147483584u) >> 2u) * 4 + 0))));
                        precise float _837 = _835 * _830;
                        float _841 = ((_835 == 0.0f) || (_830 == 0.0f)) ? 0.0f : _837;
                        precise float _842 = _841 * _836;
                        _5158 = asuint(((_841 == 0.0f) || (_836 == 0.0f)) ? 0.0f : _842);
                    }
                    _848 = _5158;
                }
                uint _853 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
                bool _855 = (_853 >> 31u) != 0u;
                uint _859 = min((_855 ? HEAP_VIEW_SLOT : _853), NULL_SLOT);
                uint _864 = min(((_855 ? (_853 << 4u) : 0u) + 112u), 2147483584u) >> 2u;
                float3 _873 = asfloat(uint3(_192, heap_ByteAddressBuffer(_859).Load<uint>((_864 + 1u) * 4 + 0), heap_ByteAddressBuffer(_859).Load<uint>((_864 + 2u) * 4 + 0)));
                float _874 = _873.y;
                uint _875 = asuint(_874);
                uint _877 = asuint(_873.z);
                uint _880 = (_649 >> 23u) & 255u;
                bool _886 = _880 == 255u;
                bool _887 = (_649 & 8388607u) == 0u;
                uint _895 = _886 ? 9u : ((_880 == 0u) ? (_887 ? 6u : 7u) : 8u);
                uint _904 = ((!_887) && _886) ? uint((_649 & 4194304u) != 0u) : (((_649 >> 31u) != 0u) ? (11u - _895) : _895);
                uint _909 = (_645 >> 23u) & 255u;
                bool _913 = _909 == 255u;
                bool _914 = (_645 & 8388607u) == 0u;
                uint _919 = _913 ? 9u : ((_909 == 0u) ? (_914 ? 6u : 7u) : 8u);
                uint _926 = ((!_914) && _913) ? uint((_645 & 4194304u) != 0u) : (((_645 >> 31u) != 0u) ? (11u - _919) : _919);
                uint _931 = (_647 >> 23u) & 255u;
                bool _935 = _931 == 255u;
                bool _936 = (_647 & 8388607u) == 0u;
                uint _941 = _935 ? 9u : ((_931 == 0u) ? (_936 ? 6u : 7u) : 8u);
                uint _948 = ((!_936) && _935) ? uint((_647 & 4194304u) != 0u) : (((_647 >> 31u) != 0u) ? (11u - _941) : _941);
                uint _3345;
                uint _3346;
                uint _3347;
                uint _3348;
                uint _3349;
                uint _3350;
                uint _3351;
                uint _3352;
                bool _4919;
                bool _5164;
                if ((((3u >> _904) & 1u) != 0u) || ((((3u >> _926) & 1u) != 0u) || (((3u >> _948) & 1u) != 0u)))
                {
                    _3345 = 4294967295u;
                    _3346 = 4294967295u;
                    _3347 = 0u;
                    _3348 = 4294967295u;
                    _3349 = 0u;
                    _3350 = 0u;
                    _3351 = 0u;
                    _3352 = 3212836864u;
                    _5164 = _5159;
                    _4919 = true;
                }
                else
                {
                    uint _5041;
                    uint _5047;
                    uint _5053;
                    uint _5059;
                    uint _5065;
                    uint _5071;
                    uint _5077;
                    uint _5083;
                    bool _5163;
                    bool _5176;
                    if ((((516u >> _904) & 1u) != 0u) || ((((516u >> _926) & 1u) != 0u) || (((516u >> _948) & 1u) != 0u)))
                    {
                        _5041 = 4294967295u;
                        _5047 = 4294967295u;
                        _5053 = 0u;
                        _5059 = 4294967295u;
                        _5065 = 0u;
                        _5071 = 0u;
                        _5077 = 0u;
                        _5083 = 3212836864u;
                        _5163 = _5159;
                        _5176 = true;
                    }
                    else
                    {
                        uint _967 = (_638 >> 23u) & 255u;
                        bool _971 = _967 == 255u;
                        bool _972 = (_638 & 8388607u) == 0u;
                        uint _977 = _971 ? 9u : ((_967 == 0u) ? (_972 ? 6u : 7u) : 8u);
                        uint _984 = ((!_972) && _971) ? uint((_638 & 4194304u) != 0u) : (((_638 >> 31u) != 0u) ? (11u - _977) : _977);
                        uint _989 = (_628 >> 23u) & 255u;
                        bool _993 = _989 == 255u;
                        bool _994 = (_628 & 8388607u) == 0u;
                        uint _999 = _993 ? 9u : ((_989 == 0u) ? (_994 ? 6u : 7u) : 8u);
                        uint _1006 = ((!_994) && _993) ? uint((_628 & 4194304u) != 0u) : (((_628 >> 31u) != 0u) ? (11u - _999) : _999);
                        uint _1011 = (_643 >> 23u) & 255u;
                        bool _1015 = _1011 == 255u;
                        bool _1016 = (_643 & 8388607u) == 0u;
                        uint _1021 = _1015 ? 9u : ((_1011 == 0u) ? (_1016 ? 6u : 7u) : 8u);
                        uint _1028 = ((!_1016) && _1015) ? uint((_643 & 4194304u) != 0u) : (((_643 >> 31u) != 0u) ? (11u - _1021) : _1021);
                        uint _5040;
                        uint _5046;
                        uint _5052;
                        uint _5058;
                        uint _5064;
                        uint _5070;
                        uint _5076;
                        uint _5082;
                        bool _5162;
                        bool _5175;
                        if ((((3u >> _984) & 1u) != 0u) || ((((3u >> _1006) & 1u) != 0u) || (((3u >> _1028) & 1u) != 0u)))
                        {
                            _5040 = 4294967295u;
                            _5046 = 4294967295u;
                            _5052 = 0u;
                            _5058 = 4294967295u;
                            _5064 = 0u;
                            _5070 = 0u;
                            _5076 = 0u;
                            _5082 = 3212836864u;
                            _5162 = _5159;
                            _5175 = true;
                        }
                        else
                        {
                            uint _5039;
                            uint _5045;
                            uint _5051;
                            uint _5057;
                            uint _5063;
                            uint _5069;
                            uint _5075;
                            uint _5081;
                            bool _5161;
                            bool _5174;
                            if ((((516u >> _984) & 1u) != 0u) || ((((516u >> _1006) & 1u) != 0u) || (((516u >> _1028) & 1u) != 0u)))
                            {
                                _5039 = 4294967295u;
                                _5045 = 4294967295u;
                                _5051 = 0u;
                                _5057 = 4294967295u;
                                _5063 = 0u;
                                _5069 = 0u;
                                _5075 = 0u;
                                _5081 = 3212836864u;
                                _5161 = _5159;
                                _5174 = true;
                            }
                            else
                            {
                                float _1047 = mad(9.9999997473787516355514526367188e-05f, _627, _644);
                                uint _1049 = asuint(_1047);
                                float _1050 = mad(9.9999997473787516355514526367188e-05f, _637, _648);
                                uint _1051 = asuint(_1050);
                                float _1052 = mad(9.9999997473787516355514526367188e-05f, _642, _646);
                                uint _1053 = asuint(_1052);
                                uint _1054 = (0.0f <= asfloat(_848)) ? _848 : 1176256512u;
                                // site 1 (console E 0x708, X 0xea8): structure view 0, flags RAY_FLAG_FORCE_OPAQUE |
                                // RAY_FLAG_CULL_BACK_FACING_TRIANGLES, mask 0xc0, t min 0, t max v17 (_1054); origin v28,
                                // v29, v30 (_1049, _1051, _1053); direction v31, v32, v33 (_628, _638, _643).
                                float3 site1_origin = float3(_1047, _1050, _1052);
                                float3 site1_direction = float3(asfloat(_628), asfloat(_638), asfloat(_643));
                                float site1_tmax = asfloat(_1054);
                                bool site1_hit = false;
                                float site1_t = 0.0f;
                                bool site1_front = false;
                                float2 site1_bary = 0.0f.xx;
                                uint site1_geometry = 0u;
                                uint site1_instance_index = 0u;
                                uint site1_primitive = 0u;
                                if ((0.0f <= site1_tmax) && !any(isnan(site1_origin)) && !any(isnan(site1_direction)))
                                {
                                    RayDesc site1_ray = {site1_origin, 0.0f, site1_direction, site1_tmax};
                                    RayQuery<RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_CULL_BACK_FACING_TRIANGLES | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> site1_q;
                                    site1_q.TraceRayInline(scene0, 17u | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 192u, site1_ray);
                                    while (site1_q.Proceed())
                                    {
                                    }
                                    site1_hit = site1_q.CommittedStatus() == COMMITTED_TRIANGLE_HIT;
                                    if (site1_hit)
                                    {
                                        site1_t = site1_q.CommittedRayT();
                                        site1_front = site1_q.CommittedTriangleFrontFace();
                                        site1_bary = site1_q.CommittedTriangleBarycentrics();
                                        site1_geometry = site1_q.CommittedGeometryIndex();
                                        site1_instance_index = site1_q.CommittedInstanceIndex();
                                        site1_primitive = site1_q.CommittedPrimitiveIndex();
                                    }
                                }
                                // At X: v21 (triangle) and v22 (instance) 1 on a hit; v17 t, else its value at E; v18 the hit
                                // kind, v19 and v20 the barycentrics, else 0 (their values at E); v37 (the cap) 0.
                                uint _1140 = site1_hit ? 1u : 0u;
                                uint _1142 = site1_hit ? 1u : 0u;
                                uint _1132 = site1_hit ? asuint(site1_t) : _1054;
                                uint _1134 = site1_hit ? (site1_front ? 254u : 255u) : 0u;
                                uint _1136 = site1_hit ? asuint(site1_bary.x) : 0u;
                                uint _1138 = site1_hit ? asuint(site1_bary.y) : 0u;
                                uint _1493 = 0u;
                                bool _4921 = true;
                                bool _5160 = false;
                                uint _5038;
                                uint _5044;
                                uint _5050;
                                uint _5056;
                                uint _5062;
                                uint _5068;
                                uint _5074;
                                uint _5080;
                                bool _5173;
                                if (_4921)
                                {
                                    bool _3051 = 0u != _1140;
                                    bool _3052 = 4294967295u == _1493;
                                    uint _5037;
                                    uint _5043;
                                    uint _5049;
                                    uint _5055;
                                    uint _5061;
                                    uint _5067;
                                    uint _5073;
                                    uint _5079;
                                    if (_3051 ? false : (!_3052))
                                    {
                                        _5037 = 4294967295u;
                                        _5043 = 4294967295u;
                                        _5049 = 0u;
                                        _5055 = 4294967295u;
                                        _5061 = 0u;
                                        _5067 = 0u;
                                        _5073 = 0u;
                                        _5079 = 3212836864u;
                                    }
                                    else
                                    {
                                        bool _3056 = 0u != _1142;
                                        uint _3169;
                                        if (_3051 ? (_3056 ? _3052 : true) : true)
                                        {
                                            _3169 = _3052 ? 1023u : 0u;
                                        }
                                        else
                                        {
                                            // 0xf44 instance +60 (base 0), 0xf74 triangle +48, >> 8: the committed geometry index.
                                            _3169 = site1_geometry;
                                        }
                                        uint _5036;
                                        uint _5042;
                                        uint _5048;
                                        uint _5054;
                                        uint _5060;
                                        uint _5066;
                                        uint _5078;
                                        if (_3051 ? _3052 : (_3052 ? _3052 : true))
                                        {
                                            _5036 = _3169;
                                            _5042 = 4294967295u;
                                            _5048 = _1138;
                                            _5054 = 4294967295u;
                                            _5060 = 0u;
                                            _5066 = _1136;
                                            _5078 = 3212836864u;
                                        }
                                        else
                                        {
                                            // 0xfbc instance +112: the committed instance index.
                                            uint _3214 = site1_instance_index;
                                            uint _3329;
                                            if (_3051 ? (!_3056) : true)
                                            {
                                                _3329 = 4294967295u;
                                            }
                                            else
                                            {
                                                // 0xfe8 instance +60 (base 0), 0x1034 triangle +52 or +56: the committed primitive index.
                                                _3329 = site1_primitive;
                                            }
                                            precise float _3332 = 9.9999997473787516355514526367188e-05f + asfloat(_1132);
                                            bool _3334 = _3052 ? false : (254u == _1134);
                                            _5036 = _3169;
                                            _5042 = 65535u & asuint(asfloat(_3214));
                                            _5048 = _1138;
                                            _5054 = _3329;
                                            _5060 = uint(_3051 ? _3334 : (_3052 && _3334));
                                            _5066 = _1136;
                                            _5078 = asuint(_3332);
                                        }
                                        _5037 = _5036;
                                        _5043 = _5042;
                                        _5049 = _5048;
                                        _5055 = _5054;
                                        _5061 = _5060;
                                        _5067 = _5066;
                                        _5073 = 1u;
                                        _5079 = _5078;
                                    }
                                    _5038 = _5037;
                                    _5044 = _5043;
                                    _5050 = _5049;
                                    _5056 = _5055;
                                    _5062 = _5061;
                                    _5068 = _5067;
                                    _5074 = _5073;
                                    _5080 = _5079;
                                    _5173 = true;
                                }
                                else
                                {
                                    _5038 = _192;
                                    _5044 = _192;
                                    _5050 = _192;
                                    _5056 = _192;
                                    _5062 = _192;
                                    _5068 = _192;
                                    _5074 = _192;
                                    _5080 = _192;
                                    _5173 = false;
                                }
                                _5039 = _5038;
                                _5045 = _5044;
                                _5051 = _5050;
                                _5057 = _5056;
                                _5063 = _5062;
                                _5069 = _5068;
                                _5075 = _5074;
                                _5081 = _5080;
                                _5161 = _5160;
                                _5174 = _5173;
                            }
                            _5040 = _5039;
                            _5046 = _5045;
                            _5052 = _5051;
                            _5058 = _5057;
                            _5064 = _5063;
                            _5070 = _5069;
                            _5076 = _5075;
                            _5082 = _5081;
                            _5162 = _5161;
                            _5175 = _5174;
                        }
                        _5041 = _5040;
                        _5047 = _5046;
                        _5053 = _5052;
                        _5059 = _5058;
                        _5065 = _5064;
                        _5071 = _5070;
                        _5077 = _5076;
                        _5083 = _5082;
                        _5163 = _5162;
                        _5176 = _5175;
                    }
                    _3345 = _5041;
                    _3346 = _5047;
                    _3347 = _5053;
                    _3348 = _5059;
                    _3349 = _5065;
                    _3350 = _5071;
                    _3351 = _5077;
                    _3352 = _5083;
                    _5164 = _5163;
                    _4919 = _5176;
                }
                uint _4931;
                uint _4936;
                uint _4941;
                uint _4946;
                uint _4951;
                uint _4956;
                uint _4961;
                uint _4966;
                uint _4971;
                bool _5170;
                if (_4919)
                {
                    bool _3353 = 0u == _3351;
                    uint _3838;
                    uint _3839;
                    uint _3840;
                    uint _3841;
                    uint _3842;
                    uint _3843;
                    uint _3844;
                    uint _3845;
                    uint _3846;
                    uint _3847;
                    bool _4923;
                    bool _5166;
                    if (_3353)
                    {
                        uint _3358 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                        uint _3359 = min(_3358, NULL_SLOT);
                        uint _3368 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3358, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _3369 = 1200u + _3368;
                        uint _3377 = 1204u + _3368;
                        uint _3385 = 1208u + _3368;
                        uint _3393 = 1212u + _3368;
                        float _3400 = asfloat(heap_ByteAddressBuffer(_3359).Load<uint>((min(((_3393 < _3368) ? 1212u : _3393), 2147483584u) >> 2u) * 4 + 0));
                        uint _3401 = 1292u + _3368;
                        uint _3410 = asuint(mad(_3400, _464, asfloat(heap_ByteAddressBuffer(_3359).Load<uint>((min(((_3369 < _3368) ? 1200u : _3369), 2147483584u) >> 2u) * 4 + 0))));
                        uint _3414 = asuint(mad(_3400, _469, asfloat(heap_ByteAddressBuffer(_3359).Load<uint>((min(((_3377 < _3368) ? 1204u : _3377), 2147483584u) >> 2u) * 4 + 0))));
                        uint _3417;
                        uint _3419;
                        _3417 = 0u;
                        _3419 = asuint(mad(asfloat(heap_ByteAddressBuffer(_3359).Load<uint>((min(((_3401 < _3368) ? 1292u : _3401), 2147483584u) >> 2u) * 4 + 0)), _474, asfloat(heap_ByteAddressBuffer(_3359).Load<uint>((min(((_3385 < _3368) ? 1208u : _3385), 2147483584u) >> 2u) * 4 + 0))));
                        bool _4925;
                        bool _5165;
                        uint _3415 = 0u;
                        uint _3421 = _3414;
                        uint _3423 = _3410;
                        float _3425;
                        float _3428;
                        float _3431;
                        uint _3436;
                        bool _3439;
                        for (;;)
                        {
                            _3425 = asfloat(_3423);
                            bool _3427 = abs(_3425) > 1.0f;
                            _3428 = asfloat(_3421);
                            bool _3430 = abs(_3428) > 1.0f;
                            _3431 = asfloat(_3419);
                            bool _3433 = abs(_3431) > 1.0f;
                            _3436 = (_3427 || (_3430 || _3433)) ? 4294967295u : 0u;
                            _3439 = _3427 ? false : (_3430 ? false : (!_3433));
                            uint _3467;
                            if (_3439)
                            {
                                _3467 = 0u;
                            }
                            else
                            {
                                uint _3444 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                                uint _3445 = min(_3444, NULL_SLOT);
                                uint _3454 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3444, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3455 = 1836u + _3454;
                                _3467 = ((asuint(asfloat(heap_ByteAddressBuffer(_3445).Load<uint>((min(((_3455 < _3454) ? 1836u : _3455), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _3417) ? 4294967295u : 0u;
                            }
                            if (4294967295u == _3467)
                            {
                                uint _3418 = _3417 + 1u;
                                uint _4542 = _3418 << 4u;
                                uint _4543 = _4542 + 1200u;
                                uint _4544 = _4542 + 1292u;
                                uint _4549 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                                uint _4550 = min(_4549, NULL_SLOT);
                                uint _4559 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4549, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _4560 = _4543 + _4559;
                                uint _4568 = _4543 + 4u;
                                uint _4569 = _4568 + _4559;
                                uint _4577 = _4543 + 8u;
                                uint _4578 = _4577 + _4559;
                                uint _4586 = _4543 + 12u;
                                uint _4587 = _4586 + _4559;
                                float _4594 = asfloat(heap_ByteAddressBuffer(_4550).Load<uint>((min(((_4587 < _4559) ? _4586 : _4587), 2147483584u) >> 2u) * 4 + 0));
                                uint _4595 = _4544 + _4559;
                                uint _3416 = _3415 + 1u;
                                if (_3416 < 4096u)
                                {
                                    _3415 = _3416;
                                    _3417 = _3418;
                                    _3419 = asuint(mad(asfloat(heap_ByteAddressBuffer(_4550).Load<uint>((min(((_4595 < _4559) ? _4544 : _4595), 2147483584u) >> 2u) * 4 + 0)), _474, asfloat(heap_ByteAddressBuffer(_4550).Load<uint>((min(((_4578 < _4559) ? _4577 : _4578), 2147483584u) >> 2u) * 4 + 0))));
                                    _3421 = asuint(mad(_4594, _469, asfloat(heap_ByteAddressBuffer(_4550).Load<uint>((min(((_4569 < _4559) ? _4568 : _4569), 2147483584u) >> 2u) * 4 + 0))));
                                    _3423 = asuint(mad(_4594, _464, asfloat(heap_ByteAddressBuffer(_4550).Load<uint>((min(((_4560 < _4559) ? _4543 : _4560), 2147483584u) >> 2u) * 4 + 0))));
                                    continue;
                                }
                                else
                                {
                                    _5165 = true;
                                    _4925 = false;
                                    break;
                                }
                            }
                            else
                            {
                                _5165 = false;
                                _4925 = true;
                                break;
                            }
                        }
                        uint _4991;
                        uint _4994;
                        uint _4997;
                        uint _5000;
                        uint _5003;
                        uint _5006;
                        uint _5009;
                        uint _5012;
                        uint _5015;
                        uint _5018;
                        bool _5179;
                        if (_4925)
                        {
                            uint _4990;
                            uint _4993;
                            uint _4996;
                            uint _4999;
                            uint _5002;
                            uint _5005;
                            uint _5008;
                            uint _5011;
                            uint _5014;
                            if (4294967295u == _3436)
                            {
                                _4990 = _638;
                                _4993 = _628;
                                _4996 = _643;
                                _4999 = _465;
                                _5002 = _475;
                                _5005 = _470;
                                _5008 = _3417;
                                _5011 = _3436;
                                _5014 = _3419;
                            }
                            else
                            {
                                uint _3474 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                                uint _3475 = min(_3474, NULL_SLOT);
                                uint _3484 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3474, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3485 = 1032u + _3484;
                                uint _3493 = asuint(asfloat(heap_ByteAddressBuffer(_3475).Load<uint>((min(((_3485 < _3484) ? 1032u : _3485), 2147483584u) >> 2u) * 4 + 0)));
                                uint _3494 = 1036u + _3484;
                                uint _3503 = asuint(asfloat(heap_ByteAddressBuffer(_3475).Load<uint>((min(((_3494 < _3484) ? 1036u : _3494), 2147483584u) >> 2u) * 4 + 0)));
                                float _3504 = mad(_3431, 0.5f, 0.5f);
                                float _3505 = mad(_3425, 0.5f, 0.5f);
                                float _3506 = float(_3503);
                                float _3507 = float(_3493);
                                float _3508 = mad(_3506, _3504, -0.5f);
                                uint _3510 = asuint(_3508);
                                precise float _3511 = _3506 * _3504;
                                float _3515 = ((_3506 == 0.0f) || (_3504 == 0.0f)) ? 0.0f : _3511;
                                float _3516 = mad(_3428, 0.5f, 0.5f);
                                uint _3518 = uint(int(_3508));
                                precise float _3520 = _3507 * _3516;
                                bool _3521 = _3507 == 0.0f;
                                float _3524 = (_3521 || (_3516 == 0.0f)) ? 0.0f : _3520;
                                uint _3525 = uint(int(mad(_3507, _3505, -0.5f)));
                                precise float _3526 = _3507 * _3505;
                                float _3529 = (_3521 || (_3505 == 0.0f)) ? 0.0f : _3526;
                                uint _3530 = uint(int(mad(_3507, _3516, -0.5f)));
                                uint _3739;
                                uint _3536;
                                uint _3538;
                                uint _3540;
                                uint _3542;
                                uint _3544;
                                uint _3531 = 0u;
                                uint _3533 = 0u;
                                uint _3535 = 4294967295u;
                                uint _3537 = 4294967295u;
                                uint _3539 = 4294967295u;
                                uint _3541 = _3510;
                                uint _3543 = 0u;
                                bool _3546;
                                uint _3547;
                                bool _3548;
                                bool _3549;
                                bool _3551;
                                for (;;)
                                {
                                    _3546 = _3493 <= _3530;
                                    _3547 = (_3533 >> 2u) + _3525;
                                    _3548 = _3503 <= _3518;
                                    _3549 = _3493 <= _3547;
                                    _3551 = _3546 || (_3548 || _3549);
                                    uint _3607;
                                    uint _3608;
                                    uint _3609;
                                    uint _3610;
                                    if (_3551)
                                    {
                                        _3607 = _3535;
                                        _3608 = _3537;
                                        _3609 = _3539;
                                        _3610 = _3543;
                                    }
                                    else
                                    {
                                        uint _5032;
                                        uint _5033;
                                        uint _5034;
                                        uint _5035;
                                        if (int(4294967295u) < int((_3518 | _3547) | _3530))
                                        {
                                            precise float _3556 = 0.5f - _3524;
                                            precise float _3558 = 0.5f - _3529;
                                            precise float _3559 = 0.5f - _3515;
                                            precise float _3560 = _3556 + float(int(_3530));
                                            precise float _3562 = _3558 + float(int(_3547));
                                            precise float _3563 = _3560 * _3560;
                                            bool _3564 = _3560 == 0.0f;
                                            precise float _3566 = _3559 + float(int(_3518));
                                            float _3569 = rsqrt(mad(_3566, _3566, mad(_3562, _3562, _3564 ? 0.0f : _3563)));
                                            precise float _3570 = _3569 * _3560;
                                            bool _3571 = _3569 == 0.0f;
                                            float _3573 = (_3571 || _3564) ? 0.0f : _3570;
                                            precise float _3574 = _3569 * _3562;
                                            precise float _3578 = _3569 * _3566;
                                            precise float _3582 = (-0.0f) - _637;
                                            precise float _3583 = _3582 * _3573;
                                            precise float _3588 = (-0.0f) - _627;
                                            precise float _3590 = (-0.0f) - _642;
                                            float _3592 = clamp(mad((_3571 || (_3566 == 0.0f)) ? 0.0f : _3578, _3590, mad(_3588, (_3571 || (_3562 == 0.0f)) ? 0.0f : _3574, ((_3582 == 0.0f) || (_3573 == 0.0f)) ? 0.0f : _3583)), 0.0f, 1.0f);
                                            uint _3593 = asuint(_3592);
                                            float _3594 = asfloat(_3543);
                                            bool _3595 = _3592 > _3594;
                                            _5032 = _3595 ? _3530 : _3535;
                                            _5033 = _3595 ? _3518 : _3537;
                                            _5034 = _3595 ? _3547 : _3539;
                                            _5035 = asuint((((_3593 | _3543) & 2147483647u) == 0u) ? asfloat(_3593 & _3543) : max(_3592, _3594));
                                        }
                                        else
                                        {
                                            _5032 = _3535;
                                            _5033 = _3537;
                                            _5034 = _3539;
                                            _5035 = _3543;
                                        }
                                        _3607 = _5032;
                                        _3608 = _5033;
                                        _3609 = _5034;
                                        _3610 = _5035;
                                    }
                                    uint _3611 = 1u + _3518;
                                    bool _3612 = _3503 <= _3611;
                                    uint _3671;
                                    uint _3672;
                                    uint _3673;
                                    uint _3674;
                                    if (_3546 || (_3549 || _3612))
                                    {
                                        _3671 = _3607;
                                        _3672 = _3608;
                                        _3673 = _3609;
                                        _3542 = _3541;
                                        _3674 = _3610;
                                    }
                                    else
                                    {
                                        uint _5027;
                                        uint _5028;
                                        uint _5029;
                                        uint _5030;
                                        uint _5031;
                                        if (int(4294967295u) < int((_3611 | _3547) | _3530))
                                        {
                                            precise float _3619 = 0.5f - _3524;
                                            precise float _3621 = 0.5f - _3529;
                                            precise float _3622 = 0.5f - _3515;
                                            precise float _3623 = _3619 + float(int(_3530));
                                            precise float _3625 = _3621 + float(int(_3547));
                                            precise float _3626 = _3623 * _3623;
                                            bool _3627 = _3623 == 0.0f;
                                            precise float _3629 = _3622 + float(int(_3611));
                                            float _3632 = rsqrt(mad(_3629, _3629, mad(_3625, _3625, _3627 ? 0.0f : _3626)));
                                            precise float _3633 = _3632 * _3623;
                                            bool _3634 = _3632 == 0.0f;
                                            float _3636 = (_3634 || _3627) ? 0.0f : _3633;
                                            precise float _3637 = _3632 * _3625;
                                            float _3640 = (_3634 || (_3625 == 0.0f)) ? 0.0f : _3637;
                                            precise float _3642 = _3632 * _3629;
                                            precise float _3646 = (-0.0f) - _637;
                                            precise float _3647 = _3646 * _3636;
                                            precise float _3652 = (-0.0f) - _627;
                                            precise float _3654 = (-0.0f) - _642;
                                            float _3656 = clamp(mad((_3634 || (_3629 == 0.0f)) ? 0.0f : _3642, _3654, mad(_3652, _3640, ((_3646 == 0.0f) || (_3636 == 0.0f)) ? 0.0f : _3647)), 0.0f, 1.0f);
                                            uint _3657 = asuint(_3656);
                                            float _3658 = asfloat(_3610);
                                            bool _3659 = _3656 > _3658;
                                            _5027 = _3659 ? _3530 : _3607;
                                            _5028 = _3659 ? _3611 : _3608;
                                            _5029 = _3659 ? _3547 : _3609;
                                            _5030 = asuint(_3640);
                                            _5031 = asuint((((_3657 | _3610) & 2147483647u) == 0u) ? asfloat(_3657 & _3610) : max(_3656, _3658));
                                        }
                                        else
                                        {
                                            _5027 = _3607;
                                            _5028 = _3608;
                                            _5029 = _3609;
                                            _5030 = _3541;
                                            _5031 = _3610;
                                        }
                                        _3671 = _5027;
                                        _3672 = _5028;
                                        _3673 = _5029;
                                        _3542 = _5030;
                                        _3674 = _5031;
                                    }
                                    uint _3675 = 1u + _3530;
                                    bool _3677 = _3493 <= _3675;
                                    uint _3735;
                                    uint _3736;
                                    uint _3737;
                                    uint _3738;
                                    if (_3548 || (_3549 || _3677))
                                    {
                                        _3735 = _3671;
                                        _3736 = _3672;
                                        _3737 = _3673;
                                        _3738 = _3674;
                                    }
                                    else
                                    {
                                        uint _5023;
                                        uint _5024;
                                        uint _5025;
                                        uint _5026;
                                        if (int(4294967295u) < int((_3518 | _3547) | _3675))
                                        {
                                            precise float _3684 = 0.5f - _3524;
                                            precise float _3686 = 0.5f - _3529;
                                            precise float _3687 = 0.5f - _3515;
                                            precise float _3688 = _3684 + float(int(_3675));
                                            precise float _3690 = _3686 + float(int(_3547));
                                            precise float _3691 = _3688 * _3688;
                                            bool _3692 = _3688 == 0.0f;
                                            precise float _3694 = _3687 + float(int(_3518));
                                            float _3697 = rsqrt(mad(_3694, _3694, mad(_3690, _3690, _3692 ? 0.0f : _3691)));
                                            precise float _3698 = _3697 * _3688;
                                            bool _3699 = _3697 == 0.0f;
                                            float _3701 = (_3699 || _3692) ? 0.0f : _3698;
                                            precise float _3702 = _3697 * _3690;
                                            precise float _3706 = _3697 * _3694;
                                            precise float _3710 = (-0.0f) - _637;
                                            precise float _3711 = _3710 * _3701;
                                            precise float _3716 = (-0.0f) - _627;
                                            precise float _3718 = (-0.0f) - _642;
                                            float _3720 = clamp(mad((_3699 || (_3694 == 0.0f)) ? 0.0f : _3706, _3718, mad(_3716, (_3699 || (_3690 == 0.0f)) ? 0.0f : _3702, ((_3710 == 0.0f) || (_3701 == 0.0f)) ? 0.0f : _3711)), 0.0f, 1.0f);
                                            uint _3721 = asuint(_3720);
                                            float _3722 = asfloat(_3674);
                                            bool _3723 = _3720 > _3722;
                                            _5023 = _3723 ? _3675 : _3671;
                                            _5024 = _3723 ? _3518 : _3672;
                                            _5025 = _3723 ? _3547 : _3673;
                                            _5026 = asuint((((_3721 | _3674) & 2147483647u) == 0u) ? asfloat(_3721 & _3674) : max(_3720, _3722));
                                        }
                                        else
                                        {
                                            _5023 = _3671;
                                            _5024 = _3672;
                                            _5025 = _3673;
                                            _5026 = _3674;
                                        }
                                        _3735 = _5023;
                                        _3736 = _5024;
                                        _3737 = _5025;
                                        _3738 = _5026;
                                    }
                                    _3739 = (_3533 + 1u) + 1u;
                                    if (_3549 || (_3612 || _3677))
                                    {
                                        _3536 = _3735;
                                        _3538 = _3736;
                                        _3540 = _3737;
                                        _3544 = _3738;
                                    }
                                    else
                                    {
                                        uint _5019;
                                        uint _5020;
                                        uint _5021;
                                        uint _5022;
                                        if (int(4294967295u) < int((_3611 | _3547) | _3675))
                                        {
                                            precise float _3746 = 0.5f - _3524;
                                            precise float _3748 = 0.5f - _3529;
                                            precise float _3749 = 0.5f - _3515;
                                            precise float _3750 = _3746 + float(int(_3675));
                                            precise float _3752 = _3748 + float(int(_3547));
                                            precise float _3753 = _3750 * _3750;
                                            bool _3754 = _3750 == 0.0f;
                                            precise float _3756 = _3749 + float(int(_3611));
                                            float _3759 = rsqrt(mad(_3756, _3756, mad(_3752, _3752, _3754 ? 0.0f : _3753)));
                                            precise float _3760 = _3759 * _3750;
                                            bool _3761 = _3759 == 0.0f;
                                            float _3763 = (_3761 || _3754) ? 0.0f : _3760;
                                            precise float _3764 = _3759 * _3752;
                                            precise float _3768 = _3759 * _3756;
                                            precise float _3772 = (-0.0f) - _637;
                                            precise float _3773 = _3772 * _3763;
                                            precise float _3778 = (-0.0f) - _627;
                                            precise float _3780 = (-0.0f) - _642;
                                            float _3782 = clamp(mad((_3761 || (_3756 == 0.0f)) ? 0.0f : _3768, _3780, mad(_3778, (_3761 || (_3752 == 0.0f)) ? 0.0f : _3764, ((_3772 == 0.0f) || (_3763 == 0.0f)) ? 0.0f : _3773)), 0.0f, 1.0f);
                                            uint _3783 = asuint(_3782);
                                            float _3784 = asfloat(_3738);
                                            bool _3785 = _3782 > _3784;
                                            _5019 = _3785 ? _3675 : _3735;
                                            _5020 = _3785 ? _3611 : _3736;
                                            _5021 = _3785 ? _3547 : _3737;
                                            _5022 = asuint((((_3783 | _3738) & 2147483647u) == 0u) ? asfloat(_3783 & _3738) : max(_3782, _3784));
                                        }
                                        else
                                        {
                                            _5019 = _3735;
                                            _5020 = _3736;
                                            _5021 = _3737;
                                            _5022 = _3738;
                                        }
                                        _3536 = _5019;
                                        _3538 = _5020;
                                        _3540 = _5021;
                                        _3544 = _5022;
                                    }
                                    uint _3534 = (_3739 + 1u) + 1u;
                                    uint _3532 = _3531 + 1u;
                                    if ((_3534 == 8u) || (_3532 >= 4096u))
                                    {
                                        break;
                                    }
                                    else
                                    {
                                        _3531 = _3532;
                                        _3533 = _3534;
                                        _3535 = _3536;
                                        _3537 = _3538;
                                        _3539 = _3540;
                                        _3541 = _3542;
                                        _3543 = _3544;
                                        continue;
                                    }
                                }
                                uint _4989;
                                uint _4992;
                                uint _4995;
                                uint _4998;
                                uint _5001;
                                uint _5004;
                                uint _5007;
                                uint _5010;
                                uint _5013;
                                if (4294967295u != _3540)
                                {
                                    uint _3826 = ((_3538 + (((_3493 * uint(float(_3417))) * _3493) * _3503)) + (_3503 * _3536)) + ((_3503 * _3540) * _3493);
                                    heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_135 + 3776u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min(_3826, 134217727u)] = _874.xxxx;
                                    _4989 = _875;
                                    _4992 = _875;
                                    _4995 = _875;
                                    _4998 = _875;
                                    _5001 = _3826;
                                    _5004 = _3540;
                                    _5007 = _3417;
                                    _5010 = _3547;
                                    _5013 = _3542;
                                }
                                else
                                {
                                    _4989 = _638;
                                    _4992 = _628;
                                    _4995 = _643;
                                    _4998 = _3536;
                                    _5001 = _3538;
                                    _5004 = _3540;
                                    _5007 = _3417;
                                    _5010 = _3547;
                                    _5013 = _3542;
                                }
                                _4990 = _4989;
                                _4993 = _4992;
                                _4996 = _4995;
                                _4999 = _4998;
                                _5002 = _5001;
                                _5005 = _5004;
                                _5008 = _5007;
                                _5011 = _5010;
                                _5014 = _5013;
                            }
                            _4991 = _4990;
                            _4994 = _4993;
                            _4997 = _4996;
                            _5000 = _4999;
                            _5003 = _5002;
                            _5006 = _5005;
                            _5009 = _5008;
                            _5012 = _5011;
                            _5015 = _5014;
                            _5018 = 0u;
                            _5179 = true;
                        }
                        else
                        {
                            _4991 = _192;
                            _4994 = _192;
                            _4997 = _192;
                            _5000 = _192;
                            _5003 = _192;
                            _5006 = _192;
                            _5009 = _192;
                            _5012 = _192;
                            _5015 = _192;
                            _5018 = _192;
                            _5179 = false;
                        }
                        _3838 = _4991;
                        _3839 = _4994;
                        _3840 = _4997;
                        _3841 = _5000;
                        _3842 = _5003;
                        _3843 = _5006;
                        _3844 = _5009;
                        _3845 = _5012;
                        _3846 = _5015;
                        _3847 = _5018;
                        _5166 = _5165;
                        _4923 = _5179;
                    }
                    else
                    {
                        _3838 = _638;
                        _3839 = _628;
                        _3840 = _643;
                        _3841 = _465;
                        _3842 = _475;
                        _3843 = _470;
                        _3844 = _649;
                        _3845 = _645;
                        _3846 = _647;
                        _3847 = _3351;
                        _5166 = _5164;
                        _4923 = true;
                    }
                    uint _4930;
                    uint _4935;
                    uint _4940;
                    uint _4945;
                    uint _4950;
                    uint _4955;
                    uint _4960;
                    uint _4965;
                    uint _4970;
                    bool _5169;
                    if (_4923)
                    {
                        uint _4929;
                        uint _4934;
                        uint _4939;
                        uint _4944;
                        uint _4949;
                        uint _4954;
                        uint _4959;
                        uint _4964;
                        uint _4969;
                        bool _5168;
                        if (_3353)
                        {
                            _4929 = _3842;
                            _4934 = _3345;
                            _4939 = _3346;
                            _4944 = _3347;
                            _4949 = _3348;
                            _4954 = _3349;
                            _4959 = _3350;
                            _4964 = _3847;
                            _4969 = _3352;
                            _5168 = _5166;
                        }
                        else
                        {
                            uint _3852 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                            uint _3853 = min(_3852, NULL_SLOT);
                            uint _3862 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3852, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _3863 = 1588u + _3862;
                            uint _3872 = 1592u + _3862;
                            uint _3881 = 1596u + _3862;
                            uint _3890 = 1600u + _3862;
                            float _3898 = asfloat(heap_ByteAddressBuffer(_3853).Load<uint>((min(((_3890 < _3862) ? 1600u : _3890), 2147483584u) >> 2u) * 4 + 0));
                            uint _3899 = 1680u + _3862;
                            float _3908 = asfloat(_3352);
                            float _3909 = asfloat(_3839);
                            float _3911 = mad(_3908, _3909, asfloat(_3845));
                            float _3912 = asfloat(_3838);
                            float _3914 = mad(_3908, _3912, asfloat(_3844));
                            float _3915 = asfloat(_3840);
                            float _3917 = mad(_3908, _3915, asfloat(_3846));
                            float _3918 = mad(-0.25f, _3909, _3911);
                            float _3920 = mad(-0.25f, _3912, _3914);
                            float _3921 = mad(-0.25f, _3915, _3917);
                            uint _3923 = asuint(mad(_3898, _3920, asfloat(heap_ByteAddressBuffer(_3853).Load<uint>((min(((_3872 < _3862) ? 1592u : _3872), 2147483584u) >> 2u) * 4 + 0))));
                            uint _3925 = asuint(mad(asfloat(heap_ByteAddressBuffer(_3853).Load<uint>((min(((_3899 < _3862) ? 1680u : _3899), 2147483584u) >> 2u) * 4 + 0)), _3921, asfloat(heap_ByteAddressBuffer(_3853).Load<uint>((min(((_3881 < _3862) ? 1596u : _3881), 2147483584u) >> 2u) * 4 + 0))));
                            uint _3927 = asuint(mad(_3898, _3918, asfloat(heap_ByteAddressBuffer(_3853).Load<uint>((min(((_3863 < _3862) ? 1588u : _3863), 2147483584u) >> 2u) * 4 + 0))));
                            uint _3930;
                            _3930 = 0u;
                            bool _4927;
                            bool _5167;
                            uint _3928 = 0u;
                            uint _3932 = _3925;
                            uint _3934 = _3923;
                            uint _3936 = _3927;
                            float _3938;
                            float _3941;
                            float _3944;
                            uint _3947;
                            uint _3948;
                            uint _3949;
                            bool _3952;
                            for (;;)
                            {
                                _3938 = asfloat(_3936);
                                _3941 = asfloat(_3934);
                                _3944 = asfloat(_3932);
                                _3947 = 2147483647u & _3936;
                                _3948 = 2147483647u & _3934;
                                _3949 = 2147483647u & _3932;
                                _3952 = (abs(_3938) >= 1.0f) ? false : ((abs(_3941) >= 1.0f) ? false : (!(abs(_3944) >= 1.0f)));
                                uint _3981;
                                if (_3952)
                                {
                                    _3981 = 0u;
                                }
                                else
                                {
                                    uint _3957 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                                    uint _3958 = min(_3957, NULL_SLOT);
                                    uint _3967 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3957, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _3968 = 1840u + _3967;
                                    _3981 = ((asuint(asfloat(heap_ByteAddressBuffer(_3958).Load<uint>((min(((_3968 < _3967) ? 1840u : _3968), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _3930) ? 4294967295u : 0u;
                                }
                                if (4294967295u == _3981)
                                {
                                    uint _3931 = _3930 + 1u;
                                    uint _4358 = _3931 << 4u;
                                    uint _4359 = _4358 + 1588u;
                                    uint _4360 = _4358 + 1680u;
                                    uint _4365 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                                    uint _4366 = min(_4365, NULL_SLOT);
                                    uint _4375 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4365, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _4376 = _4359 + _4375;
                                    uint _4384 = _4359 + 4u;
                                    uint _4385 = _4384 + _4375;
                                    uint _4393 = _4359 + 8u;
                                    uint _4394 = _4393 + _4375;
                                    uint _4402 = _4359 + 12u;
                                    uint _4403 = _4402 + _4375;
                                    float _4410 = asfloat(heap_ByteAddressBuffer(_4366).Load<uint>((min(((_4403 < _4375) ? _4402 : _4403), 2147483584u) >> 2u) * 4 + 0));
                                    uint _4411 = _4360 + _4375;
                                    uint _3929 = _3928 + 1u;
                                    if (_3929 < 4096u)
                                    {
                                        _3928 = _3929;
                                        _3930 = _3931;
                                        _3932 = asuint(mad(asfloat(heap_ByteAddressBuffer(_4366).Load<uint>((min(((_4411 < _4375) ? _4360 : _4411), 2147483584u) >> 2u) * 4 + 0)), _3921, asfloat(heap_ByteAddressBuffer(_4366).Load<uint>((min(((_4394 < _4375) ? _4393 : _4394), 2147483584u) >> 2u) * 4 + 0))));
                                        _3934 = asuint(mad(_4410, _3920, asfloat(heap_ByteAddressBuffer(_4366).Load<uint>((min(((_4385 < _4375) ? _4384 : _4385), 2147483584u) >> 2u) * 4 + 0))));
                                        _3936 = asuint(mad(_4410, _3918, asfloat(heap_ByteAddressBuffer(_4366).Load<uint>((min(((_4376 < _4375) ? _4359 : _4376), 2147483584u) >> 2u) * 4 + 0))));
                                        continue;
                                    }
                                    else
                                    {
                                        _5167 = true;
                                        _4927 = false;
                                        break;
                                    }
                                }
                                else
                                {
                                    _5167 = false;
                                    _4927 = true;
                                    break;
                                }
                            }
                            uint _4928;
                            uint _4933;
                            uint _4938;
                            uint _4943;
                            uint _4948;
                            uint _4953;
                            uint _4958;
                            uint _4963;
                            uint _4968;
                            if (_4927)
                            {
                                if (!((1.0f < asfloat(_3947)) || ((1.0f < asfloat(_3948)) || (1.0f < asfloat(_3949)))))
                                {
                                    uint _3995 = asuint(asfloat(table_lists.Load<uint>((_528 >> 2u) * 4 + 0)));
                                    uint _3996 = min(_3995, NULL_SLOT);
                                    uint _4005 = asuint(asfloat(view_shifts.Load<uint>((min((min(_3995, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _4006 = 1420u + _4005;
                                    uint _4015 = asuint(asfloat(heap_ByteAddressBuffer(_3996).Load<uint>((min(((_4006 < _4005) ? 1420u : _4006), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _4016 = 1424u + _4005;
                                    uint _4025 = asuint(asfloat(heap_ByteAddressBuffer(_3996).Load<uint>((min(((_4016 < _4005) ? 1424u : _4016), 2147483584u) >> 2u) * 4 + 0)));
                                    float _4026 = mad(_3944, 0.5f, 0.5f);
                                    float _4027 = mad(_3938, 0.5f, 0.5f);
                                    float _4028 = float(_4025);
                                    float _4029 = float(_4015);
                                    precise float _4031 = _4028 * _4026;
                                    float _4035 = ((_4028 == 0.0f) || (_4026 == 0.0f)) ? 0.0f : _4031;
                                    float _4036 = mad(_3941, 0.5f, 0.5f);
                                    uint _4038 = uint(int(mad(_4028, _4026, -0.5f)));
                                    precise float _4040 = _4029 * _4036;
                                    bool _4041 = _4029 == 0.0f;
                                    float _4044 = (_4041 || (_4036 == 0.0f)) ? 0.0f : _4040;
                                    uint _4045 = uint(int(mad(_4029, _4027, -0.5f)));
                                    precise float _4046 = _4029 * _4027;
                                    float _4049 = (_4041 || (_4027 == 0.0f)) ? 0.0f : _4046;
                                    uint _4050 = uint(int(mad(_4029, _4036, -0.5f)));
                                    uint _4256;
                                    uint _4056;
                                    uint _4058;
                                    uint _4060;
                                    uint _4062;
                                    uint _4051 = 0u;
                                    uint _4053 = 0u;
                                    uint _4055 = 4294967295u;
                                    uint _4057 = 4294967295u;
                                    uint _4059 = 0u;
                                    uint _4061 = 4294967295u;
                                    bool _4064;
                                    uint _4065;
                                    bool _4066;
                                    bool _4067;
                                    bool _4069;
                                    for (;;)
                                    {
                                        _4064 = _4015 <= _4050;
                                        _4065 = (_4053 >> 2u) + _4045;
                                        _4066 = _4025 <= _4038;
                                        _4067 = _4015 <= _4065;
                                        _4069 = _4064 || (_4066 || _4067);
                                        uint _4125;
                                        uint _4126;
                                        uint _4127;
                                        uint _4128;
                                        if (_4069)
                                        {
                                            _4125 = _4055;
                                            _4126 = _4057;
                                            _4127 = _4059;
                                            _4128 = _4061;
                                        }
                                        else
                                        {
                                            uint _4985;
                                            uint _4986;
                                            uint _4987;
                                            uint _4988;
                                            if (int(4294967295u) < int((_4038 | _4065) | _4050))
                                            {
                                                precise float _4074 = 0.5f - _4044;
                                                precise float _4076 = 0.5f - _4049;
                                                precise float _4077 = 0.5f - _4035;
                                                precise float _4078 = _4074 + float(int(_4050));
                                                precise float _4080 = _4076 + float(int(_4065));
                                                precise float _4081 = _4078 * _4078;
                                                bool _4082 = _4078 == 0.0f;
                                                precise float _4084 = _4077 + float(int(_4038));
                                                float _4087 = rsqrt(mad(_4084, _4084, mad(_4080, _4080, _4082 ? 0.0f : _4081)));
                                                precise float _4088 = _4087 * _4078;
                                                bool _4089 = _4087 == 0.0f;
                                                float _4091 = (_4089 || _4082) ? 0.0f : _4088;
                                                precise float _4092 = _4087 * _4080;
                                                precise float _4096 = _4087 * _4084;
                                                precise float _4100 = (-0.0f) - _3912;
                                                precise float _4101 = _4100 * _4091;
                                                precise float _4106 = (-0.0f) - _3909;
                                                precise float _4108 = (-0.0f) - _3915;
                                                float _4110 = clamp(mad((_4089 || (_4084 == 0.0f)) ? 0.0f : _4096, _4108, mad(_4106, (_4089 || (_4080 == 0.0f)) ? 0.0f : _4092, ((_4100 == 0.0f) || (_4091 == 0.0f)) ? 0.0f : _4101)), 0.0f, 1.0f);
                                                uint _4111 = asuint(_4110);
                                                float _4112 = asfloat(_4059);
                                                bool _4113 = _4110 > _4112;
                                                _4985 = _4113 ? _4050 : _4055;
                                                _4986 = _4113 ? _4065 : _4057;
                                                _4987 = asuint((((_4111 | _4059) & 2147483647u) == 0u) ? asfloat(_4111 & _4059) : max(_4110, _4112));
                                                _4988 = _4113 ? _4038 : _4061;
                                            }
                                            else
                                            {
                                                _4985 = _4055;
                                                _4986 = _4057;
                                                _4987 = _4059;
                                                _4988 = _4061;
                                            }
                                            _4125 = _4985;
                                            _4126 = _4986;
                                            _4127 = _4987;
                                            _4128 = _4988;
                                        }
                                        uint _4129 = 1u + _4038;
                                        bool _4130 = _4025 <= _4129;
                                        uint _4188;
                                        uint _4189;
                                        uint _4190;
                                        uint _4191;
                                        if (_4064 || (_4067 || _4130))
                                        {
                                            _4188 = _4125;
                                            _4189 = _4126;
                                            _4190 = _4127;
                                            _4191 = _4128;
                                        }
                                        else
                                        {
                                            uint _4981;
                                            uint _4982;
                                            uint _4983;
                                            uint _4984;
                                            if (int(4294967295u) < int((_4129 | _4065) | _4050))
                                            {
                                                precise float _4137 = 0.5f - _4044;
                                                precise float _4139 = 0.5f - _4049;
                                                precise float _4140 = 0.5f - _4035;
                                                precise float _4141 = _4137 + float(int(_4050));
                                                precise float _4143 = _4139 + float(int(_4065));
                                                precise float _4144 = _4141 * _4141;
                                                bool _4145 = _4141 == 0.0f;
                                                precise float _4147 = _4140 + float(int(_4129));
                                                float _4150 = rsqrt(mad(_4147, _4147, mad(_4143, _4143, _4145 ? 0.0f : _4144)));
                                                precise float _4151 = _4150 * _4141;
                                                bool _4152 = _4150 == 0.0f;
                                                float _4154 = (_4152 || _4145) ? 0.0f : _4151;
                                                precise float _4155 = _4150 * _4143;
                                                precise float _4159 = _4150 * _4147;
                                                precise float _4163 = (-0.0f) - _3912;
                                                precise float _4164 = _4163 * _4154;
                                                precise float _4169 = (-0.0f) - _3909;
                                                precise float _4171 = (-0.0f) - _3915;
                                                float _4173 = clamp(mad((_4152 || (_4147 == 0.0f)) ? 0.0f : _4159, _4171, mad(_4169, (_4152 || (_4143 == 0.0f)) ? 0.0f : _4155, ((_4163 == 0.0f) || (_4154 == 0.0f)) ? 0.0f : _4164)), 0.0f, 1.0f);
                                                uint _4174 = asuint(_4173);
                                                float _4175 = asfloat(_4127);
                                                bool _4176 = _4173 > _4175;
                                                _4981 = _4176 ? _4050 : _4125;
                                                _4982 = _4176 ? _4065 : _4126;
                                                _4983 = asuint((((_4174 | _4127) & 2147483647u) == 0u) ? asfloat(_4174 & _4127) : max(_4173, _4175));
                                                _4984 = _4176 ? _4129 : _4128;
                                            }
                                            else
                                            {
                                                _4981 = _4125;
                                                _4982 = _4126;
                                                _4983 = _4127;
                                                _4984 = _4128;
                                            }
                                            _4188 = _4981;
                                            _4189 = _4982;
                                            _4190 = _4983;
                                            _4191 = _4984;
                                        }
                                        uint _4192 = 1u + _4050;
                                        bool _4194 = _4015 <= _4192;
                                        uint _4252;
                                        uint _4253;
                                        uint _4254;
                                        uint _4255;
                                        if (_4066 || (_4067 || _4194))
                                        {
                                            _4252 = _4188;
                                            _4253 = _4189;
                                            _4254 = _4190;
                                            _4255 = _4191;
                                        }
                                        else
                                        {
                                            uint _4977;
                                            uint _4978;
                                            uint _4979;
                                            uint _4980;
                                            if (int(4294967295u) < int((_4038 | _4065) | _4192))
                                            {
                                                precise float _4201 = 0.5f - _4044;
                                                precise float _4203 = 0.5f - _4049;
                                                precise float _4204 = 0.5f - _4035;
                                                precise float _4205 = _4201 + float(int(_4192));
                                                precise float _4207 = _4203 + float(int(_4065));
                                                precise float _4208 = _4205 * _4205;
                                                bool _4209 = _4205 == 0.0f;
                                                precise float _4211 = _4204 + float(int(_4038));
                                                float _4214 = rsqrt(mad(_4211, _4211, mad(_4207, _4207, _4209 ? 0.0f : _4208)));
                                                precise float _4215 = _4214 * _4205;
                                                bool _4216 = _4214 == 0.0f;
                                                float _4218 = (_4216 || _4209) ? 0.0f : _4215;
                                                precise float _4219 = _4214 * _4207;
                                                precise float _4223 = _4214 * _4211;
                                                precise float _4227 = (-0.0f) - _3912;
                                                precise float _4228 = _4227 * _4218;
                                                precise float _4233 = (-0.0f) - _3909;
                                                precise float _4235 = (-0.0f) - _3915;
                                                float _4237 = clamp(mad((_4216 || (_4211 == 0.0f)) ? 0.0f : _4223, _4235, mad(_4233, (_4216 || (_4207 == 0.0f)) ? 0.0f : _4219, ((_4227 == 0.0f) || (_4218 == 0.0f)) ? 0.0f : _4228)), 0.0f, 1.0f);
                                                uint _4238 = asuint(_4237);
                                                float _4239 = asfloat(_4190);
                                                bool _4240 = _4237 > _4239;
                                                _4977 = _4240 ? _4192 : _4188;
                                                _4978 = _4240 ? _4065 : _4189;
                                                _4979 = asuint((((_4238 | _4190) & 2147483647u) == 0u) ? asfloat(_4238 & _4190) : max(_4237, _4239));
                                                _4980 = _4240 ? _4038 : _4191;
                                            }
                                            else
                                            {
                                                _4977 = _4188;
                                                _4978 = _4189;
                                                _4979 = _4190;
                                                _4980 = _4191;
                                            }
                                            _4252 = _4977;
                                            _4253 = _4978;
                                            _4254 = _4979;
                                            _4255 = _4980;
                                        }
                                        _4256 = (_4053 + 1u) + 1u;
                                        if (_4067 || (_4130 || _4194))
                                        {
                                            _4056 = _4252;
                                            _4058 = _4253;
                                            _4060 = _4254;
                                            _4062 = _4255;
                                        }
                                        else
                                        {
                                            uint _4973;
                                            uint _4974;
                                            uint _4975;
                                            uint _4976;
                                            if (int(4294967295u) < int((_4129 | _4065) | _4192))
                                            {
                                                precise float _4263 = 0.5f - _4044;
                                                precise float _4265 = 0.5f - _4049;
                                                precise float _4266 = 0.5f - _4035;
                                                precise float _4267 = _4263 + float(int(_4192));
                                                precise float _4269 = _4265 + float(int(_4065));
                                                precise float _4270 = _4267 * _4267;
                                                bool _4271 = _4267 == 0.0f;
                                                precise float _4273 = _4266 + float(int(_4129));
                                                float _4276 = rsqrt(mad(_4273, _4273, mad(_4269, _4269, _4271 ? 0.0f : _4270)));
                                                precise float _4277 = _4276 * _4267;
                                                bool _4278 = _4276 == 0.0f;
                                                float _4280 = (_4278 || _4271) ? 0.0f : _4277;
                                                precise float _4281 = _4276 * _4269;
                                                precise float _4285 = _4276 * _4273;
                                                precise float _4289 = (-0.0f) - _3912;
                                                precise float _4290 = _4289 * _4280;
                                                precise float _4295 = (-0.0f) - _3909;
                                                precise float _4297 = (-0.0f) - _3915;
                                                float _4299 = clamp(mad((_4278 || (_4273 == 0.0f)) ? 0.0f : _4285, _4297, mad(_4295, (_4278 || (_4269 == 0.0f)) ? 0.0f : _4281, ((_4289 == 0.0f) || (_4280 == 0.0f)) ? 0.0f : _4290)), 0.0f, 1.0f);
                                                uint _4300 = asuint(_4299);
                                                float _4301 = asfloat(_4254);
                                                bool _4302 = _4299 > _4301;
                                                _4973 = _4302 ? _4192 : _4252;
                                                _4974 = _4302 ? _4065 : _4253;
                                                _4975 = asuint((((_4300 | _4254) & 2147483647u) == 0u) ? asfloat(_4300 & _4254) : max(_4299, _4301));
                                                _4976 = _4302 ? _4129 : _4255;
                                            }
                                            else
                                            {
                                                _4973 = _4252;
                                                _4974 = _4253;
                                                _4975 = _4254;
                                                _4976 = _4255;
                                            }
                                            _4056 = _4973;
                                            _4058 = _4974;
                                            _4060 = _4975;
                                            _4062 = _4976;
                                        }
                                        uint _4054 = (_4256 + 1u) + 1u;
                                        uint _4052 = _4051 + 1u;
                                        if ((_4054 == 8u) || (_4052 >= 4096u))
                                        {
                                            break;
                                        }
                                        else
                                        {
                                            _4051 = _4052;
                                            _4053 = _4054;
                                            _4055 = _4056;
                                            _4057 = _4058;
                                            _4059 = _4060;
                                            _4061 = _4062;
                                            continue;
                                        }
                                    }
                                    if (4294967295u != _4058)
                                    {
                                        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_79 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min((((_4062 + (((_4015 * uint(float(_3930))) * _4015) * _4025)) + (_4025 * _4056)) + ((_4025 * _4058) * _4015)), 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                    }
                                }
                                precise float _4346 = asfloat(_3843) - _3914;
                                precise float _4348 = asfloat(_3841) - _3911;
                                precise float _4350 = asfloat(_3842) - _3917;
                                precise float _4351 = _4346 * _4346;
                                _4928 = _3842;
                                _4933 = _3345;
                                _4938 = _3346;
                                _4943 = _3347;
                                _4948 = _3348;
                                _4953 = _3349;
                                _4958 = _3350;
                                _4963 = _3847;
                                _4968 = asuint(sqrt(mad(_4350, _4350, mad(_4348, _4348, (_4346 == 0.0f) ? 0.0f : _4351))));
                            }
                            else
                            {
                                _4928 = _192;
                                _4933 = _192;
                                _4938 = _192;
                                _4943 = _192;
                                _4948 = _192;
                                _4953 = _192;
                                _4958 = _192;
                                _4963 = _192;
                                _4968 = _192;
                            }
                            _4929 = _4928;
                            _4934 = _4933;
                            _4939 = _4938;
                            _4944 = _4943;
                            _4949 = _4948;
                            _4954 = _4953;
                            _4959 = _4958;
                            _4964 = _4963;
                            _4969 = _4968;
                            _5168 = _5167;
                        }
                        _4930 = _4929;
                        _4935 = _4934;
                        _4940 = _4939;
                        _4945 = _4944;
                        _4950 = _4949;
                        _4955 = _4954;
                        _4960 = _4959;
                        _4965 = _4964;
                        _4970 = _4969;
                        _5169 = _5168;
                    }
                    else
                    {
                        _4930 = _192;
                        _4935 = _192;
                        _4940 = _192;
                        _4945 = _192;
                        _4950 = _192;
                        _4955 = _192;
                        _4960 = _192;
                        _4965 = _192;
                        _4970 = _192;
                        _5169 = _5166;
                    }
                    _4931 = _4930;
                    _4936 = _4935;
                    _4941 = _4940;
                    _4946 = _4945;
                    _4951 = _4950;
                    _4956 = _4955;
                    _4961 = _4960;
                    _4966 = _4965;
                    _4971 = _4970;
                    _5170 = _5169;
                }
                else
                {
                    _4931 = _192;
                    _4936 = _192;
                    _4941 = _192;
                    _4946 = _192;
                    _4951 = _192;
                    _4956 = _192;
                    _4961 = _192;
                    _4966 = _192;
                    _4971 = _192;
                    _5170 = _5164;
                }
                _4932 = _4931;
                _4937 = _4936;
                _4942 = _4941;
                _4947 = _4946;
                _4952 = _4951;
                _4957 = _4956;
                _4962 = _4961;
                _4967 = _4966;
                _4972 = _4971;
                _4915 = _5170;
            }
            else
            {
                _4932 = _192;
                _4937 = _192;
                _4942 = _192;
                _4947 = _192;
                _4952 = _192;
                _4957 = _192;
                _4962 = _192;
                _4967 = _192;
                _4972 = _192;
                _4915 = _5159;
            }
            if (_4915)
            {
                return;
            }
            _4423 = _4932;
            _4424 = _4937;
            _4425 = _4942;
            _4426 = _4947;
            _4427 = _4952;
            _4428 = _4957;
            _4429 = _4962;
            _4430 = _4967;
            _4431 = _4972;
        }
        else
        {
            _4423 = asuint(_342);
            _4424 = 4294967295u;
            _4425 = 4294967295u;
            _4426 = 0u;
            _4427 = 4294967295u;
            _4428 = 0u;
            _4429 = 0u;
            _4430 = 0u;
            _4431 = 3212836864u;
        }
        float _4487 = asfloat(_4429);
        precise float _4488 = 2047.0f * _4487;
        float _4496 = mad(_128, _86, _85);
        float _4497 = asfloat(_4426);
        precise float _4498 = 2047.0f * _4497;
        precise float _4504 = 3.0f * _4496;
        uint _4515 = uint((_4496 == 0.0f) ? 0.0f : _4504);
        uint _4530 = min(asuint(asfloat(table_lists.Load<uint>((min((((_79 + 192u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
        heap_RWBuffer_float4(_4530)[min(_4515, 134217727u)] = asfloat(((uint((_4497 == 0.0f) ? 0.0f : _4498) << 16u) | (32767u & ((_4423 & 4294901760u) | (uint(asuint16(float16_t(asfloat(_4431)))) & 65535u)))) | 4160749568u).xxxx;
        heap_RWBuffer_float4(_4530)[min((1u + _4515), 134217727u)] = asfloat((_4424 & 1023u) | (_4425 << 17u)).xxxx;
        heap_RWBuffer_float4(_4530)[min((2u + _4515), 134217727u)] = asfloat(((((0u != _4430) ? 2147483648u : 0u) | ((0u != _4428) ? 1073741824u : 0u)) | uint((_4487 == 0.0f) ? 0.0f : _4488)) | (268433408u & (_4427 << 11u))).xxxx;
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
