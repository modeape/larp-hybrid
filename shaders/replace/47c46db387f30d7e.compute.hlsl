
// 47c46db387f30d7e, compute: DeferredGather_Shared_Wave32. Per pixel one ray from the pixel's position, moved 1e-4
// along the direction, along a direction decoded from the pixel's octahedral word; its closest hit (instance index,
// geometry, primitive, barycentrics, facing, t) or its miss is written as a three-dword record for the deferred
// gather. The program is 645f920002a6a43f (DeferredGather_Mixed_Wave32) with the 32-bit form of its walk.
//
// The layer's translation of the console program without a table entry, its walk left in, turned into HLSL
// (dxil-spirv, then SPIRV-Cross) with its bindings restored as the
// translation makes them (README "Bindings": heap views through ResourceDescriptorHeap typed as the translation's
// handles, with this host's view heap clamps, null slot 999999; user data b0 space0, 12 dwords; [WaveSize(32)]
// [numthreads(32, 1, 1)]), with these changes. Every other name is a number of the decompile. Offsets below are of the
// console code's listing.
//
// - Site 1 (`// site 1`): the walk of the console's structure (32-bit form: the top level walked by the whole
//   wave, node test 0x750, the bottom level per lane, node test 0xdf8; E 0x6f8, X 0x1290), with the root load
//   before it (header +48, 0x664, and its test 0x670, which skips the walk as a miss to 0x127c), is one host ray
//   query of structure view 0, t248 space1 (47c46db387f30d7e.compute.views: the table at root parameter 1, dword
//   8, the console's s_load_dwordx4 s[12:15] at table +0x20, 0x608), with the ray the code holds at E: origin v21,
//   v23, v24 (the position plus 1e-4 times the direction, 0x6c4-0x6d8), direction v2, v4, v3, t max v12 (10000
//   where it is negative, 0x628), t min 0 (the walk's test 0 <= t, 0x1054).
//   Flags RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_CULL_BACK_FACING_TRIANGLES (17): the cull multiplier at 0xd6c is 1, the
//   opacity bits are the constant 1 (0xd78) and the triangle path (0x1010-0x10b8) commits without an opaque test;
//   a commit does not end the walk (closest hit). Mask 0xc0 (instance +48 above 0x3fffffff, 0x948).
//   The ray is traced where it is valid (no NaN among origin and direction, t min <= t max), as the translator's
//   substitution does; elsewhere a miss.
//   What the code after X reads of what the walk wrote, and what it became:
//   - v19, the committed triangle's pointer (0 at E): 1 on a hit, 0 on a miss; read as `!= 0` (0x12a0) and as
//     the address of the triangle loads below, which become fields.
//   - v22, the committed instance's pointer (the top-level node pointer s51 at the commit; 0 at E): 1 on a hit,
//     0 on a miss; read as `!= 0` (0x12d0) and as the address of the instance loads below.
//   - v12, the walk's t max that each commit shortens: CommittedRayT() on a hit, else its value at E; the code
//     writes t + 1e-4 (0x1434).
//   - v15, the hit kind (0xfe front, 0xff back: the denominator's sign xor the instance's counter-clockwise bit):
//     0xfe where CommittedTriangleFrontFace() (whose front face holds the instance's winding), else 0xff, on a
//     hit; 0, its value at E, on a miss. Read as `== 0xfe` (0x142c).
//   - v14, v16, the barycentrics I and J over the denominator (0 at E): CommittedTriangleBarycentrics().x and .y
//     on a hit, 0 on a miss (0x1448, 0x144c).
//   - The loads through the committed pointers (0x1334-0x1420): instance +60 (the bottom level's base, 0x1334
//     and 0x13d0): 0, only a base of the triangle loads; triangle +48 >> 8 (0x1364): CommittedGeometryIndex();
//     instance +112 (0x13ac, & 0xffff): CommittedInstanceIndex(); triangle +52 or +56 by the pointer's kind
//     (0x1420): CommittedPrimitiveIndex(). Their address arithmetic goes with them.
//   - v20, the walk's count of node tests (0 at 0x6ac, +1 at 0x708 and 0xe0c): 0. The bottom level stops where
//     it reaches the title's cap C, s47 = the dword at +0x78 of the constant buffer at table +0x100 (0x610,
//     0x11ac), and the code after X takes C <= v20 (0x129c) as a hit and writes a sentinel record: geometry
//     0x3ff, instance index and primitive all ones, t -1, no facing. A host query has no iteration cap: it gives
//     the closest hit or the miss of every ray, so for C > 0 the sentinel is never written and a ray the console
//     would cap gets its record of that hit or miss; for C = 0 every ray is capped, here as on the console. The
//     cap is the console walk's bound on node tests of the console's tree; the host structure is another tree
//     whose traversal is not counted, so no count of the console's can be given, and the hit the query gives is
//     the one the console walk would find without its cap.
//   The other registers the walk wrote are not read after X.
// - The walk's group-shared stack (_50) and its lane-stack registers go with the walk; the program reads no title
//   memory by address: memory_pages (t254) and memory_faults (u253) are not declared (README "Ray tracing": they
//   stay bound), and no memory_copy_* read is left.
// - The stores are the translation's: the typed stores at 0x1940 and 0x1e88 and the three-dword record
//   (0x1f84-0x1f94).
//
// Not established: the value of the title's cap (a run-time constant) and so how many rays the console writes as
// capped; what the deferred gather does with a sentinel record.

#include "view_heap_layout.hlsli"

static uint _192;
static bool _6112;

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
    uint _135 = _78.x;
    uint4 _138 = asuint(_46_m0[2u]);
    uint _139 = _138.x;
    if (!((_127.x <= _85) || (_127.y <= _86)))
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
        float _343 = mad(asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_267 < _162) ? 16u : _267), 2147483584u) >> 2u) * 4 + 0)), _338, mad(_334, asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_276 < _162) ? 20u : _276), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_285 < _162) ? 24u : _285), 2147483584u) >> 2u) * 4 + 0))));
        float _344 = mad(asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_204 < _162) ? 40u : _204), 2147483584u) >> 2u) * 4 + 0)), _338, mad(_334, asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_213 < _162) ? 44u : _213), 2147483584u) >> 2u) * 4 + 0)), asfloat(heap_ByteAddressBuffer(_152).Load<uint>((min(((_222 < _162) ? 48u : _222), 2147483584u) >> 2u) * 4 + 0))));
        uint _382;
        if ((asuint(asfloat(uint2(_192, heap_ByteAddressBuffer(_186).Load<uint>(((min(((_182 ? (_180 << 4u) : 0u) + 320u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) & 1u) == 0u)
        {
            _382 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_135 + 2752u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_327, _326), 0u)).x);
        }
        else
        {
            _382 = 2147483647u & asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_135 + 3008u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_327, _326), 0u)).x);
        }
        uint _394 = asuint(heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_79 + 96u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_81, _84), 0u)).x);
        uint _5271;
        uint _5272;
        uint _5273;
        uint _5274;
        uint _5275;
        uint _5276;
        uint _5277;
        uint _5278;
        uint _5279;
        if (4294967295u != _394)
        {
            uint _401 = asuint(asfloat(table_lists.Load<uint>((_146 >> 2u) * 4 + 0)));
            uint _402 = min(_401, NULL_SLOT);
            uint _411 = asuint(asfloat(view_shifts.Load<uint>((min((min(_401, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            uint _412 = 8u + _411;
            float _419 = asfloat(heap_ByteAddressBuffer(_402).Load<uint>((min(((_412 < _411) ? 8u : _412), 2147483584u) >> 2u) * 4 + 0));
            uint _420 = 12u + _411;
            float _432 = mad(spvUnpackHalf2x16(_394 >> 16u).x, 2.0f, -1.0f);
            precise float _436 = asfloat(heap_ByteAddressBuffer(_402).Load<uint>((min(((_420 < _411) ? 12u : _420), 2147483584u) >> 2u) * 4 + 0)) + 1.0f;
            precise float _438 = _436 - asfloat(_382);
            float _441 = mad(spvUnpackHalf2x16(_394).x, 2.0f, -1.0f);
            precise float _443 = 1.0f / _438;
            precise float _445 = 1.0f - abs(_441);
            uint _446 = 2147483647u & asuint(_441);
            precise float _448 = _445 - abs(_432);
            precise float _449 = _419 * _443;
            float _454 = ((_419 == 0.0f) || (_443 == 0.0f)) ? 0.0f : _449;
            precise float _456 = 1.0f - abs(_448);
            precise float _457 = _454 * _343;
            bool _458 = _454 == 0.0f;
            float _461 = (_458 || (_343 == 0.0f)) ? 0.0f : _457;
            uint _462 = asuint(_461);
            precise float _463 = _454 * _342;
            float _466 = (_458 || (_342 == 0.0f)) ? 0.0f : _463;
            uint _467 = asuint(_466);
            precise float _468 = _454 * _344;
            float _471 = (_458 || (_344 == 0.0f)) ? 0.0f : _468;
            uint _472 = asuint(_471);
            bool _475 = (0.0f < _456) || (0.0f > _456);
            precise float _476 = 1.0f / _456;
            precise float _481 = asfloat(2147483647u & asuint(_432)) - asfloat(_446);
            float _489 = asfloat(_475 ? asuint(mad(asfloat(_475 ? asuint(_481) : _446), asfloat(_475 ? asuint(_476) : 0u), 1.0f)) : 0u);
            precise float _490 = 0.785398185253143310546875f * _489;
            precise float _509 = (-0.0f) - _456;
            float _510 = mad(_509, _456, 1.0f);
            float4 _513 = heap_Texture2D_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_79 + 128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_81, _84), 0u));
            float _515 = _513.x;
            float _516 = asfloat(_475 ? asuint((_489 == 0.0f) ? 0.0f : _490) : 0u);
            precise float _517 = 0.15915493667125701904296875f * _516;
            uint _525 = min((((_135 + 896u) >> 5u) << 2u), 2147483584u);
            uint _530 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
            uint _531 = min(_530, NULL_SLOT);
            uint _540 = asuint(asfloat(view_shifts.Load<uint>((min((min(_530, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            float _543 = sqrt(mad(_509, _456, 2.0f));
            precise float _544 = (-0.0f) - trunc((_516 == 0.0f) ? 0.0f : _517);
            float _545 = mad(_516, 0.15915493667125701904296875f, _544);
            precise float _547 = _545 - round(_545);
            float _549 = (_545 == 0.0f) ? _545 : _547;
            precise float _550 = _549 * 6.283185482025146484375f;
            float _553 = abs(_549);
            float _556 = (_553 == 0.25f) ? 0.0f : cos(_550);
            precise float _558 = _543 * _456;
            float _562 = ((_543 == 0.0f) || (_456 == 0.0f)) ? 0.0f : _558;
            float _565 = (_553 == 0.5f) ? 0.0f : sin(_550);
            uint _567 = 1200u + _540;
            uint _576 = 1204u + _540;
            uint _585 = 1208u + _540;
            uint _594 = 1212u + _540;
            float _602 = asfloat(heap_ByteAddressBuffer(_531).Load<uint>((min(((_594 < _540) ? 1212u : _594), 2147483584u) >> 2u) * 4 + 0));
            uint _603 = 1292u + _540;
            precise float _615 = (-0.0f) - abs(_556);
            float _616 = (0.0f > _441) ? _615 : asfloat(2147483647u & asuint(_556));
            precise float _622 = (-0.0f) - abs(_565);
            float _623 = (0.0f > _432) ? _622 : asfloat(2147483647u & asuint(_565));
            precise float _625 = _616 * _562;
            bool _627 = _562 == 0.0f;
            float _629 = ((_616 == 0.0f) || _627) ? 0.0f : _625;
            uint _630 = asuint(_629);
            precise float _631 = _623 * _562;
            float _634 = ((_623 == 0.0f) || _627) ? 0.0f : _631;
            uint _635 = asuint(_634);
            precise float _638 = (-0.0f) - abs(_510);
            float _639 = (0.0f > _448) ? _638 : asfloat(2147483647u & asuint(_510));
            uint _640 = asuint(_639);
            float _641 = mad(_515, _634, _466);
            uint _642 = asuint(_641);
            float _643 = mad(_515, _639, _471);
            uint _644 = asuint(_643);
            float _645 = mad(_515, _629, _461);
            uint _646 = asuint(_645);
            uint _648 = asuint(mad(_602, _641, asfloat(heap_ByteAddressBuffer(_531).Load<uint>((min(((_576 < _540) ? 1204u : _576), 2147483584u) >> 2u) * 4 + 0))));
            uint _650 = asuint(mad(asfloat(heap_ByteAddressBuffer(_531).Load<uint>((min(((_603 < _540) ? 1292u : _603), 2147483584u) >> 2u) * 4 + 0)), _643, asfloat(heap_ByteAddressBuffer(_531).Load<uint>((min(((_585 < _540) ? 1208u : _585), 2147483584u) >> 2u) * 4 + 0))));
            uint _652 = asuint(mad(_602, _645, asfloat(heap_ByteAddressBuffer(_531).Load<uint>((min(((_567 < _540) ? 1200u : _567), 2147483584u) >> 2u) * 4 + 0))));
            uint _655;
            _655 = 0u;
            bool _5857;
            bool _6158;
            uint _653 = 0u;
            uint _657 = _652;
            uint _659 = _648;
            uint _661 = _650;
            float _663;
            float _666;
            float _669;
            bool _675;
            for (;;)
            {
                _663 = asfloat(_657);
                _666 = asfloat(_659);
                _669 = asfloat(_661);
                _675 = (abs(_663) > 1.0f) ? false : ((abs(_666) > 1.0f) ? false : (!(abs(_669) > 1.0f)));
                uint _704;
                if (_675)
                {
                    _704 = 0u;
                }
                else
                {
                    uint _680 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                    uint _681 = min(_680, NULL_SLOT);
                    uint _690 = asuint(asfloat(view_shifts.Load<uint>((min((min(_680, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _691 = 1836u + _690;
                    _704 = ((asuint(asfloat(heap_ByteAddressBuffer(_681).Load<uint>((min(((_691 < _690) ? 1836u : _691), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _655) ? 4294967295u : 0u;
                }
                if (4294967295u == _704)
                {
                    uint _656 = _655 + 1u;
                    uint _5472 = _656 << 4u;
                    uint _5473 = _5472 + 1200u;
                    uint _5474 = _5472 + 1292u;
                    uint _5479 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                    uint _5480 = min(_5479, NULL_SLOT);
                    uint _5489 = asuint(asfloat(view_shifts.Load<uint>((min((min(_5479, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                    uint _5490 = _5473 + _5489;
                    uint _5498 = _5473 + 4u;
                    uint _5499 = _5498 + _5489;
                    uint _5507 = _5473 + 8u;
                    uint _5508 = _5507 + _5489;
                    uint _5516 = _5473 + 12u;
                    uint _5517 = _5516 + _5489;
                    float _5524 = asfloat(heap_ByteAddressBuffer(_5480).Load<uint>((min(((_5517 < _5489) ? _5516 : _5517), 2147483584u) >> 2u) * 4 + 0));
                    uint _5525 = _5474 + _5489;
                    uint _654 = _653 + 1u;
                    if (_654 < 4096u)
                    {
                        _653 = _654;
                        _655 = _656;
                        _657 = asuint(mad(_5524, _645, asfloat(heap_ByteAddressBuffer(_5480).Load<uint>((min(((_5490 < _5489) ? _5473 : _5490), 2147483584u) >> 2u) * 4 + 0))));
                        _659 = asuint(mad(_5524, _641, asfloat(heap_ByteAddressBuffer(_5480).Load<uint>((min(((_5499 < _5489) ? _5498 : _5499), 2147483584u) >> 2u) * 4 + 0))));
                        _661 = asuint(mad(asfloat(heap_ByteAddressBuffer(_5480).Load<uint>((min(((_5525 < _5489) ? _5474 : _5525), 2147483584u) >> 2u) * 4 + 0)), _643, asfloat(heap_ByteAddressBuffer(_5480).Load<uint>((min(((_5508 < _5489) ? _5507 : _5508), 2147483584u) >> 2u) * 4 + 0))));
                        continue;
                    }
                    else
                    {
                        _6158 = true;
                        _5857 = false;
                        break;
                    }
                }
                else
                {
                    _6158 = false;
                    _5857 = true;
                    break;
                }
            }
            bool _5855;
            uint _5914;
            uint _5919;
            uint _5924;
            uint _5929;
            uint _5934;
            uint _5939;
            uint _5944;
            uint _5949;
            uint _5954;
            if (_5857)
            {
                float _706 = mad(_663, 0.5f, 0.5f);
                float _707 = mad(_666, 0.5f, 0.5f);
                float _709 = mad(_669, 0.5f, 0.5f);
                bool _710 = 1.0f < _706;
                bool _711 = 1.0f < _707;
                bool _712 = 1.0f < _709;
                uint _739;
                if (_710 ? false : (_711 ? false : (!_712)))
                {
                    _739 = asuint(_707);
                }
                else
                {
                    uint _720 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
                    bool _722 = (_720 >> 31u) != 0u;
                    uint _726 = min((_722 ? HEAP_VIEW_SLOT : _720), NULL_SLOT);
                    _739 = asuint(asfloat(uint2(_192, heap_ByteAddressBuffer(_726).Load<uint>(((min(((_722 ? (_720 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y);
                }
                uint _847;
                if (_710 || (_711 || _712))
                {
                    _847 = _739;
                }
                else
                {
                    bool _742 = 0.0f > _706;
                    bool _744 = 0.0f > asfloat(_739);
                    bool _745 = 0.0f > _709;
                    uint _771;
                    if (_742 ? false : (_744 ? false : (!_745)))
                    {
                        _771 = _739;
                    }
                    else
                    {
                        uint _753 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
                        bool _755 = (_753 >> 31u) != 0u;
                        uint _759 = min((_755 ? HEAP_VIEW_SLOT : _753), NULL_SLOT);
                        _771 = asuint(asfloat(uint2(_192, heap_ByteAddressBuffer(_759).Load<uint>(((min(((_755 ? (_753 << 4u) : 0u) + 160u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y);
                    }
                    uint _6157;
                    if (_742 || (_744 || _745))
                    {
                        _6157 = _771;
                    }
                    else
                    {
                        uint _779 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                        uint _780 = min(_779, NULL_SLOT);
                        uint _789 = asuint(asfloat(view_shifts.Load<uint>((min((min(_779, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _790 = 1032u + _789;
                        uint _804 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
                        bool _806 = (_804 >> 31u) != 0u;
                        uint _810 = min((_806 ? HEAP_VIEW_SLOT : _804), NULL_SLOT);
                        float _817 = asfloat(heap_ByteAddressBuffer(_810).Load<uint>((min(((_806 ? (_804 << 4u) : 0u) + 160u), 2147483584u) >> 2u) * 4 + 0));
                        uint _820 = 1052u + (uint(int(float(_655))) << 4u);
                        uint _822 = _820 + _789;
                        float _829 = asfloat(heap_ByteAddressBuffer(_780).Load<uint>((min(((_822 < _789) ? _820 : _822), 2147483584u) >> 2u) * 4 + 0));
                        precise float _831 = 3.4641015529632568359375f * _817;
                        float _834 = (_817 == 0.0f) ? 0.0f : _831;
                        precise float _835 = 1.0f / float(asuint(asfloat(heap_ByteAddressBuffer(_780).Load<uint>((min(((_790 < _789) ? 1032u : _790), 2147483584u) >> 2u) * 4 + 0))));
                        precise float _836 = _834 * _829;
                        float _840 = ((_834 == 0.0f) || (_829 == 0.0f)) ? 0.0f : _836;
                        precise float _841 = _840 * _835;
                        _6157 = asuint(((_840 == 0.0f) || (_835 == 0.0f)) ? 0.0f : _841);
                    }
                    _847 = _6157;
                }
                uint _850 = (_642 >> 23u) & 255u;
                bool _856 = _850 == 255u;
                bool _857 = (_642 & 8388607u) == 0u;
                uint _865 = _856 ? 9u : ((_850 == 0u) ? (_857 ? 6u : 7u) : 8u);
                uint _874 = ((!_857) && _856) ? uint((_642 & 4194304u) != 0u) : (((_642 >> 31u) != 0u) ? (11u - _865) : _865);
                uint _879 = (_646 >> 23u) & 255u;
                bool _883 = _879 == 255u;
                bool _884 = (_646 & 8388607u) == 0u;
                uint _889 = _883 ? 9u : ((_879 == 0u) ? (_884 ? 6u : 7u) : 8u);
                uint _896 = ((!_884) && _883) ? uint((_646 & 4194304u) != 0u) : (((_646 >> 31u) != 0u) ? (11u - _889) : _889);
                uint _901 = (_644 >> 23u) & 255u;
                bool _905 = _901 == 255u;
                bool _906 = (_644 & 8388607u) == 0u;
                uint _911 = _905 ? 9u : ((_901 == 0u) ? (_906 ? 6u : 7u) : 8u);
                uint _918 = ((!_906) && _905) ? uint((_644 & 4194304u) != 0u) : (((_644 >> 31u) != 0u) ? (11u - _911) : _911);
                uint _4167;
                uint _4168;
                uint _4169;
                uint _4170;
                uint _4171;
                uint _4172;
                uint _4173;
                uint _4174;
                bool _5859;
                bool _6165;
                if ((((3u >> _874) & 1u) != 0u) || ((((3u >> _896) & 1u) != 0u) || (((3u >> _918) & 1u) != 0u)))
                {
                    _4167 = 4294967295u;
                    _4168 = 4294967295u;
                    _4169 = 0u;
                    _4170 = 4294967295u;
                    _4171 = 0u;
                    _4172 = 0u;
                    _4173 = 0u;
                    _4174 = 3212836864u;
                    _6165 = _6158;
                    _5859 = true;
                }
                else
                {
                    uint _6025;
                    uint _6031;
                    uint _6037;
                    uint _6043;
                    uint _6049;
                    uint _6055;
                    uint _6061;
                    uint _6067;
                    bool _6164;
                    bool _6177;
                    if ((((516u >> _874) & 1u) != 0u) || ((((516u >> _896) & 1u) != 0u) || (((516u >> _918) & 1u) != 0u)))
                    {
                        _6025 = 4294967295u;
                        _6031 = 4294967295u;
                        _6037 = 0u;
                        _6043 = 4294967295u;
                        _6049 = 0u;
                        _6055 = 0u;
                        _6061 = 0u;
                        _6067 = 3212836864u;
                        _6164 = _6158;
                        _6177 = true;
                    }
                    else
                    {
                        uint _937 = (_635 >> 23u) & 255u;
                        bool _941 = _937 == 255u;
                        bool _942 = (_635 & 8388607u) == 0u;
                        uint _947 = _941 ? 9u : ((_937 == 0u) ? (_942 ? 6u : 7u) : 8u);
                        uint _954 = ((!_942) && _941) ? uint((_635 & 4194304u) != 0u) : (((_635 >> 31u) != 0u) ? (11u - _947) : _947);
                        uint _959 = (_630 >> 23u) & 255u;
                        bool _963 = _959 == 255u;
                        bool _964 = (_630 & 8388607u) == 0u;
                        uint _969 = _963 ? 9u : ((_959 == 0u) ? (_964 ? 6u : 7u) : 8u);
                        uint _976 = ((!_964) && _963) ? uint((_630 & 4194304u) != 0u) : (((_630 >> 31u) != 0u) ? (11u - _969) : _969);
                        uint _981 = (_640 >> 23u) & 255u;
                        bool _985 = _981 == 255u;
                        bool _986 = (_640 & 8388607u) == 0u;
                        uint _991 = _985 ? 9u : ((_981 == 0u) ? (_986 ? 6u : 7u) : 8u);
                        uint _998 = ((!_986) && _985) ? uint((_640 & 4194304u) != 0u) : (((_640 >> 31u) != 0u) ? (11u - _991) : _991);
                        uint _6024;
                        uint _6030;
                        uint _6036;
                        uint _6042;
                        uint _6048;
                        uint _6054;
                        uint _6060;
                        uint _6066;
                        bool _6163;
                        bool _6176;
                        if ((((3u >> _954) & 1u) != 0u) || ((((3u >> _976) & 1u) != 0u) || (((3u >> _998) & 1u) != 0u)))
                        {
                            _6024 = 4294967295u;
                            _6030 = 4294967295u;
                            _6036 = 0u;
                            _6042 = 4294967295u;
                            _6048 = 0u;
                            _6054 = 0u;
                            _6060 = 0u;
                            _6066 = 3212836864u;
                            _6163 = _6158;
                            _6176 = true;
                        }
                        else
                        {
                            uint _6023;
                            uint _6029;
                            uint _6035;
                            uint _6041;
                            uint _6047;
                            uint _6053;
                            uint _6059;
                            uint _6065;
                            bool _6162;
                            bool _6175;
                            if ((((516u >> _954) & 1u) != 0u) || ((((516u >> _976) & 1u) != 0u) || (((516u >> _998) & 1u) != 0u)))
                            {
                                _6023 = 4294967295u;
                                _6029 = 4294967295u;
                                _6035 = 0u;
                                _6041 = 4294967295u;
                                _6047 = 0u;
                                _6053 = 0u;
                                _6059 = 0u;
                                _6065 = 3212836864u;
                                _6162 = _6158;
                                _6175 = true;
                            }
                            else
                            {
                                uint _1019 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
                                bool _1021 = (_1019 >> 31u) != 0u;
                                uint _1025 = min((_1021 ? HEAP_VIEW_SLOT : _1019), NULL_SLOT);
                                uint _1038 = asuint(asfloat(uint3(_192, _192, heap_ByteAddressBuffer(_1025).Load<uint>(((min(((_1021 ? (_1019 << 4u) : 0u) + 112u), 2147483584u) >> 2u) + 2u) * 4 + 0))).z);
                                uint _1041 = (0.0f <= asfloat(_847)) ? _847 : 1176256512u;
                                // site 1 (console E 0x6f8, X 0x1290): structure view 0, flags RAY_FLAG_FORCE_OPAQUE |
                                // RAY_FLAG_CULL_BACK_FACING_TRIANGLES, mask 0xc0, t min 0, t max v12 (_1041); origin v21,
                                // v23, v24 (_1111, _1110, _1106); direction v2, v4, v3 (_629, _634, _639).
                                float _1106 = mad(9.9999997473787516355514526367188e-05f, _639, _643);
                                float _1110 = mad(9.9999997473787516355514526367188e-05f, _634, _641);
                                float _1111 = mad(9.9999997473787516355514526367188e-05f, _629, _645);
                                float3 site1_origin = float3(_1111, _1110, _1106);
                                float3 site1_direction = float3(_629, _634, _639);
                                float site1_tmax = asfloat(_1041);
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
                                // At X: v12 t, else its value at E; v14 and v16 the barycentrics, v15 the hit kind, else 0
                                // (their values at E); v19 (triangle) and v22 (instance) 1 on a hit; v20 (the count) 0.
                                uint _3883 = site1_hit ? asuint(site1_t) : _1041;
                                uint _3884 = site1_hit ? asuint(site1_bary.x) : 0u;
                                uint _3885 = site1_hit ? (site1_front ? 254u : 255u) : 0u;
                                uint _3886 = site1_hit ? asuint(site1_bary.y) : 0u;
                                uint _3887 = site1_hit ? 1u : 0u;
                                uint _3888 = 0u;
                                uint _3889 = site1_hit ? 1u : 0u;
                                bool _6161 = _6158;
                                bool _5861 = true;
                                uint _6022;
                                uint _6028;
                                uint _6034;
                                uint _6040;
                                uint _6046;
                                uint _6052;
                                uint _6058;
                                uint _6064;
                                bool _6174;
                                if (_5861)
                                {
                                    bool _3890 = _1038 <= _3888;
                                    bool _3891 = 0u != _3887;
                                    bool _3892 = !_3891;
                                    uint _6021;
                                    uint _6027;
                                    uint _6033;
                                    uint _6039;
                                    uint _6045;
                                    uint _6051;
                                    uint _6057;
                                    uint _6063;
                                    if (_3890 ? false : _3892)
                                    {
                                        _6021 = 4294967295u;
                                        _6027 = 4294967295u;
                                        _6033 = 0u;
                                        _6039 = 4294967295u;
                                        _6045 = 0u;
                                        _6051 = 0u;
                                        _6057 = 0u;
                                        _6063 = 3212836864u;
                                    }
                                    else
                                    {
                                        bool _3895 = 0u != _3889;
                                        uint _4011;
                                        if (_3890 || (_3891 ? (!_3895) : true))
                                        {
                                            _4011 = _3890 ? 1023u : 0u;
                                        }
                                        else
                                        {
                                            // 0x1334 instance +60 (base 0), 0x1364 triangle +48, >> 8: the committed geometry index.
                                            _4011 = site1_geometry;
                                        }
                                        uint _6020;
                                        uint _6026;
                                        uint _6032;
                                        uint _6038;
                                        uint _6044;
                                        uint _6050;
                                        uint _6062;
                                        if (_3890 || _3892)
                                        {
                                            _6020 = _4011;
                                            _6026 = 4294967295u;
                                            _6032 = _3886;
                                            _6038 = 4294967295u;
                                            _6044 = 0u;
                                            _6050 = _3884;
                                            _6062 = 3212836864u;
                                        }
                                        else
                                        {
                                            // 0x13ac instance +112: the committed instance index.
                                            uint _4052 = site1_instance_index;
                                            uint _4156;
                                            if (_3895)
                                            {
                                                // 0x13d0 instance +60 (base 0), 0x1420 triangle +52 or +56: the committed primitive index.
                                                _4156 = site1_primitive;
                                            }
                                            else
                                            {
                                                _4156 = 4294967295u;
                                            }
                                            precise float _4159 = 9.9999997473787516355514526367188e-05f + asfloat(_3883);
                                            _6020 = _4011;
                                            _6026 = 65535u & asuint(asfloat(_4052));
                                            _6032 = _3886;
                                            _6038 = _4156;
                                            _6044 = uint(254u == _3885);
                                            _6050 = _3884;
                                            _6062 = asuint(_4159);
                                        }
                                        _6021 = _6020;
                                        _6027 = _6026;
                                        _6033 = _6032;
                                        _6039 = _6038;
                                        _6045 = _6044;
                                        _6051 = _6050;
                                        _6057 = 1u;
                                        _6063 = _6062;
                                    }
                                    _6022 = _6021;
                                    _6028 = _6027;
                                    _6034 = _6033;
                                    _6040 = _6039;
                                    _6046 = _6045;
                                    _6052 = _6051;
                                    _6058 = _6057;
                                    _6064 = _6063;
                                    _6174 = true;
                                }
                                else
                                {
                                    _6022 = _192;
                                    _6028 = _192;
                                    _6034 = _192;
                                    _6040 = _192;
                                    _6046 = _192;
                                    _6052 = _192;
                                    _6058 = _192;
                                    _6064 = _192;
                                    _6174 = false;
                                }
                                _6023 = _6022;
                                _6029 = _6028;
                                _6035 = _6034;
                                _6041 = _6040;
                                _6047 = _6046;
                                _6053 = _6052;
                                _6059 = _6058;
                                _6065 = _6064;
                                _6162 = _6161;
                                _6175 = _6174;
                            }
                            _6024 = _6023;
                            _6030 = _6029;
                            _6036 = _6035;
                            _6042 = _6041;
                            _6048 = _6047;
                            _6054 = _6053;
                            _6060 = _6059;
                            _6066 = _6065;
                            _6163 = _6162;
                            _6176 = _6175;
                        }
                        _6025 = _6024;
                        _6031 = _6030;
                        _6037 = _6036;
                        _6043 = _6042;
                        _6049 = _6048;
                        _6055 = _6054;
                        _6061 = _6060;
                        _6067 = _6066;
                        _6164 = _6163;
                        _6177 = _6176;
                    }
                    _4167 = _6025;
                    _4168 = _6031;
                    _4169 = _6037;
                    _4170 = _6043;
                    _4171 = _6049;
                    _4172 = _6055;
                    _4173 = _6061;
                    _4174 = _6067;
                    _6165 = _6164;
                    _5859 = _6177;
                }
                uint _5913;
                uint _5918;
                uint _5923;
                uint _5928;
                uint _5933;
                uint _5938;
                uint _5943;
                uint _5948;
                uint _5953;
                bool _6171;
                if (_5859)
                {
                    bool _4175 = 0u == _4173;
                    uint _4686;
                    uint _4687;
                    uint _4688;
                    uint _4689;
                    uint _4690;
                    uint _4691;
                    uint _4692;
                    uint _4693;
                    uint _4694;
                    uint _4695;
                    bool _5877;
                    bool _6167;
                    if (_4175)
                    {
                        uint _4180 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                        uint _4181 = min(_4180, NULL_SLOT);
                        uint _4190 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4180, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                        uint _4191 = 1200u + _4190;
                        uint _4199 = 1204u + _4190;
                        uint _4207 = 1208u + _4190;
                        uint _4215 = 1212u + _4190;
                        float _4222 = asfloat(heap_ByteAddressBuffer(_4181).Load<uint>((min(((_4215 < _4190) ? 1212u : _4215), 2147483584u) >> 2u) * 4 + 0));
                        uint _4223 = 1292u + _4190;
                        uint _4232 = asuint(mad(_4222, _461, asfloat(heap_ByteAddressBuffer(_4181).Load<uint>((min(((_4191 < _4190) ? 1200u : _4191), 2147483584u) >> 2u) * 4 + 0))));
                        uint _4236 = asuint(mad(_4222, _466, asfloat(heap_ByteAddressBuffer(_4181).Load<uint>((min(((_4199 < _4190) ? 1204u : _4199), 2147483584u) >> 2u) * 4 + 0))));
                        uint _4239;
                        uint _4241;
                        _4239 = 0u;
                        _4241 = asuint(mad(asfloat(heap_ByteAddressBuffer(_4181).Load<uint>((min(((_4223 < _4190) ? 1292u : _4223), 2147483584u) >> 2u) * 4 + 0)), _471, asfloat(heap_ByteAddressBuffer(_4181).Load<uint>((min(((_4207 < _4190) ? 1208u : _4207), 2147483584u) >> 2u) * 4 + 0))));
                        bool _5879;
                        bool _6166;
                        uint _4237 = 0u;
                        uint _4243 = _4236;
                        uint _4245 = _4232;
                        float _4247;
                        float _4250;
                        float _4253;
                        uint _4258;
                        bool _4261;
                        for (;;)
                        {
                            _4247 = asfloat(_4245);
                            bool _4249 = abs(_4247) > 1.0f;
                            _4250 = asfloat(_4243);
                            bool _4252 = abs(_4250) > 1.0f;
                            _4253 = asfloat(_4241);
                            bool _4255 = abs(_4253) > 1.0f;
                            _4258 = (_4249 || (_4252 || _4255)) ? 4294967295u : 0u;
                            _4261 = _4249 ? false : (_4252 ? false : (!_4255));
                            uint _4289;
                            if (_4261)
                            {
                                _4289 = 0u;
                            }
                            else
                            {
                                uint _4266 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                                uint _4267 = min(_4266, NULL_SLOT);
                                uint _4276 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4266, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _4277 = 1836u + _4276;
                                _4289 = ((asuint(asfloat(heap_ByteAddressBuffer(_4267).Load<uint>((min(((_4277 < _4276) ? 1836u : _4277), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _4239) ? 4294967295u : 0u;
                            }
                            if (4294967295u == _4289)
                            {
                                uint _4240 = _4239 + 1u;
                                uint _5407 = _4240 << 4u;
                                uint _5408 = _5407 + 1200u;
                                uint _5409 = _5407 + 1292u;
                                uint _5414 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                                uint _5415 = min(_5414, NULL_SLOT);
                                uint _5424 = asuint(asfloat(view_shifts.Load<uint>((min((min(_5414, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _5425 = _5408 + _5424;
                                uint _5433 = _5408 + 4u;
                                uint _5434 = _5433 + _5424;
                                uint _5442 = _5408 + 8u;
                                uint _5443 = _5442 + _5424;
                                uint _5451 = _5408 + 12u;
                                uint _5452 = _5451 + _5424;
                                float _5459 = asfloat(heap_ByteAddressBuffer(_5415).Load<uint>((min(((_5452 < _5424) ? _5451 : _5452), 2147483584u) >> 2u) * 4 + 0));
                                uint _5460 = _5409 + _5424;
                                uint _4238 = _4237 + 1u;
                                if (_4238 < 4096u)
                                {
                                    _4237 = _4238;
                                    _4239 = _4240;
                                    _4241 = asuint(mad(asfloat(heap_ByteAddressBuffer(_5415).Load<uint>((min(((_5460 < _5424) ? _5409 : _5460), 2147483584u) >> 2u) * 4 + 0)), _471, asfloat(heap_ByteAddressBuffer(_5415).Load<uint>((min(((_5443 < _5424) ? _5442 : _5443), 2147483584u) >> 2u) * 4 + 0))));
                                    _4243 = asuint(mad(_5459, _466, asfloat(heap_ByteAddressBuffer(_5415).Load<uint>((min(((_5434 < _5424) ? _5433 : _5434), 2147483584u) >> 2u) * 4 + 0))));
                                    _4245 = asuint(mad(_5459, _461, asfloat(heap_ByteAddressBuffer(_5415).Load<uint>((min(((_5425 < _5424) ? _5408 : _5425), 2147483584u) >> 2u) * 4 + 0))));
                                    continue;
                                }
                                else
                                {
                                    _6166 = true;
                                    _5879 = false;
                                    break;
                                }
                            }
                            else
                            {
                                _6166 = false;
                                _5879 = true;
                                break;
                            }
                        }
                        uint _5973;
                        uint _5976;
                        uint _5979;
                        uint _5982;
                        uint _5985;
                        uint _5988;
                        uint _5991;
                        uint _5994;
                        uint _5997;
                        uint _6000;
                        bool _6183;
                        if (_5879)
                        {
                            uint _5972;
                            uint _5975;
                            uint _5978;
                            uint _5981;
                            uint _5984;
                            uint _5987;
                            uint _5990;
                            uint _5993;
                            uint _5996;
                            if (4294967295u == _4258)
                            {
                                _5972 = _630;
                                _5975 = _640;
                                _5978 = _635;
                                _5981 = _467;
                                _5984 = _462;
                                _5987 = _472;
                                _5990 = _4239;
                                _5993 = _4258;
                                _5996 = _4241;
                            }
                            else
                            {
                                uint _4296 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                                uint _4297 = min(_4296, NULL_SLOT);
                                uint _4306 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4296, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                uint _4307 = 1032u + _4306;
                                uint _4315 = asuint(asfloat(heap_ByteAddressBuffer(_4297).Load<uint>((min(((_4307 < _4306) ? 1032u : _4307), 2147483584u) >> 2u) * 4 + 0)));
                                uint _4316 = 1036u + _4306;
                                uint _4325 = asuint(asfloat(heap_ByteAddressBuffer(_4297).Load<uint>((min(((_4316 < _4306) ? 1036u : _4316), 2147483584u) >> 2u) * 4 + 0)));
                                float _4326 = mad(_4253, 0.5f, 0.5f);
                                float _4327 = mad(_4250, 0.5f, 0.5f);
                                float _4328 = float(_4325);
                                float _4329 = float(_4315);
                                precise float _4332 = _4328 * _4326;
                                float _4336 = ((_4328 == 0.0f) || (_4326 == 0.0f)) ? 0.0f : _4332;
                                precise float _4338 = _4329 * _4327;
                                bool _4339 = _4329 == 0.0f;
                                float _4342 = (_4339 || (_4327 == 0.0f)) ? 0.0f : _4338;
                                float _4343 = mad(_4247, 0.5f, 0.5f);
                                uint _4344 = uint(int(mad(_4328, _4326, -0.5f)));
                                uint _4345 = uint(int(mad(_4329, _4327, -0.5f)));
                                precise float _4347 = _4329 * _4343;
                                float _4350 = (_4339 || (_4343 == 0.0f)) ? 0.0f : _4347;
                                uint _4351 = uint(int(mad(_4329, _4343, -0.5f)));
                                uint _4563;
                                uint _4357;
                                uint _4359;
                                uint _4361;
                                uint _4363;
                                uint _4365;
                                uint _4352 = 0u;
                                uint _4354 = 0u;
                                uint _4356 = 4294967295u;
                                uint _4358 = 4294967295u;
                                uint _4360 = 4294967295u;
                                uint _4362 = _4258;
                                uint _4364 = 0u;
                                bool _4367;
                                uint _4368;
                                bool _4369;
                                bool _4370;
                                bool _4372;
                                for (;;)
                                {
                                    _4367 = _4315 <= _4345;
                                    _4368 = (_4354 >> 2u) + _4351;
                                    _4369 = _4325 <= _4344;
                                    _4370 = _4315 <= _4368;
                                    _4372 = _4367 || (_4369 || _4370);
                                    uint _4429;
                                    uint _4430;
                                    uint _4431;
                                    uint _4432;
                                    uint _4433;
                                    if (_4372)
                                    {
                                        _4429 = _4356;
                                        _4430 = _4358;
                                        _4431 = _4360;
                                        _4432 = _4362;
                                        _4433 = _4364;
                                    }
                                    else
                                    {
                                        uint _6015;
                                        uint _6016;
                                        uint _6017;
                                        uint _6018;
                                        uint _6019;
                                        if (int(4294967295u) < int((_4344 | _4368) | _4345))
                                        {
                                            precise float _4377 = 0.5f - _4342;
                                            precise float _4379 = 0.5f - _4350;
                                            precise float _4380 = 0.5f - _4336;
                                            precise float _4381 = _4377 + float(int(_4345));
                                            precise float _4383 = _4379 + float(int(_4368));
                                            precise float _4384 = _4381 * _4381;
                                            bool _4385 = _4381 == 0.0f;
                                            precise float _4387 = _4380 + float(int(_4344));
                                            float _4390 = rsqrt(mad(_4387, _4387, mad(_4383, _4383, _4385 ? 0.0f : _4384)));
                                            precise float _4391 = _4390 * _4381;
                                            bool _4392 = _4390 == 0.0f;
                                            float _4394 = (_4392 || _4385) ? 0.0f : _4391;
                                            precise float _4395 = _4390 * _4383;
                                            float _4398 = (_4392 || (_4383 == 0.0f)) ? 0.0f : _4395;
                                            precise float _4400 = _4390 * _4387;
                                            precise float _4404 = (-0.0f) - _634;
                                            precise float _4405 = _4404 * _4394;
                                            precise float _4410 = (-0.0f) - _629;
                                            precise float _4412 = (-0.0f) - _639;
                                            float _4414 = clamp(mad((_4392 || (_4387 == 0.0f)) ? 0.0f : _4400, _4412, mad(_4410, _4398, ((_4404 == 0.0f) || (_4394 == 0.0f)) ? 0.0f : _4405)), 0.0f, 1.0f);
                                            uint _4415 = asuint(_4414);
                                            float _4416 = asfloat(_4364);
                                            bool _4417 = _4414 > _4416;
                                            _6015 = _4417 ? _4344 : _4356;
                                            _6016 = _4417 ? _4345 : _4358;
                                            _6017 = _4417 ? _4368 : _4360;
                                            _6018 = asuint(_4398);
                                            _6019 = asuint((((_4415 | _4364) & 2147483647u) == 0u) ? asfloat(_4415 & _4364) : max(_4414, _4416));
                                        }
                                        else
                                        {
                                            _6015 = _4356;
                                            _6016 = _4358;
                                            _6017 = _4360;
                                            _6018 = _4362;
                                            _6019 = _4364;
                                        }
                                        _4429 = _6015;
                                        _4430 = _6016;
                                        _4431 = _6017;
                                        _4432 = _6018;
                                        _4433 = _6019;
                                    }
                                    uint _4434 = 1u + _4344;
                                    bool _4435 = _4325 <= _4434;
                                    uint _4493;
                                    uint _4494;
                                    uint _4495;
                                    uint _4496;
                                    if (_4367 || (_4370 || _4435))
                                    {
                                        _4493 = _4429;
                                        _4494 = _4430;
                                        _4495 = _4431;
                                        _4496 = _4433;
                                    }
                                    else
                                    {
                                        uint _6011;
                                        uint _6012;
                                        uint _6013;
                                        uint _6014;
                                        if (int(4294967295u) < int((_4434 | _4368) | _4345))
                                        {
                                            precise float _4442 = 0.5f - _4342;
                                            precise float _4444 = 0.5f - _4350;
                                            precise float _4445 = 0.5f - _4336;
                                            precise float _4446 = _4442 + float(int(_4345));
                                            precise float _4448 = _4444 + float(int(_4368));
                                            precise float _4449 = _4446 * _4446;
                                            bool _4450 = _4446 == 0.0f;
                                            precise float _4452 = _4445 + float(int(_4434));
                                            float _4455 = rsqrt(mad(_4452, _4452, mad(_4448, _4448, _4450 ? 0.0f : _4449)));
                                            precise float _4456 = _4455 * _4446;
                                            bool _4457 = _4455 == 0.0f;
                                            float _4459 = (_4457 || _4450) ? 0.0f : _4456;
                                            precise float _4460 = _4455 * _4448;
                                            precise float _4464 = _4455 * _4452;
                                            precise float _4468 = (-0.0f) - _634;
                                            precise float _4469 = _4468 * _4459;
                                            precise float _4474 = (-0.0f) - _629;
                                            precise float _4476 = (-0.0f) - _639;
                                            float _4478 = clamp(mad((_4457 || (_4452 == 0.0f)) ? 0.0f : _4464, _4476, mad(_4474, (_4457 || (_4448 == 0.0f)) ? 0.0f : _4460, ((_4468 == 0.0f) || (_4459 == 0.0f)) ? 0.0f : _4469)), 0.0f, 1.0f);
                                            uint _4479 = asuint(_4478);
                                            float _4480 = asfloat(_4433);
                                            bool _4481 = _4478 > _4480;
                                            _6011 = _4481 ? _4434 : _4429;
                                            _6012 = _4481 ? _4345 : _4430;
                                            _6013 = _4481 ? _4368 : _4431;
                                            _6014 = asuint((((_4479 | _4433) & 2147483647u) == 0u) ? asfloat(_4479 & _4433) : max(_4478, _4480));
                                        }
                                        else
                                        {
                                            _6011 = _4429;
                                            _6012 = _4430;
                                            _6013 = _4431;
                                            _6014 = _4433;
                                        }
                                        _4493 = _6011;
                                        _4494 = _6012;
                                        _4495 = _6013;
                                        _4496 = _6014;
                                    }
                                    uint _4497 = 1u + _4345;
                                    bool _4499 = _4315 <= _4497;
                                    uint _4558;
                                    uint _4559;
                                    uint _4560;
                                    uint _4561;
                                    uint _4562;
                                    if (_4369 || (_4370 || _4499))
                                    {
                                        _4558 = _4493;
                                        _4559 = _4494;
                                        _4560 = _4495;
                                        _4561 = _4432;
                                        _4562 = _4496;
                                    }
                                    else
                                    {
                                        uint _6006;
                                        uint _6007;
                                        uint _6008;
                                        uint _6009;
                                        uint _6010;
                                        if (int(4294967295u) < int((_4344 | _4368) | _4497))
                                        {
                                            precise float _4506 = 0.5f - _4342;
                                            precise float _4508 = 0.5f - _4350;
                                            precise float _4509 = 0.5f - _4336;
                                            precise float _4510 = _4506 + float(int(_4497));
                                            precise float _4512 = _4508 + float(int(_4368));
                                            precise float _4513 = _4510 * _4510;
                                            bool _4514 = _4510 == 0.0f;
                                            precise float _4516 = _4509 + float(int(_4344));
                                            float _4519 = rsqrt(mad(_4516, _4516, mad(_4512, _4512, _4514 ? 0.0f : _4513)));
                                            precise float _4520 = _4519 * _4510;
                                            bool _4521 = _4519 == 0.0f;
                                            float _4523 = (_4521 || _4514) ? 0.0f : _4520;
                                            precise float _4524 = _4519 * _4512;
                                            precise float _4528 = _4519 * _4516;
                                            float _4531 = (_4521 || (_4516 == 0.0f)) ? 0.0f : _4528;
                                            precise float _4533 = (-0.0f) - _634;
                                            precise float _4534 = _4533 * _4523;
                                            precise float _4539 = (-0.0f) - _629;
                                            precise float _4541 = (-0.0f) - _639;
                                            float _4543 = clamp(mad(_4531, _4541, mad(_4539, (_4521 || (_4512 == 0.0f)) ? 0.0f : _4524, ((_4533 == 0.0f) || (_4523 == 0.0f)) ? 0.0f : _4534)), 0.0f, 1.0f);
                                            uint _4544 = asuint(_4543);
                                            float _4545 = asfloat(_4496);
                                            bool _4546 = _4543 > _4545;
                                            _6006 = _4546 ? _4344 : _4493;
                                            _6007 = _4546 ? _4497 : _4494;
                                            _6008 = _4546 ? _4368 : _4495;
                                            _6009 = asuint(_4531);
                                            _6010 = asuint((((_4544 | _4496) & 2147483647u) == 0u) ? asfloat(_4544 & _4496) : max(_4543, _4545));
                                        }
                                        else
                                        {
                                            _6006 = _4493;
                                            _6007 = _4494;
                                            _6008 = _4495;
                                            _6009 = _4432;
                                            _6010 = _4496;
                                        }
                                        _4558 = _6006;
                                        _4559 = _6007;
                                        _4560 = _6008;
                                        _4561 = _6009;
                                        _4562 = _6010;
                                    }
                                    _4563 = (_4354 + 1u) + 1u;
                                    if (_4370 || (_4435 || _4499))
                                    {
                                        _4357 = _4558;
                                        _4359 = _4559;
                                        _4361 = _4560;
                                        _4363 = _4561;
                                        _4365 = _4562;
                                    }
                                    else
                                    {
                                        uint _6001;
                                        uint _6002;
                                        uint _6003;
                                        uint _6004;
                                        uint _6005;
                                        if (int(4294967295u) < int((_4434 | _4368) | _4497))
                                        {
                                            precise float _4570 = 0.5f - _4342;
                                            precise float _4572 = 0.5f - _4350;
                                            precise float _4573 = 0.5f - _4336;
                                            precise float _4574 = _4570 + float(int(_4497));
                                            precise float _4576 = _4572 + float(int(_4368));
                                            precise float _4577 = _4574 * _4574;
                                            bool _4578 = _4574 == 0.0f;
                                            precise float _4580 = _4573 + float(int(_4434));
                                            float _4583 = rsqrt(mad(_4580, _4580, mad(_4576, _4576, _4578 ? 0.0f : _4577)));
                                            precise float _4584 = _4583 * _4574;
                                            bool _4585 = _4583 == 0.0f;
                                            float _4587 = (_4585 || _4578) ? 0.0f : _4584;
                                            precise float _4588 = _4583 * _4576;
                                            precise float _4592 = _4583 * _4580;
                                            float _4595 = (_4585 || (_4580 == 0.0f)) ? 0.0f : _4592;
                                            precise float _4597 = (-0.0f) - _634;
                                            precise float _4598 = _4597 * _4587;
                                            precise float _4603 = (-0.0f) - _629;
                                            precise float _4605 = (-0.0f) - _639;
                                            float _4607 = clamp(mad(_4595, _4605, mad(_4603, (_4585 || (_4576 == 0.0f)) ? 0.0f : _4588, ((_4597 == 0.0f) || (_4587 == 0.0f)) ? 0.0f : _4598)), 0.0f, 1.0f);
                                            uint _4608 = asuint(_4607);
                                            float _4609 = asfloat(_4562);
                                            bool _4610 = _4607 > _4609;
                                            _6001 = _4610 ? _4434 : _4558;
                                            _6002 = _4610 ? _4497 : _4559;
                                            _6003 = _4610 ? _4368 : _4560;
                                            _6004 = asuint(_4595);
                                            _6005 = asuint((((_4608 | _4562) & 2147483647u) == 0u) ? asfloat(_4608 & _4562) : max(_4607, _4609));
                                        }
                                        else
                                        {
                                            _6001 = _4558;
                                            _6002 = _4559;
                                            _6003 = _4560;
                                            _6004 = _4561;
                                            _6005 = _4562;
                                        }
                                        _4357 = _6001;
                                        _4359 = _6002;
                                        _4361 = _6003;
                                        _4363 = _6004;
                                        _4365 = _6005;
                                    }
                                    uint _4355 = (_4563 + 1u) + 1u;
                                    uint _4353 = _4352 + 1u;
                                    if ((_4355 == 8u) || (_4353 >= 4096u))
                                    {
                                        break;
                                    }
                                    else
                                    {
                                        _4352 = _4353;
                                        _4354 = _4355;
                                        _4356 = _4357;
                                        _4358 = _4359;
                                        _4360 = _4361;
                                        _4362 = _4363;
                                        _4364 = _4365;
                                        continue;
                                    }
                                }
                                uint _5971;
                                uint _5974;
                                uint _5977;
                                uint _5980;
                                uint _5983;
                                uint _5986;
                                uint _5989;
                                uint _5992;
                                uint _5995;
                                if (4294967295u != _4361)
                                {
                                    uint _4632 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
                                    bool _4634 = (_4632 >> 31u) != 0u;
                                    uint _4638 = min((_4634 ? HEAP_VIEW_SLOT : _4632), NULL_SLOT);
                                    float2 _4647 = asfloat(uint2(_192, heap_ByteAddressBuffer(_4638).Load<uint>(((min(((_4634 ? (_4632 << 4u) : 0u) + 112u), 2147483584u) >> 2u) + 1u) * 4 + 0)));
                                    float _4648 = _4647.y;
                                    uint _4649 = asuint(_4648);
                                    uint _4668 = (_4325 * _4361) * _4315;
                                    uint _4671 = _4357 + (((_4315 * uint(float(_4239))) * _4315) * _4325);
                                    uint _4673 = (_4671 + (_4325 * _4359)) + _4668;
                                    heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_135 + 3776u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min(_4673, 134217727u)] = _4648.xxxx;
                                    _5971 = _4649;
                                    _5974 = _4649;
                                    _5977 = _4649;
                                    _5980 = _4649;
                                    _5983 = _4673;
                                    _5986 = _4668;
                                    _5989 = _4671;
                                    _5992 = _4363;
                                    _5995 = _4344;
                                }
                                else
                                {
                                    _5971 = _630;
                                    _5974 = _640;
                                    _5977 = _635;
                                    _5980 = _4357;
                                    _5983 = _4359;
                                    _5986 = _4361;
                                    _5989 = _4239;
                                    _5992 = _4363;
                                    _5995 = _4344;
                                }
                                _5972 = _5971;
                                _5975 = _5974;
                                _5978 = _5977;
                                _5981 = _5980;
                                _5984 = _5983;
                                _5987 = _5986;
                                _5990 = _5989;
                                _5993 = _5992;
                                _5996 = _5995;
                            }
                            _5973 = _5972;
                            _5976 = _5975;
                            _5979 = _5978;
                            _5982 = _5981;
                            _5985 = _5984;
                            _5988 = _5987;
                            _5991 = _5990;
                            _5994 = _5993;
                            _5997 = _5996;
                            _6000 = 0u;
                            _6183 = true;
                        }
                        else
                        {
                            _5973 = _192;
                            _5976 = _192;
                            _5979 = _192;
                            _5982 = _192;
                            _5985 = _192;
                            _5988 = _192;
                            _5991 = _192;
                            _5994 = _192;
                            _5997 = _192;
                            _6000 = _192;
                            _6183 = false;
                        }
                        _4686 = _5973;
                        _4687 = _5976;
                        _4688 = _5979;
                        _4689 = _5982;
                        _4690 = _5985;
                        _4691 = _5988;
                        _4692 = _5991;
                        _4693 = _5994;
                        _4694 = _5997;
                        _4695 = _6000;
                        _6167 = _6166;
                        _5877 = _6183;
                    }
                    else
                    {
                        _4686 = _630;
                        _4687 = _640;
                        _4688 = _635;
                        _4689 = _467;
                        _4690 = _462;
                        _4691 = _472;
                        _4692 = _644;
                        _4693 = _642;
                        _4694 = _646;
                        _4695 = _4173;
                        _6167 = _6165;
                        _5877 = true;
                    }
                    uint _5912;
                    uint _5917;
                    uint _5922;
                    uint _5927;
                    uint _5932;
                    uint _5937;
                    uint _5942;
                    uint _5947;
                    uint _5952;
                    bool _6170;
                    if (_5877)
                    {
                        uint _5911;
                        uint _5916;
                        uint _5921;
                        uint _5926;
                        uint _5931;
                        uint _5936;
                        uint _5941;
                        uint _5946;
                        uint _5951;
                        bool _6169;
                        if (_4175)
                        {
                            _5911 = _4690;
                            _5916 = _4167;
                            _5921 = _4168;
                            _5926 = _4169;
                            _5931 = _4170;
                            _5936 = _4171;
                            _5941 = _4172;
                            _5946 = _4695;
                            _5951 = _4174;
                            _6169 = _6167;
                        }
                        else
                        {
                            uint _4700 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                            uint _4701 = min(_4700, NULL_SLOT);
                            uint _4710 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4700, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _4711 = 1588u + _4710;
                            uint _4720 = 1592u + _4710;
                            uint _4729 = 1596u + _4710;
                            uint _4738 = 1600u + _4710;
                            float _4746 = asfloat(heap_ByteAddressBuffer(_4701).Load<uint>((min(((_4738 < _4710) ? 1600u : _4738), 2147483584u) >> 2u) * 4 + 0));
                            uint _4747 = 1680u + _4710;
                            float _4756 = asfloat(_4174);
                            float _4757 = asfloat(_4686);
                            float _4759 = mad(_4756, _4757, asfloat(_4694));
                            float _4760 = asfloat(_4688);
                            float _4762 = mad(_4756, _4760, asfloat(_4693));
                            float _4763 = asfloat(_4687);
                            float _4765 = mad(_4756, _4763, asfloat(_4692));
                            float _4766 = mad(-0.25f, _4757, _4759);
                            float _4768 = mad(-0.25f, _4760, _4762);
                            float _4769 = mad(-0.25f, _4763, _4765);
                            uint _4771 = asuint(mad(_4746, _4768, asfloat(heap_ByteAddressBuffer(_4701).Load<uint>((min(((_4720 < _4710) ? 1592u : _4720), 2147483584u) >> 2u) * 4 + 0))));
                            uint _4773 = asuint(mad(asfloat(heap_ByteAddressBuffer(_4701).Load<uint>((min(((_4747 < _4710) ? 1680u : _4747), 2147483584u) >> 2u) * 4 + 0)), _4769, asfloat(heap_ByteAddressBuffer(_4701).Load<uint>((min(((_4729 < _4710) ? 1596u : _4729), 2147483584u) >> 2u) * 4 + 0))));
                            uint _4775 = asuint(mad(_4746, _4766, asfloat(heap_ByteAddressBuffer(_4701).Load<uint>((min(((_4711 < _4710) ? 1588u : _4711), 2147483584u) >> 2u) * 4 + 0))));
                            uint _4778;
                            _4778 = 0u;
                            bool _5881;
                            bool _6168;
                            uint _4776 = 0u;
                            uint _4780 = _4773;
                            uint _4782 = _4771;
                            uint _4784 = _4775;
                            float _4786;
                            float _4789;
                            float _4792;
                            uint _4795;
                            uint _4796;
                            uint _4797;
                            bool _4800;
                            for (;;)
                            {
                                _4786 = asfloat(_4784);
                                _4789 = asfloat(_4782);
                                _4792 = asfloat(_4780);
                                _4795 = 2147483647u & _4784;
                                _4796 = 2147483647u & _4782;
                                _4797 = 2147483647u & _4780;
                                _4800 = (abs(_4786) >= 1.0f) ? false : ((abs(_4789) >= 1.0f) ? false : (!(abs(_4792) >= 1.0f)));
                                uint _4829;
                                if (_4800)
                                {
                                    _4829 = 0u;
                                }
                                else
                                {
                                    uint _4805 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                                    uint _4806 = min(_4805, NULL_SLOT);
                                    uint _4815 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4805, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _4816 = 1840u + _4815;
                                    _4829 = ((asuint(asfloat(heap_ByteAddressBuffer(_4806).Load<uint>((min(((_4816 < _4815) ? 1840u : _4816), 2147483584u) >> 2u) * 4 + 0))) + 4294967295u) > _4778) ? 4294967295u : 0u;
                                }
                                if (4294967295u == _4829)
                                {
                                    uint _4779 = _4778 + 1u;
                                    uint _5206 = _4779 << 4u;
                                    uint _5207 = _5206 + 1588u;
                                    uint _5208 = _5206 + 1680u;
                                    uint _5213 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                                    uint _5214 = min(_5213, NULL_SLOT);
                                    uint _5223 = asuint(asfloat(view_shifts.Load<uint>((min((min(_5213, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _5224 = _5207 + _5223;
                                    uint _5232 = _5207 + 4u;
                                    uint _5233 = _5232 + _5223;
                                    uint _5241 = _5207 + 8u;
                                    uint _5242 = _5241 + _5223;
                                    uint _5250 = _5207 + 12u;
                                    uint _5251 = _5250 + _5223;
                                    float _5258 = asfloat(heap_ByteAddressBuffer(_5214).Load<uint>((min(((_5251 < _5223) ? _5250 : _5251), 2147483584u) >> 2u) * 4 + 0));
                                    uint _5259 = _5208 + _5223;
                                    uint _4777 = _4776 + 1u;
                                    if (_4777 < 4096u)
                                    {
                                        _4776 = _4777;
                                        _4778 = _4779;
                                        _4780 = asuint(mad(asfloat(heap_ByteAddressBuffer(_5214).Load<uint>((min(((_5259 < _5223) ? _5208 : _5259), 2147483584u) >> 2u) * 4 + 0)), _4769, asfloat(heap_ByteAddressBuffer(_5214).Load<uint>((min(((_5242 < _5223) ? _5241 : _5242), 2147483584u) >> 2u) * 4 + 0))));
                                        _4782 = asuint(mad(_5258, _4768, asfloat(heap_ByteAddressBuffer(_5214).Load<uint>((min(((_5233 < _5223) ? _5232 : _5233), 2147483584u) >> 2u) * 4 + 0))));
                                        _4784 = asuint(mad(_5258, _4766, asfloat(heap_ByteAddressBuffer(_5214).Load<uint>((min(((_5224 < _5223) ? _5207 : _5224), 2147483584u) >> 2u) * 4 + 0))));
                                        continue;
                                    }
                                    else
                                    {
                                        _6168 = true;
                                        _5881 = false;
                                        break;
                                    }
                                }
                                else
                                {
                                    _6168 = false;
                                    _5881 = true;
                                    break;
                                }
                            }
                            uint _5910;
                            uint _5915;
                            uint _5920;
                            uint _5925;
                            uint _5930;
                            uint _5935;
                            uint _5940;
                            uint _5945;
                            uint _5950;
                            if (_5881)
                            {
                                if (!((1.0f < asfloat(_4795)) || ((1.0f < asfloat(_4796)) || (1.0f < asfloat(_4797)))))
                                {
                                    uint _4843 = asuint(asfloat(table_lists.Load<uint>((_525 >> 2u) * 4 + 0)));
                                    uint _4844 = min(_4843, NULL_SLOT);
                                    uint _4853 = asuint(asfloat(view_shifts.Load<uint>((min((min(_4843, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _4854 = 1420u + _4853;
                                    uint _4863 = asuint(asfloat(heap_ByteAddressBuffer(_4844).Load<uint>((min(((_4854 < _4853) ? 1420u : _4854), 2147483584u) >> 2u) * 4 + 0)));
                                    uint _4864 = 1424u + _4853;
                                    uint _4873 = asuint(asfloat(heap_ByteAddressBuffer(_4844).Load<uint>((min(((_4864 < _4853) ? 1424u : _4864), 2147483584u) >> 2u) * 4 + 0)));
                                    float _4874 = mad(_4792, 0.5f, 0.5f);
                                    float _4875 = mad(_4786, 0.5f, 0.5f);
                                    float _4876 = float(_4873);
                                    float _4877 = float(_4863);
                                    precise float _4879 = _4876 * _4874;
                                    float _4883 = ((_4876 == 0.0f) || (_4874 == 0.0f)) ? 0.0f : _4879;
                                    float _4884 = mad(_4789, 0.5f, 0.5f);
                                    uint _4886 = uint(int(mad(_4876, _4874, -0.5f)));
                                    precise float _4888 = _4877 * _4884;
                                    bool _4889 = _4877 == 0.0f;
                                    float _4892 = (_4889 || (_4884 == 0.0f)) ? 0.0f : _4888;
                                    uint _4893 = uint(int(mad(_4877, _4875, -0.5f)));
                                    precise float _4894 = _4877 * _4875;
                                    float _4897 = (_4889 || (_4875 == 0.0f)) ? 0.0f : _4894;
                                    uint _4898 = uint(int(mad(_4877, _4884, -0.5f)));
                                    uint _5104;
                                    uint _4904;
                                    uint _4906;
                                    uint _4908;
                                    uint _4910;
                                    uint _4899 = 0u;
                                    uint _4901 = 0u;
                                    uint _4903 = 4294967295u;
                                    uint _4905 = 4294967295u;
                                    uint _4907 = 0u;
                                    uint _4909 = 4294967295u;
                                    bool _4912;
                                    uint _4913;
                                    bool _4914;
                                    bool _4915;
                                    bool _4917;
                                    for (;;)
                                    {
                                        _4912 = _4863 <= _4898;
                                        _4913 = (_4901 >> 2u) + _4893;
                                        _4914 = _4873 <= _4886;
                                        _4915 = _4863 <= _4913;
                                        _4917 = _4912 || (_4914 || _4915);
                                        uint _4973;
                                        uint _4974;
                                        uint _4975;
                                        uint _4976;
                                        if (_4917)
                                        {
                                            _4973 = _4903;
                                            _4974 = _4905;
                                            _4975 = _4907;
                                            _4976 = _4909;
                                        }
                                        else
                                        {
                                            uint _5967;
                                            uint _5968;
                                            uint _5969;
                                            uint _5970;
                                            if (int(4294967295u) < int((_4886 | _4913) | _4898))
                                            {
                                                precise float _4922 = 0.5f - _4892;
                                                precise float _4924 = 0.5f - _4897;
                                                precise float _4925 = 0.5f - _4883;
                                                precise float _4926 = _4922 + float(int(_4898));
                                                precise float _4928 = _4924 + float(int(_4913));
                                                precise float _4929 = _4926 * _4926;
                                                bool _4930 = _4926 == 0.0f;
                                                precise float _4932 = _4925 + float(int(_4886));
                                                float _4935 = rsqrt(mad(_4932, _4932, mad(_4928, _4928, _4930 ? 0.0f : _4929)));
                                                precise float _4936 = _4935 * _4926;
                                                bool _4937 = _4935 == 0.0f;
                                                float _4939 = (_4937 || _4930) ? 0.0f : _4936;
                                                precise float _4940 = _4935 * _4928;
                                                precise float _4944 = _4935 * _4932;
                                                precise float _4948 = (-0.0f) - _4760;
                                                precise float _4949 = _4948 * _4939;
                                                precise float _4954 = (-0.0f) - _4757;
                                                precise float _4956 = (-0.0f) - _4763;
                                                float _4958 = clamp(mad((_4937 || (_4932 == 0.0f)) ? 0.0f : _4944, _4956, mad(_4954, (_4937 || (_4928 == 0.0f)) ? 0.0f : _4940, ((_4948 == 0.0f) || (_4939 == 0.0f)) ? 0.0f : _4949)), 0.0f, 1.0f);
                                                uint _4959 = asuint(_4958);
                                                float _4960 = asfloat(_4907);
                                                bool _4961 = _4958 > _4960;
                                                _5967 = _4961 ? _4898 : _4903;
                                                _5968 = _4961 ? _4913 : _4905;
                                                _5969 = asuint((((_4959 | _4907) & 2147483647u) == 0u) ? asfloat(_4959 & _4907) : max(_4958, _4960));
                                                _5970 = _4961 ? _4886 : _4909;
                                            }
                                            else
                                            {
                                                _5967 = _4903;
                                                _5968 = _4905;
                                                _5969 = _4907;
                                                _5970 = _4909;
                                            }
                                            _4973 = _5967;
                                            _4974 = _5968;
                                            _4975 = _5969;
                                            _4976 = _5970;
                                        }
                                        uint _4977 = 1u + _4886;
                                        bool _4978 = _4873 <= _4977;
                                        uint _5036;
                                        uint _5037;
                                        uint _5038;
                                        uint _5039;
                                        if (_4912 || (_4915 || _4978))
                                        {
                                            _5036 = _4973;
                                            _5037 = _4974;
                                            _5038 = _4975;
                                            _5039 = _4976;
                                        }
                                        else
                                        {
                                            uint _5963;
                                            uint _5964;
                                            uint _5965;
                                            uint _5966;
                                            if (int(4294967295u) < int((_4977 | _4913) | _4898))
                                            {
                                                precise float _4985 = 0.5f - _4892;
                                                precise float _4987 = 0.5f - _4897;
                                                precise float _4988 = 0.5f - _4883;
                                                precise float _4989 = _4985 + float(int(_4898));
                                                precise float _4991 = _4987 + float(int(_4913));
                                                precise float _4992 = _4989 * _4989;
                                                bool _4993 = _4989 == 0.0f;
                                                precise float _4995 = _4988 + float(int(_4977));
                                                float _4998 = rsqrt(mad(_4995, _4995, mad(_4991, _4991, _4993 ? 0.0f : _4992)));
                                                precise float _4999 = _4998 * _4989;
                                                bool _5000 = _4998 == 0.0f;
                                                float _5002 = (_5000 || _4993) ? 0.0f : _4999;
                                                precise float _5003 = _4998 * _4991;
                                                precise float _5007 = _4998 * _4995;
                                                precise float _5011 = (-0.0f) - _4760;
                                                precise float _5012 = _5011 * _5002;
                                                precise float _5017 = (-0.0f) - _4757;
                                                precise float _5019 = (-0.0f) - _4763;
                                                float _5021 = clamp(mad((_5000 || (_4995 == 0.0f)) ? 0.0f : _5007, _5019, mad(_5017, (_5000 || (_4991 == 0.0f)) ? 0.0f : _5003, ((_5011 == 0.0f) || (_5002 == 0.0f)) ? 0.0f : _5012)), 0.0f, 1.0f);
                                                uint _5022 = asuint(_5021);
                                                float _5023 = asfloat(_4975);
                                                bool _5024 = _5021 > _5023;
                                                _5963 = _5024 ? _4898 : _4973;
                                                _5964 = _5024 ? _4913 : _4974;
                                                _5965 = asuint((((_5022 | _4975) & 2147483647u) == 0u) ? asfloat(_5022 & _4975) : max(_5021, _5023));
                                                _5966 = _5024 ? _4977 : _4976;
                                            }
                                            else
                                            {
                                                _5963 = _4973;
                                                _5964 = _4974;
                                                _5965 = _4975;
                                                _5966 = _4976;
                                            }
                                            _5036 = _5963;
                                            _5037 = _5964;
                                            _5038 = _5965;
                                            _5039 = _5966;
                                        }
                                        uint _5040 = 1u + _4898;
                                        bool _5042 = _4863 <= _5040;
                                        uint _5100;
                                        uint _5101;
                                        uint _5102;
                                        uint _5103;
                                        if (_4914 || (_4915 || _5042))
                                        {
                                            _5100 = _5036;
                                            _5101 = _5037;
                                            _5102 = _5038;
                                            _5103 = _5039;
                                        }
                                        else
                                        {
                                            uint _5959;
                                            uint _5960;
                                            uint _5961;
                                            uint _5962;
                                            if (int(4294967295u) < int((_4886 | _4913) | _5040))
                                            {
                                                precise float _5049 = 0.5f - _4892;
                                                precise float _5051 = 0.5f - _4897;
                                                precise float _5052 = 0.5f - _4883;
                                                precise float _5053 = _5049 + float(int(_5040));
                                                precise float _5055 = _5051 + float(int(_4913));
                                                precise float _5056 = _5053 * _5053;
                                                bool _5057 = _5053 == 0.0f;
                                                precise float _5059 = _5052 + float(int(_4886));
                                                float _5062 = rsqrt(mad(_5059, _5059, mad(_5055, _5055, _5057 ? 0.0f : _5056)));
                                                precise float _5063 = _5062 * _5053;
                                                bool _5064 = _5062 == 0.0f;
                                                float _5066 = (_5064 || _5057) ? 0.0f : _5063;
                                                precise float _5067 = _5062 * _5055;
                                                precise float _5071 = _5062 * _5059;
                                                precise float _5075 = (-0.0f) - _4760;
                                                precise float _5076 = _5075 * _5066;
                                                precise float _5081 = (-0.0f) - _4757;
                                                precise float _5083 = (-0.0f) - _4763;
                                                float _5085 = clamp(mad((_5064 || (_5059 == 0.0f)) ? 0.0f : _5071, _5083, mad(_5081, (_5064 || (_5055 == 0.0f)) ? 0.0f : _5067, ((_5075 == 0.0f) || (_5066 == 0.0f)) ? 0.0f : _5076)), 0.0f, 1.0f);
                                                uint _5086 = asuint(_5085);
                                                float _5087 = asfloat(_5038);
                                                bool _5088 = _5085 > _5087;
                                                _5959 = _5088 ? _5040 : _5036;
                                                _5960 = _5088 ? _4913 : _5037;
                                                _5961 = asuint((((_5086 | _5038) & 2147483647u) == 0u) ? asfloat(_5086 & _5038) : max(_5085, _5087));
                                                _5962 = _5088 ? _4886 : _5039;
                                            }
                                            else
                                            {
                                                _5959 = _5036;
                                                _5960 = _5037;
                                                _5961 = _5038;
                                                _5962 = _5039;
                                            }
                                            _5100 = _5959;
                                            _5101 = _5960;
                                            _5102 = _5961;
                                            _5103 = _5962;
                                        }
                                        _5104 = (_4901 + 1u) + 1u;
                                        if (_4915 || (_4978 || _5042))
                                        {
                                            _4904 = _5100;
                                            _4906 = _5101;
                                            _4908 = _5102;
                                            _4910 = _5103;
                                        }
                                        else
                                        {
                                            uint _5955;
                                            uint _5956;
                                            uint _5957;
                                            uint _5958;
                                            if (int(4294967295u) < int((_4977 | _4913) | _5040))
                                            {
                                                precise float _5111 = 0.5f - _4892;
                                                precise float _5113 = 0.5f - _4897;
                                                precise float _5114 = 0.5f - _4883;
                                                precise float _5115 = _5111 + float(int(_5040));
                                                precise float _5117 = _5113 + float(int(_4913));
                                                precise float _5118 = _5115 * _5115;
                                                bool _5119 = _5115 == 0.0f;
                                                precise float _5121 = _5114 + float(int(_4977));
                                                float _5124 = rsqrt(mad(_5121, _5121, mad(_5117, _5117, _5119 ? 0.0f : _5118)));
                                                precise float _5125 = _5124 * _5115;
                                                bool _5126 = _5124 == 0.0f;
                                                float _5128 = (_5126 || _5119) ? 0.0f : _5125;
                                                precise float _5129 = _5124 * _5117;
                                                precise float _5133 = _5124 * _5121;
                                                precise float _5137 = (-0.0f) - _4760;
                                                precise float _5138 = _5137 * _5128;
                                                precise float _5143 = (-0.0f) - _4757;
                                                precise float _5145 = (-0.0f) - _4763;
                                                float _5147 = clamp(mad((_5126 || (_5121 == 0.0f)) ? 0.0f : _5133, _5145, mad(_5143, (_5126 || (_5117 == 0.0f)) ? 0.0f : _5129, ((_5137 == 0.0f) || (_5128 == 0.0f)) ? 0.0f : _5138)), 0.0f, 1.0f);
                                                uint _5148 = asuint(_5147);
                                                float _5149 = asfloat(_5102);
                                                bool _5150 = _5147 > _5149;
                                                _5955 = _5150 ? _5040 : _5100;
                                                _5956 = _5150 ? _4913 : _5101;
                                                _5957 = asuint((((_5148 | _5102) & 2147483647u) == 0u) ? asfloat(_5148 & _5102) : max(_5147, _5149));
                                                _5958 = _5150 ? _4977 : _5103;
                                            }
                                            else
                                            {
                                                _5955 = _5100;
                                                _5956 = _5101;
                                                _5957 = _5102;
                                                _5958 = _5103;
                                            }
                                            _4904 = _5955;
                                            _4906 = _5956;
                                            _4908 = _5957;
                                            _4910 = _5958;
                                        }
                                        uint _4902 = (_5104 + 1u) + 1u;
                                        uint _4900 = _4899 + 1u;
                                        if ((_4902 == 8u) || (_4900 >= 4096u))
                                        {
                                            break;
                                        }
                                        else
                                        {
                                            _4899 = _4900;
                                            _4901 = _4902;
                                            _4903 = _4904;
                                            _4905 = _4906;
                                            _4907 = _4908;
                                            _4909 = _4910;
                                            continue;
                                        }
                                    }
                                    if (4294967295u != _4906)
                                    {
                                        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_79 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min((((_4910 + (((_4863 * uint(float(_4778))) * _4863) * _4873)) + (_4873 * _4904)) + ((_4873 * _4906) * _4863)), 134217727u)] = 8.9683101716788292539118693330555e-44f.xxxx;
                                    }
                                }
                                precise float _5194 = asfloat(_4689) - _4762;
                                precise float _5196 = asfloat(_4690) - _4759;
                                precise float _5198 = asfloat(_4691) - _4765;
                                precise float _5199 = _5194 * _5194;
                                _5910 = _4690;
                                _5915 = _4167;
                                _5920 = _4168;
                                _5925 = _4169;
                                _5930 = _4170;
                                _5935 = _4171;
                                _5940 = _4172;
                                _5945 = _4695;
                                _5950 = asuint(sqrt(mad(_5198, _5198, mad(_5196, _5196, (_5194 == 0.0f) ? 0.0f : _5199))));
                            }
                            else
                            {
                                _5910 = _192;
                                _5915 = _192;
                                _5920 = _192;
                                _5925 = _192;
                                _5930 = _192;
                                _5935 = _192;
                                _5940 = _192;
                                _5945 = _192;
                                _5950 = _192;
                            }
                            _5911 = _5910;
                            _5916 = _5915;
                            _5921 = _5920;
                            _5926 = _5925;
                            _5931 = _5930;
                            _5936 = _5935;
                            _5941 = _5940;
                            _5946 = _5945;
                            _5951 = _5950;
                            _6169 = _6168;
                        }
                        _5912 = _5911;
                        _5917 = _5916;
                        _5922 = _5921;
                        _5927 = _5926;
                        _5932 = _5931;
                        _5937 = _5936;
                        _5942 = _5941;
                        _5947 = _5946;
                        _5952 = _5951;
                        _6170 = _6169;
                    }
                    else
                    {
                        _5912 = _192;
                        _5917 = _192;
                        _5922 = _192;
                        _5927 = _192;
                        _5932 = _192;
                        _5937 = _192;
                        _5942 = _192;
                        _5947 = _192;
                        _5952 = _192;
                        _6170 = _6167;
                    }
                    _5913 = _5912;
                    _5918 = _5917;
                    _5923 = _5922;
                    _5928 = _5927;
                    _5933 = _5932;
                    _5938 = _5937;
                    _5943 = _5942;
                    _5948 = _5947;
                    _5953 = _5952;
                    _6171 = _6170;
                }
                else
                {
                    _5913 = _192;
                    _5918 = _192;
                    _5923 = _192;
                    _5928 = _192;
                    _5933 = _192;
                    _5938 = _192;
                    _5943 = _192;
                    _5948 = _192;
                    _5953 = _192;
                    _6171 = _6165;
                }
                _5914 = _5913;
                _5919 = _5918;
                _5924 = _5923;
                _5929 = _5928;
                _5934 = _5933;
                _5939 = _5938;
                _5944 = _5943;
                _5949 = _5948;
                _5954 = _5953;
                _5855 = _6171;
            }
            else
            {
                _5914 = _192;
                _5919 = _192;
                _5924 = _192;
                _5929 = _192;
                _5934 = _192;
                _5939 = _192;
                _5944 = _192;
                _5949 = _192;
                _5954 = _192;
                _5855 = _6158;
            }
            if (_5855)
            {
                return;
            }
            _5271 = _5914;
            _5272 = _5919;
            _5273 = _5924;
            _5274 = _5929;
            _5275 = _5934;
            _5276 = _5939;
            _5277 = _5944;
            _5278 = _5949;
            _5279 = _5954;
        }
        else
        {
            _5271 = _382;
            _5272 = 4294967295u;
            _5273 = 4294967295u;
            _5274 = 0u;
            _5275 = 4294967295u;
            _5276 = 0u;
            _5277 = 0u;
            _5278 = 0u;
            _5279 = 3212836864u;
        }
        uint _5284 = asuint(asfloat(table_lists.Load<uint>((_93 >> 2u) * 4 + 0)));
        bool _5286 = (_5284 >> 31u) != 0u;
        uint _5290 = min((_5286 ? HEAP_VIEW_SLOT : _5284), NULL_SLOT);
        float _5299 = asfloat(_5277);
        precise float _5300 = 2047.0f * _5299;
        float _5361 = asfloat(_5274);
        precise float _5362 = 2047.0f * _5361;
        float _5377 = mad(asfloat(heap_ByteAddressBuffer(_5290).Load<uint>((min((_5286 ? (_5284 << 4u) : 0u), 2147483584u) >> 2u) * 4 + 0)), _86, _85);
        precise float _5378 = 3.0f * _5377;
        uint _5387 = uint((_5377 == 0.0f) ? 0.0f : _5378);
        uint _5395 = min(asuint(asfloat(table_lists.Load<uint>((min((((_79 + 192u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
        heap_RWBuffer_float4(_5395)[min(_5387, 134217727u)] = asfloat(((uint((_5361 == 0.0f) ? 0.0f : _5362) << 16u) | (32767u & ((_5271 & 4294901760u) | (uint(asuint16(float16_t(asfloat(_5279)))) & 65535u)))) | 4160749568u).xxxx;
        heap_RWBuffer_float4(_5395)[min((1u + _5387), 134217727u)] = asfloat((_5272 & 1023u) | (_5273 << 17u)).xxxx;
        heap_RWBuffer_float4(_5395)[min((2u + _5387), 134217727u)] = asfloat(((((0u != _5278) ? 2147483648u : 0u) | ((0u != _5276) ? 1073741824u : 0u)) | uint((_5299 == 0.0f) ? 0.0f : _5300)) | (268433408u & (_5275 << 11u))).xxxx;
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
