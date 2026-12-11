// caf96a3229145fa6, compute: CollisionRaytraced, the collision of each record of a buffer of moving
// points (96 bytes a record, the table at root parameter 1 +0x140) with the scene: one ray from the
// point's previous position (table +0x20) toward its record position, and on a hit the record is
// moved back along the hit triangle's interpolated vertex normal, its velocity reflected, and flags
// set; every record in range is written back and the count at table +0x160 is lowered by the hits
// a random test removes.
//
// The layer's translation of the console program (its DXIL decompiled, translated with the
// translator's defaults and the host's view heap of 1,000,000 slots), with its bindings restored as the translation makes them (README "Bindings": heap
// views through ResourceDescriptorHeap typed as the translation's handles; user data b0 space0 16
// dwords; [WaveSize(32)] [numthreads(64, 1, 1)]: the console's wave of 64 as two host waves, whose
// exchanges through group-shared words 1024 to 1026 and their barriers are the translation's) and these
// changes, marked where they are:
// - the console's one walk of its ray-tracing structure
//   is a host ray query of structure view 0 (t248, caf96a3229145fa6.compute.views), a closest-hit
//   search with no culling and the instance mask the program computes; the root load before it
//   (header +48) is gone and an empty top level gives a miss through the query;
// - its candidate body (the alpha test) is candidate_decision, run in the Proceed loop for each
//   non-opaque candidate with the candidate's fields from the query; its three reads of the first
//   active lane's value read each lane's own;
// - the structure reads after the walk take the committed hit's contribution, geometry index,
//   instance index and primitive index from the query;
// - the Proceed loop stops where the console's walk stops: the walk counts its passes in s43 (0 at
//   0x2338, +1 at 0x2584) and leaves past 0xfffe (0x258c, a constant of the code) with its cap flag
//   v57 all ones (0x25ac), which the code after X takes as a hit with the cap's result (0x3244,
//   0x3260). The loop counts in rq_count, 0 at the trace and +1 for each candidate before its
//   decision, makes the same test, and at the cap ends the query (Abort()) with the committed state
//   as it stands and sets the flag (_4662). A pass of the console's walk is a node visit and a pass
//   of the loop a candidate, and a ray has at most as many candidates as node visits: the host's stop
//   never ends a ray the console would not have ended, and it may let one go on that the console
//   would have ended;
// - title memory by address (t254, u253), which only the walk and those reads read, is not declared (the host still binds it), the
//   walk's group-shared stack is gone, and with the walk goes the translation's bound on its loop
//   (4096 passes, which ended the program before its barriers).
// The rest is the translation as it came: every name is a number of the decompile.

#include "view_heap_layout.hlsli"

static bool _10055;
static uint _10291;

struct BindlessCBV_1_1_1
{
    float4 _m0[4096];
};

ByteAddressBuffer _35 : register(t252, space1);
ByteAddressBuffer _43 : register(t255, space1);
cbuffer _50_52 : register(b0, space0)
{
    float4 _52_m0[4] : packoffset(c0);
};

SamplerState _55 : register(s0, space0);
SamplerState _56 : register(s1, space0);
SamplerState _57 : register(s2, space0);

// The view heap, directly indexed (README "Descriptors"), with the view types the translation's
// handles have; *_nu: the index differs between lanes (NonUniformResourceIndex).
// The bytes (0, 4, 8 or 12) by which the raw view at each host view heap slot begins before the
// console's view (larp_shader::emit::SLOT_SHIFTS, t253 space1): added to every byte offset through a
// view from the heap, except where the sum passes 2^32, as the translation does.
ByteAddressBuffer view_shifts : register(t253, space1);
uint shifted(uint slot, uint off) { uint s = view_shifts.Load<uint>(min(slot, 2097151u) * 4); uint b = off + s; return b < s ? off : b; }
ByteAddressBuffer heap_srv_raw(uint i) { ByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
ByteAddressBuffer heap_srv_raw_nu(uint i) { ByteAddressBuffer r = ResourceDescriptorHeap[NonUniformResourceIndex(i)]; return r; }
RWByteAddressBuffer heap_uav_raw(uint i) { RWByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
RWByteAddressBuffer heap_uav_raw_nu(uint i) { RWByteAddressBuffer r = ResourceDescriptorHeap[NonUniformResourceIndex(i)]; return r; }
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
ConstantBuffer<BindlessCBV_1_1_1> heap_cbv_nu(uint i) { ConstantBuffer<BindlessCBV_1_1_1> r = ResourceDescriptorHeap[NonUniformResourceIndex(i)]; return r; }
Buffer<float4> heap_buf(uint i) { Buffer<float4> r = ResourceDescriptorHeap[i]; return r; }
Buffer<float4> heap_buf_nu(uint i) { Buffer<float4> r = ResourceDescriptorHeap[NonUniformResourceIndex(i)]; return r; }
Texture2D<float4> heap_tex2d(uint i) { Texture2D<float4> r = ResourceDescriptorHeap[i]; return r; }
Texture2D<float4> heap_tex2d_nu(uint i) { Texture2D<float4> r = ResourceDescriptorHeap[NonUniformResourceIndex(i)]; return r; }

static uint3 gl_WorkGroupID;
struct SPIRV_Cross_Input
{
    uint3 gl_WorkGroupID : SV_GroupID;
};

// The host top level of the structure view this program traces (caf96a3229145fa6.compute.views):
// view 0, table root parameter 1 +0x60 (console s_load_dwordx4 at 0x227C).
RaytracingAccelerationStructure scene : register(t248, space1);

// Group-shared memory: words 1024 to 1026 are the translation's exchange between the console wave's
// two halves; the walk's stack, which used the words below them, is gone.
groupshared uint _61[1027];

uint2 spvTextureSize(Texture2D<float4> Tex, uint Level, out uint Param)
{
    uint2 ret;
    Tex.GetDimensions(Level, ret.x, ret.y, Param);
    return ret;
}

uint spvPackHalf2x16(float2 value)
{
    uint2 Packed = f32tof16(value);
    return Packed.x | (Packed.y << 16);
}

float2 spvUnpackHalf2x16(uint value)
{
    return f16tof32(uint2(value & 0xffff, value >> 16));
}

// The candidate body of the console's walk (C 0x29E4 to J 0x30A4):
// the translation's code of it, run for a non-opaque
// candidate with the candidate's fields from the query in place of the structure reads:
// instance +52 & 0x3FFF the contribution, triangle +48 >> 8 the geometry index, triangle +52 /
// +56 by the pointer's kind the primitive index, I/den and J/den the barycentrics. It reads the
// record R[(contribution & 0x3FFF) + geometry] (116 bytes, the table at root parameter 0 +0x480):
// a record with any of bits 0x3C000 of +0 set rejects; else the UV of the hit point from the
// triangle's three indices (index buffer R +12) in the UV buffer (R +16, format and stride in its
// header +12, scale +124), times R +68/+72 plus R +76/+80, samples alpha of the texture R +52 at
// level 0 and commits when it is at least R +84.
// The console reads three values of it from the first active lane with no loop over lanes (the
// index section's base, 0x2BC8; the UV buffer's descriptor, 0x2DE8 for the s_load at 0x2DF4; its
// stride, 0x2E3C): here each lane reads its own (on the host the lanes in a Proceed loop each sit
// at their own candidate). True: commit (the console's decision register v69 = -1 at J).
bool candidate_decision(uint contribution, uint geometry, uint primitive, float bary_i, float bary_j, uint _3899)
{
    uint _6291 = (geometry + (16383u & contribution)) * 116u;
    uint _6297 = min(asuint(asfloat(_35.Load<uint>((_3899 >> 2u) * 4 + 0))), NULL_SLOT);
    uint _6935;
    if (0u == (245760u & asuint(asfloat(heap_srv_raw(_6297).Load<uint>(shifted(_6297, (min(_6291, 2147483584u) >> 2u) * 4 + 0))))))
    {
        uint _6314 = min(asuint(asfloat(_35.Load<uint>((_3899 >> 2u) * 4 + 0))), NULL_SLOT);
        uint _6338 = min((_6291 + 68u), 2147483584u) >> 2u;
        float4 _6351 = asfloat(uint4(heap_srv_raw(_6314).Load<uint>(shifted(_6314, _6338 * 4 + 0)), heap_srv_raw(_6314).Load<uint>(shifted(_6314, (_6338 + 1u) * 4 + 0)), heap_srv_raw(_6314).Load<uint>(shifted(_6314, (_6338 + 2u) * 4 + 0)), heap_srv_raw(_6314).Load<uint>(shifted(_6314, (_6338 + 3u) * 4 + 0))));
        float _6354 = _6351.z;
        uint _6467 = primitive;
        precise float _6468 = 1.0f - bary_i;
        precise float _6470 = _6468 - bary_j;
        uint _6474 = min(min(((asuint(asfloat(heap_srv_raw(_6314).Load<uint>(shifted(_6314, (min((_6291 + 12u), 2147483584u) >> 2u) * 4 + 0)))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
        uint _6477 = min(0u, 2147483584u) >> 2u;
        float2 _6484 = asfloat(uint2(heap_srv_raw_nu(_6474).Load<uint>(shifted(_6474, _6477 * 4 + 0)), heap_srv_raw_nu(_6474).Load<uint>(shifted(_6474, (_6477 + 1u) * 4 + 0))));
        uint _6493 = ((asuint(_6484.x) << 4u) & 2097136u) | 12u;
        uint _6501 = asuint(asfloat(heap_srv_raw_nu(_6474).Load<uint>(shifted(_6474, (min(((_6467 << 2u) + _6493), 2147483584u) >> 2u) * 4 + 0))));
        uint _6508 = min((12u + (32752u & (_6501 >> 17u))), 2147483584u) >> 2u;
        float2 _6515 = asfloat(uint2(heap_srv_raw_nu(_6474).Load<uint>(shifted(_6474, _6508 * 4 + 0)), heap_srv_raw_nu(_6474).Load<uint>(shifted(_6474, (_6508 + 1u) * 4 + 0))));
        uint _6529 = (_6493 + (asuint(_6484.y) << 2u)) + ((((asuint(_6515.x) << 2u) & 65536u) | (65535u & asuint(_6515.y))) << 1u);
        uint _6532 = _6529 + (254u & (_6501 << 1u));
        uint _6540 = asuint(asfloat(heap_srv_raw_nu(_6474).Load<uint>(shifted(_6474, (min((2147483644u & _6532), 2147483584u) >> 2u) * 4 + 0))));
        uint _6547 = _6529 + (254u & (_6501 >> 6u));
        uint _6549 = (1u == (1u & (_6532 >> 1u))) ? (_6540 >> 16u) : (65535u & _6540);
        uint _6556 = asuint(asfloat(heap_srv_raw_nu(_6474).Load<uint>(shifted(_6474, (min((2147483644u & _6547), 2147483584u) >> 2u) * 4 + 0))));
        uint _6563 = _6529 + (254u & (_6501 >> 13u));
        uint _6572 = asuint(asfloat(heap_srv_raw_nu(_6474).Load<uint>(shifted(_6474, (min((2147483644u & _6563), 2147483584u) >> 2u) * 4 + 0))));
        uint _6576 = _6572 >> 16u;
        uint _6578 = (asuint(asfloat(heap_srv_raw(_6314).Load<uint>(shifted(_6314, (min((_6291 + 16u), 2147483584u) >> 2u) * 4 + 0)))) << 5u);
        uint _6583 = min(min((_6578 >> 5u), TITLE_LIMIT), NULL_SLOT);
        uint _6586 = (1u == (1u & (_6563 >> 1u))) ? _6576 : (65535u & _6572);
        bool _6587 = 1u == (1u & (asuint(asfloat(heap_srv_raw(_6314).Load<uint>(shifted(_6314, (min((_6291 + 4u), 2147483584u) >> 2u) * 4 + 0)))) >> 6u));
        uint _6588 = _6587 ? _6586 : _6549;
        uint _6595 = asuint(asfloat(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (min(12u, 2147483584u) >> 2u) * 4 + 0))));
        uint _6598 = 15u & _6595;
        uint _6600 = 33554428u & (_6595 >> 7u);
        bool _6602 = 2u == _6598;
        uint _6603 = 60u & (_6595 >> 3u);
        uint _6607 = (_6603 << 8u) >> 8u;
        uint _6609 = (((_6588 << 8u) >> 8u) * _6607) + _6600;
        uint _6623;
        uint _6624;
        if (_6602)
        {
            uint _6611 = min(_6609, 2147483584u) >> 2u;
            float2 _6618 = asfloat(uint2(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, _6611 * 4 + 0)), heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (_6611 + 1u) * 4 + 0))));
            _6623 = asuint(_6618.x);
            _6624 = asuint(_6618.y);
        }
        else
        {
            _6623 = _6609;
            _6624 = _6598;
        }
        uint _6663;
        uint _6664;
        uint _6665;
        if (_6602)
        {
            _6663 = _6623;
            _6664 = _6624;
            _6665 = _6549;
        }
        else
        {
            float _6630 = asfloat(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (min(124u, 2147483584u) >> 2u) * 4 + 0)));
            uint _6637 = asuint(asfloat(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (min(_6623, 2147483584u) >> 2u) * 4 + 0))));
            precise float _6642 = float(int(uint(int((_6637 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
            float _6644 = max(_6642, -1.0f);
            precise float _6650 = float(int(uint(int(((_6637 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
            float _6651 = max(_6650, -1.0f);
            precise float _6652 = _6644 * _6630;
            bool _6654 = _6630 == 0.0f;
            precise float _6658 = _6651 * _6630;
            _6663 = asuint(((_6644 == 0.0f) || _6654) ? 0.0f : _6652);
            _6664 = asuint(((_6651 == 0.0f) || _6654) ? 0.0f : _6658);
            _6665 = asuint(_6630);
        }
        uint _6669 = (_6607 * ((((1u == (1u & (_6547 >> 1u))) ? (_6556 >> 16u) : (65535u & _6556)) << 8u) >> 8u)) + _6600;
        uint _6683;
        uint _6684;
        if (_6602)
        {
            uint _6671 = min(_6669, 2147483584u) >> 2u;
            float2 _6678 = asfloat(uint2(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, _6671 * 4 + 0)), heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (_6671 + 1u) * 4 + 0))));
            _6683 = asuint(_6678.x);
            _6684 = asuint(_6678.y);
        }
        else
        {
            _6683 = _6669;
            _6684 = _6665;
        }
        uint _6721;
        uint _6722;
        uint _6723;
        if (_6602)
        {
            _6721 = _6683;
            _6722 = _6684;
            _6723 = _6576;
        }
        else
        {
            uint _6690 = asuint(asfloat(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (min(_6683, 2147483584u) >> 2u) * 4 + 0))));
            precise float _6695 = float(int(uint(int((_6690 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
            float _6696 = max(_6695, -1.0f);
            precise float _6702 = float(int(uint(int(((_6690 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
            float _6703 = max(_6702, -1.0f);
            float _6708 = asfloat(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (min(124u, 2147483584u) >> 2u) * 4 + 0)));
            precise float _6710 = _6696 * _6708;
            bool _6712 = _6708 == 0.0f;
            precise float _6716 = _6703 * _6708;
            _6721 = asuint(((_6696 == 0.0f) || _6712) ? 0.0f : _6710);
            _6722 = asuint(((_6703 == 0.0f) || _6712) ? 0.0f : _6716);
            _6723 = asuint(_6708);
        }
        uint _6727 = (_6607 * (((_6587 ? _6549 : _6586) << 8u) >> 8u)) + _6600;
        uint _6741;
        uint _6742;
        if (_6602)
        {
            uint _6729 = min(_6727, 2147483584u) >> 2u;
            float2 _6736 = asfloat(uint2(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, _6729 * 4 + 0)), heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (_6729 + 1u) * 4 + 0))));
            _6741 = asuint(_6736.x);
            _6742 = asuint(_6736.y);
        }
        else
        {
            _6741 = _6723;
            _6742 = _6588;
        }
        uint _6778;
        uint _6779;
        if (_6602)
        {
            _6778 = _6741;
            _6779 = _6742;
        }
        else
        {
            float _6747 = asfloat(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (min(124u, 2147483584u) >> 2u) * 4 + 0)));
            uint _6753 = asuint(asfloat(heap_srv_raw_nu(_6583).Load<uint>(shifted(_6583, (min(_6727, 2147483584u) >> 2u) * 4 + 0))));
            precise float _6758 = float(int(uint(int((_6753 & 65535u) << 16u) >> int(16u)))) / 32767.0f;
            float _6759 = max(_6758, -1.0f);
            precise float _6765 = float(int(uint(int(((_6753 >> 16u) & 65535u) << 16u) >> int(16u)))) / 32767.0f;
            float _6766 = max(_6765, -1.0f);
            precise float _6767 = _6759 * _6747;
            bool _6769 = _6747 == 0.0f;
            precise float _6773 = _6766 * _6747;
            _6778 = asuint(((_6759 == 0.0f) || _6769) ? 0.0f : _6767);
            _6779 = asuint(((_6766 == 0.0f) || _6769) ? 0.0f : _6773);
        }
        uint _6786 = min(asuint(asfloat(_35.Load<uint>((_3899 >> 2u) * 4 + 0))), NULL_SLOT);
        float _6794 = asfloat(_6663);
        precise float _6795 = _6794 * _6470;
        bool _6797 = _6470 == 0.0f;
        float _6800 = asfloat(_6664);
        precise float _6801 = _6800 * _6470;
        uint _6815 = asuint(asfloat(heap_srv_raw(_6786).Load<uint>(shifted(_6786, (min((_6291 + 52u), 2147483584u) >> 2u) * 4 + 0)))) << 5u;
        // Console 0x2F64-0x3058: four per-lane loops over the texture descriptor; their size reads,
        // each lane's own descriptor's (the translation's three loops of WaveReadLaneFirst, read here
        // with the lane's own index, as their exit leaves each lane with).
        uint _6827_dummy_parameter;
        uint2 _6827 = spvTextureSize(heap_tex2d_nu(min(min((_6815 >> 5u), TITLE_LIMIT), NULL_SLOT)), 0u, _6827_dummy_parameter);
        uint _6830 = _6827.x - 1u;
        uint _6819 = ((_6830 << 30u) >> 30u) | ((((_6830 >> 2u) & 16383u) | ((_6827.y - 1u) << 14u)) << 2u);
        uint _6864 = (((((_6827.x - 1u) >> 2u) & 16383u) | ((_6827.y - 1u) << 14u)) >> 14u) & 65535u;
        uint _6877;
        spvTextureSize(heap_tex2d_nu(min(min((_6815 >> 5u), TITLE_LIMIT), NULL_SLOT)), 0u, _6877);
        uint _6883 = ((2415923116u | ((_6877 - 1u) << 16u)) >> 12u) & 15u;
        uint _6886 = _6883 & 31u;
        float _6889 = float(int((_6864 + 1u) >> _6886));
        float _6891 = float(int((((_6819 << 16u) >> 16u) + 1u) >> _6886));
        uint _6894 = asuint(_6891) | asuint(_6889);
        precise float _6901 = 7.0f + log2(0.0f);
        precise float _6904 = (-6.0f) + log2(((_6894 & 2147483647u) == 0u) ? asfloat(_6894) : min(_6891, _6889));
        float _6910 = ((asuint(_6901) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _6901);
        float _6915 = ((asuint(_6904) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _6904);
        uint _6918 = asuint(_6910) | asuint(_6915);
        _6935 = (heap_tex2d_nu(min(min((_6815 >> 5u), TITLE_LIMIT), NULL_SLOT)).SampleLevel(_56, float2(mad(mad(asfloat(_6778), bary_j, mad(asfloat(_6721), bary_i, ((_6794 == 0.0f) || _6797) ? 0.0f : _6795)), _6351.x, _6354), mad(mad(asfloat(_6779), bary_j, mad(asfloat(_6722), bary_i, ((_6800 == 0.0f) || _6797) ? 0.0f : _6801)), _6351.y, _6351.w)), ((_6918 & 2147483647u) == 0u) ? asfloat(_6918) : min(_6910, _6915)).w >= asfloat(heap_srv_raw(_6314).Load<uint>(shifted(_6314, (min((_6291 + 84u), 2147483584u) >> 2u) * 4 + 0)))) ? 4294967295u : 0u;
    }
    else
    {
        _6935 = 0u;
    }
    return 4294967295u == _6935;
}

void comp_main()
{
    uint4 _74 = asuint(_52_m0[2u]);
    _61[1026u] = 0u;
    GroupMemoryBarrierWithGroupSync();
    uint _88;
    InterlockedAdd(_61[1026u], (WaveGetLaneIndex() == 0u) ? 32u : 0u, _88);
    uint _89 = WaveReadLaneFirst(_88);
    uint4 _97 = asuint(_52_m0[1u]);
    uint _98 = _97.y;
    uint _99 = _97.z;
    uint _122 = min((((_98 + 320u) >> 5u) << 2u), 2147483584u);
    uint _125 = ((gl_WorkGroupID.x + _74.z) << 6u) + ((_89 + WaveGetLaneIndex()) % 64u);
    uint _132 = _97.x;
    uint _133 = _74.w;
    uint4 _136 = asuint(_52_m0[3u]);
    uint _137 = _136.x;
    uint _139 = _89 + WaveGetLaneIndex();
    uint _140 = _139 & 63u;
    uint _142 = _136.y;
    uint _145 = 1024u + ((_139 >> 6u) << 1u);
    uint _347;
    uint _348;
    uint _349;
    uint _350;
    uint _351;
    uint _352;
    uint _353;
    uint _354;
    uint _355;
    uint _356;
    uint _357;
    uint _358;
    uint _359;
    uint _360;
    uint _361;
    uint _362;
    uint _363;
    uint _364;
    uint _365;
    uint _366;
    uint _367;
    uint _368;
    uint _369;
    uint _370;
    uint _371;
    uint _372;
    if (asuint(heap_buf(min(asuint(asfloat(_35.Load<uint>((min((((_98 + 64u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(_99, 134217727u)).x) > _125)
    {
        uint _157 = min(asuint(asfloat(_35.Load<uint>((min((((_98 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
        uint _170 = asuint(asfloat(heap_srv_raw(_157).Load<uint>(shifted(_157, (min(((_99 * 12u) + 8u), 2147483584u) >> 2u) * 4 + 0)))) + _125;
        uint _171 = _170 * 96u;
        uint _178 = min(asuint(asfloat(_35.Load<uint>((_122 >> 2u) * 4 + 0))), NULL_SLOT);
        uint _182 = min(_171, 2147483584u) >> 2u;
        float3 _193 = asfloat(uint3(heap_uav_raw(_178).Load<uint>(shifted(_178, _182 * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_182 + 1u) * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_182 + 2u) * 4 + 0))));
        uint _202 = min((_171 + 12u), 2147483584u) >> 2u;
        float3 _212 = asfloat(uint3(heap_uav_raw(_178).Load<uint>(shifted(_178, _202 * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_202 + 1u) * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_202 + 2u) * 4 + 0))));
        uint _222 = min((_171 + 24u), 2147483584u) >> 2u;
        float3 _232 = asfloat(uint3(heap_uav_raw(_178).Load<uint>(shifted(_178, _222 * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_222 + 1u) * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_222 + 2u) * 4 + 0))));
        uint _242 = min((_171 + 36u), 2147483584u) >> 2u;
        float4 _255 = asfloat(uint4(heap_uav_raw(_178).Load<uint>(shifted(_178, _242 * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_242 + 1u) * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_242 + 2u) * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_242 + 3u) * 4 + 0))));
        uint _275 = min((_171 + 76u), 2147483584u) >> 2u;
        float3 _285 = asfloat(uint3(heap_uav_raw(_178).Load<uint>(shifted(_178, _275 * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_275 + 1u) * 4 + 0)), heap_uav_raw(_178).Load<uint>(shifted(_178, (_275 + 2u) * 4 + 0))));
        _347 = asuint(asfloat(heap_uav_raw(_178).Load<uint>(shifted(_178, (min((_171 + 92u), 2147483584u) >> 2u) * 4 + 0))));
        _348 = _170;
        _349 = asuint(asfloat(heap_uav_raw(_178).Load<uint>(shifted(_178, (min((_171 + 72u), 2147483584u) >> 2u) * 4 + 0))));
        _350 = asuint(asfloat(heap_uav_raw(_178).Load<uint>(shifted(_178, (min((_171 + 88u), 2147483584u) >> 2u) * 4 + 0))));
        _351 = asuint(_285.x);
        _352 = asuint(_285.y);
        _353 = asuint(_285.z);
        _354 = asuint(asfloat(heap_uav_raw(_178).Load<uint>(shifted(_178, (min((_171 + 68u), 2147483584u) >> 2u) * 4 + 0))));
        _355 = asuint(asfloat(heap_uav_raw(_178).Load<uint>(shifted(_178, (min((_171 + 64u), 2147483584u) >> 2u) * 4 + 0))));
        _356 = asuint(asfloat(heap_uav_raw(_178).Load<uint>(shifted(_178, (min((_171 + 60u), 2147483584u) >> 2u) * 4 + 0))));
        _357 = asuint(asfloat(heap_uav_raw(_178).Load<uint>(shifted(_178, (min((_171 + 56u), 2147483584u) >> 2u) * 4 + 0))));
        _358 = asuint(asfloat(heap_uav_raw(_178).Load<uint>(shifted(_178, (min((_171 + 52u), 2147483584u) >> 2u) * 4 + 0))));
        _359 = asuint(_255.x);
        _360 = asuint(_255.y);
        _361 = asuint(_255.z);
        _362 = asuint(_255.w);
        _363 = asuint(_232.x);
        _364 = asuint(_232.y);
        _365 = asuint(_232.z);
        _366 = asuint(_212.x);
        _367 = asuint(_212.y);
        _368 = asuint(_212.z);
        _369 = asuint(_193.x);
        _370 = asuint(_193.y);
        _371 = asuint(_193.z);
        _372 = 4294967295u;
    }
    else
    {
        _347 = 0u;
        _348 = 0u;
        _349 = 0u;
        _350 = 0u;
        _351 = 0u;
        _352 = 0u;
        _353 = 0u;
        _354 = 0u;
        _355 = 0u;
        _356 = 0u;
        _357 = 0u;
        _358 = 0u;
        _359 = 0u;
        _360 = 0u;
        _361 = 0u;
        _362 = 0u;
        _363 = 0u;
        _364 = 0u;
        _365 = 0u;
        _366 = 0u;
        _367 = 0u;
        _368 = 0u;
        _369 = 0u;
        _370 = 0u;
        _371 = 0u;
        _372 = 0u;
    }
    bool _374 = 4294967295u == _372;
    GroupMemoryBarrierWithGroupSync();
    uint _9466;
    if (_374)
    {
        uint _379 = min((((_98 + 416u) >> 5u) << 2u), 2147483584u);
        uint4 _390 = asuint(table_cbv(asuint(asfloat(_35.Load<uint>((_379 >> 2u) * 4 + 0))), 5u));
        uint _391 = _390.z;
        uint _392 = _390.w;
        uint _401 = min((((_98 + 288u) >> 5u) << 2u), 2147483584u);
        float4 _414 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_391 & 15u, _391 >> 4u), 0u));
        uint _418 = asuint(_414.x);
        float _421 = _414.z;
        uint _422 = asuint(_421);
        precise float _425 = 1.0f / asfloat(_355);
        float _427 = asfloat(_354);
        precise float _428 = _427 * _425;
        float _434 = clamp(((_427 == 0.0f) || (_425 == 0.0f)) ? 0.0f : _428, 0.0f, 1.0f);
        uint _437 = (_418 >> 23u) & 255u;
        bool _444 = _437 == 255u;
        bool _445 = (_418 & 8388607u) == 0u;
        uint _452 = _444 ? 9u : ((_437 == 0u) ? (_445 ? 6u : 7u) : 8u);
        uint _513;
        uint _514;
        if (((3u >> (((!_445) && _444) ? uint((_418 & 4194304u) != 0u) : (((_418 >> 31u) != 0u) ? (11u - _452) : _452))) & 1u) != 0u)
        {
            precise float _465 = 0.001000000047497451305389404296875f * _421;
            uint _471 = (_422 >> 23u) & 255u;
            bool _475 = _471 == 255u;
            bool _476 = (_422 & 8388607u) == 0u;
            uint _481 = _475 ? 9u : ((_471 == 0u) ? (_476 ? 6u : 7u) : 8u);
            precise float _494 = asfloat((((3u >> (((!_476) && _475) ? uint((_422 & 4194304u) != 0u) : (((_422 >> 31u) != 0u) ? (11u - _481) : _481))) & 1u) != 0u) ? 0u : asuint((_421 == 0.0f) ? 0.0f : _465)) + _414.w;
            float4 _506 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _494), 0.0f);
            _513 = asuint(_506.x);
            _514 = asuint(_506.y);
        }
        else
        {
            _513 = _418;
            _514 = asuint(_414.y);
        }
        uint _519 = min((((_98 + 192u) >> 5u) << 2u), 2147483584u);
        uint _525 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
        uint _527 = _99 * 1420u;
        uint _535 = min((((_98 + 256u) >> 5u) << 2u), 2147483584u);
        uint _541 = asuint(asfloat(heap_srv_raw(_525).Load<uint>(shifted(_525, (min((_527 + 1252u), 2147483584u) >> 2u) * 4 + 0))));
        bool _542 = _541 == 0u;
        uint _758;
        uint _759;
        uint _760;
        uint _761;
        uint _762;
        if (_541 != 0u)
        {
            uint _551;
            uint _554;
            uint _556;
            uint _558;
            uint _546 = 0u;
            uint _548 = 0u;
            uint _550 = _514;
            uint _552 = 1065353216u;
            uint _555 = 1065353216u;
            uint _557 = _513;
            uint _559;
            uint _560;
            uint _561;
            uint _562;
            uint _565;
            uint _585;
            bool _595;
            for (;;)
            {
                _559 = _548 >> 2u;
                _560 = _548 & 3u;
                _561 = _559 << 4u;
                _562 = _560 << 2u;
                _565 = _527 + 1400u;
                uint _572 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                _585 = 1u << ((_391 & 31u) & 31u);
                _595 = ((asuint(asfloat(heap_srv_raw(_572).Load<uint>(shifted(_572, (min((_527 + (((_561 + 16u) | _562) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _585) == 0u) || (asuint(asfloat(heap_srv_raw(_572).Load<uint>(shifted(_572, (min(_565, 2147483584u) >> 2u) * 4 + 0)))) == _548);
                if (_595)
                {
                    _551 = _550;
                    _554 = _552;
                    _556 = _555;
                    _558 = _557;
                }
                else
                {
                    float4 _609 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_559 + ((_391 << 2u) & 12u), _391 >> 2u), 0u));
                    float _624 = asfloat((_560 == 3u) ? asuint(_609.w) : ((_560 == 2u) ? asuint(_609.z) : ((_560 == 1u) ? asuint(_609.y) : asuint(_609.x))));
                    uint _10560;
                    uint _10561;
                    uint _10562;
                    uint _10563;
                    if (0.0f == _624)
                    {
                        _10560 = _550;
                        _10561 = _552;
                        _10562 = _555;
                        _10563 = _557;
                    }
                    else
                    {
                        uint _638 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _684;
                        uint _685;
                        uint _686;
                        if ((asuint(asfloat(heap_srv_raw(_638).Load<uint>(shifted(_638, (min((_527 + (((_561 + 64u) | _562) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _585) != 0u)
                        {
                            _684 = _353;
                            _685 = _352;
                            _686 = _351;
                        }
                        else
                        {
                            uint _656 = _527 + 1240u;
                            uint _662 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            _684 = asuint(asfloat(heap_srv_raw(_662).Load<uint>(shifted(_662, (min((_656 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                            _685 = asuint(asfloat(heap_srv_raw(_662).Load<uint>(shifted(_662, (min((_656 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                            _686 = asuint(asfloat(heap_srv_raw(_662).Load<uint>(shifted(_662, (min(_656, 2147483584u) >> 2u) * 4 + 0))));
                        }
                        float4 _697 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _624), 0.0f);
                        float _699 = _697.x;
                        float _700 = _697.y;
                        uint _701 = _548 + 1u;
                        bool _703 = (asuint(asfloat(heap_srv_raw(_638).Load<uint>(shifted(_638, (min((_527 + (((_561 + 112u) | _562) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _585) != 0u;
                        uint _705 = _701 >> 2u;
                        float _715 = float(((((_705 == 2u) ? _684 : ((_705 == 1u) ? _685 : _686)) >> (((_701 << 3u) & 24u) & 31u)) & 255u) & 255u);
                        precise float _716 = 0.0039215688593685626983642578125f * _715;
                        uint _721 = asuint(clamp((_715 == 0.0f) ? 0.0f : _716, 0.0f, 1.0f));
                        precise float _724 = (-1.0f) + _699;
                        precise float _726 = (-1.0f) + _700;
                        precise float _728 = _699 - asfloat(_513);
                        precise float _730 = _700 - asfloat(_514);
                        float _731 = asfloat(_703 ? _721 : 0u);
                        float _732 = mad(_724, _731, 1.0f);
                        float _733 = mad(_726, _731, 1.0f);
                        float _734 = asfloat(_703 ? 0u : _721);
                        float _741 = asfloat(_552);
                        precise float _742 = _732 * _741;
                        float _748 = asfloat(_555);
                        precise float _749 = _733 * _748;
                        _10560 = asuint(mad(_730, _734, asfloat(_550)));
                        _10561 = asuint(((_732 == 0.0f) || (_741 == 0.0f)) ? 0.0f : _742);
                        _10562 = asuint(((_733 == 0.0f) || (_748 == 0.0f)) ? 0.0f : _749);
                        _10563 = asuint(mad(_728, _734, asfloat(_557)));
                    }
                    _551 = _10560;
                    _554 = _10561;
                    _556 = _10562;
                    _558 = _10563;
                }
                uint _549 = _548 + 1u;
                uint _547 = _546 + 1u;
                if ((_549 >= _541) || (_547 >= 4096u))
                {
                    break;
                }
                else
                {
                    _546 = _547;
                    _548 = _549;
                    _550 = _551;
                    _552 = _554;
                    _555 = _556;
                    _557 = _558;
                    continue;
                }
            }
            _758 = _565;
            _759 = _554;
            _760 = _556;
            _761 = _558;
            _762 = _551;
        }
        else
        {
            _758 = _527 + 1400u;
            _759 = 1065353216u;
            _760 = 1065353216u;
            _761 = _513;
            _762 = _514;
        }
        uint _768 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
        uint _775 = asuint(asfloat(heap_srv_raw(_768).Load<uint>(shifted(_768, (min(_758, 2147483584u) >> 2u) * 4 + 0))));
        bool _776 = _541 > _775;
        uint _958;
        uint _959;
        uint _960;
        uint _961;
        if (_775 >= _541)
        {
            _958 = _759;
            _959 = _760;
            _960 = _761;
            _961 = _762;
        }
        else
        {
            uint _778 = _775 >> 2u;
            uint _779 = _775 & 3u;
            uint _780 = _778 << 4u;
            uint _781 = _779 << 2u;
            uint _791 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _801 = 1u << ((_391 & 31u) & 31u);
            uint _10553;
            uint _10555;
            uint _10557;
            uint _10559;
            if ((asuint(asfloat(heap_srv_raw(_791).Load<uint>(shifted(_791, (min((_527 + (((_780 + 16u) | _781) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _801) == 0u)
            {
                _10553 = _759;
                _10555 = _760;
                _10557 = _761;
                _10559 = _762;
            }
            else
            {
                float4 _817 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_778 + ((_391 << 2u) & 12u), _391 >> 2u), 0u));
                float _832 = asfloat((_779 == 3u) ? asuint(_817.w) : ((_779 == 2u) ? asuint(_817.z) : ((_779 == 1u) ? asuint(_817.y) : asuint(_817.x))));
                uint _10552;
                uint _10554;
                uint _10556;
                uint _10558;
                if (0.0f == _832)
                {
                    _10552 = _759;
                    _10554 = _760;
                    _10556 = _761;
                    _10558 = _762;
                }
                else
                {
                    uint _846 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                    uint _891;
                    uint _892;
                    uint _893;
                    if ((asuint(asfloat(heap_srv_raw(_846).Load<uint>(shifted(_846, (min((_527 + (((_780 + 64u) | _781) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _801) != 0u)
                    {
                        _891 = _353;
                        _892 = _352;
                        _893 = _351;
                    }
                    else
                    {
                        uint _863 = _527 + 1240u;
                        uint _869 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        _891 = asuint(asfloat(heap_srv_raw(_869).Load<uint>(shifted(_869, (min((_863 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                        _892 = asuint(asfloat(heap_srv_raw(_869).Load<uint>(shifted(_869, (min((_863 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                        _893 = asuint(asfloat(heap_srv_raw(_869).Load<uint>(shifted(_869, (min(_863, 2147483584u) >> 2u) * 4 + 0))));
                    }
                    float4 _904 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _832), 0.0f);
                    float _906 = _904.x;
                    float _907 = _904.y;
                    uint _908 = _775 + 1u;
                    bool _910 = (asuint(asfloat(heap_srv_raw(_846).Load<uint>(shifted(_846, (min((_527 + (((_780 + 112u) | _781) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _801) != 0u;
                    uint _912 = _908 >> 2u;
                    float _922 = float(((((_912 == 2u) ? _891 : ((_912 == 1u) ? _892 : _893)) >> (((_908 << 3u) & 24u) & 31u)) & 255u) & 255u);
                    precise float _923 = 0.0039215688593685626983642578125f * _922;
                    uint _927 = asuint(clamp((_922 == 0.0f) ? 0.0f : _923, 0.0f, 1.0f));
                    precise float _930 = (-1.0f) + _906;
                    precise float _931 = (-1.0f) + _907;
                    float _932 = asfloat(_761);
                    precise float _933 = _906 - _932;
                    float _934 = asfloat(_762);
                    precise float _935 = _907 - _934;
                    float _936 = asfloat(_910 ? _927 : 0u);
                    float _937 = mad(_930, _936, 1.0f);
                    float _938 = mad(_931, _936, 1.0f);
                    float _939 = asfloat(_910 ? 0u : _927);
                    float _944 = asfloat(_759);
                    precise float _945 = _937 * _944;
                    float _951 = asfloat(_760);
                    precise float _952 = _938 * _951;
                    _10552 = asuint(((_937 == 0.0f) || (_944 == 0.0f)) ? 0.0f : _945);
                    _10554 = asuint(((_938 == 0.0f) || (_951 == 0.0f)) ? 0.0f : _952);
                    _10556 = asuint(mad(_933, _939, _932));
                    _10558 = asuint(mad(_935, _939, _934));
                }
                _10553 = _10552;
                _10555 = _10554;
                _10557 = _10556;
                _10559 = _10558;
            }
            _958 = _10553;
            _959 = _10555;
            _960 = _10557;
            _961 = _10559;
        }
        float _964 = asfloat(_958);
        float _965 = asfloat(_960);
        precise float _966 = _964 * _965;
        float _970 = ((_964 == 0.0f) || (_965 == 0.0f)) ? 0.0f : _966;
        float4 _979 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_392 & 15u, _392 >> 4u), 0u));
        uint _982 = asuint(_979.x);
        float _983 = _979.z;
        uint _984 = asuint(_983);
        precise float _988 = (-0.0f) - _970;
        float _990 = mad(asfloat(_959), asfloat(_961), _988);
        uint _995 = (12616645u * ((_357 << 8u) >> 8u)) + 1013904223u;
        precise float _997 = 5.9604644775390625e-08f * _990;
        uint _1001 = 439460920u + _995;
        uint _1006 = (12616645u * ((_1001 << 8u) >> 8u)) + 1480720088u;
        uint _1015 = (12616645u * ((((_1006 >> 12u) ^ _1006) << 8u) >> 8u)) + ((_1001 >> 12u) ^ _1001);
        float _1021 = mad((_990 == 0.0f) ? 0.0f : _997, float((16777215u & _1015) ^ (_1015 >> 12u)), _970);
        uint _1023 = (_982 >> 23u) & 255u;
        bool _1027 = _1023 == 255u;
        bool _1028 = (_982 & 8388607u) == 0u;
        uint _1033 = _1027 ? 9u : ((_1023 == 0u) ? (_1028 ? 6u : 7u) : 8u);
        uint _1087;
        if (((3u >> (((!_1028) && _1027) ? uint((_982 & 4194304u) != 0u) : (((_982 >> 31u) != 0u) ? (11u - _1033) : _1033))) & 1u) != 0u)
        {
            precise float _1044 = 0.001000000047497451305389404296875f * _983;
            uint _1049 = (_984 >> 23u) & 255u;
            bool _1053 = _1049 == 255u;
            bool _1054 = (_984 & 8388607u) == 0u;
            uint _1059 = _1053 ? 9u : ((_1049 == 0u) ? (_1054 ? 6u : 7u) : 8u);
            precise float _1072 = asfloat((((3u >> (((!_1054) && _1053) ? uint((_984 & 4194304u) != 0u) : (((_984 >> 31u) != 0u) ? (11u - _1059) : _1059))) & 1u) != 0u) ? 0u : asuint((_983 == 0.0f) ? 0.0f : _1044)) + _979.w;
            _1087 = asuint(heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _1072), 0.0f).x);
        }
        else
        {
            _1087 = _982;
        }
        uint _1268;
        uint _1269;
        if (_542)
        {
            _1268 = 1065353216u;
            _1269 = _1087;
        }
        else
        {
            uint _1093;
            uint _1095;
            uint _1088 = 0u;
            uint _1090 = 0u;
            uint _1092 = 1065353216u;
            uint _1094 = _1087;
            uint _1096;
            uint _1097;
            uint _1098;
            uint _1099;
            uint _1104;
            bool _1123;
            for (;;)
            {
                _1096 = _1090 >> 2u;
                _1097 = _1090 & 3u;
                _1098 = _1096 << 4u;
                _1099 = _1097 << 2u;
                _1104 = 1u << ((_392 & 31u) & 31u);
                uint _1112 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                _1123 = ((asuint(asfloat(heap_srv_raw(_1112).Load<uint>(shifted(_1112, (min((_527 + (((_1098 + 16u) | _1099) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1104) == 0u) || (_775 == _1090);
                if (_1123)
                {
                    _1093 = _1092;
                    _1095 = _1094;
                }
                else
                {
                    float4 _1137 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_1096 + ((_392 << 2u) & 12u), _392 >> 2u), 0u));
                    float _1152 = asfloat((_1097 == 3u) ? asuint(_1137.w) : ((_1097 == 2u) ? asuint(_1137.z) : ((_1097 == 1u) ? asuint(_1137.y) : asuint(_1137.x))));
                    uint _10550;
                    uint _10551;
                    if (0.0f == _1152)
                    {
                        _10550 = _1092;
                        _10551 = _1094;
                    }
                    else
                    {
                        uint _1165 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _1211;
                        uint _1212;
                        uint _1213;
                        if ((asuint(asfloat(heap_srv_raw(_1165).Load<uint>(shifted(_1165, (min((_527 + (((_1098 + 64u) | _1099) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1104) != 0u)
                        {
                            _1211 = _353;
                            _1212 = _352;
                            _1213 = _351;
                        }
                        else
                        {
                            uint _1183 = _527 + 1240u;
                            uint _1189 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            _1211 = asuint(asfloat(heap_srv_raw(_1189).Load<uint>(shifted(_1189, (min((_1183 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                            _1212 = asuint(asfloat(heap_srv_raw(_1189).Load<uint>(shifted(_1189, (min((_1183 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                            _1213 = asuint(asfloat(heap_srv_raw(_1189).Load<uint>(shifted(_1189, (min(_1183, 2147483584u) >> 2u) * 4 + 0))));
                        }
                        float4 _1224 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _1152), 0.0f);
                        float _1226 = _1224.x;
                        uint _1227 = _1090 + 1u;
                        bool _1229 = (asuint(asfloat(heap_srv_raw(_1165).Load<uint>(shifted(_1165, (min((_527 + (((_1098 + 112u) | _1099) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1104) != 0u;
                        uint _1231 = _1227 >> 2u;
                        float _1241 = float(((((_1231 == 2u) ? _1211 : ((_1231 == 1u) ? _1212 : _1213)) >> (((_1227 << 3u) & 24u) & 31u)) & 255u) & 255u);
                        precise float _1242 = 0.0039215688593685626983642578125f * _1241;
                        uint _1246 = asuint(clamp((_1241 == 0.0f) ? 0.0f : _1242, 0.0f, 1.0f));
                        precise float _1249 = (-1.0f) + _1226;
                        precise float _1251 = _1226 - asfloat(_1087);
                        float _1253 = mad(_1249, asfloat(_1229 ? _1246 : 0u), 1.0f);
                        float _1258 = asfloat(_1092);
                        precise float _1259 = _1253 * _1258;
                        _10550 = asuint(((_1253 == 0.0f) || (_1258 == 0.0f)) ? 0.0f : _1259);
                        _10551 = asuint(mad(_1251, asfloat(_1229 ? 0u : _1246), asfloat(_1094)));
                    }
                    _1093 = _10550;
                    _1095 = _10551;
                }
                uint _1091 = _1090 + 1u;
                uint _1089 = _1088 + 1u;
                if ((_1091 >= _541) || (_1089 >= 4096u))
                {
                    break;
                }
                else
                {
                    _1088 = _1089;
                    _1090 = _1091;
                    _1092 = _1093;
                    _1094 = _1095;
                    continue;
                }
            }
            _1268 = _1093;
            _1269 = _1095;
        }
        uint _1436;
        uint _1437;
        if (_776)
        {
            uint _1270 = _775 >> 2u;
            uint _1271 = _775 & 3u;
            uint _1272 = _1270 << 4u;
            uint _1273 = _1271 << 2u;
            uint _1283 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _1293 = 1u << ((_392 & 31u) & 31u);
            uint _10547;
            uint _10549;
            if ((asuint(asfloat(heap_srv_raw(_1283).Load<uint>(shifted(_1283, (min((_527 + (((_1272 + 16u) | _1273) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1293) == 0u)
            {
                _10547 = _1268;
                _10549 = _1269;
            }
            else
            {
                float4 _1309 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_1270 + ((_392 << 2u) & 12u), _392 >> 2u), 0u));
                float _1324 = asfloat((_1271 == 3u) ? asuint(_1309.w) : ((_1271 == 2u) ? asuint(_1309.z) : ((_1271 == 1u) ? asuint(_1309.y) : asuint(_1309.x))));
                uint _10546;
                uint _10548;
                if (0.0f == _1324)
                {
                    _10546 = _1268;
                    _10548 = _1269;
                }
                else
                {
                    uint _1338 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                    uint _1383;
                    uint _1384;
                    uint _1385;
                    if ((asuint(asfloat(heap_srv_raw(_1338).Load<uint>(shifted(_1338, (min((_527 + (((_1272 + 64u) | _1273) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1293) != 0u)
                    {
                        _1383 = _353;
                        _1384 = _352;
                        _1385 = _351;
                    }
                    else
                    {
                        uint _1355 = _527 + 1240u;
                        uint _1361 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        _1383 = asuint(asfloat(heap_srv_raw(_1361).Load<uint>(shifted(_1361, (min((_1355 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                        _1384 = asuint(asfloat(heap_srv_raw(_1361).Load<uint>(shifted(_1361, (min((_1355 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                        _1385 = asuint(asfloat(heap_srv_raw(_1361).Load<uint>(shifted(_1361, (min(_1355, 2147483584u) >> 2u) * 4 + 0))));
                    }
                    float4 _1396 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _1324), 0.0f);
                    float _1398 = _1396.x;
                    uint _1399 = _775 + 1u;
                    bool _1401 = (asuint(asfloat(heap_srv_raw(_1338).Load<uint>(shifted(_1338, (min((_527 + (((_1272 + 112u) | _1273) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1293) != 0u;
                    uint _1403 = _1399 >> 2u;
                    float _1413 = float(((((_1403 == 2u) ? _1383 : ((_1403 == 1u) ? _1384 : _1385)) >> (((_1399 << 3u) & 24u) & 31u)) & 255u) & 255u);
                    precise float _1414 = 0.0039215688593685626983642578125f * _1413;
                    uint _1418 = asuint(clamp((_1413 == 0.0f) ? 0.0f : _1414, 0.0f, 1.0f));
                    precise float _1421 = (-1.0f) + _1398;
                    float _1422 = asfloat(_1269);
                    precise float _1423 = _1398 - _1422;
                    float _1425 = mad(_1421, asfloat(_1401 ? _1418 : 0u), 1.0f);
                    float _1429 = asfloat(_1268);
                    precise float _1430 = _1425 * _1429;
                    _10546 = asuint(((_1425 == 0.0f) || (_1429 == 0.0f)) ? 0.0f : _1430);
                    _10548 = asuint(mad(_1423, asfloat(_1401 ? 0u : _1418), _1422));
                }
                _10547 = _10546;
                _10549 = _10548;
            }
            _1436 = _10547;
            _1437 = _10549;
        }
        else
        {
            _1436 = _1268;
            _1437 = _1269;
        }
        uint _1445 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
        float _1452 = asfloat(_1436);
        float _1453 = asfloat(_1437);
        precise float _1454 = _1452 * _1453;
        float _1458 = ((_1452 == 0.0f) || (_1453 == 0.0f)) ? 0.0f : _1454;
        uint _1459 = 1082448337u + _995;
        uint _1464 = (12616645u * ((_1459 << 8u) >> 8u)) + 1493336733u;
        float _1467 = asfloat(_362);
        uint _1475 = (12616645u * ((((_1464 >> 12u) ^ _1464) << 8u) >> 8u)) + ((_1459 >> 12u) ^ _1459);
        float _1480 = float((16777215u & _1475) ^ (_1475 >> 12u));
        precise float _1482 = 5.9604644775390625e-08f * _1480;
        uint _1504;
        if ((0.0f == _1467) || ((0u != (12u & _351)) || (asfloat(heap_srv_raw(_1445).Load<uint>(shifted(_1445, (min((_527 + 896u), 2147483584u) >> 2u) * 4 + 0))) < ((_1480 == 0.0f) ? 0.0f : _1482))))
        {
            _1504 = 4294967295u;
        }
        else
        {
            uint _1495 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
            _1504 = (asfloat(heap_srv_raw(_1495).Load<uint>(shifted(_1495, (min((_527 + 892u), 2147483584u) >> 2u) * 4 + 0))) > _434) ? 4294967295u : 0u;
        }
        uint _9236;
        uint _9237;
        uint _9238;
        uint _9239;
        uint _9240;
        uint _9241;
        uint _9242;
        uint _9243;
        uint _9244;
        if (4294967295u == _1504)
        {
            _9236 = _351;
            _9237 = _359;
            _9238 = _360;
            _9239 = _361;
            _9240 = _362;
            _9241 = _369;
            _9242 = _370;
            _9243 = _371;
            _9244 = 0u;
        }
        else
        {
            uint4 _1515 = asuint(table_cbv(asuint(asfloat(_35.Load<uint>((_379 >> 2u) * 4 + 0))), 2u));
            uint _1516 = _1515.y;
            uint _1517 = _1515.z;
            uint _1518 = _1515.w;
            float4 _1529 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_1516 & 15u, _1516 >> 4u), 0u));
            uint _1532 = asuint(_1529.x);
            float _1535 = _1529.z;
            uint _1536 = asuint(_1535);
            uint _1539 = (_1532 >> 23u) & 255u;
            bool _1543 = _1539 == 255u;
            bool _1544 = (_1532 & 8388607u) == 0u;
            uint _1549 = _1543 ? 9u : ((_1539 == 0u) ? (_1544 ? 6u : 7u) : 8u);
            uint _1605;
            uint _1606;
            if (((3u >> (((!_1544) && _1543) ? uint((_1532 & 4194304u) != 0u) : (((_1532 >> 31u) != 0u) ? (11u - _1549) : _1549))) & 1u) != 0u)
            {
                precise float _1560 = 0.001000000047497451305389404296875f * _1535;
                uint _1565 = (_1536 >> 23u) & 255u;
                bool _1569 = _1565 == 255u;
                bool _1570 = (_1536 & 8388607u) == 0u;
                uint _1575 = _1569 ? 9u : ((_1565 == 0u) ? (_1570 ? 6u : 7u) : 8u);
                precise float _1588 = asfloat((((3u >> (((!_1570) && _1569) ? uint((_1536 & 4194304u) != 0u) : (((_1536 >> 31u) != 0u) ? (11u - _1575) : _1575))) & 1u) != 0u) ? 0u : asuint((_1535 == 0.0f) ? 0.0f : _1560)) + _1529.w;
                float4 _1599 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _1588), 0.0f);
                _1605 = asuint(_1599.x);
                _1606 = asuint(_1599.y);
            }
            else
            {
                _1605 = _1532;
                _1606 = asuint(_1529.y);
            }
            uint _1806;
            uint _1807;
            uint _1808;
            uint _1809;
            bool _10046;
            uint _10516;
            uint _10521;
            uint _10526;
            uint _10531;
            if (_542)
            {
                uint _10515;
                uint _10520;
                uint _10525;
                uint _10530;
                uint _10535;
                uint _10537;
                uint _10539;
                uint _10541;
                bool _10565;
                if (_776)
                {
                    _10515 = _10291;
                    _10520 = _10291;
                    _10525 = _10291;
                    _10530 = _10291;
                    _10535 = _1605;
                    _10537 = _1606;
                    _10539 = 1065353216u;
                    _10541 = 1065353216u;
                    _10565 = true;
                }
                else
                {
                    _10515 = _1605;
                    _10520 = _1606;
                    _10525 = 1065353216u;
                    _10530 = 1065353216u;
                    _10535 = _10291;
                    _10537 = _10291;
                    _10539 = _10291;
                    _10541 = _10291;
                    _10565 = false;
                }
                _10516 = _10515;
                _10521 = _10520;
                _10526 = _10525;
                _10531 = _10530;
                _1806 = _10535;
                _1807 = _10537;
                _1808 = _10539;
                _1809 = _10541;
                _10046 = _10565;
            }
            else
            {
                uint _1612;
                uint _1614;
                uint _1616;
                uint _1618;
                uint _1607 = 0u;
                uint _1609 = 0u;
                uint _1611 = 1065353216u;
                uint _1613 = 1065353216u;
                uint _1615 = _1606;
                uint _1617 = _1605;
                uint _1619;
                uint _1620;
                uint _1621;
                uint _1622;
                uint _1629;
                bool _1646;
                for (;;)
                {
                    _1619 = _1609 >> 2u;
                    _1620 = _1609 & 3u;
                    _1621 = _1619 << 4u;
                    _1622 = _1620 << 2u;
                    _1629 = 1u << ((_1516 & 31u) & 31u);
                    uint _1635 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                    _1646 = ((asuint(asfloat(heap_srv_raw(_1635).Load<uint>(shifted(_1635, (min((_527 + (((_1621 + 16u) | _1622) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1629) == 0u) || (_775 == _1609);
                    if (_1646)
                    {
                        _1612 = _1611;
                        _1614 = _1613;
                        _1616 = _1615;
                        _1618 = _1617;
                    }
                    else
                    {
                        float4 _1660 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_1619 + ((_1516 << 2u) & 12u), _1516 >> 2u), 0u));
                        float _1675 = asfloat((_1620 == 3u) ? asuint(_1660.w) : ((_1620 == 2u) ? asuint(_1660.z) : ((_1620 == 1u) ? asuint(_1660.y) : asuint(_1660.x))));
                        uint _10542;
                        uint _10543;
                        uint _10544;
                        uint _10545;
                        if (0.0f == _1675)
                        {
                            _10542 = _1611;
                            _10543 = _1613;
                            _10544 = _1615;
                            _10545 = _1617;
                        }
                        else
                        {
                            uint _1689 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            uint _1734;
                            uint _1735;
                            uint _1736;
                            if ((asuint(asfloat(heap_srv_raw(_1689).Load<uint>(shifted(_1689, (min((_527 + (((_1621 + 64u) | _1622) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1629) != 0u)
                            {
                                _1734 = _353;
                                _1735 = _352;
                                _1736 = _351;
                            }
                            else
                            {
                                uint _1706 = _527 + 1240u;
                                uint _1712 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                                _1734 = asuint(asfloat(heap_srv_raw(_1712).Load<uint>(shifted(_1712, (min((_1706 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                                _1735 = asuint(asfloat(heap_srv_raw(_1712).Load<uint>(shifted(_1712, (min((_1706 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                                _1736 = asuint(asfloat(heap_srv_raw(_1712).Load<uint>(shifted(_1712, (min(_1706, 2147483584u) >> 2u) * 4 + 0))));
                            }
                            bool _1738 = (asuint(asfloat(heap_srv_raw(_1689).Load<uint>(shifted(_1689, (min((_527 + (((_1621 + 112u) | _1622) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1629) != 0u;
                            float4 _1749 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _1675), 0.0f);
                            float _1751 = _1749.x;
                            float _1752 = _1749.y;
                            uint _1753 = _1609 + 1u;
                            uint _1755 = _1753 >> 2u;
                            float _1765 = float(((((_1755 == 2u) ? _1734 : ((_1755 == 1u) ? _1735 : _1736)) >> (((_1753 << 3u) & 24u) & 31u)) & 255u) & 255u);
                            precise float _1766 = 0.0039215688593685626983642578125f * _1765;
                            uint _1770 = asuint(clamp((_1765 == 0.0f) ? 0.0f : _1766, 0.0f, 1.0f));
                            precise float _1773 = (-1.0f) + _1751;
                            precise float _1774 = (-1.0f) + _1752;
                            precise float _1776 = _1751 - asfloat(_1605);
                            precise float _1778 = _1752 - asfloat(_1606);
                            float _1779 = asfloat(_1738 ? _1770 : 0u);
                            float _1780 = mad(_1773, _1779, 1.0f);
                            float _1781 = mad(_1774, _1779, 1.0f);
                            float _1782 = asfloat(_1738 ? 0u : _1770);
                            float _1789 = asfloat(_1613);
                            precise float _1790 = _1780 * _1789;
                            float _1796 = asfloat(_1611);
                            precise float _1797 = _1781 * _1796;
                            _10542 = asuint(((_1781 == 0.0f) || (_1796 == 0.0f)) ? 0.0f : _1797);
                            _10543 = asuint(((_1780 == 0.0f) || (_1789 == 0.0f)) ? 0.0f : _1790);
                            _10544 = asuint(mad(_1778, _1782, asfloat(_1615)));
                            _10545 = asuint(mad(_1776, _1782, asfloat(_1617)));
                        }
                        _1612 = _10542;
                        _1614 = _10543;
                        _1616 = _10544;
                        _1618 = _10545;
                    }
                    uint _1610 = _1609 + 1u;
                    uint _1608 = _1607 + 1u;
                    if ((_1610 >= _541) || (_1608 >= 4096u))
                    {
                        break;
                    }
                    else
                    {
                        _1607 = _1608;
                        _1609 = _1610;
                        _1611 = _1612;
                        _1613 = _1614;
                        _1615 = _1616;
                        _1617 = _1618;
                        continue;
                    }
                }
                uint _10514;
                uint _10519;
                uint _10524;
                uint _10529;
                uint _10534;
                uint _10536;
                uint _10538;
                uint _10540;
                bool _10564;
                if (_776)
                {
                    _10514 = _10291;
                    _10519 = _10291;
                    _10524 = _10291;
                    _10529 = _10291;
                    _10534 = _1618;
                    _10536 = _1616;
                    _10538 = _1612;
                    _10540 = _1614;
                    _10564 = true;
                }
                else
                {
                    _10514 = _1618;
                    _10519 = _1616;
                    _10524 = _1612;
                    _10529 = _1614;
                    _10534 = _10291;
                    _10536 = _10291;
                    _10538 = _10291;
                    _10540 = _10291;
                    _10564 = false;
                }
                _10516 = _10514;
                _10521 = _10519;
                _10526 = _10524;
                _10531 = _10529;
                _1806 = _10534;
                _1807 = _10536;
                _1808 = _10538;
                _1809 = _10540;
                _10046 = _10564;
            }
            uint _1990;
            uint _1991;
            uint _1992;
            uint _1993;
            if (_10046)
            {
                uint _1810 = _775 >> 2u;
                uint _1811 = _775 & 3u;
                uint _1812 = _1810 << 4u;
                uint _1813 = _1811 << 2u;
                uint _1820 = 1u << ((_1516 & 31u) & 31u);
                uint _1826 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _10518;
                uint _10523;
                uint _10528;
                uint _10533;
                if ((asuint(asfloat(heap_srv_raw(_1826).Load<uint>(shifted(_1826, (min((_527 + (((_1812 + 16u) | _1813) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1820) == 0u)
                {
                    _10518 = _1806;
                    _10523 = _1807;
                    _10528 = _1808;
                    _10533 = _1809;
                }
                else
                {
                    float4 _1849 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_1810 + ((_1516 << 2u) & 12u), _1516 >> 2u), 0u));
                    float _1864 = asfloat((_1811 == 3u) ? asuint(_1849.w) : ((_1811 == 2u) ? asuint(_1849.z) : ((_1811 == 1u) ? asuint(_1849.y) : asuint(_1849.x))));
                    uint _10517;
                    uint _10522;
                    uint _10527;
                    uint _10532;
                    if (0.0f == _1864)
                    {
                        _10517 = _1806;
                        _10522 = _1807;
                        _10527 = _1808;
                        _10532 = _1809;
                    }
                    else
                    {
                        uint _1877 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _1923;
                        uint _1924;
                        uint _1925;
                        if ((asuint(asfloat(heap_srv_raw(_1877).Load<uint>(shifted(_1877, (min((_527 + (((_1812 + 64u) | _1813) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1820) != 0u)
                        {
                            _1923 = _353;
                            _1924 = _352;
                            _1925 = _351;
                        }
                        else
                        {
                            uint _1895 = _527 + 1240u;
                            uint _1901 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            _1923 = asuint(asfloat(heap_srv_raw(_1901).Load<uint>(shifted(_1901, (min((_1895 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                            _1924 = asuint(asfloat(heap_srv_raw(_1901).Load<uint>(shifted(_1901, (min((_1895 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                            _1925 = asuint(asfloat(heap_srv_raw(_1901).Load<uint>(shifted(_1901, (min(_1895, 2147483584u) >> 2u) * 4 + 0))));
                        }
                        bool _1927 = (asuint(asfloat(heap_srv_raw(_1877).Load<uint>(shifted(_1877, (min((_527 + (((_1812 + 112u) | _1813) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _1820) != 0u;
                        float4 _1938 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _1864), 0.0f);
                        float _1940 = _1938.x;
                        float _1941 = _1938.y;
                        uint _1942 = _775 + 1u;
                        uint _1944 = _1942 >> 2u;
                        float _1954 = float(((((_1944 == 2u) ? _1923 : ((_1944 == 1u) ? _1924 : _1925)) >> (((_1942 << 3u) & 24u) & 31u)) & 255u) & 255u);
                        precise float _1955 = 0.0039215688593685626983642578125f * _1954;
                        uint _1959 = asuint(clamp((_1954 == 0.0f) ? 0.0f : _1955, 0.0f, 1.0f));
                        precise float _1962 = (-1.0f) + _1940;
                        precise float _1963 = (-1.0f) + _1941;
                        float _1964 = asfloat(_1806);
                        precise float _1965 = _1940 - _1964;
                        float _1966 = asfloat(_1807);
                        precise float _1967 = _1941 - _1966;
                        float _1968 = asfloat(_1927 ? _1959 : 0u);
                        float _1969 = mad(_1962, _1968, 1.0f);
                        float _1970 = mad(_1963, _1968, 1.0f);
                        float _1971 = asfloat(_1927 ? 0u : _1959);
                        float _1976 = asfloat(_1809);
                        precise float _1977 = _1969 * _1976;
                        float _1983 = asfloat(_1808);
                        precise float _1984 = _1970 * _1983;
                        _10517 = asuint(mad(_1965, _1971, _1964));
                        _10522 = asuint(mad(_1967, _1971, _1966));
                        _10527 = asuint(((_1970 == 0.0f) || (_1983 == 0.0f)) ? 0.0f : _1984);
                        _10532 = asuint(((_1969 == 0.0f) || (_1976 == 0.0f)) ? 0.0f : _1977);
                    }
                    _10518 = _10517;
                    _10523 = _10522;
                    _10528 = _10527;
                    _10533 = _10532;
                }
                _1990 = _10518;
                _1991 = _10523;
                _1992 = _10528;
                _1993 = _10533;
            }
            else
            {
                _1990 = _10516;
                _1991 = _10521;
                _1992 = _10526;
                _1993 = _10531;
            }
            float _1996 = asfloat(_1993);
            float _1997 = asfloat(_1990);
            precise float _1998 = _1996 * _1997;
            float _2002 = ((_1996 == 0.0f) || (_1997 == 0.0f)) ? 0.0f : _1998;
            float _2003 = asfloat(_1992);
            float _2004 = asfloat(_1991);
            precise float _2005 = _2003 * _2004;
            float _2009 = ((_2003 == 0.0f) || (_2004 == 0.0f)) ? 0.0f : _2005;
            float4 _2018 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_1517 & 15u, _1517 >> 4u), 0u));
            uint _2021 = asuint(_2018.x);
            float _2024 = _2018.z;
            uint _2025 = asuint(_2024);
            uint _2028 = (_2021 >> 23u) & 255u;
            bool _2032 = _2028 == 255u;
            bool _2033 = (_2021 & 8388607u) == 0u;
            uint _2038 = _2032 ? 9u : ((_2028 == 0u) ? (_2033 ? 6u : 7u) : 8u);
            uint _2094;
            uint _2095;
            if (((3u >> (((!_2033) && _2032) ? uint((_2021 & 4194304u) != 0u) : (((_2021 >> 31u) != 0u) ? (11u - _2038) : _2038))) & 1u) != 0u)
            {
                precise float _2049 = 0.001000000047497451305389404296875f * _2024;
                uint _2054 = (_2025 >> 23u) & 255u;
                bool _2058 = _2054 == 255u;
                bool _2059 = (_2025 & 8388607u) == 0u;
                uint _2064 = _2058 ? 9u : ((_2054 == 0u) ? (_2059 ? 6u : 7u) : 8u);
                precise float _2077 = asfloat((((3u >> (((!_2059) && _2058) ? uint((_2025 & 4194304u) != 0u) : (((_2025 >> 31u) != 0u) ? (11u - _2064) : _2064))) & 1u) != 0u) ? 0u : asuint((_2024 == 0.0f) ? 0.0f : _2049)) + _2018.w;
                float4 _2088 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _2077), 0.0f);
                _2094 = asuint(_2088.x);
                _2095 = asuint(_2088.y);
            }
            else
            {
                _2094 = _2021;
                _2095 = asuint(_2018.y);
            }
            uint _2295;
            uint _2296;
            uint _2297;
            uint _2298;
            bool _10048;
            uint _10484;
            uint _10489;
            uint _10494;
            uint _10499;
            if (_542)
            {
                uint _10483;
                uint _10488;
                uint _10493;
                uint _10498;
                uint _10503;
                uint _10505;
                uint _10507;
                uint _10509;
                bool _10567;
                if (_776)
                {
                    _10483 = _10291;
                    _10488 = _10291;
                    _10493 = _10291;
                    _10498 = _10291;
                    _10503 = _2094;
                    _10505 = _2095;
                    _10507 = 1065353216u;
                    _10509 = 1065353216u;
                    _10567 = true;
                }
                else
                {
                    _10483 = _2094;
                    _10488 = _2095;
                    _10493 = 1065353216u;
                    _10498 = 1065353216u;
                    _10503 = _10291;
                    _10505 = _10291;
                    _10507 = _10291;
                    _10509 = _10291;
                    _10567 = false;
                }
                _10484 = _10483;
                _10489 = _10488;
                _10494 = _10493;
                _10499 = _10498;
                _2295 = _10503;
                _2296 = _10505;
                _2297 = _10507;
                _2298 = _10509;
                _10048 = _10567;
            }
            else
            {
                uint _2101;
                uint _2103;
                uint _2105;
                uint _2107;
                uint _2096 = 0u;
                uint _2098 = 0u;
                uint _2100 = _2095;
                uint _2102 = _2094;
                uint _2104 = 1065353216u;
                uint _2106 = 1065353216u;
                uint _2108;
                uint _2109;
                uint _2110;
                uint _2111;
                uint _2131;
                bool _2135;
                for (;;)
                {
                    _2108 = _2098 >> 2u;
                    _2109 = _2098 & 3u;
                    _2110 = _2108 << 4u;
                    _2111 = _2109 << 2u;
                    uint _2122 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                    _2131 = 1u << ((_1517 & 31u) & 31u);
                    _2135 = ((asuint(asfloat(heap_srv_raw(_2122).Load<uint>(shifted(_2122, (min((_527 + (((_2110 + 16u) | _2111) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2131) == 0u) || (_775 == _2098);
                    if (_2135)
                    {
                        _2101 = _2100;
                        _2103 = _2102;
                        _2105 = _2104;
                        _2107 = _2106;
                    }
                    else
                    {
                        float4 _2149 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_2108 + ((_1517 << 2u) & 12u), _1517 >> 2u), 0u));
                        float _2164 = asfloat((_2109 == 3u) ? asuint(_2149.w) : ((_2109 == 2u) ? asuint(_2149.z) : ((_2109 == 1u) ? asuint(_2149.y) : asuint(_2149.x))));
                        uint _10510;
                        uint _10511;
                        uint _10512;
                        uint _10513;
                        if (0.0f == _2164)
                        {
                            _10510 = _2100;
                            _10511 = _2102;
                            _10512 = _2104;
                            _10513 = _2106;
                        }
                        else
                        {
                            uint _2178 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            uint _2223;
                            uint _2224;
                            uint _2225;
                            if ((asuint(asfloat(heap_srv_raw(_2178).Load<uint>(shifted(_2178, (min((_527 + (((_2110 + 64u) | _2111) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2131) != 0u)
                            {
                                _2223 = _353;
                                _2224 = _352;
                                _2225 = _351;
                            }
                            else
                            {
                                uint _2195 = _527 + 1240u;
                                uint _2201 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                                _2223 = asuint(asfloat(heap_srv_raw(_2201).Load<uint>(shifted(_2201, (min((_2195 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                                _2224 = asuint(asfloat(heap_srv_raw(_2201).Load<uint>(shifted(_2201, (min((_2195 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                                _2225 = asuint(asfloat(heap_srv_raw(_2201).Load<uint>(shifted(_2201, (min(_2195, 2147483584u) >> 2u) * 4 + 0))));
                            }
                            bool _2227 = (asuint(asfloat(heap_srv_raw(_2178).Load<uint>(shifted(_2178, (min((_527 + (((_2110 + 112u) | _2111) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2131) != 0u;
                            float4 _2238 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _2164), 0.0f);
                            float _2240 = _2238.x;
                            float _2241 = _2238.y;
                            uint _2242 = _2098 + 1u;
                            uint _2244 = _2242 >> 2u;
                            float _2254 = float(((((_2244 == 2u) ? _2223 : ((_2244 == 1u) ? _2224 : _2225)) >> (((_2242 << 3u) & 24u) & 31u)) & 255u) & 255u);
                            precise float _2255 = 0.0039215688593685626983642578125f * _2254;
                            uint _2259 = asuint(clamp((_2254 == 0.0f) ? 0.0f : _2255, 0.0f, 1.0f));
                            precise float _2262 = (-1.0f) + _2240;
                            precise float _2263 = (-1.0f) + _2241;
                            precise float _2265 = _2240 - asfloat(_2094);
                            precise float _2267 = _2241 - asfloat(_2095);
                            float _2268 = asfloat(_2227 ? _2259 : 0u);
                            float _2269 = mad(_2262, _2268, 1.0f);
                            float _2270 = mad(_2263, _2268, 1.0f);
                            float _2271 = asfloat(_2227 ? 0u : _2259);
                            float _2278 = asfloat(_2106);
                            precise float _2279 = _2269 * _2278;
                            float _2285 = asfloat(_2104);
                            precise float _2286 = _2270 * _2285;
                            _10510 = asuint(mad(_2267, _2271, asfloat(_2100)));
                            _10511 = asuint(mad(_2265, _2271, asfloat(_2102)));
                            _10512 = asuint(((_2270 == 0.0f) || (_2285 == 0.0f)) ? 0.0f : _2286);
                            _10513 = asuint(((_2269 == 0.0f) || (_2278 == 0.0f)) ? 0.0f : _2279);
                        }
                        _2101 = _10510;
                        _2103 = _10511;
                        _2105 = _10512;
                        _2107 = _10513;
                    }
                    uint _2099 = _2098 + 1u;
                    uint _2097 = _2096 + 1u;
                    if ((_2099 >= _541) || (_2097 >= 4096u))
                    {
                        break;
                    }
                    else
                    {
                        _2096 = _2097;
                        _2098 = _2099;
                        _2100 = _2101;
                        _2102 = _2103;
                        _2104 = _2105;
                        _2106 = _2107;
                        continue;
                    }
                }
                uint _10482;
                uint _10487;
                uint _10492;
                uint _10497;
                uint _10502;
                uint _10504;
                uint _10506;
                uint _10508;
                bool _10566;
                if (_776)
                {
                    _10482 = _10291;
                    _10487 = _10291;
                    _10492 = _10291;
                    _10497 = _10291;
                    _10502 = _2103;
                    _10504 = _2101;
                    _10506 = _2105;
                    _10508 = _2107;
                    _10566 = true;
                }
                else
                {
                    _10482 = _2103;
                    _10487 = _2101;
                    _10492 = _2105;
                    _10497 = _2107;
                    _10502 = _10291;
                    _10504 = _10291;
                    _10506 = _10291;
                    _10508 = _10291;
                    _10566 = false;
                }
                _10484 = _10482;
                _10489 = _10487;
                _10494 = _10492;
                _10499 = _10497;
                _2295 = _10502;
                _2296 = _10504;
                _2297 = _10506;
                _2298 = _10508;
                _10048 = _10566;
            }
            uint _2479;
            uint _2480;
            uint _2481;
            uint _2482;
            if (_10048)
            {
                uint _2299 = _775 >> 2u;
                uint _2300 = _775 & 3u;
                uint _2301 = _2299 << 4u;
                uint _2302 = _2300 << 2u;
                uint _2313 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _2322 = 1u << ((_1517 & 31u) & 31u);
                uint _10486;
                uint _10491;
                uint _10496;
                uint _10501;
                if ((asuint(asfloat(heap_srv_raw(_2313).Load<uint>(shifted(_2313, (min((_527 + (((_2301 + 16u) | _2302) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2322) == 0u)
                {
                    _10486 = _2295;
                    _10491 = _2296;
                    _10496 = _2297;
                    _10501 = _2298;
                }
                else
                {
                    float4 _2338 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_2299 + ((_1517 << 2u) & 12u), _1517 >> 2u), 0u));
                    float _2353 = asfloat((_2300 == 3u) ? asuint(_2338.w) : ((_2300 == 2u) ? asuint(_2338.z) : ((_2300 == 1u) ? asuint(_2338.y) : asuint(_2338.x))));
                    uint _10485;
                    uint _10490;
                    uint _10495;
                    uint _10500;
                    if (0.0f == _2353)
                    {
                        _10485 = _2295;
                        _10490 = _2296;
                        _10495 = _2297;
                        _10500 = _2298;
                    }
                    else
                    {
                        uint _2366 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _2412;
                        uint _2413;
                        uint _2414;
                        if ((asuint(asfloat(heap_srv_raw(_2366).Load<uint>(shifted(_2366, (min((_527 + (((_2301 + 64u) | _2302) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2322) != 0u)
                        {
                            _2412 = _353;
                            _2413 = _352;
                            _2414 = _351;
                        }
                        else
                        {
                            uint _2384 = _527 + 1240u;
                            uint _2390 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            _2412 = asuint(asfloat(heap_srv_raw(_2390).Load<uint>(shifted(_2390, (min((_2384 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                            _2413 = asuint(asfloat(heap_srv_raw(_2390).Load<uint>(shifted(_2390, (min((_2384 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                            _2414 = asuint(asfloat(heap_srv_raw(_2390).Load<uint>(shifted(_2390, (min(_2384, 2147483584u) >> 2u) * 4 + 0))));
                        }
                        bool _2416 = (asuint(asfloat(heap_srv_raw(_2366).Load<uint>(shifted(_2366, (min((_527 + (((_2301 + 112u) | _2302) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2322) != 0u;
                        float4 _2427 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _2353), 0.0f);
                        float _2429 = _2427.x;
                        float _2430 = _2427.y;
                        uint _2431 = _775 + 1u;
                        uint _2433 = _2431 >> 2u;
                        float _2443 = float(((((_2433 == 2u) ? _2412 : ((_2433 == 1u) ? _2413 : _2414)) >> (((_2431 << 3u) & 24u) & 31u)) & 255u) & 255u);
                        precise float _2444 = 0.0039215688593685626983642578125f * _2443;
                        uint _2448 = asuint(clamp((_2443 == 0.0f) ? 0.0f : _2444, 0.0f, 1.0f));
                        precise float _2451 = (-1.0f) + _2429;
                        precise float _2452 = (-1.0f) + _2430;
                        float _2453 = asfloat(_2295);
                        precise float _2454 = _2429 - _2453;
                        float _2455 = asfloat(_2296);
                        precise float _2456 = _2430 - _2455;
                        float _2457 = asfloat(_2416 ? _2448 : 0u);
                        float _2458 = mad(_2451, _2457, 1.0f);
                        float _2459 = mad(_2452, _2457, 1.0f);
                        float _2460 = asfloat(_2416 ? 0u : _2448);
                        float _2465 = asfloat(_2298);
                        precise float _2466 = _2458 * _2465;
                        float _2472 = asfloat(_2297);
                        precise float _2473 = _2459 * _2472;
                        _10485 = asuint(mad(_2454, _2460, _2453));
                        _10490 = asuint(mad(_2456, _2460, _2455));
                        _10495 = asuint(((_2459 == 0.0f) || (_2472 == 0.0f)) ? 0.0f : _2473);
                        _10500 = asuint(((_2458 == 0.0f) || (_2465 == 0.0f)) ? 0.0f : _2466);
                    }
                    _10486 = _10485;
                    _10491 = _10490;
                    _10496 = _10495;
                    _10501 = _10500;
                }
                _2479 = _10486;
                _2480 = _10491;
                _2481 = _10496;
                _2482 = _10501;
            }
            else
            {
                _2479 = _10484;
                _2480 = _10489;
                _2481 = _10494;
                _2482 = _10499;
            }
            float _2485 = asfloat(_2482);
            float _2486 = asfloat(_2479);
            precise float _2487 = _2485 * _2486;
            float _2492 = asfloat(_2481);
            float _2493 = asfloat(_2480);
            precise float _2494 = _2492 * _2493;
            float4 _2507 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_1518 & 15u, _1518 >> 4u), 0u));
            uint _2510 = asuint(_2507.x);
            float _2513 = _2507.z;
            uint _2514 = asuint(_2513);
            float _2515 = _2507.w;
            uint _2518 = (_2510 >> 23u) & 255u;
            bool _2522 = _2518 == 255u;
            bool _2523 = (_2510 & 8388607u) == 0u;
            uint _2528 = _2522 ? 9u : ((_2518 == 0u) ? (_2523 ? 6u : 7u) : 8u);
            uint _2588;
            uint _2589;
            uint _2590;
            uint _2591;
            if (((3u >> (((!_2523) && _2522) ? uint((_2510 & 4194304u) != 0u) : (((_2510 >> 31u) != 0u) ? (11u - _2528) : _2528))) & 1u) != 0u)
            {
                precise float _2539 = 0.001000000047497451305389404296875f * _2513;
                uint _2544 = (_2514 >> 23u) & 255u;
                bool _2548 = _2544 == 255u;
                bool _2549 = (_2514 & 8388607u) == 0u;
                uint _2554 = _2548 ? 9u : ((_2544 == 0u) ? (_2549 ? 6u : 7u) : 8u);
                precise float _2567 = asfloat((((3u >> (((!_2549) && _2548) ? uint((_2514 & 4194304u) != 0u) : (((_2514 >> 31u) != 0u) ? (11u - _2554) : _2554))) & 1u) != 0u) ? 0u : asuint((_2513 == 0.0f) ? 0.0f : _2539)) + _2515;
                float4 _2578 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _2567), 0.0f);
                _2588 = asuint(_2578.x);
                _2589 = asuint(_2578.y);
                _2590 = asuint(_2578.z);
                _2591 = asuint(_2578.w);
            }
            else
            {
                _2588 = _2510;
                _2589 = asuint(_2507.y);
                _2590 = _2514;
                _2591 = asuint(_2515);
            }
            uint _2838;
            uint _2839;
            uint _2840;
            uint _2841;
            uint _2842;
            uint _2843;
            uint _2844;
            uint _2845;
            uint _2846;
            uint _2847;
            uint _2848;
            bool _10050;
            uint _10396;
            uint _10401;
            uint _10406;
            uint _10411;
            uint _10416;
            uint _10421;
            uint _10426;
            uint _10431;
            uint _10436;
            uint _10441;
            uint _10446;
            if (_542)
            {
                uint _10395;
                uint _10400;
                uint _10405;
                uint _10410;
                uint _10415;
                uint _10420;
                uint _10425;
                uint _10430;
                uint _10435;
                uint _10440;
                uint _10445;
                uint _10450;
                uint _10452;
                uint _10454;
                uint _10456;
                uint _10458;
                uint _10460;
                uint _10462;
                uint _10464;
                uint _10466;
                uint _10468;
                uint _10470;
                bool _10569;
                if (_776)
                {
                    _10395 = _10291;
                    _10400 = _10291;
                    _10405 = _10291;
                    _10410 = _10291;
                    _10415 = _10291;
                    _10420 = _10291;
                    _10425 = _10291;
                    _10430 = _10291;
                    _10435 = _10291;
                    _10440 = _10291;
                    _10445 = _10291;
                    _10450 = _2588;
                    _10452 = _2589;
                    _10454 = _2590;
                    _10456 = _2591;
                    _10458 = 1065353216u;
                    _10460 = 1065353216u;
                    _10462 = 1065353216u;
                    _10464 = 1065353216u;
                    _10466 = 0u;
                    _10468 = 0u;
                    _10470 = 0u;
                    _10569 = true;
                }
                else
                {
                    _10395 = _2588;
                    _10400 = _2589;
                    _10405 = _2590;
                    _10410 = _2591;
                    _10415 = 1065353216u;
                    _10420 = 1065353216u;
                    _10425 = 1065353216u;
                    _10430 = 1065353216u;
                    _10435 = 0u;
                    _10440 = 0u;
                    _10445 = 0u;
                    _10450 = _10291;
                    _10452 = _10291;
                    _10454 = _10291;
                    _10456 = _10291;
                    _10458 = _10291;
                    _10460 = _10291;
                    _10462 = _10291;
                    _10464 = _10291;
                    _10466 = _10291;
                    _10468 = _10291;
                    _10470 = _10291;
                    _10569 = false;
                }
                _10396 = _10395;
                _10401 = _10400;
                _10406 = _10405;
                _10411 = _10410;
                _10416 = _10415;
                _10421 = _10420;
                _10426 = _10425;
                _10431 = _10430;
                _10436 = _10435;
                _10441 = _10440;
                _10446 = _10445;
                _2838 = _10450;
                _2839 = _10452;
                _2840 = _10454;
                _2841 = _10456;
                _2842 = _10458;
                _2843 = _10460;
                _2844 = _10462;
                _2845 = _10464;
                _2846 = _10466;
                _2847 = _10468;
                _2848 = _10470;
                _10050 = _10569;
            }
            else
            {
                uint _2597;
                uint _2599;
                uint _2601;
                uint _2603;
                uint _2605;
                uint _2607;
                uint _2609;
                uint _2611;
                uint _2613;
                uint _2615;
                uint _2617;
                uint _2592 = 0u;
                uint _2594 = 0u;
                uint _2596 = 1065353216u;
                uint _2598 = 1065353216u;
                uint _2600 = 1065353216u;
                uint _2602 = 1065353216u;
                uint _2604 = _2591;
                uint _2606 = _2590;
                uint _2608 = _2589;
                uint _2610 = _2588;
                uint _2612 = 0u;
                uint _2614 = 0u;
                uint _2616 = 0u;
                uint _2618;
                uint _2619;
                uint _2620;
                uint _2621;
                uint _2626;
                bool _2645;
                for (;;)
                {
                    _2618 = _2594 >> 2u;
                    _2619 = _2594 & 3u;
                    _2620 = _2618 << 4u;
                    _2621 = _2619 << 2u;
                    _2626 = 1u << ((_1518 & 31u) & 31u);
                    uint _2634 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                    _2645 = ((asuint(asfloat(heap_srv_raw(_2634).Load<uint>(shifted(_2634, (min((_527 + (((_2620 + 16u) | _2621) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2626) == 0u) || (_775 == _2594);
                    if (_2645)
                    {
                        _2597 = _2596;
                        _2599 = _2598;
                        _2601 = _2600;
                        _2603 = _2602;
                        _2605 = _2604;
                        _2607 = _2606;
                        _2609 = _2608;
                        _2611 = _2610;
                        _2613 = _2612;
                        _2615 = _2614;
                        _2617 = _2616;
                    }
                    else
                    {
                        float4 _2659 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_2618 + ((_1518 << 2u) & 12u), _1518 >> 2u), 0u));
                        float _2674 = asfloat((_2619 == 3u) ? asuint(_2659.w) : ((_2619 == 2u) ? asuint(_2659.z) : ((_2619 == 1u) ? asuint(_2659.y) : asuint(_2659.x))));
                        uint _10471;
                        uint _10472;
                        uint _10473;
                        uint _10474;
                        uint _10475;
                        uint _10476;
                        uint _10477;
                        uint _10478;
                        uint _10479;
                        uint _10480;
                        uint _10481;
                        if (0.0f == _2674)
                        {
                            _10471 = _2596;
                            _10472 = _2598;
                            _10473 = _2600;
                            _10474 = _2602;
                            _10475 = _2604;
                            _10476 = _2606;
                            _10477 = _2608;
                            _10478 = _2610;
                            _10479 = _2612;
                            _10480 = _2614;
                            _10481 = _2616;
                        }
                        else
                        {
                            uint _2687 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            uint _2733;
                            uint _2734;
                            uint _2735;
                            if ((asuint(asfloat(heap_srv_raw(_2687).Load<uint>(shifted(_2687, (min((_527 + (((_2620 + 64u) | _2621) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2626) != 0u)
                            {
                                _2733 = _353;
                                _2734 = _352;
                                _2735 = _351;
                            }
                            else
                            {
                                uint _2705 = _527 + 1240u;
                                uint _2711 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                                _2733 = asuint(asfloat(heap_srv_raw(_2711).Load<uint>(shifted(_2711, (min((_2705 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                                _2734 = asuint(asfloat(heap_srv_raw(_2711).Load<uint>(shifted(_2711, (min((_2705 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                                _2735 = asuint(asfloat(heap_srv_raw(_2711).Load<uint>(shifted(_2711, (min(_2705, 2147483584u) >> 2u) * 4 + 0))));
                            }
                            uint _2736 = _2594 + 1u;
                            float4 _2747 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _2674), 0.0f);
                            float _2749 = _2747.x;
                            float _2750 = _2747.y;
                            float _2751 = _2747.z;
                            float _2752 = _2747.w;
                            bool _2754 = (asuint(asfloat(heap_srv_raw(_2687).Load<uint>(shifted(_2687, (min((_527 + (((_2620 + 112u) | _2621) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2626) != 0u;
                            uint _2756 = _2736 >> 2u;
                            float _2766 = float(((((_2756 == 2u) ? _2733 : ((_2756 == 1u) ? _2734 : _2735)) >> (((_2736 << 3u) & 24u) & 31u)) & 255u) & 255u);
                            precise float _2767 = 0.0039215688593685626983642578125f * _2766;
                            uint _2771 = asuint(clamp((_2766 == 0.0f) ? 0.0f : _2767, 0.0f, 1.0f));
                            precise float _2775 = _2749 - asfloat(_2588);
                            precise float _2777 = _2750 - asfloat(_2589);
                            precise float _2779 = _2751 - asfloat(_2590);
                            precise float _2782 = _2752 - asfloat(_2591);
                            precise float _2784 = (-1.0f) + _2749;
                            precise float _2785 = (-1.0f) + _2750;
                            precise float _2786 = (-1.0f) + _2751;
                            precise float _2787 = (-1.0f) + _2752;
                            float _2789 = asfloat(_2754 ? 0u : _2771);
                            float _2793 = asfloat(_2754 ? _2771 : 0u);
                            float _2794 = mad(_2784, _2793, 1.0f);
                            float _2798 = mad(_2785, _2793, 1.0f);
                            float _2799 = mad(_2786, _2793, 1.0f);
                            float _2800 = mad(_2787, _2793, 1.0f);
                            float _2807 = asfloat(_2602);
                            precise float _2808 = _2794 * _2807;
                            float _2814 = asfloat(_2600);
                            precise float _2815 = _2798 * _2814;
                            float _2821 = asfloat(_2598);
                            precise float _2822 = _2799 * _2821;
                            float _2828 = asfloat(_2596);
                            precise float _2829 = _2800 * _2828;
                            _10471 = asuint(((_2800 == 0.0f) || (_2828 == 0.0f)) ? 0.0f : _2829);
                            _10472 = asuint(((_2799 == 0.0f) || (_2821 == 0.0f)) ? 0.0f : _2822);
                            _10473 = asuint(((_2798 == 0.0f) || (_2814 == 0.0f)) ? 0.0f : _2815);
                            _10474 = asuint(((_2794 == 0.0f) || (_2807 == 0.0f)) ? 0.0f : _2808);
                            _10475 = asuint(mad(_2782, _2789, asfloat(_2604)));
                            _10476 = asuint(mad(_2779, _2789, asfloat(_2606)));
                            _10477 = asuint(mad(_2777, _2789, asfloat(_2608)));
                            _10478 = asuint(mad(_2775, _2789, asfloat(_2610)));
                            _10479 = asuint(_2787);
                            _10480 = asuint(_2779);
                            _10481 = asuint(_2782);
                        }
                        _2597 = _10471;
                        _2599 = _10472;
                        _2601 = _10473;
                        _2603 = _10474;
                        _2605 = _10475;
                        _2607 = _10476;
                        _2609 = _10477;
                        _2611 = _10478;
                        _2613 = _10479;
                        _2615 = _10480;
                        _2617 = _10481;
                    }
                    uint _2595 = _2594 + 1u;
                    uint _2593 = _2592 + 1u;
                    if ((_2595 >= _541) || (_2593 >= 4096u))
                    {
                        break;
                    }
                    else
                    {
                        _2592 = _2593;
                        _2594 = _2595;
                        _2596 = _2597;
                        _2598 = _2599;
                        _2600 = _2601;
                        _2602 = _2603;
                        _2604 = _2605;
                        _2606 = _2607;
                        _2608 = _2609;
                        _2610 = _2611;
                        _2612 = _2613;
                        _2614 = _2615;
                        _2616 = _2617;
                        continue;
                    }
                }
                uint _10394;
                uint _10399;
                uint _10404;
                uint _10409;
                uint _10414;
                uint _10419;
                uint _10424;
                uint _10429;
                uint _10434;
                uint _10439;
                uint _10444;
                uint _10449;
                uint _10451;
                uint _10453;
                uint _10455;
                uint _10457;
                uint _10459;
                uint _10461;
                uint _10463;
                uint _10465;
                uint _10467;
                uint _10469;
                bool _10568;
                if (_776)
                {
                    _10394 = _10291;
                    _10399 = _10291;
                    _10404 = _10291;
                    _10409 = _10291;
                    _10414 = _10291;
                    _10419 = _10291;
                    _10424 = _10291;
                    _10429 = _10291;
                    _10434 = _10291;
                    _10439 = _10291;
                    _10444 = _10291;
                    _10449 = _2611;
                    _10451 = _2609;
                    _10453 = _2607;
                    _10455 = _2605;
                    _10457 = _2597;
                    _10459 = _2599;
                    _10461 = _2601;
                    _10463 = _2603;
                    _10465 = _2613;
                    _10467 = _2615;
                    _10469 = _2617;
                    _10568 = true;
                }
                else
                {
                    _10394 = _2611;
                    _10399 = _2609;
                    _10404 = _2607;
                    _10409 = _2605;
                    _10414 = _2597;
                    _10419 = _2599;
                    _10424 = _2601;
                    _10429 = _2603;
                    _10434 = _2613;
                    _10439 = _2615;
                    _10444 = _2617;
                    _10449 = _10291;
                    _10451 = _10291;
                    _10453 = _10291;
                    _10455 = _10291;
                    _10457 = _10291;
                    _10459 = _10291;
                    _10461 = _10291;
                    _10463 = _10291;
                    _10465 = _10291;
                    _10467 = _10291;
                    _10469 = _10291;
                    _10568 = false;
                }
                _10396 = _10394;
                _10401 = _10399;
                _10406 = _10404;
                _10411 = _10409;
                _10416 = _10414;
                _10421 = _10419;
                _10426 = _10424;
                _10431 = _10429;
                _10436 = _10434;
                _10441 = _10439;
                _10446 = _10444;
                _2838 = _10449;
                _2839 = _10451;
                _2840 = _10453;
                _2841 = _10455;
                _2842 = _10457;
                _2843 = _10459;
                _2844 = _10461;
                _2845 = _10463;
                _2846 = _10465;
                _2847 = _10467;
                _2848 = _10469;
                _10050 = _10568;
            }
            uint _3057;
            uint _3058;
            uint _3059;
            uint _3060;
            uint _3061;
            uint _3062;
            uint _3063;
            uint _3064;
            uint _3065;
            uint _3066;
            uint _3067;
            if (_10050)
            {
                uint _2849 = _775 >> 2u;
                uint _2850 = _775 & 3u;
                uint _2851 = _2849 << 4u;
                uint _2852 = _2850 << 2u;
                uint _2862 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _2872 = 1u << ((_1518 & 31u) & 31u);
                uint _10398;
                uint _10403;
                uint _10408;
                uint _10413;
                uint _10418;
                uint _10423;
                uint _10428;
                uint _10433;
                uint _10438;
                uint _10443;
                uint _10448;
                if ((asuint(asfloat(heap_srv_raw(_2862).Load<uint>(shifted(_2862, (min((_527 + (((_2851 + 16u) | _2852) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2872) == 0u)
                {
                    _10398 = _2838;
                    _10403 = _2839;
                    _10408 = _2840;
                    _10413 = _2841;
                    _10418 = _2842;
                    _10423 = _2843;
                    _10428 = _2844;
                    _10433 = _2845;
                    _10438 = _2846;
                    _10443 = _2847;
                    _10448 = _2848;
                }
                else
                {
                    float4 _2888 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_2849 + ((_1518 << 2u) & 12u), _1518 >> 2u), 0u));
                    float _2903 = asfloat((_2850 == 3u) ? asuint(_2888.w) : ((_2850 == 2u) ? asuint(_2888.z) : ((_2850 == 1u) ? asuint(_2888.y) : asuint(_2888.x))));
                    uint _10397;
                    uint _10402;
                    uint _10407;
                    uint _10412;
                    uint _10417;
                    uint _10422;
                    uint _10427;
                    uint _10432;
                    uint _10437;
                    uint _10442;
                    uint _10447;
                    if (0.0f == _2903)
                    {
                        _10397 = _2838;
                        _10402 = _2839;
                        _10407 = _2840;
                        _10412 = _2841;
                        _10417 = _2842;
                        _10422 = _2843;
                        _10427 = _2844;
                        _10432 = _2845;
                        _10437 = _2846;
                        _10442 = _2847;
                        _10447 = _2848;
                    }
                    else
                    {
                        uint _2917 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _2962;
                        uint _2963;
                        uint _2964;
                        if ((asuint(asfloat(heap_srv_raw(_2917).Load<uint>(shifted(_2917, (min((_527 + (((_2851 + 64u) | _2852) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2872) != 0u)
                        {
                            _2962 = _353;
                            _2963 = _352;
                            _2964 = _351;
                        }
                        else
                        {
                            uint _2934 = _527 + 1240u;
                            uint _2940 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            _2962 = asuint(asfloat(heap_srv_raw(_2940).Load<uint>(shifted(_2940, (min((_2934 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                            _2963 = asuint(asfloat(heap_srv_raw(_2940).Load<uint>(shifted(_2940, (min((_2934 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                            _2964 = asuint(asfloat(heap_srv_raw(_2940).Load<uint>(shifted(_2940, (min(_2934, 2147483584u) >> 2u) * 4 + 0))));
                        }
                        float4 _2975 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _2903), 0.0f);
                        float _2977 = _2975.x;
                        float _2978 = _2975.y;
                        float _2979 = _2975.z;
                        float _2980 = _2975.w;
                        uint _2981 = _775 + 1u;
                        bool _2983 = (asuint(asfloat(heap_srv_raw(_2917).Load<uint>(shifted(_2917, (min((_527 + (((_2851 + 112u) | _2852) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _2872) != 0u;
                        uint _2985 = _2981 >> 2u;
                        float _2995 = float(((((_2985 == 2u) ? _2962 : ((_2985 == 1u) ? _2963 : _2964)) >> (((_2981 << 3u) & 24u) & 31u)) & 255u) & 255u);
                        precise float _2996 = 0.0039215688593685626983642578125f * _2995;
                        uint _3000 = asuint(clamp((_2995 == 0.0f) ? 0.0f : _2996, 0.0f, 1.0f));
                        float _3003 = asfloat(_2838);
                        precise float _3004 = _2977 - _3003;
                        float _3005 = asfloat(_2839);
                        precise float _3006 = _2978 - _3005;
                        float _3007 = asfloat(_2840);
                        precise float _3008 = _2979 - _3007;
                        float _3009 = asfloat(_2841);
                        precise float _3010 = _2980 - _3009;
                        precise float _3011 = (-1.0f) + _2977;
                        precise float _3012 = (-1.0f) + _2978;
                        precise float _3013 = (-1.0f) + _2979;
                        precise float _3014 = (-1.0f) + _2980;
                        float _3015 = asfloat(_2983 ? 0u : _3000);
                        float _3018 = asfloat(_2983 ? _3000 : 0u);
                        float _3019 = mad(_3011, _3018, 1.0f);
                        float _3022 = mad(_3012, _3018, 1.0f);
                        float _3023 = mad(_3013, _3018, 1.0f);
                        float _3024 = mad(_3014, _3018, 1.0f);
                        float _3029 = asfloat(_2845);
                        precise float _3030 = _3019 * _3029;
                        float _3036 = asfloat(_2844);
                        precise float _3037 = _3022 * _3036;
                        float _3043 = asfloat(_2843);
                        precise float _3044 = _3023 * _3043;
                        float _3050 = asfloat(_2842);
                        precise float _3051 = _3024 * _3050;
                        _10397 = asuint(mad(_3004, _3015, _3003));
                        _10402 = asuint(mad(_3006, _3015, _3005));
                        _10407 = asuint(mad(_3008, _3015, _3007));
                        _10412 = asuint(mad(_3010, _3015, _3009));
                        _10417 = asuint(((_3024 == 0.0f) || (_3050 == 0.0f)) ? 0.0f : _3051);
                        _10422 = asuint(((_3023 == 0.0f) || (_3043 == 0.0f)) ? 0.0f : _3044);
                        _10427 = asuint(((_3022 == 0.0f) || (_3036 == 0.0f)) ? 0.0f : _3037);
                        _10432 = asuint(((_3019 == 0.0f) || (_3029 == 0.0f)) ? 0.0f : _3030);
                        _10437 = _2846;
                        _10442 = _2847;
                        _10447 = _2848;
                    }
                    _10398 = _10397;
                    _10403 = _10402;
                    _10408 = _10407;
                    _10413 = _10412;
                    _10418 = _10417;
                    _10423 = _10422;
                    _10428 = _10427;
                    _10433 = _10432;
                    _10438 = _10437;
                    _10443 = _10442;
                    _10448 = _10447;
                }
                _3057 = _10398;
                _3058 = _10403;
                _3059 = _10408;
                _3060 = _10413;
                _3061 = _10418;
                _3062 = _10423;
                _3063 = _10428;
                _3064 = _10433;
                _3065 = _10438;
                _3066 = _10443;
                _3067 = _10448;
            }
            else
            {
                _3057 = _10396;
                _3058 = _10401;
                _3059 = _10406;
                _3060 = _10411;
                _3061 = _10416;
                _3062 = _10421;
                _3063 = _10426;
                _3064 = _10431;
                _3065 = _10436;
                _3066 = _10441;
                _3067 = _10446;
            }
            uint4 _3077 = asuint(table_cbv(asuint(asfloat(_35.Load<uint>((_379 >> 2u) * 4 + 0))), 3u));
            uint _3078 = _3077.x;
            float4 _3089 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_3078 & 15u, _3078 >> 4u), 0u));
            uint _3092 = asuint(_3089.x);
            float _3095 = _3089.z;
            uint _3096 = asuint(_3095);
            float _3097 = _3089.w;
            uint _3100 = (_3092 >> 23u) & 255u;
            bool _3104 = _3100 == 255u;
            bool _3105 = (_3092 & 8388607u) == 0u;
            uint _3110 = _3104 ? 9u : ((_3100 == 0u) ? (_3105 ? 6u : 7u) : 8u);
            uint _3170;
            uint _3171;
            uint _3172;
            uint _3173;
            if (((3u >> (((!_3105) && _3104) ? uint((_3092 & 4194304u) != 0u) : (((_3092 >> 31u) != 0u) ? (11u - _3110) : _3110))) & 1u) != 0u)
            {
                precise float _3121 = 0.001000000047497451305389404296875f * _3095;
                uint _3126 = (_3096 >> 23u) & 255u;
                bool _3130 = _3126 == 255u;
                bool _3131 = (_3096 & 8388607u) == 0u;
                uint _3136 = _3130 ? 9u : ((_3126 == 0u) ? (_3131 ? 6u : 7u) : 8u);
                precise float _3149 = asfloat((((3u >> (((!_3131) && _3130) ? uint((_3096 & 4194304u) != 0u) : (((_3096 >> 31u) != 0u) ? (11u - _3136) : _3136))) & 1u) != 0u) ? 0u : asuint((_3095 == 0.0f) ? 0.0f : _3121)) + _3097;
                float4 _3160 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_401 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _3149), 0.0f);
                _3170 = asuint(_3160.x);
                _3171 = asuint(_3160.y);
                _3172 = asuint(_3160.z);
                _3173 = asuint(_3160.w);
            }
            else
            {
                _3170 = _3092;
                _3171 = asuint(_3089.y);
                _3172 = _3096;
                _3173 = asuint(_3097);
            }
            uint _3422;
            uint _3423;
            uint _3424;
            uint _3425;
            uint _3426;
            uint _3427;
            uint _3428;
            uint _3429;
            uint _3430;
            uint _3431;
            uint _3432;
            uint _3433;
            uint _3434;
            bool _10052;
            uint _10293;
            uint _10298;
            uint _10303;
            uint _10308;
            uint _10313;
            uint _10318;
            uint _10323;
            uint _10328;
            uint _10333;
            uint _10338;
            uint _10343;
            uint _10348;
            uint _10353;
            if (_542)
            {
                uint _10292;
                uint _10297;
                uint _10302;
                uint _10307;
                uint _10312;
                uint _10317;
                uint _10322;
                uint _10327;
                uint _10332;
                uint _10337;
                uint _10342;
                uint _10347;
                uint _10352;
                uint _10357;
                uint _10359;
                uint _10361;
                uint _10363;
                uint _10365;
                uint _10367;
                uint _10369;
                uint _10371;
                uint _10373;
                uint _10375;
                uint _10377;
                uint _10379;
                uint _10381;
                bool _10571;
                if (_776)
                {
                    _10292 = _10291;
                    _10297 = _10291;
                    _10302 = _10291;
                    _10307 = _10291;
                    _10312 = _10291;
                    _10317 = _10291;
                    _10322 = _10291;
                    _10327 = _10291;
                    _10332 = _10291;
                    _10337 = _10291;
                    _10342 = _10291;
                    _10347 = _10291;
                    _10352 = _10291;
                    _10357 = _3170;
                    _10359 = _3171;
                    _10361 = _3172;
                    _10363 = _3173;
                    _10365 = 1065353216u;
                    _10367 = 1065353216u;
                    _10369 = 1065353216u;
                    _10371 = 1065353216u;
                    _10373 = _3065;
                    _10375 = _3066;
                    _10377 = _3067;
                    _10379 = 0u;
                    _10381 = 0u;
                    _10571 = true;
                }
                else
                {
                    _10292 = _3170;
                    _10297 = _3171;
                    _10302 = _3172;
                    _10307 = _3173;
                    _10312 = 1065353216u;
                    _10317 = 1065353216u;
                    _10322 = 1065353216u;
                    _10327 = 1065353216u;
                    _10332 = _3065;
                    _10337 = _3066;
                    _10342 = _3067;
                    _10347 = 0u;
                    _10352 = 0u;
                    _10357 = _10291;
                    _10359 = _10291;
                    _10361 = _10291;
                    _10363 = _10291;
                    _10365 = _10291;
                    _10367 = _10291;
                    _10369 = _10291;
                    _10371 = _10291;
                    _10373 = _10291;
                    _10375 = _10291;
                    _10377 = _10291;
                    _10379 = _10291;
                    _10381 = _10291;
                    _10571 = false;
                }
                _10293 = _10292;
                _10298 = _10297;
                _10303 = _10302;
                _10308 = _10307;
                _10313 = _10312;
                _10318 = _10317;
                _10323 = _10322;
                _10328 = _10327;
                _10333 = _10332;
                _10338 = _10337;
                _10343 = _10342;
                _10348 = _10347;
                _10353 = _10352;
                _3422 = _10357;
                _3423 = _10359;
                _3424 = _10361;
                _3425 = _10363;
                _3426 = _10365;
                _3427 = _10367;
                _3428 = _10369;
                _3429 = _10371;
                _3430 = _10373;
                _3431 = _10375;
                _3432 = _10377;
                _3433 = _10379;
                _3434 = _10381;
                _10052 = _10571;
            }
            else
            {
                uint _3179;
                uint _3181;
                uint _3183;
                uint _3185;
                uint _3187;
                uint _3189;
                uint _3191;
                uint _3193;
                uint _3195;
                uint _3197;
                uint _3199;
                uint _3201;
                uint _3174 = 0u;
                uint _3176 = 0u;
                uint _3178 = 1065353216u;
                uint _3180 = 1065353216u;
                uint _3182 = 1065353216u;
                uint _3184 = 1065353216u;
                uint _3186 = _3173;
                uint _3188 = _3172;
                uint _3190 = _3171;
                uint _3192 = _3170;
                uint _3194 = _3066;
                uint _3196 = _3067;
                uint _3198 = 0u;
                uint _3200 = 0u;
                uint _3202;
                uint _3203;
                uint _3204;
                uint _3205;
                uint _3210;
                bool _3229;
                for (;;)
                {
                    _3202 = _3176 >> 2u;
                    _3203 = _3176 & 3u;
                    _3204 = _3202 << 4u;
                    _3205 = _3203 << 2u;
                    _3210 = 1u << ((_3078 & 31u) & 31u);
                    uint _3218 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                    _3229 = ((asuint(asfloat(heap_srv_raw(_3218).Load<uint>(shifted(_3218, (min((_527 + (((_3204 + 16u) | _3205) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _3210) == 0u) || (_775 == _3176);
                    if (_3229)
                    {
                        _3179 = _3178;
                        _3181 = _3180;
                        _3183 = _3182;
                        _3185 = _3184;
                        _3187 = _3186;
                        _3189 = _3188;
                        _3191 = _3190;
                        _3193 = _3192;
                        _3195 = _3194;
                        _3197 = _3196;
                        _3199 = _3198;
                        _3201 = _3200;
                    }
                    else
                    {
                        float4 _3243 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_3202 + ((_3078 << 2u) & 12u), _3078 >> 2u), 0u));
                        uint _3248 = asuint(_3243.y);
                        uint _3250 = asuint(_3243.z);
                        uint _3257 = (_3203 == 3u) ? asuint(_3243.w) : ((_3203 == 2u) ? _3250 : ((_3203 == 1u) ? _3248 : asuint(_3243.x)));
                        float _3258 = asfloat(_3257);
                        uint _10382;
                        uint _10383;
                        uint _10384;
                        uint _10385;
                        uint _10386;
                        uint _10387;
                        uint _10388;
                        uint _10389;
                        uint _10390;
                        uint _10391;
                        uint _10392;
                        uint _10393;
                        if (0.0f == _3258)
                        {
                            _10382 = _3178;
                            _10383 = _3180;
                            _10384 = _3182;
                            _10385 = _3184;
                            _10386 = _3186;
                            _10387 = _3188;
                            _10388 = _3190;
                            _10389 = _3192;
                            _10390 = _3257;
                            _10391 = _3248;
                            _10392 = _3250;
                            _10393 = _3200;
                        }
                        else
                        {
                            uint _3271 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            uint _3317;
                            uint _3318;
                            uint _3319;
                            if ((asuint(asfloat(heap_srv_raw(_3271).Load<uint>(shifted(_3271, (min((_527 + (((_3204 + 64u) | _3205) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _3210) != 0u)
                            {
                                _3317 = _353;
                                _3318 = _352;
                                _3319 = _351;
                            }
                            else
                            {
                                uint _3289 = _527 + 1240u;
                                uint _3295 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                                _3317 = asuint(asfloat(heap_srv_raw(_3295).Load<uint>(shifted(_3295, (min((_3289 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                                _3318 = asuint(asfloat(heap_srv_raw(_3295).Load<uint>(shifted(_3295, (min((_3289 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                                _3319 = asuint(asfloat(heap_srv_raw(_3295).Load<uint>(shifted(_3295, (min(_3289, 2147483584u) >> 2u) * 4 + 0))));
                            }
                            float4 _3330 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _3258), 0.0f);
                            float _3332 = _3330.x;
                            float _3333 = _3330.y;
                            float _3334 = _3330.z;
                            float _3335 = _3330.w;
                            uint _3336 = _3176 + 1u;
                            bool _3338 = (asuint(asfloat(heap_srv_raw(_3271).Load<uint>(shifted(_3271, (min((_527 + (((_3204 + 112u) | _3205) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _3210) != 0u;
                            uint _3340 = _3336 >> 2u;
                            float _3350 = float(((((_3340 == 2u) ? _3317 : ((_3340 == 1u) ? _3318 : _3319)) >> (((_3336 << 3u) & 24u) & 31u)) & 255u) & 255u);
                            precise float _3351 = 0.0039215688593685626983642578125f * _3350;
                            uint _3355 = asuint(clamp((_3350 == 0.0f) ? 0.0f : _3351, 0.0f, 1.0f));
                            uint _3356 = _3338 ? 0u : _3355;
                            precise float _3359 = _3332 - asfloat(_3170);
                            precise float _3361 = _3333 - asfloat(_3171);
                            precise float _3363 = _3334 - asfloat(_3172);
                            precise float _3365 = _3335 - asfloat(_3173);
                            precise float _3367 = (-1.0f) + _3332;
                            precise float _3368 = (-1.0f) + _3333;
                            precise float _3369 = (-1.0f) + _3334;
                            precise float _3370 = (-1.0f) + _3335;
                            float _3371 = asfloat(_3356);
                            float _3375 = asfloat(_3338 ? _3355 : 0u);
                            float _3376 = mad(_3367, _3375, 1.0f);
                            float _3381 = mad(_3368, _3375, 1.0f);
                            float _3382 = mad(_3369, _3375, 1.0f);
                            float _3383 = mad(_3370, _3375, 1.0f);
                            float _3391 = asfloat(_3184);
                            precise float _3392 = _3376 * _3391;
                            float _3398 = asfloat(_3182);
                            precise float _3399 = _3381 * _3398;
                            float _3405 = asfloat(_3180);
                            precise float _3406 = _3382 * _3405;
                            float _3412 = asfloat(_3178);
                            precise float _3413 = _3383 * _3412;
                            _10382 = asuint(((_3383 == 0.0f) || (_3412 == 0.0f)) ? 0.0f : _3413);
                            _10383 = asuint(((_3382 == 0.0f) || (_3405 == 0.0f)) ? 0.0f : _3406);
                            _10384 = asuint(((_3381 == 0.0f) || (_3398 == 0.0f)) ? 0.0f : _3399);
                            _10385 = asuint(((_3376 == 0.0f) || (_3391 == 0.0f)) ? 0.0f : _3392);
                            _10386 = asuint(mad(_3365, _3371, asfloat(_3186)));
                            _10387 = asuint(mad(_3363, _3371, asfloat(_3188)));
                            _10388 = asuint(mad(_3361, _3371, asfloat(_3190)));
                            _10389 = asuint(mad(_3359, _3371, asfloat(_3192)));
                            _10390 = asuint(_3383);
                            _10391 = _3356;
                            _10392 = asuint(_3376);
                            _10393 = asuint(_3365);
                        }
                        _3179 = _10382;
                        _3181 = _10383;
                        _3183 = _10384;
                        _3185 = _10385;
                        _3187 = _10386;
                        _3189 = _10387;
                        _3191 = _10388;
                        _3193 = _10389;
                        _3195 = _10390;
                        _3197 = _10391;
                        _3199 = _10392;
                        _3201 = _10393;
                    }
                    uint _3177 = _3176 + 1u;
                    uint _3175 = _3174 + 1u;
                    if ((_3177 >= _541) || (_3175 >= 4096u))
                    {
                        break;
                    }
                    else
                    {
                        _3174 = _3175;
                        _3176 = _3177;
                        _3178 = _3179;
                        _3180 = _3181;
                        _3182 = _3183;
                        _3184 = _3185;
                        _3186 = _3187;
                        _3188 = _3189;
                        _3190 = _3191;
                        _3192 = _3193;
                        _3194 = _3195;
                        _3196 = _3197;
                        _3198 = _3199;
                        _3200 = _3201;
                        continue;
                    }
                }
                uint _10290;
                uint _10296;
                uint _10301;
                uint _10306;
                uint _10311;
                uint _10316;
                uint _10321;
                uint _10326;
                uint _10331;
                uint _10336;
                uint _10341;
                uint _10346;
                uint _10351;
                uint _10356;
                uint _10358;
                uint _10360;
                uint _10362;
                uint _10364;
                uint _10366;
                uint _10368;
                uint _10370;
                uint _10372;
                uint _10374;
                uint _10376;
                uint _10378;
                uint _10380;
                bool _10570;
                if (_776)
                {
                    _10290 = _10291;
                    _10296 = _10291;
                    _10301 = _10291;
                    _10306 = _10291;
                    _10311 = _10291;
                    _10316 = _10291;
                    _10321 = _10291;
                    _10326 = _10291;
                    _10331 = _10291;
                    _10336 = _10291;
                    _10341 = _10291;
                    _10346 = _10291;
                    _10351 = _10291;
                    _10356 = _3193;
                    _10358 = _3191;
                    _10360 = _3189;
                    _10362 = _3187;
                    _10364 = _3179;
                    _10366 = _3181;
                    _10368 = _3183;
                    _10370 = _3185;
                    _10372 = _3193;
                    _10374 = _3195;
                    _10376 = _3197;
                    _10378 = _3199;
                    _10380 = _3201;
                    _10570 = true;
                }
                else
                {
                    _10290 = _3193;
                    _10296 = _3191;
                    _10301 = _3189;
                    _10306 = _3187;
                    _10311 = _3179;
                    _10316 = _3181;
                    _10321 = _3183;
                    _10326 = _3185;
                    _10331 = _3193;
                    _10336 = _3195;
                    _10341 = _3197;
                    _10346 = _3199;
                    _10351 = _3201;
                    _10356 = _10291;
                    _10358 = _10291;
                    _10360 = _10291;
                    _10362 = _10291;
                    _10364 = _10291;
                    _10366 = _10291;
                    _10368 = _10291;
                    _10370 = _10291;
                    _10372 = _10291;
                    _10374 = _10291;
                    _10376 = _10291;
                    _10378 = _10291;
                    _10380 = _10291;
                    _10570 = false;
                }
                _10293 = _10290;
                _10298 = _10296;
                _10303 = _10301;
                _10308 = _10306;
                _10313 = _10311;
                _10318 = _10316;
                _10323 = _10321;
                _10328 = _10326;
                _10333 = _10331;
                _10338 = _10336;
                _10343 = _10341;
                _10348 = _10346;
                _10353 = _10351;
                _3422 = _10356;
                _3423 = _10358;
                _3424 = _10360;
                _3425 = _10362;
                _3426 = _10364;
                _3427 = _10366;
                _3428 = _10368;
                _3429 = _10370;
                _3430 = _10372;
                _3431 = _10374;
                _3432 = _10376;
                _3433 = _10378;
                _3434 = _10380;
                _10052 = _10570;
            }
            uint _3647;
            uint _3648;
            uint _3649;
            uint _3650;
            uint _3651;
            uint _3652;
            uint _3653;
            uint _3654;
            uint _3655;
            uint _3656;
            uint _3657;
            uint _3658;
            uint _3659;
            if (_10052)
            {
                uint _3435 = _775 >> 2u;
                uint _3436 = _775 & 3u;
                uint _3437 = _3435 << 4u;
                uint _3438 = _3436 << 2u;
                uint _3448 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _3458 = 1u << ((_3078 & 31u) & 31u);
                uint _10295;
                uint _10300;
                uint _10305;
                uint _10310;
                uint _10315;
                uint _10320;
                uint _10325;
                uint _10330;
                uint _10335;
                uint _10340;
                uint _10345;
                uint _10350;
                uint _10355;
                if ((asuint(asfloat(heap_srv_raw(_3448).Load<uint>(shifted(_3448, (min((_527 + (((_3437 + 16u) | _3438) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _3458) == 0u)
                {
                    _10295 = _3422;
                    _10300 = _3423;
                    _10305 = _3424;
                    _10310 = _3425;
                    _10315 = _3426;
                    _10320 = _3427;
                    _10325 = _3428;
                    _10330 = _3429;
                    _10335 = _3430;
                    _10340 = _3431;
                    _10345 = _3432;
                    _10350 = _3433;
                    _10355 = _3434;
                }
                else
                {
                    float4 _3474 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).Load(int3(uint2(_3435 + ((_3078 << 2u) & 12u), _3078 >> 2u), 0u));
                    uint _3483 = asuint(_3474.w);
                    float _3489 = asfloat((_3436 == 3u) ? _3483 : ((_3436 == 2u) ? asuint(_3474.z) : ((_3436 == 1u) ? asuint(_3474.y) : asuint(_3474.x))));
                    uint _10294;
                    uint _10299;
                    uint _10304;
                    uint _10309;
                    uint _10314;
                    uint _10319;
                    uint _10324;
                    uint _10329;
                    uint _10334;
                    uint _10339;
                    uint _10344;
                    uint _10349;
                    uint _10354;
                    if (0.0f == _3489)
                    {
                        _10294 = _3422;
                        _10299 = _3423;
                        _10304 = _3424;
                        _10309 = _3425;
                        _10314 = _3426;
                        _10319 = _3427;
                        _10324 = _3428;
                        _10329 = _3429;
                        _10334 = _3483;
                        _10339 = _3431;
                        _10344 = _3432;
                        _10349 = _3433;
                        _10354 = _3434;
                    }
                    else
                    {
                        uint _3503 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _3548;
                        uint _3549;
                        uint _3550;
                        if ((asuint(asfloat(heap_srv_raw(_3503).Load<uint>(shifted(_3503, (min((_527 + (((_3437 + 64u) | _3438) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _3458) != 0u)
                        {
                            _3548 = _353;
                            _3549 = _352;
                            _3550 = _351;
                        }
                        else
                        {
                            uint _3520 = _527 + 1240u;
                            uint _3526 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            _3548 = asuint(asfloat(heap_srv_raw(_3526).Load<uint>(shifted(_3526, (min((_3520 + 8u), 2147483584u) >> 2u) * 4 + 0))));
                            _3549 = asuint(asfloat(heap_srv_raw(_3526).Load<uint>(shifted(_3526, (min((_3520 + 4u), 2147483584u) >> 2u) * 4 + 0))));
                            _3550 = asuint(asfloat(heap_srv_raw(_3526).Load<uint>(shifted(_3526, (min(_3520, 2147483584u) >> 2u) * 4 + 0))));
                        }
                        uint _3551 = _775 + 1u;
                        float4 _3562 = heap_tex2d(min(asuint(asfloat(_35.Load<uint>((_535 >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_55, float2(_434, _3489), 0.0f);
                        float _3564 = _3562.x;
                        float _3565 = _3562.y;
                        float _3566 = _3562.z;
                        float _3567 = _3562.w;
                        bool _3570 = (asuint(asfloat(heap_srv_raw(_3503).Load<uint>(shifted(_3503, (min((_527 + (((_3437 + 112u) | _3438) + 1240u)), 2147483584u) >> 2u) * 4 + 0)))) & _3458) != 0u;
                        uint _3571 = _3551 >> 2u;
                        float _3581 = float(((((_3571 == 2u) ? _3548 : ((_3571 == 1u) ? _3549 : _3550)) >> (((_3551 << 3u) & 24u) & 31u)) & 255u) & 255u);
                        precise float _3582 = 0.0039215688593685626983642578125f * _3581;
                        uint _3586 = asuint(clamp((_3581 == 0.0f) ? 0.0f : _3582, 0.0f, 1.0f));
                        float _3589 = asfloat(_3422);
                        precise float _3590 = _3564 - _3589;
                        float _3591 = asfloat(_3423);
                        precise float _3592 = _3565 - _3591;
                        float _3593 = asfloat(_3424);
                        precise float _3594 = _3566 - _3593;
                        float _3595 = asfloat(_3425);
                        precise float _3596 = _3567 - _3595;
                        precise float _3597 = (-1.0f) + _3564;
                        precise float _3599 = (-1.0f) + _3565;
                        precise float _3601 = (-1.0f) + _3566;
                        precise float _3603 = (-1.0f) + _3567;
                        float _3604 = asfloat(_3570 ? 0u : _3586);
                        float _3611 = asfloat(_3570 ? _3586 : 0u);
                        float _3612 = mad(_3597, _3611, 1.0f);
                        float _3613 = mad(_3599, _3611, 1.0f);
                        float _3614 = mad(_3601, _3611, 1.0f);
                        float _3616 = mad(_3603, _3611, 1.0f);
                        float _3619 = asfloat(_3429);
                        precise float _3620 = _3612 * _3619;
                        float _3626 = asfloat(_3428);
                        precise float _3627 = _3613 * _3626;
                        float _3633 = asfloat(_3427);
                        precise float _3634 = _3614 * _3633;
                        float _3640 = asfloat(_3426);
                        precise float _3641 = _3616 * _3640;
                        _10294 = asuint(mad(_3590, _3604, _3589));
                        _10299 = asuint(mad(_3592, _3604, _3591));
                        _10304 = asuint(mad(_3594, _3604, _3593));
                        _10309 = asuint(mad(_3596, _3604, _3595));
                        _10314 = asuint(((_3616 == 0.0f) || (_3640 == 0.0f)) ? 0.0f : _3641);
                        _10319 = asuint(((_3614 == 0.0f) || (_3633 == 0.0f)) ? 0.0f : _3634);
                        _10324 = asuint(((_3613 == 0.0f) || (_3626 == 0.0f)) ? 0.0f : _3627);
                        _10329 = asuint(((_3612 == 0.0f) || (_3619 == 0.0f)) ? 0.0f : _3620);
                        _10334 = asuint(_3614);
                        _10339 = asuint(_3597);
                        _10344 = asuint(_3599);
                        _10349 = asuint(_3601);
                        _10354 = _3434;
                    }
                    _10295 = _10294;
                    _10300 = _10299;
                    _10305 = _10304;
                    _10310 = _10309;
                    _10315 = _10314;
                    _10320 = _10319;
                    _10325 = _10324;
                    _10330 = _10329;
                    _10335 = _10334;
                    _10340 = _10339;
                    _10345 = _10344;
                    _10350 = _10349;
                    _10355 = _10354;
                }
                _3647 = _10295;
                _3648 = _10300;
                _3649 = _10305;
                _3650 = _10310;
                _3651 = _10315;
                _3652 = _10320;
                _3653 = _10325;
                _3654 = _10330;
                _3655 = _10335;
                _3656 = _10340;
                _3657 = _10345;
                _3658 = _10350;
                _3659 = _10355;
            }
            else
            {
                _3647 = _10293;
                _3648 = _10298;
                _3649 = _10303;
                _3650 = _10308;
                _3651 = _10313;
                _3652 = _10318;
                _3653 = _10323;
                _3654 = _10328;
                _3655 = _10333;
                _3656 = _10338;
                _3657 = _10343;
                _3658 = _10348;
                _3659 = _10353;
            }
            uint _3667 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
            uint _3674 = asuint(asfloat(heap_srv_raw(_3667).Load<uint>(shifted(_3667, (min((_527 + 600u), 2147483584u) >> 2u) * 4 + 0))));
            precise float _3675 = (((_2492 == 0.0f) || (_2493 == 0.0f)) ? 0.0f : _2494) - _2009;
            precise float _3676 = (((_2485 == 0.0f) || (_2486 == 0.0f)) ? 0.0f : _2487) - _2002;
            uint _3677 = 1902837013u + _995;
            float _3679 = asfloat(_3057);
            float _3680 = asfloat(_3064);
            precise float _3681 = _3679 * _3680;
            precise float _3686 = (((_3679 == 0.0f) || (_3680 == 0.0f)) ? 0.0f : _3681) * 0.5f;
            float _3688 = asfloat(_3058);
            float _3689 = asfloat(_3063);
            precise float _3690 = _3688 * _3689;
            precise float _3695 = (((_3688 == 0.0f) || (_3689 == 0.0f)) ? 0.0f : _3690) * 0.5f;
            float _3696 = asfloat(_3059);
            float _3697 = asfloat(_3062);
            precise float _3698 = _3696 * _3697;
            precise float _3703 = (((_3696 == 0.0f) || (_3697 == 0.0f)) ? 0.0f : _3698) * 0.5f;
            uint _3707 = (12616645u * ((_3677 << 8u) >> 8u)) + 1140070673u;
            uint _3712 = (_3707 >> 12u) ^ _3707;
            uint _3718 = (12616645u * ((_3712 << 8u) >> 8u)) + ((_3677 >> 12u) ^ _3677);
            uint _3720 = _527 + 620u;
            uint _3725 = (12616645u * ((_3718 << 8u) >> 8u)) + _3712;
            float _3734 = asfloat(heap_srv_raw(_3667).Load<uint>(shifted(_3667, (min(_3720, 2147483584u) >> 2u) * 4 + 0)));
            float _3740 = asfloat(heap_srv_raw(_3667).Load<uint>(shifted(_3667, (min((_3720 + 4u), 2147483584u) >> 2u) * 4 + 0)));
            float _3748 = asfloat(heap_srv_raw(_3667).Load<uint>(shifted(_3667, (min((_527 + 612u), 2147483584u) >> 2u) * 4 + 0)));
            float _3750 = float((16777215u & _3718) ^ (_3718 >> 12u));
            float _3751 = float((16777215u & _3725) ^ (_3725 >> 12u));
            precise float _3752 = 5.9604644775390625e-08f * _3750;
            float _3754 = (_3750 == 0.0f) ? 0.0f : _3752;
            precise float _3756 = 5.9604644775390625e-08f * _3751;
            float _3760 = mad(_3754, _3676, _2002);
            precise float _3762 = _3748 * _3734;
            bool _3763 = _3748 == 0.0f;
            float _3766 = (_3763 || (_3734 == 0.0f)) ? 0.0f : _3762;
            float _3770 = mad(asfloat(((1u & (_3674 >> 7u)) == 1u) ? asuint(_3754) : asuint((_3751 == 0.0f) ? 0.0f : _3756)), _3675, _2009);
            precise float _3771 = _3748 * _3740;
            float _3774 = (_3763 || (_3740 == 0.0f)) ? 0.0f : _3771;
            precise float _3775 = _3766 * _3760;
            float _3779 = ((_3766 == 0.0f) || (_3760 == 0.0f)) ? 0.0f : _3775;
            float _3780 = asfloat(_3060);
            float _3781 = asfloat(_3061);
            precise float _3782 = _3780 * _3781;
            precise float _3787 = (((_3780 == 0.0f) || (_3781 == 0.0f)) ? 0.0f : _3782) * 0.5f;
            precise float _3788 = _3774 * _3770;
            float _3792 = ((_3774 == 0.0f) || (_3770 == 0.0f)) ? 0.0f : _3788;
            precise float _3793 = _3703 * _3779;
            bool _3795 = _3779 == 0.0f;
            float _3797 = ((_3703 == 0.0f) || _3795) ? 0.0f : _3793;
            precise float _3799 = _3787 * _3779;
            float _3802 = ((_3787 == 0.0f) || _3795) ? 0.0f : _3799;
            precise float _3804 = _3686 * _3792;
            bool _3806 = _3792 == 0.0f;
            float _3808 = ((_3686 == 0.0f) || _3806) ? 0.0f : _3804;
            precise float _3810 = _3695 * _3792;
            float _3813 = ((_3695 == 0.0f) || _3806) ? 0.0f : _3810;
            uint _3868;
            uint _3869;
            uint _3870;
            uint _3871;
            if ((_3674 & 4u) != 0u)
            {
                _3868 = asuint(_3797);
                _3869 = asuint(_3802);
                _3870 = asuint(_3808);
                _3871 = asuint(_3813);
            }
            else
            {
                float _3815 = asfloat(_3647);
                precise float _3816 = _3815 * _1467;
                bool _3818 = _1467 == 0.0f;
                float _3820 = ((_3815 == 0.0f) || _3818) ? 0.0f : _3816;
                float _3821 = asfloat(_3648);
                precise float _3822 = _3821 * _1467;
                float _3825 = ((_3821 == 0.0f) || _3818) ? 0.0f : _3822;
                float _3826 = asfloat(_3649);
                precise float _3827 = _3826 * _1467;
                float _3830 = ((_3826 == 0.0f) || _3818) ? 0.0f : _3827;
                float _3831 = asfloat(_3650);
                precise float _3832 = _3831 * _1467;
                float _3835 = ((_3831 == 0.0f) || _3818) ? 0.0f : _3832;
                float _3836 = asfloat(_3654);
                precise float _3837 = _3820 * _3836;
                float _3842 = asfloat(_3653);
                precise float _3843 = _3825 * _3842;
                float _3848 = asfloat(_3652);
                precise float _3849 = _3830 * _3848;
                float _3854 = asfloat(_3651);
                precise float _3855 = _3835 * _3854;
                _3868 = asuint(mad(_3748, ((_3830 == 0.0f) || (_3848 == 0.0f)) ? 0.0f : _3849, _3797));
                _3869 = asuint(mad(_3748, ((_3835 == 0.0f) || (_3854 == 0.0f)) ? 0.0f : _3855, _3802));
                _3870 = asuint(mad(_3748, ((_3820 == 0.0f) || (_3836 == 0.0f)) ? 0.0f : _3837, _3808));
                _3871 = asuint(mad(_3748, ((_3825 == 0.0f) || (_3842 == 0.0f)) ? 0.0f : _3843, _3813));
            }
            uint _3878 = min(asuint(asfloat(_35.Load<uint>((min((((_98 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
            uint _3881 = min((_348 * 12u), 2147483584u) >> 2u;
            float3 _3891 = asfloat(uint3(heap_srv_raw(_3878).Load<uint>(shifted(_3878, _3881 * 4 + 0)), heap_srv_raw(_3878).Load<uint>(shifted(_3878, (_3881 + 1u) * 4 + 0)), heap_srv_raw(_3878).Load<uint>(shifted(_3878, (_3881 + 2u) * 4 + 0))));
            float _3892 = _3891.x;
            float _3893 = _3891.y;
            float _3894 = _3891.z;
            uint _3899 = min((((_132 + 1152u) >> 5u) << 2u), 2147483584u);
            uint4 _3915 = asuint(table_cbv(asuint(asfloat(_35.Load<uint>((min((((_98 + 384u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), 13u));
            uint _3919 = _3915.w;
            float _3930 = asfloat(_370);
            precise float _3931 = _3930 - _3893;
            precise float _3932 = 0.03125f * _3892;
            precise float _3936 = 0.03125f * _3893;
            float _3939 = asfloat(_369);
            precise float _3940 = _3939 - _3892;
            precise float _3942 = _3892 - asfloat(_3915.x);
            precise float _3943 = _3931 * _3931;
            bool _3944 = _3931 == 0.0f;
            float _3946 = trunc((_3892 == 0.0f) ? 0.0f : _3932);
            float _3947 = trunc((_3893 == 0.0f) ? 0.0f : _3936);
            precise float _3949 = _3893 - asfloat(_3915.y);
            float _3950 = asfloat(_371);
            precise float _3951 = _3950 - _3894;
            precise float _3953 = _3946 - float(int(uint(int((_3919 & 65535u) << 16u) >> int(16u))));
            precise float _3956 = _3947 - float(int(uint(int((uint(int(_3919) >> int(16u)) & 65535u) << 16u) >> int(16u))));
            float _3958 = mad(_3951, _3951, mad(_3940, _3940, _3944 ? 0.0f : _3943));
            precise float _3960 = _3894 - asfloat(_3915.z);
            uint _3961 = asuint(_3960);
            float _3962 = mad(32.0f, _3953, mad(-32.0f, _3946, _3942));
            uint _3964 = asuint(_3962);
            float _3965 = mad(32.0f, _3956, mad(-32.0f, _3947, _3949));
            uint _3966 = asuint(_3965);
            float _3967 = rsqrt(_3958);
            uint _3969 = (_3961 >> 23u) & 255u;
            bool _3973 = _3969 == 255u;
            bool _3974 = (_3961 & 8388607u) == 0u;
            uint _3979 = _3973 ? 9u : ((_3969 == 0u) ? (_3974 ? 6u : 7u) : 8u);
            uint _3986 = ((!_3974) && _3973) ? uint((_3961 & 4194304u) != 0u) : (((_3961 >> 31u) != 0u) ? (11u - _3979) : _3979);
            uint _3991 = (_3964 >> 23u) & 255u;
            bool _3995 = _3991 == 255u;
            bool _3996 = (_3964 & 8388607u) == 0u;
            uint _4001 = _3995 ? 9u : ((_3991 == 0u) ? (_3996 ? 6u : 7u) : 8u);
            uint _4008 = ((!_3996) && _3995) ? uint((_3964 & 4194304u) != 0u) : (((_3964 >> 31u) != 0u) ? (11u - _4001) : _4001);
            uint _4013 = (_3966 >> 23u) & 255u;
            bool _4017 = _4013 == 255u;
            bool _4018 = (_3966 & 8388607u) == 0u;
            uint _4023 = _4017 ? 9u : ((_4013 == 0u) ? (_4018 ? 6u : 7u) : 8u);
            uint _4030 = ((!_4018) && _4017) ? uint((_3966 & 4194304u) != 0u) : (((_3966 >> 31u) != 0u) ? (11u - _4023) : _4023);
            precise float _4034 = _3967 * _3940;
            bool _4035 = _3967 == 0.0f;
            float _4038 = (_4035 || (_3940 == 0.0f)) ? 0.0f : _4034;
            uint _4039 = asuint(_4038);
            precise float _4040 = _3967 * _3931;
            float _4042 = (_4035 || _3944) ? 0.0f : _4040;
            uint _4043 = asuint(_4042);
            precise float _4044 = _3967 * _3951;
            float _4047 = (_4035 || (_3951 == 0.0f)) ? 0.0f : _4044;
            uint _4048 = asuint(_4047);
            uint _7472;
            uint _7473;
            uint _7474;
            uint _7475;
            uint _7476;
            uint _7477;
            uint _7478;
            uint _7479;
            if ((((3u >> _3986) & 1u) != 0u) || ((((3u >> _4008) & 1u) != 0u) || (((3u >> _4030) & 1u) != 0u)))
            {
                _7472 = 0u;
                _7473 = 3212836864u;
                _7474 = 0u;
                _7475 = 4294967295u;
                _7476 = 4294967295u;
                _7477 = 4294967295u;
                _7478 = 4294967295u;
                _7479 = 4294967295u;
            }
            else
            {
                uint _10173;
                uint _10178;
                uint _10183;
                uint _10188;
                uint _10193;
                uint _10198;
                uint _10203;
                uint _10208;
                if ((((516u >> _4030) & 1u) != 0u) || ((((516u >> _4008) & 1u) != 0u) || (((516u >> _3986) & 1u) != 0u)))
                {
                    _10173 = 0u;
                    _10178 = 3212836864u;
                    _10183 = 0u;
                    _10188 = 4294967295u;
                    _10193 = 4294967295u;
                    _10198 = 4294967295u;
                    _10203 = 4294967295u;
                    _10208 = 4294967295u;
                }
                else
                {
                    uint _4064 = (_4043 >> 23u) & 255u;
                    bool _4068 = _4064 == 255u;
                    bool _4069 = (_4043 & 8388607u) == 0u;
                    uint _4074 = _4068 ? 9u : ((_4064 == 0u) ? (_4069 ? 6u : 7u) : 8u);
                    uint _4081 = ((!_4069) && _4068) ? uint((_4043 & 4194304u) != 0u) : (((_4043 >> 31u) != 0u) ? (11u - _4074) : _4074);
                    uint _4086 = (_4039 >> 23u) & 255u;
                    bool _4090 = _4086 == 255u;
                    bool _4091 = (_4039 & 8388607u) == 0u;
                    uint _4096 = _4090 ? 9u : ((_4086 == 0u) ? (_4091 ? 6u : 7u) : 8u);
                    uint _4103 = ((!_4091) && _4090) ? uint((_4039 & 4194304u) != 0u) : (((_4039 >> 31u) != 0u) ? (11u - _4096) : _4096);
                    uint _4108 = (_4048 >> 23u) & 255u;
                    bool _4112 = _4108 == 255u;
                    bool _4113 = (_4048 & 8388607u) == 0u;
                    uint _4118 = _4112 ? 9u : ((_4108 == 0u) ? (_4113 ? 6u : 7u) : 8u);
                    uint _4125 = ((!_4113) && _4112) ? uint((_4048 & 4194304u) != 0u) : (((_4048 >> 31u) != 0u) ? (11u - _4118) : _4118);
                    uint _10172;
                    uint _10177;
                    uint _10182;
                    uint _10187;
                    uint _10192;
                    uint _10197;
                    uint _10202;
                    uint _10207;
                    if ((((3u >> _4081) & 1u) != 0u) || ((((3u >> _4103) & 1u) != 0u) || (((3u >> _4125) & 1u) != 0u)))
                    {
                        _10172 = 0u;
                        _10177 = 3212836864u;
                        _10182 = 0u;
                        _10187 = 4294967295u;
                        _10192 = 4294967295u;
                        _10197 = 4294967295u;
                        _10202 = 4294967295u;
                        _10207 = 4294967295u;
                    }
                    else
                    {
                        uint _10171;
                        uint _10176;
                        uint _10181;
                        uint _10186;
                        uint _10191;
                        uint _10196;
                        uint _10201;
                        uint _10206;
                        if ((((516u >> _4081) & 1u) != 0u) || ((((516u >> _4103) & 1u) != 0u) || (((516u >> _4125) & 1u) != 0u)))
                        {
                            _10171 = 0u;
                            _10176 = 3212836864u;
                            _10181 = 0u;
                            _10186 = 4294967295u;
                            _10191 = 4294967295u;
                            _10196 = 4294967295u;
                            _10201 = 4294967295u;
                            _10206 = 4294967295u;
                        }
                        else
                        {
                            uint _4151 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            uint _4158 = asuint(asfloat(heap_srv_raw(_4151).Load<uint>(shifted(_4151, (min((_527 + 900u), 2147483584u) >> 2u) * 4 + 0))));
                            float _4165 = asfloat(heap_srv_raw(_4151).Load<uint>(shifted(_4151, (min((_527 + 876u), 2147483584u) >> 2u) * 4 + 0)));
                            // Console 0x2264-0x23B8, the walk's setup (title code, kept): the instance mask s41 = (cb +0x384
                            // bit 0 ? 0x40 : 0) | (bits 1-3 ? 0x80 : 0) (_4196) and t max = |end - start| + max(cb +0x370,
                            // cb +0x36C * the margin) (_4294; 10000 when that is not >= 0). Gone with the walk: the root load
                            // (header +48 of the structure view at table root parameter 1 +0x60, console 0x233C), the view's
                            // address words, the walk's group-shared stack and its bottom (0x2298-0x22C8, 0x2364).
                            uint _4187 = (_4158 << 6u) & 64u;
                            float _4192 = asfloat(heap_srv_raw(_4151).Load<uint>(shifted(_4151, (min((_527 + 880u), 2147483584u) >> 2u) * 4 + 0)));
                            uint _4193 = asuint(_4192);
                            uint _4196 = ((_4158 & 14u) != 0u) ? (_4187 | 128u) : _4187;
                            float _4260 = (((_3870 | _3871) & 2147483647u) == 0u) ? asfloat(_3870 & _3871) : max(asfloat(_3870), asfloat(_3871));
                            float _4269 = (((_3868 | _3869) & 2147483647u) == 0u) ? asfloat(_3868 & _3869) : max(asfloat(_3868), asfloat(_3869));
                            precise float _4270 = _4260 * _4260;
                            float _4277 = sqrt(mad(_4269, _4269, (_4260 == 0.0f) ? 0.0f : _4270));
                            precise float _4278 = _4165 * _4277;
                            float _4282 = ((_4165 == 0.0f) || (_4277 == 0.0f)) ? 0.0f : _4278;
                            uint _4283 = asuint(_4282);
                            precise float _4291 = sqrt(_3958) + ((((_4193 | _4283) & 2147483647u) == 0u) ? asfloat(_4193 & _4283) : max(_4192, _4282));
                            uint _4294 = (0.0f <= _4291) ? asuint(_4291) : 1176256512u;
                            uint _10170;
                            uint _10175;
                            uint _10180;
                            uint _10185;
                            uint _10190;
                            uint _10195;
                            uint _10200;
                            uint _10205;
                            // The walk (console E 0x23C8, head 0x23C0 by the back edge 0x320C only; X 0x3210) as a host ray
                            // query of structure view 0 (t248: table root parameter 1 +0x60, scene.views). The ray as the node
                            // test at 0x2630 takes it at E: origin _3964 _3966 _3961 (v46 v48 v51 = v37 v38 v41: the start point
                            // moved by the cell origin), direction _4039 _4043 _4048 (v45 v47 v49 = v31 v33 v32, the unit vector
                            // from the start point to the record's position), t max _4294 (v42), t min 0 (the triangle test
                            // 0x2984-0x29A8 takes 0 <= t < t max). Flags 0: a closest-hit search (a commit, opaque or the body's,
                            // shortens t max and the walk goes on, 0x30C4); no culling (the cull multiplier is the constant 0,
                            // 0x28F0); the opaque test is live (0x29D0-0x29DC: triangle +48 bit 0 or the instance's force bits,
                            // as D3D12 decides opacity), so the body runs on CANDIDATE_NON_OPAQUE_TRIANGLE. Instance mask _4196
                            // (instance +48 & s41 << 24, 0x2770).
                            // Outputs at X: _4313 (v43, the committed triangle pointer) and _4315 (v44, the
                            // committed instance pointer) committed ? 1 : 0; _4311 (v42) the committed t, else t max; _4307 and
                            // _4309 (v39, v40: I/den, J/den) the committed barycentrics, else 0 as at E; _4662 (v57, the
                            // iteration cap's flag) all ones where the Proceed loop stopped at the title's cap, else 0.
                            // The committed hit's fields the code after X reads are kept beside them (rq_*).
                            uint _4307 = 0u;
                            uint _4309 = 0u;
                            uint _4311 = _4294;
                            uint _4313 = 0u;
                            uint _4315 = 0u;
                            uint _4662 = 0u;
                            uint rq_contribution = 0u;
                            uint rq_geometry = 0u;
                            uint rq_instance_index = 0u;
                            uint rq_primitive = 0u;
                            uint rq_count = 0u;
                            {
                                float3 rq_origin = float3(asfloat(_3964), asfloat(_3966), asfloat(_3961));
                                float3 rq_direction = float3(asfloat(_4039), asfloat(_4043), asfloat(_4048));
                                float rq_tmax = asfloat(_4294);
                                if ((0.0f <= rq_tmax) && !any(isnan(rq_origin)) && !any(isnan(rq_direction)))
                                {
                                    RayDesc rq_ray = { rq_origin, 0.0f, rq_direction, rq_tmax };
                                    RayQuery<RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> rq;
                                    rq.TraceRayInline(scene, RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, _4196, rq_ray);
                                    while (rq.Proceed())
                                    {
                                        // The title's stop (console 0x2584-0x258c, 0x25ac): the count past 0xfffe ends
                                        // the walk with the cap flag all ones, which the code after X takes as a hit
                                        // (0x3244, 0x3260).
                                        rq_count = rq_count + 1u;
                                        if (rq_count > 65534u)
                                        {
                                            rq.Abort();
                                            _4662 = 4294967295u;
                                            break;
                                        }
                                        if ((rq.CandidateType() == CANDIDATE_NON_OPAQUE_TRIANGLE)
                                            && candidate_decision(rq.CandidateInstanceContributionToHitGroupIndex(), rq.CandidateGeometryIndex(),
                                                rq.CandidatePrimitiveIndex(), rq.CandidateTriangleBarycentrics().x, rq.CandidateTriangleBarycentrics().y, _3899))
                                        {
                                            rq.CommitNonOpaqueTriangleHit();
                                        }
                                    }
                                    if (rq.CommittedStatus() == COMMITTED_TRIANGLE_HIT)
                                    {
                                        _4313 = 1u;
                                        _4315 = 1u;
                                        _4311 = asuint(rq.CommittedRayT());
                                        _4307 = asuint(rq.CommittedTriangleBarycentrics().x);
                                        _4309 = asuint(rq.CommittedTriangleBarycentrics().y);
                                        rq_contribution = rq.CommittedInstanceContributionToHitGroupIndex();
                                        rq_geometry = rq.CommittedGeometryIndex();
                                        rq_instance_index = rq.CommittedInstanceIndex();
                                        rq_primitive = rq.CommittedPrimitiveIndex();
                                    }
                                }
                            }
                            {
                                bool _7038 = 0u != _4313;
                                bool _7041 = 4294967295u == _4662;
                                bool _7043 = 0u != (_7038 ? ((4u > (4u & _4313)) ? 1u : 2u) : 0u);
                                if (_7041 ? false : (!_7043))
                                {
                                    _10170 = 0u;
                                    _10175 = 3212836864u;
                                    _10180 = 0u;
                                    _10185 = 4294967295u;
                                    _10190 = 4294967295u;
                                    _10195 = 4294967295u;
                                    _10200 = 4294967295u;
                                    _10205 = 4294967295u;
                                }
                                else
                                {
                                    // Console 0x326C-0x3384: instance +52 & 0xFFFFFF (contribution) and triangle +48 >> 8 (geometry
                                    // index; instance +60, the bottom level's base, only as its address) of the committed hit, from the
                                    // query.
                                    bool _7060 = 0u != _4315;
                                    uint _7096 = rq_contribution;
                                    bool _7101 = _7038 ? (!_7060) : true;
                                    bool _7103 = _7041 ? _7101 : (_7043 ? _7101 : true);
                                    uint _7199 = _7103 ? 0u : rq_geometry;
                                    uint _7200 = _7199 + (16777215u & asuint(asfloat(_7096)));
                                    bool _7206 = _7038 ? (_7060 ? _7041 : true) : true;
                                    uint _7305;
                                    if (_7041 ? _7206 : (_7043 ? _7206 : true))
                                    {
                                        _7305 = (_7041 ? _7041 : (_7043 && _7041)) ? 1023u : 0u;
                                    }
                                    else
                                    {
                                        _7305 = rq_geometry;
                                    }
                                    uint _7306 = 7u & _4313;
                                    uint _10169;
                                    uint _10174;
                                    uint _10179;
                                    uint _10184;
                                    uint _10189;
                                    uint _10194;
                                    uint _10204;
                                    if (_7041 ? _7041 : (_7043 ? _7041 : true))
                                    {
                                        _10169 = _4309;
                                        _10174 = 3212836864u;
                                        _10179 = _4307;
                                        _10184 = _7200;
                                        _10189 = _7305;
                                        _10194 = 4294967295u;
                                        _10204 = 4294967295u;
                                    }
                                    else
                                    {
                                        // Console 0x33AC-0x3434: instance +112 & 0xFFFF (instance index) and triangle +52 / +56 by the
                                        // pointer's kind (primitive index), from the query.
                                        uint _7351 = rq_instance_index;
                                        uint _7467 = _7103 ? 4294967295u : rq_primitive;
                                        _10169 = _4309;
                                        _10174 = _4311;
                                        _10179 = _4307;
                                        _10184 = _7200;
                                        _10189 = _7305;
                                        _10194 = 65535u & asuint(asfloat(_7351));
                                        _10204 = _7467;
                                    }
                                    _10170 = _10169;
                                    _10175 = _10174;
                                    _10180 = _10179;
                                    _10185 = _10184;
                                    _10190 = _10189;
                                    _10195 = _10194;
                                    _10200 = 0u;
                                    _10205 = _10204;
                                }
                            }
                            _10171 = _10170;
                            _10176 = _10175;
                            _10181 = _10180;
                            _10186 = _10185;
                            _10191 = _10190;
                            _10196 = _10195;
                            _10201 = _10200;
                            _10206 = _10205;
                        }
                        _10172 = _10171;
                        _10177 = _10176;
                        _10182 = _10181;
                        _10187 = _10186;
                        _10192 = _10191;
                        _10197 = _10196;
                        _10202 = _10201;
                        _10207 = _10206;
                    }
                    _10173 = _10172;
                    _10178 = _10177;
                    _10183 = _10182;
                    _10188 = _10187;
                    _10193 = _10192;
                    _10198 = _10197;
                    _10203 = _10202;
                    _10208 = _10207;
                }
                _7472 = _10173;
                _7473 = _10178;
                _7474 = _10183;
                _7475 = _10188;
                _7476 = _10193;
                _7477 = _10198;
                _7478 = _10203;
                _7479 = _10208;
            }
            uint _10059;
            uint _10062;
            uint _10065;
            uint _10068;
            uint _10071;
            uint _10074;
            uint _10077;
            uint _10080;
            uint _10083;
            if ((1023u == _7476) || (4294967295u == _7478))
            {
                _10059 = _351;
                _10062 = _359;
                _10065 = _360;
                _10068 = _361;
                _10071 = _362;
                _10074 = _369;
                _10077 = _370;
                _10080 = _371;
                _10083 = 0u;
            }
            else
            {
                uint _7484 = (16383u & _7475) * 116u;
                uint _7491 = min(asuint(asfloat(_35.Load<uint>((_3899 >> 2u) * 4 + 0))), NULL_SLOT);
                uint _10058;
                uint _10061;
                uint _10064;
                uint _10067;
                uint _10070;
                uint _10073;
                uint _10076;
                uint _10079;
                uint _10082;
                if (0u == (272u & asuint(asfloat(heap_srv_raw(_7491).Load<uint>(shifted(_7491, (min((_7484 + 4u), 2147483584u) >> 2u) * 4 + 0))))))
                {
                    uint _7508 = min(asuint(asfloat(_35.Load<uint>((_3899 >> 2u) * 4 + 0))), NULL_SLOT);
                    uint _7526 = min(asuint(asfloat(_35.Load<uint>((min((((_132 + 1760u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                    uint _10057;
                    uint _10060;
                    uint _10063;
                    uint _10066;
                    uint _10069;
                    uint _10072;
                    uint _10075;
                    uint _10078;
                    uint _10081;
                    if (asuint(asfloat(heap_srv_raw(_7526).Load<uint>(shifted(_7526, (min(1808u, 2147483584u) >> 2u) * 4 + 0)))) == asuint(asfloat(heap_srv_raw(_7508).Load<uint>(shifted(_7508, (min((_7484 + 8u), 2147483584u) >> 2u) * 4 + 0)))))
                    {
                        uint _7545 = min(asuint(asfloat(_35.Load<uint>((min((((_98 + 128u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _7553 = min(asuint(asfloat(_35.Load<uint>((_3899 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _7570 = min((_7484 + 36u), 2147483584u) >> 2u;
                        float2 _7577 = asfloat(uint2(heap_srv_raw(_7553).Load<uint>(shifted(_7553, _7570 * 4 + 0)), heap_srv_raw(_7553).Load<uint>(shifted(_7553, (_7570 + 1u) * 4 + 0))));
                        uint _7579 = asuint(_7577.x);
                        uint _7581 = asuint(_7577.y);
                        uint _7585 = min((_7484 + 44u), 2147483584u) >> 2u;
                        float2 _7592 = asfloat(uint2(heap_srv_raw(_7553).Load<uint>(shifted(_7553, _7585 * 4 + 0)), heap_srv_raw(_7553).Load<uint>(shifted(_7553, (_7585 + 1u) * 4 + 0))));
                        uint _7594 = asuint(_7592.x);
                        uint _7596 = asuint(_7592.y);
                        float _7597 = asfloat(_7474);
                        precise float _7598 = 1.0f - _7597;
                        uint _7599 = (32767u & _7477) * 64u;
                        uint _7602 = min(_7599, 2147483584u) >> 2u;
                        float3 _7612 = asfloat(uint3(heap_srv_raw(_7545).Load<uint>(shifted(_7545, _7602 * 4 + 0)), heap_srv_raw(_7545).Load<uint>(shifted(_7545, (_7602 + 1u) * 4 + 0)), heap_srv_raw(_7545).Load<uint>(shifted(_7545, (_7602 + 2u) * 4 + 0))));
                        float _7613 = _7612.x;
                        uint _7618 = min((_7599 + 16u), 2147483584u) >> 2u;
                        float3 _7628 = asfloat(uint3(heap_srv_raw(_7545).Load<uint>(shifted(_7545, _7618 * 4 + 0)), heap_srv_raw(_7545).Load<uint>(shifted(_7545, (_7618 + 1u) * 4 + 0)), heap_srv_raw(_7545).Load<uint>(shifted(_7545, (_7618 + 2u) * 4 + 0))));
                        float _7629 = _7628.x;
                        uint _7634 = min((_7599 + 32u), 2147483584u) >> 2u;
                        float3 _7644 = asfloat(uint3(heap_srv_raw(_7545).Load<uint>(shifted(_7545, _7634 * 4 + 0)), heap_srv_raw(_7545).Load<uint>(shifted(_7545, (_7634 + 1u) * 4 + 0)), heap_srv_raw(_7545).Load<uint>(shifted(_7545, (_7634 + 2u) * 4 + 0))));
                        float _7645 = _7644.x;
                        uint _7661 = asuint(asfloat(heap_srv_raw(_7553).Load<uint>(shifted(_7553, (min((_7484 + 20u), 2147483584u) >> 2u) * 4 + 0))));
                        uint _7665 = min((_7484 + 28u), 2147483584u) >> 2u;
                        float2 _7672 = asfloat(uint2(heap_srv_raw(_7553).Load<uint>(shifted(_7553, _7665 * 4 + 0)), heap_srv_raw(_7553).Load<uint>(shifted(_7553, (_7665 + 1u) * 4 + 0))));
                        uint _7674 = asuint(_7672.x);
                        uint _7676 = asuint(_7672.y);
                        float _7678 = asfloat(_7472);
                        precise float _7679 = _7598 - _7678;
                        uint _7682 = min(min(((asuint(asfloat(heap_srv_raw(_7553).Load<uint>(shifted(_7553, (min((_7484 + 12u), 2147483584u) >> 2u) * 4 + 0)))) << 5u) >> 5u), TITLE_LIMIT), NULL_SLOT);
                        uint _7685 = min(0u, 2147483584u) >> 2u;
                        float2 _7692 = asfloat(uint2(heap_srv_raw_nu(_7682).Load<uint>(shifted(_7682, _7685 * 4 + 0)), heap_srv_raw_nu(_7682).Load<uint>(shifted(_7682, (_7685 + 1u) * 4 + 0))));
                        uint _7699 = ((asuint(_7692.x) << 4u) & 2097136u) | 12u;
                        uint _7707 = asuint(asfloat(heap_srv_raw_nu(_7682).Load<uint>(shifted(_7682, (min(((_7479 << 2u) + _7699), 2147483584u) >> 2u) * 4 + 0))));
                        uint _7712 = min((12u + (32752u & (_7707 >> 17u))), 2147483584u) >> 2u;
                        float2 _7719 = asfloat(uint2(heap_srv_raw_nu(_7682).Load<uint>(shifted(_7682, _7712 * 4 + 0)), heap_srv_raw_nu(_7682).Load<uint>(shifted(_7682, (_7712 + 1u) * 4 + 0))));
                        uint _7732 = (_7699 + (asuint(_7692.y) << 2u)) + ((((asuint(_7719.x) << 2u) & 65536u) | (65535u & asuint(_7719.y))) << 1u);
                        uint _7734 = _7732 + (254u & (_7707 << 1u));
                        uint _7741 = asuint(asfloat(heap_srv_raw_nu(_7682).Load<uint>(shifted(_7682, (min((2147483644u & _7734), 2147483584u) >> 2u) * 4 + 0))));
                        uint _7748 = _7732 + (254u & (_7707 >> 6u));
                        uint _7751 = (1u == (1u & (_7734 >> 1u))) ? (_7741 >> 16u) : (65535u & _7741);
                        uint _7757 = asuint(asfloat(heap_srv_raw_nu(_7682).Load<uint>(shifted(_7682, (min((2147483644u & _7748), 2147483584u) >> 2u) * 4 + 0))));
                        uint _7764 = _7732 + (254u & (_7707 >> 13u));
                        uint _7767 = (1u == (1u & (_7748 >> 1u))) ? (_7757 >> 16u) : (65535u & _7757);
                        uint _7773 = asuint(asfloat(heap_srv_raw_nu(_7682).Load<uint>(shifted(_7682, (min((2147483644u & _7764), 2147483584u) >> 2u) * 4 + 0))));
                        uint _7776 = _7773 >> 16u;
                        uint _7778 = asuint(asfloat(heap_srv_raw(_7553).Load<uint>(shifted(_7553, (min((_7484 + 16u), 2147483584u) >> 2u) * 4 + 0)))) << 5u;
                        uint _7779 = 1u & (_7764 >> 1u);
                        bool _7780 = 0u == _7596;
                        uint _7781 = (_7751 * _7581) + _7579;
                        uint _7783 = (1u == _7779) ? _7776 : (65535u & _7773);
                        uint _8117;
                        uint _8118;
                        uint _8119;
                        uint _8120;
                        uint _8121;
                        if (_7780)
                        {
                            bool _7784 = 0u == _7661;
                            uint _7936;
                            uint _7937;
                            uint _7938;
                            uint _7939;
                            uint _7940;
                            if (_7784)
                            {
                                bool _7785 = 1u < _7594;
                                uint _7902;
                                uint _7903;
                                uint _7904;
                                uint _7905;
                                if (_7785)
                                {
                                    uint _7788 = min(min((_7778 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                    uint _7795 = asuint(asfloat(heap_srv_raw_nu(_7788).Load<uint>(shifted(_7788, (min(_7781, 2147483584u) >> 2u) * 4 + 0))));
                                    bool _7796 = int(0u) > int(_7795);
                                    uint _7846;
                                    uint _7847;
                                    uint _7848;
                                    uint _7849;
                                    if (_7796)
                                    {
                                        float _7803 = mad(0.00195503421127796173095703125f, float(1023u & _7795), -1.0f);
                                        float _7805 = mad(0.00195503421127796173095703125f, float((_7795 >> 10u) & 1023u), -1.0f);
                                        precise float _7807 = 1.0f - abs(_7803);
                                        precise float _7810 = _7807 - abs(_7805);
                                        precise float _7811 = (-0.0f) - _7810;
                                        float _7817 = clamp(((asuint(_7811) & 2147483647u) == 0u) ? _7811 : max(_7811, _7811), 0.0f, 1.0f);
                                        precise float _7818 = (-0.0f) - _7817;
                                        precise float _7821 = ((0.0f <= _7805) ? _7818 : _7817) + _7805;
                                        precise float _7823 = ((0.0f <= _7803) ? _7818 : _7817) + _7803;
                                        precise float _7824 = _7821 * _7821;
                                        bool _7825 = _7821 == 0.0f;
                                        float _7829 = rsqrt(mad(_7810, _7810, mad(_7823, _7823, _7825 ? 0.0f : _7824)));
                                        precise float _7831 = _7823 * _7829;
                                        bool _7833 = _7829 == 0.0f;
                                        precise float _7837 = _7821 * _7829;
                                        precise float _7841 = _7829 * _7810;
                                        _7846 = asuint(((_7823 == 0.0f) || _7833) ? 0.0f : _7831);
                                        _7847 = asuint((_7825 || _7833) ? 0.0f : _7837);
                                        _7848 = asuint((_7833 || (_7810 == 0.0f)) ? 0.0f : _7841);
                                        _7849 = asuint(_7829);
                                    }
                                    else
                                    {
                                        _7846 = _7795;
                                        _7847 = _7779;
                                        _7848 = _7776;
                                        _7849 = _7751;
                                    }
                                    uint _10165;
                                    uint _10166;
                                    uint _10167;
                                    uint _10168;
                                    if (_7796)
                                    {
                                        _10165 = _7846;
                                        _10166 = _7847;
                                        _10167 = _7848;
                                        _10168 = _7849;
                                    }
                                    else
                                    {
                                        float _7855 = mad(0.007843137718737125396728515625f, float(_7846 & 255u), -1.0f);
                                        float _7857 = mad(0.007843137718737125396728515625f, float((_7846 >> 8u) & 255u), -1.0f);
                                        precise float _7859 = 1.0f - abs(_7855);
                                        precise float _7862 = _7859 - abs(_7857);
                                        precise float _7863 = (-0.0f) - _7862;
                                        float _7869 = clamp(((asuint(_7863) & 2147483647u) == 0u) ? _7863 : max(_7863, _7863), 0.0f, 1.0f);
                                        precise float _7870 = (-0.0f) - _7869;
                                        precise float _7873 = ((0.0f <= _7857) ? _7870 : _7869) + _7857;
                                        precise float _7875 = ((0.0f <= _7855) ? _7870 : _7869) + _7855;
                                        precise float _7876 = _7873 * _7873;
                                        bool _7877 = _7873 == 0.0f;
                                        float _7881 = rsqrt(mad(_7862, _7862, mad(_7875, _7875, _7877 ? 0.0f : _7876)));
                                        precise float _7883 = _7875 * _7881;
                                        bool _7885 = _7881 == 0.0f;
                                        precise float _7889 = _7873 * _7881;
                                        precise float _7893 = _7881 * _7862;
                                        _10165 = asuint(((_7875 == 0.0f) || _7885) ? 0.0f : _7883);
                                        _10166 = asuint((_7877 || _7885) ? 0.0f : _7889);
                                        _10167 = asuint((_7885 || (_7862 == 0.0f)) ? 0.0f : _7893);
                                        _10168 = asuint(_7881);
                                    }
                                    _7902 = _10165;
                                    _7903 = _10166;
                                    _7904 = _10167;
                                    _7905 = _10168;
                                }
                                else
                                {
                                    _7902 = _7596;
                                    _7903 = _7779;
                                    _7904 = _7776;
                                    _7905 = _7751;
                                }
                                uint _10156;
                                uint _10158;
                                uint _10160;
                                uint _10162;
                                uint _10164;
                                if (_7785)
                                {
                                    _10156 = _7902;
                                    _10158 = _7903;
                                    _10160 = _7904;
                                    _10162 = _7781;
                                    _10164 = _7905;
                                }
                                else
                                {
                                    uint _10155;
                                    uint _10157;
                                    uint _10159;
                                    uint _10161;
                                    uint _10163;
                                    if (0u == _7594)
                                    {
                                        uint _7909 = min(min((_7778 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _7916 = asuint(asfloat(heap_srv_raw_nu(_7909).Load<uint>(shifted(_7909, (min(_7781, 2147483584u) >> 2u) * 4 + 0))));
                                        float _7924 = float((_7916 >> 20u) & 1023u);
                                        _10155 = asuint(mad(0.00195503421127796173095703125f, float(1023u & _7916), -1.0f));
                                        _10157 = asuint(mad(0.00195503421127796173095703125f, float((_7916 >> 10u) & 1023u), -1.0f));
                                        _10159 = asuint(mad(0.00195503421127796173095703125f, _7924, -1.0f));
                                        _10161 = asuint(_7924);
                                        _10163 = _7905;
                                    }
                                    else
                                    {
                                        _10155 = 0u;
                                        _10157 = 0u;
                                        _10159 = 1065353216u;
                                        _10161 = _7781;
                                        _10163 = _7905;
                                    }
                                    _10156 = _10155;
                                    _10158 = _10157;
                                    _10160 = _10159;
                                    _10162 = _10161;
                                    _10164 = _10163;
                                }
                                _7936 = _10156;
                                _7937 = _10158;
                                _7938 = _10160;
                                _7939 = _10162;
                                _7940 = _10164;
                            }
                            else
                            {
                                _7936 = _7596;
                                _7937 = _7779;
                                _7938 = _7776;
                                _7939 = _7781;
                                _7940 = _7751;
                            }
                            uint _10141;
                            uint _10143;
                            uint _10145;
                            uint _10147;
                            uint _10149;
                            if (_7784)
                            {
                                _10141 = _7936;
                                _10143 = _7937;
                                _10145 = _7938;
                                _10147 = _7939;
                                _10149 = _7940;
                            }
                            else
                            {
                                uint _7942 = _7661 << 5u;
                                uint _7943 = (_7940 + _7674) * _7676;
                                uint _7952 = asuint(heap_buf_nu(min(min((_7942 >> 5u), TITLE_LIMIT), NULL_SLOT)).Load(min(_7943, 134217727u)).x);
                                bool _7953 = 2u == _7594;
                                uint _8059;
                                uint _8060;
                                uint _8061;
                                uint _8062;
                                uint _8063;
                                if (_7953)
                                {
                                    bool _7954 = int(0u) > int(_7952);
                                    uint _8002;
                                    uint _8003;
                                    uint _8004;
                                    uint _8005;
                                    if (_7954)
                                    {
                                        float _7960 = mad(0.00195503421127796173095703125f, float(1023u & _7952), -1.0f);
                                        float _7961 = mad(0.00195503421127796173095703125f, float((_7952 >> 10u) & 1023u), -1.0f);
                                        precise float _7963 = 1.0f - abs(_7960);
                                        precise float _7966 = _7963 - abs(_7961);
                                        precise float _7967 = (-0.0f) - _7966;
                                        float _7973 = clamp(((asuint(_7967) & 2147483647u) == 0u) ? _7967 : max(_7967, _7967), 0.0f, 1.0f);
                                        precise float _7974 = (-0.0f) - _7973;
                                        precise float _7977 = ((0.0f <= _7961) ? _7974 : _7973) + _7961;
                                        precise float _7979 = ((0.0f <= _7960) ? _7974 : _7973) + _7960;
                                        precise float _7980 = _7977 * _7977;
                                        bool _7981 = _7977 == 0.0f;
                                        float _7985 = rsqrt(mad(_7966, _7966, mad(_7979, _7979, _7981 ? 0.0f : _7980)));
                                        precise float _7987 = _7979 * _7985;
                                        bool _7989 = _7985 == 0.0f;
                                        precise float _7993 = _7977 * _7985;
                                        precise float _7997 = _7985 * _7966;
                                        _8002 = asuint(((_7979 == 0.0f) || _7989) ? 0.0f : _7987);
                                        _8003 = asuint((_7981 || _7989) ? 0.0f : _7993);
                                        _8004 = asuint((_7989 || (_7966 == 0.0f)) ? 0.0f : _7997);
                                        _8005 = asuint(_7985);
                                    }
                                    else
                                    {
                                        _8002 = _7943;
                                        _8003 = _7942;
                                        _8004 = _7938;
                                        _8005 = _7940;
                                    }
                                    uint _10150;
                                    uint _10151;
                                    uint _10152;
                                    uint _10153;
                                    uint _10154;
                                    if (_7954)
                                    {
                                        _10150 = _8002;
                                        _10151 = _8003;
                                        _10152 = _8004;
                                        _10153 = _7952;
                                        _10154 = _8005;
                                    }
                                    else
                                    {
                                        float _8011 = mad(0.007843137718737125396728515625f, float(_7952 & 255u), -1.0f);
                                        float _8012 = mad(0.007843137718737125396728515625f, float((_7952 >> 8u) & 255u), -1.0f);
                                        precise float _8014 = 1.0f - abs(_8011);
                                        precise float _8017 = _8014 - abs(_8012);
                                        precise float _8018 = (-0.0f) - _8017;
                                        float _8024 = clamp(((asuint(_8018) & 2147483647u) == 0u) ? _8018 : max(_8018, _8018), 0.0f, 1.0f);
                                        precise float _8025 = (-0.0f) - _8024;
                                        float _8026 = (0.0f <= _8012) ? _8025 : _8024;
                                        precise float _8029 = _8026 + _8012;
                                        precise float _8031 = ((0.0f <= _8011) ? _8025 : _8024) + _8011;
                                        precise float _8032 = _8029 * _8029;
                                        bool _8033 = _8029 == 0.0f;
                                        float _8037 = rsqrt(mad(_8017, _8017, mad(_8031, _8031, _8033 ? 0.0f : _8032)));
                                        precise float _8039 = _8031 * _8037;
                                        bool _8041 = _8037 == 0.0f;
                                        precise float _8045 = _8029 * _8037;
                                        precise float _8049 = _8037 * _8017;
                                        _10150 = asuint(((_8031 == 0.0f) || _8041) ? 0.0f : _8039);
                                        _10151 = asuint((_8033 || _8041) ? 0.0f : _8045);
                                        _10152 = asuint((_8041 || (_8017 == 0.0f)) ? 0.0f : _8049);
                                        _10153 = asuint(_8037);
                                        _10154 = asuint(_8026);
                                    }
                                    _8059 = _10150;
                                    _8060 = _10151;
                                    _8061 = _10152;
                                    _8062 = _10153;
                                    _8063 = _10154;
                                }
                                else
                                {
                                    _8059 = _7943;
                                    _8060 = _7942;
                                    _8061 = _7938;
                                    _8062 = _7952;
                                    _8063 = _7940;
                                }
                                uint _10140;
                                uint _10142;
                                uint _10144;
                                uint _10146;
                                uint _10148;
                                if (_7953)
                                {
                                    _10140 = _8059;
                                    _10142 = _8060;
                                    _10144 = _8061;
                                    _10146 = _8062;
                                    _10148 = _8063;
                                }
                                else
                                {
                                    float _8069 = mad(0.00195503421127796173095703125f, float(1023u & _8062), -1.0f);
                                    float _8070 = mad(0.00195503421127796173095703125f, float((_8062 >> 10u) & 1023u), -1.0f);
                                    precise float _8072 = 1.0f - abs(_8069);
                                    precise float _8075 = _8072 - abs(_8070);
                                    precise float _8076 = (-0.0f) - _8075;
                                    float _8082 = clamp(((asuint(_8076) & 2147483647u) == 0u) ? _8076 : max(_8076, _8076), 0.0f, 1.0f);
                                    precise float _8083 = (-0.0f) - _8082;
                                    float _8084 = (0.0f <= _8070) ? _8083 : _8082;
                                    precise float _8087 = _8084 + _8070;
                                    precise float _8089 = ((0.0f <= _8069) ? _8083 : _8082) + _8069;
                                    precise float _8090 = _8087 * _8087;
                                    bool _8091 = _8087 == 0.0f;
                                    float _8095 = rsqrt(mad(_8075, _8075, mad(_8089, _8089, _8091 ? 0.0f : _8090)));
                                    precise float _8097 = _8089 * _8095;
                                    bool _8099 = _8095 == 0.0f;
                                    precise float _8103 = _8087 * _8095;
                                    precise float _8107 = _8095 * _8075;
                                    _10140 = asuint(((_8089 == 0.0f) || _8099) ? 0.0f : _8097);
                                    _10142 = asuint((_8091 || _8099) ? 0.0f : _8103);
                                    _10144 = asuint((_8099 || (_8075 == 0.0f)) ? 0.0f : _8107);
                                    _10146 = asuint(_8095);
                                    _10148 = asuint(_8084);
                                }
                                _10141 = _10140;
                                _10143 = _10142;
                                _10145 = _10144;
                                _10147 = _10146;
                                _10149 = _10148;
                            }
                            _8117 = _10141;
                            _8118 = _10143;
                            _8119 = _10145;
                            _8120 = _10147;
                            _8121 = _10149;
                        }
                        else
                        {
                            _8117 = _7596;
                            _8118 = _7779;
                            _8119 = _7776;
                            _8120 = _7781;
                            _8121 = _7751;
                        }
                        uint _8146;
                        uint _8147;
                        uint _8148;
                        if (_7780)
                        {
                            _8146 = _8117;
                            _8147 = _8118;
                            _8148 = _8119;
                        }
                        else
                        {
                            uint _8124 = min(min((_7778 >> 5u), TITLE_LIMIT), NULL_SLOT);
                            uint _8131 = asuint(asfloat(heap_srv_raw_nu(_8124).Load<uint>(shifted(_8124, (min(_8120, 2147483584u) >> 2u) * 4 + 0))));
                            _8146 = asuint(mad(0.00195503421127796173095703125f, float(1023u & _8131), -1.0f));
                            _8147 = asuint(mad(0.00195503421127796173095703125f, float((_8131 >> 10u) & 1023u), -1.0f));
                            _8148 = asuint(mad(0.00195503421127796173095703125f, float((_8131 >> 20u) & 1023u), -1.0f));
                        }
                        uint _8149 = _7767 * _7581;
                        uint _8150 = _8149 + _7579;
                        uint _8468;
                        uint _8469;
                        uint _8470;
                        uint _8471;
                        if (_7780)
                        {
                            bool _8151 = 0u == _7661;
                            uint _8295;
                            uint _8296;
                            uint _8297;
                            uint _8298;
                            if (_8151)
                            {
                                bool _8152 = 1u < _7594;
                                uint _8262;
                                uint _8263;
                                uint _8264;
                                if (_8152)
                                {
                                    uint _8155 = min(min((_7778 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                    uint _8162 = asuint(asfloat(heap_srv_raw_nu(_8155).Load<uint>(shifted(_8155, (min(_8150, 2147483584u) >> 2u) * 4 + 0))));
                                    bool _8163 = int(0u) > int(_8162);
                                    uint _8210;
                                    uint _8211;
                                    uint _8212;
                                    if (_8163)
                                    {
                                        float _8169 = mad(0.00195503421127796173095703125f, float(1023u & _8162), -1.0f);
                                        float _8170 = mad(0.00195503421127796173095703125f, float((_8162 >> 10u) & 1023u), -1.0f);
                                        precise float _8172 = 1.0f - abs(_8169);
                                        precise float _8175 = _8172 - abs(_8170);
                                        precise float _8176 = (-0.0f) - _8175;
                                        float _8182 = clamp(((asuint(_8176) & 2147483647u) == 0u) ? _8176 : max(_8176, _8176), 0.0f, 1.0f);
                                        precise float _8183 = (-0.0f) - _8182;
                                        precise float _8186 = ((0.0f <= _8170) ? _8183 : _8182) + _8170;
                                        precise float _8188 = ((0.0f <= _8169) ? _8183 : _8182) + _8169;
                                        precise float _8189 = _8186 * _8186;
                                        bool _8190 = _8186 == 0.0f;
                                        float _8194 = rsqrt(mad(_8175, _8175, mad(_8188, _8188, _8190 ? 0.0f : _8189)));
                                        precise float _8195 = _8188 * _8194;
                                        bool _8197 = _8194 == 0.0f;
                                        precise float _8201 = _8186 * _8194;
                                        precise float _8205 = _8194 * _8175;
                                        _8210 = asuint(((_8188 == 0.0f) || _8197) ? 0.0f : _8195);
                                        _8211 = asuint((_8190 || _8197) ? 0.0f : _8201);
                                        _8212 = asuint((_8197 || (_8175 == 0.0f)) ? 0.0f : _8205);
                                    }
                                    else
                                    {
                                        _8210 = _8162;
                                        _8211 = _8149;
                                        _8212 = _8121;
                                    }
                                    uint _10137;
                                    uint _10138;
                                    uint _10139;
                                    if (_8163)
                                    {
                                        _10137 = _8210;
                                        _10138 = _8211;
                                        _10139 = _8212;
                                    }
                                    else
                                    {
                                        float _8218 = mad(0.007843137718737125396728515625f, float(_8210 & 255u), -1.0f);
                                        float _8219 = mad(0.007843137718737125396728515625f, float((_8210 >> 8u) & 255u), -1.0f);
                                        precise float _8221 = 1.0f - abs(_8218);
                                        precise float _8224 = _8221 - abs(_8219);
                                        precise float _8225 = (-0.0f) - _8224;
                                        float _8231 = clamp(((asuint(_8225) & 2147483647u) == 0u) ? _8225 : max(_8225, _8225), 0.0f, 1.0f);
                                        precise float _8232 = (-0.0f) - _8231;
                                        precise float _8235 = ((0.0f <= _8219) ? _8232 : _8231) + _8219;
                                        precise float _8237 = ((0.0f <= _8218) ? _8232 : _8231) + _8218;
                                        precise float _8238 = _8235 * _8235;
                                        bool _8239 = _8235 == 0.0f;
                                        float _8243 = rsqrt(mad(_8224, _8224, mad(_8237, _8237, _8239 ? 0.0f : _8238)));
                                        precise float _8244 = _8237 * _8243;
                                        bool _8246 = _8243 == 0.0f;
                                        precise float _8250 = _8235 * _8243;
                                        precise float _8254 = _8243 * _8224;
                                        _10137 = asuint(((_8237 == 0.0f) || _8246) ? 0.0f : _8244);
                                        _10138 = asuint((_8239 || _8246) ? 0.0f : _8250);
                                        _10139 = asuint((_8246 || (_8224 == 0.0f)) ? 0.0f : _8254);
                                    }
                                    _8262 = _10137;
                                    _8263 = _10138;
                                    _8264 = _10139;
                                }
                                else
                                {
                                    _8262 = _7767;
                                    _8263 = _8149;
                                    _8264 = _8121;
                                }
                                uint _10130;
                                uint _10132;
                                uint _10134;
                                uint _10136;
                                if (_8152)
                                {
                                    _10130 = _8262;
                                    _10132 = _8263;
                                    _10134 = _8264;
                                    _10136 = _8150;
                                }
                                else
                                {
                                    uint _10129;
                                    uint _10131;
                                    uint _10133;
                                    uint _10135;
                                    if (0u == _7594)
                                    {
                                        uint _8268 = min(min((_7778 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _8275 = asuint(asfloat(heap_srv_raw_nu(_8268).Load<uint>(shifted(_8268, (min(_8150, 2147483584u) >> 2u) * 4 + 0))));
                                        float _8283 = float((_8275 >> 20u) & 1023u);
                                        _10129 = asuint(mad(0.00195503421127796173095703125f, float(1023u & _8275), -1.0f));
                                        _10131 = asuint(mad(0.00195503421127796173095703125f, float((_8275 >> 10u) & 1023u), -1.0f));
                                        _10133 = asuint(mad(0.00195503421127796173095703125f, _8283, -1.0f));
                                        _10135 = asuint(_8283);
                                    }
                                    else
                                    {
                                        _10129 = 0u;
                                        _10131 = 0u;
                                        _10133 = 1065353216u;
                                        _10135 = _8150;
                                    }
                                    _10130 = _10129;
                                    _10132 = _10131;
                                    _10134 = _10133;
                                    _10136 = _10135;
                                }
                                _8295 = _10130;
                                _8296 = _10132;
                                _8297 = _10134;
                                _8298 = _10136;
                            }
                            else
                            {
                                _8295 = _7767;
                                _8296 = _8149;
                                _8297 = _8121;
                                _8298 = _8150;
                            }
                            uint _10118;
                            uint _10120;
                            uint _10122;
                            uint _10124;
                            if (_8151)
                            {
                                _10118 = _8295;
                                _10120 = _8296;
                                _10122 = _8297;
                                _10124 = _8298;
                            }
                            else
                            {
                                uint _8300 = _7661 << 5u;
                                uint _8301 = (_8295 + _7674) * _7676;
                                uint _8310 = asuint(heap_buf_nu(min(min((_8300 >> 5u), TITLE_LIMIT), NULL_SLOT)).Load(min(_8301, 134217727u)).x);
                                bool _8311 = 2u == _7594;
                                uint _8413;
                                uint _8414;
                                uint _8415;
                                uint _8416;
                                if (_8311)
                                {
                                    bool _8312 = int(0u) > int(_8310);
                                    uint _8359;
                                    uint _8360;
                                    uint _8361;
                                    if (_8312)
                                    {
                                        float _8318 = mad(0.00195503421127796173095703125f, float(1023u & _8310), -1.0f);
                                        float _8319 = mad(0.00195503421127796173095703125f, float((_8310 >> 10u) & 1023u), -1.0f);
                                        precise float _8321 = 1.0f - abs(_8318);
                                        precise float _8324 = _8321 - abs(_8319);
                                        precise float _8325 = (-0.0f) - _8324;
                                        float _8331 = clamp(((asuint(_8325) & 2147483647u) == 0u) ? _8325 : max(_8325, _8325), 0.0f, 1.0f);
                                        precise float _8332 = (-0.0f) - _8331;
                                        precise float _8335 = ((0.0f <= _8319) ? _8332 : _8331) + _8319;
                                        precise float _8337 = ((0.0f <= _8318) ? _8332 : _8331) + _8318;
                                        precise float _8338 = _8335 * _8335;
                                        bool _8339 = _8335 == 0.0f;
                                        float _8343 = rsqrt(mad(_8324, _8324, mad(_8337, _8337, _8339 ? 0.0f : _8338)));
                                        precise float _8344 = _8337 * _8343;
                                        bool _8346 = _8343 == 0.0f;
                                        precise float _8350 = _8335 * _8343;
                                        precise float _8354 = _8343 * _8324;
                                        _8359 = asuint(((_8337 == 0.0f) || _8346) ? 0.0f : _8344);
                                        _8360 = asuint((_8339 || _8346) ? 0.0f : _8350);
                                        _8361 = asuint((_8346 || (_8324 == 0.0f)) ? 0.0f : _8354);
                                    }
                                    else
                                    {
                                        _8359 = _8301;
                                        _8360 = _8300;
                                        _8361 = _8297;
                                    }
                                    uint _10125;
                                    uint _10126;
                                    uint _10127;
                                    uint _10128;
                                    if (_8312)
                                    {
                                        _10125 = _8359;
                                        _10126 = _8360;
                                        _10127 = _8361;
                                        _10128 = _8310;
                                    }
                                    else
                                    {
                                        float _8367 = mad(0.007843137718737125396728515625f, float(_8310 & 255u), -1.0f);
                                        float _8368 = mad(0.007843137718737125396728515625f, float((_8310 >> 8u) & 255u), -1.0f);
                                        precise float _8370 = 1.0f - abs(_8367);
                                        precise float _8373 = _8370 - abs(_8368);
                                        precise float _8374 = (-0.0f) - _8373;
                                        float _8380 = clamp(((asuint(_8374) & 2147483647u) == 0u) ? _8374 : max(_8374, _8374), 0.0f, 1.0f);
                                        precise float _8381 = (-0.0f) - _8380;
                                        precise float _8384 = ((0.0f <= _8368) ? _8381 : _8380) + _8368;
                                        precise float _8386 = ((0.0f <= _8367) ? _8381 : _8380) + _8367;
                                        precise float _8387 = _8384 * _8384;
                                        bool _8388 = _8384 == 0.0f;
                                        float _8392 = rsqrt(mad(_8373, _8373, mad(_8386, _8386, _8388 ? 0.0f : _8387)));
                                        precise float _8394 = _8386 * _8392;
                                        bool _8396 = _8392 == 0.0f;
                                        precise float _8400 = _8384 * _8392;
                                        precise float _8404 = _8392 * _8373;
                                        _10125 = asuint(((_8386 == 0.0f) || _8396) ? 0.0f : _8394);
                                        _10126 = asuint((_8388 || _8396) ? 0.0f : _8400);
                                        _10127 = asuint((_8396 || (_8373 == 0.0f)) ? 0.0f : _8404);
                                        _10128 = asuint(_8392);
                                    }
                                    _8413 = _10125;
                                    _8414 = _10126;
                                    _8415 = _10127;
                                    _8416 = _10128;
                                }
                                else
                                {
                                    _8413 = _8301;
                                    _8414 = _8300;
                                    _8415 = _8297;
                                    _8416 = _8310;
                                }
                                uint _10117;
                                uint _10119;
                                uint _10121;
                                uint _10123;
                                if (_8311)
                                {
                                    _10117 = _8413;
                                    _10119 = _8414;
                                    _10121 = _8415;
                                    _10123 = _8416;
                                }
                                else
                                {
                                    float _8422 = mad(0.00195503421127796173095703125f, float(1023u & _8416), -1.0f);
                                    float _8423 = mad(0.00195503421127796173095703125f, float((_8416 >> 10u) & 1023u), -1.0f);
                                    precise float _8425 = 1.0f - abs(_8422);
                                    precise float _8428 = _8425 - abs(_8423);
                                    precise float _8429 = (-0.0f) - _8428;
                                    float _8435 = clamp(((asuint(_8429) & 2147483647u) == 0u) ? _8429 : max(_8429, _8429), 0.0f, 1.0f);
                                    precise float _8436 = (-0.0f) - _8435;
                                    precise float _8439 = ((0.0f <= _8423) ? _8436 : _8435) + _8423;
                                    precise float _8441 = ((0.0f <= _8422) ? _8436 : _8435) + _8422;
                                    precise float _8442 = _8439 * _8439;
                                    bool _8443 = _8439 == 0.0f;
                                    float _8447 = rsqrt(mad(_8428, _8428, mad(_8441, _8441, _8443 ? 0.0f : _8442)));
                                    precise float _8449 = _8441 * _8447;
                                    bool _8451 = _8447 == 0.0f;
                                    precise float _8455 = _8439 * _8447;
                                    precise float _8459 = _8447 * _8428;
                                    _10117 = asuint(((_8441 == 0.0f) || _8451) ? 0.0f : _8449);
                                    _10119 = asuint((_8443 || _8451) ? 0.0f : _8455);
                                    _10121 = asuint((_8451 || (_8428 == 0.0f)) ? 0.0f : _8459);
                                    _10123 = asuint(_8447);
                                }
                                _10118 = _10117;
                                _10120 = _10119;
                                _10122 = _10121;
                                _10124 = _10123;
                            }
                            _8468 = _10118;
                            _8469 = _10120;
                            _8470 = _10122;
                            _8471 = _10124;
                        }
                        else
                        {
                            _8468 = _7767;
                            _8469 = _8149;
                            _8470 = _8121;
                            _8471 = _8150;
                        }
                        uint _8496;
                        uint _8497;
                        uint _8498;
                        if (_7780)
                        {
                            _8496 = _8468;
                            _8497 = _8469;
                            _8498 = _8470;
                        }
                        else
                        {
                            uint _8474 = min(min((_7778 >> 5u), TITLE_LIMIT), NULL_SLOT);
                            uint _8481 = asuint(asfloat(heap_srv_raw_nu(_8474).Load<uint>(shifted(_8474, (min(_8471, 2147483584u) >> 2u) * 4 + 0))));
                            _8496 = asuint(mad(0.00195503421127796173095703125f, float(1023u & _8481), -1.0f));
                            _8497 = asuint(mad(0.00195503421127796173095703125f, float((_8481 >> 10u) & 1023u), -1.0f));
                            _8498 = asuint(mad(0.00195503421127796173095703125f, float((_8481 >> 20u) & 1023u), -1.0f));
                        }
                        uint _8499 = _7783 * _7581;
                        uint _8500 = _8499 + _7579;
                        uint _8841;
                        uint _8842;
                        uint _8843;
                        uint _8844;
                        uint _8845;
                        if (_7780)
                        {
                            bool _8501 = 0u == _7661;
                            uint _8657;
                            uint _8658;
                            uint _8659;
                            uint _8660;
                            uint _8661;
                            uint _8662;
                            if (_8501)
                            {
                                bool _8502 = 1u < _7594;
                                uint _8620;
                                uint _8621;
                                uint _8622;
                                uint _8623;
                                uint _8624;
                                if (_8502)
                                {
                                    uint _8505 = min(min((_7778 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                    uint _8512 = asuint(asfloat(heap_srv_raw_nu(_8505).Load<uint>(shifted(_8505, (min(_8500, 2147483584u) >> 2u) * 4 + 0))));
                                    bool _8513 = int(0u) > int(_8512);
                                    uint _8562;
                                    uint _8563;
                                    uint _8564;
                                    uint _8565;
                                    uint _8566;
                                    if (_8513)
                                    {
                                        float _8519 = mad(0.00195503421127796173095703125f, float(1023u & _8512), -1.0f);
                                        float _8520 = mad(0.00195503421127796173095703125f, float((_8512 >> 10u) & 1023u), -1.0f);
                                        precise float _8522 = 1.0f - abs(_8519);
                                        precise float _8525 = _8522 - abs(_8520);
                                        precise float _8526 = (-0.0f) - _8525;
                                        float _8532 = clamp(((asuint(_8526) & 2147483647u) == 0u) ? _8526 : max(_8526, _8526), 0.0f, 1.0f);
                                        precise float _8533 = (-0.0f) - _8532;
                                        precise float _8536 = ((0.0f <= _8520) ? _8533 : _8532) + _8520;
                                        precise float _8539 = ((0.0f <= _8519) ? _8533 : _8532) + _8519;
                                        precise float _8540 = _8536 * _8536;
                                        bool _8541 = _8536 == 0.0f;
                                        float _8545 = rsqrt(mad(_8525, _8525, mad(_8539, _8539, _8541 ? 0.0f : _8540)));
                                        precise float _8547 = _8539 * _8545;
                                        bool _8549 = _8545 == 0.0f;
                                        precise float _8553 = _8536 * _8545;
                                        precise float _8557 = _8545 * _8525;
                                        _8562 = asuint(((_8539 == 0.0f) || _8549) ? 0.0f : _8547);
                                        _8563 = asuint(_8545);
                                        _8564 = asuint((_8541 || _8549) ? 0.0f : _8553);
                                        _8565 = asuint((_8549 || (_8525 == 0.0f)) ? 0.0f : _8557);
                                        _8566 = asuint(_8536);
                                    }
                                    else
                                    {
                                        _8562 = _8512;
                                        _8563 = _7674;
                                        _8564 = _7676;
                                        _8565 = _8499;
                                        _8566 = _7783;
                                    }
                                    uint _10112;
                                    uint _10113;
                                    uint _10114;
                                    uint _10115;
                                    uint _10116;
                                    if (_8513)
                                    {
                                        _10112 = _8562;
                                        _10113 = _8563;
                                        _10114 = _8564;
                                        _10115 = _8565;
                                        _10116 = _8566;
                                    }
                                    else
                                    {
                                        float _8572 = mad(0.007843137718737125396728515625f, float(_8562 & 255u), -1.0f);
                                        float _8573 = mad(0.007843137718737125396728515625f, float((_8562 >> 8u) & 255u), -1.0f);
                                        precise float _8575 = 1.0f - abs(_8572);
                                        precise float _8578 = _8575 - abs(_8573);
                                        precise float _8579 = (-0.0f) - _8578;
                                        float _8585 = clamp(((asuint(_8579) & 2147483647u) == 0u) ? _8579 : max(_8579, _8579), 0.0f, 1.0f);
                                        precise float _8586 = (-0.0f) - _8585;
                                        precise float _8589 = ((0.0f <= _8573) ? _8586 : _8585) + _8573;
                                        precise float _8592 = ((0.0f <= _8572) ? _8586 : _8585) + _8572;
                                        precise float _8593 = _8589 * _8589;
                                        bool _8594 = _8589 == 0.0f;
                                        float _8598 = rsqrt(mad(_8578, _8578, mad(_8592, _8592, _8594 ? 0.0f : _8593)));
                                        precise float _8600 = _8592 * _8598;
                                        bool _8602 = _8598 == 0.0f;
                                        precise float _8606 = _8589 * _8598;
                                        precise float _8610 = _8598 * _8578;
                                        _10112 = asuint(((_8592 == 0.0f) || _8602) ? 0.0f : _8600);
                                        _10113 = asuint(_8598);
                                        _10114 = asuint((_8594 || _8602) ? 0.0f : _8606);
                                        _10115 = asuint((_8602 || (_8578 == 0.0f)) ? 0.0f : _8610);
                                        _10116 = asuint(_8589);
                                    }
                                    _8620 = _10112;
                                    _8621 = _10113;
                                    _8622 = _10114;
                                    _8623 = _10115;
                                    _8624 = _10116;
                                }
                                else
                                {
                                    _8620 = _7661;
                                    _8621 = _7674;
                                    _8622 = _7676;
                                    _8623 = _8499;
                                    _8624 = _7783;
                                }
                                uint _10101;
                                uint _10103;
                                uint _10105;
                                uint _10107;
                                uint _10109;
                                uint _10111;
                                if (_8502)
                                {
                                    _10101 = _7594;
                                    _10103 = _8620;
                                    _10105 = _8621;
                                    _10107 = _8622;
                                    _10109 = _8623;
                                    _10111 = _8624;
                                }
                                else
                                {
                                    uint _10100;
                                    uint _10102;
                                    uint _10104;
                                    uint _10106;
                                    uint _10108;
                                    uint _10110;
                                    if (0u == _7594)
                                    {
                                        uint _8628 = min(min((_7778 >> 5u), TITLE_LIMIT), NULL_SLOT);
                                        uint _8635 = asuint(asfloat(heap_srv_raw_nu(_8628).Load<uint>(shifted(_8628, (min(_8500, 2147483584u) >> 2u) * 4 + 0))));
                                        float _8642 = float((_8635 >> 10u) & 1023u);
                                        float _8644 = float((_8635 >> 20u) & 1023u);
                                        _10100 = asuint(_8644);
                                        _10102 = asuint(mad(0.00195503421127796173095703125f, float(1023u & _8635), -1.0f));
                                        _10104 = asuint(_8642);
                                        _10106 = asuint(mad(0.00195503421127796173095703125f, _8642, -1.0f));
                                        _10108 = asuint(mad(0.00195503421127796173095703125f, _8644, -1.0f));
                                        _10110 = _8624;
                                    }
                                    else
                                    {
                                        _10100 = _7594;
                                        _10102 = 0u;
                                        _10104 = _8621;
                                        _10106 = 0u;
                                        _10108 = 1065353216u;
                                        _10110 = _8624;
                                    }
                                    _10101 = _10100;
                                    _10103 = _10102;
                                    _10105 = _10104;
                                    _10107 = _10106;
                                    _10109 = _10108;
                                    _10111 = _10110;
                                }
                                _8657 = _10101;
                                _8658 = _10103;
                                _8659 = _10105;
                                _8660 = _10107;
                                _8661 = _10109;
                                _8662 = _10111;
                            }
                            else
                            {
                                _8657 = _7594;
                                _8658 = _7661;
                                _8659 = _7674;
                                _8660 = _7676;
                                _8661 = _8499;
                                _8662 = _7783;
                            }
                            uint _10085;
                            uint _10087;
                            uint _10089;
                            uint _10091;
                            uint _10093;
                            if (_8501)
                            {
                                _10085 = _8658;
                                _10087 = _8660;
                                _10089 = _8500;
                                _10091 = _8661;
                                _10093 = _7778;
                            }
                            else
                            {
                                uint _8664 = _8658 << 5u;
                                uint _8665 = (_8662 + _8659) * _8660;
                                uint _8674 = asuint(heap_buf_nu(min(min((_8664 >> 5u), TITLE_LIMIT), NULL_SLOT)).Load(min(_8665, 134217727u)).x);
                                bool _8675 = 2u == _8657;
                                uint _8783;
                                uint _8784;
                                uint _8785;
                                uint _8786;
                                uint _8787;
                                uint _8788;
                                if (_8675)
                                {
                                    bool _8676 = int(0u) > int(_8674);
                                    uint _8725;
                                    uint _8726;
                                    uint _8727;
                                    uint _8728;
                                    uint _8729;
                                    if (_8676)
                                    {
                                        float _8682 = mad(0.00195503421127796173095703125f, float(1023u & _8674), -1.0f);
                                        float _8683 = mad(0.00195503421127796173095703125f, float((_8674 >> 10u) & 1023u), -1.0f);
                                        precise float _8685 = 1.0f - abs(_8682);
                                        precise float _8688 = _8685 - abs(_8683);
                                        precise float _8690 = (-0.0f) - _8688;
                                        float _8696 = clamp(((asuint(_8690) & 2147483647u) == 0u) ? _8690 : max(_8690, _8690), 0.0f, 1.0f);
                                        precise float _8697 = (-0.0f) - _8696;
                                        precise float _8700 = ((0.0f <= _8683) ? _8697 : _8696) + _8683;
                                        precise float _8702 = _8700 * _8700;
                                        bool _8703 = _8700 == 0.0f;
                                        precise float _8705 = ((0.0f <= _8682) ? _8697 : _8696) + _8682;
                                        float _8708 = rsqrt(mad(_8688, _8688, mad(_8705, _8705, _8703 ? 0.0f : _8702)));
                                        precise float _8710 = _8700 * _8708;
                                        bool _8711 = _8708 == 0.0f;
                                        precise float _8715 = _8705 * _8708;
                                        precise float _8720 = _8708 * _8688;
                                        _8725 = asuint(((_8705 == 0.0f) || _8711) ? 0.0f : _8715);
                                        _8726 = asuint((_8703 || _8711) ? 0.0f : _8710);
                                        _8727 = asuint(_8688);
                                        _8728 = asuint((_8711 || (_8688 == 0.0f)) ? 0.0f : _8720);
                                        _8729 = asuint(_8708);
                                    }
                                    else
                                    {
                                        _8725 = _8664;
                                        _8726 = _8665;
                                        _8727 = _8500;
                                        _8728 = _8661;
                                        _8729 = _7778;
                                    }
                                    uint _10094;
                                    uint _10095;
                                    uint _10096;
                                    uint _10097;
                                    uint _10098;
                                    uint _10099;
                                    if (_8676)
                                    {
                                        _10094 = _8725;
                                        _10095 = _8674;
                                        _10096 = _8726;
                                        _10097 = _8727;
                                        _10098 = _8728;
                                        _10099 = _8729;
                                    }
                                    else
                                    {
                                        float _8735 = mad(0.007843137718737125396728515625f, float(_8674 & 255u), -1.0f);
                                        float _8736 = mad(0.007843137718737125396728515625f, float((_8674 >> 8u) & 255u), -1.0f);
                                        precise float _8738 = 1.0f - abs(_8735);
                                        precise float _8741 = _8738 - abs(_8736);
                                        precise float _8743 = (-0.0f) - _8741;
                                        float _8749 = clamp(((asuint(_8743) & 2147483647u) == 0u) ? _8743 : max(_8743, _8743), 0.0f, 1.0f);
                                        precise float _8750 = (-0.0f) - _8749;
                                        precise float _8753 = ((0.0f <= _8736) ? _8750 : _8749) + _8736;
                                        precise float _8756 = _8753 * _8753;
                                        bool _8757 = _8753 == 0.0f;
                                        precise float _8759 = ((0.0f <= _8735) ? _8750 : _8749) + _8735;
                                        float _8762 = rsqrt(mad(_8741, _8741, mad(_8759, _8759, _8757 ? 0.0f : _8756)));
                                        precise float _8763 = _8759 * _8762;
                                        bool _8765 = _8762 == 0.0f;
                                        precise float _8769 = _8753 * _8762;
                                        precise float _8773 = _8762 * _8741;
                                        _10094 = asuint(((_8759 == 0.0f) || _8765) ? 0.0f : _8763);
                                        _10095 = asuint(_8741);
                                        _10096 = asuint((_8757 || _8765) ? 0.0f : _8769);
                                        _10097 = asuint(_8753);
                                        _10098 = asuint((_8765 || (_8741 == 0.0f)) ? 0.0f : _8773);
                                        _10099 = _8729;
                                    }
                                    _8783 = _10094;
                                    _8784 = _10095;
                                    _8785 = _10096;
                                    _8786 = _10097;
                                    _8787 = _10098;
                                    _8788 = _10099;
                                }
                                else
                                {
                                    _8783 = _8664;
                                    _8784 = _8674;
                                    _8785 = _8665;
                                    _8786 = _8500;
                                    _8787 = _8661;
                                    _8788 = _7778;
                                }
                                uint _10084;
                                uint _10086;
                                uint _10088;
                                uint _10090;
                                uint _10092;
                                if (_8675)
                                {
                                    _10084 = _8783;
                                    _10086 = _8785;
                                    _10088 = _8786;
                                    _10090 = _8787;
                                    _10092 = _8788;
                                }
                                else
                                {
                                    float _8794 = mad(0.00195503421127796173095703125f, float(1023u & _8784), -1.0f);
                                    float _8795 = mad(0.00195503421127796173095703125f, float((_8784 >> 10u) & 1023u), -1.0f);
                                    precise float _8797 = 1.0f - abs(_8794);
                                    precise float _8800 = _8797 - abs(_8795);
                                    precise float _8801 = (-0.0f) - _8800;
                                    float _8807 = clamp(((asuint(_8801) & 2147483647u) == 0u) ? _8801 : max(_8801, _8801), 0.0f, 1.0f);
                                    precise float _8808 = (-0.0f) - _8807;
                                    precise float _8811 = ((0.0f <= _8795) ? _8808 : _8807) + _8795;
                                    precise float _8814 = _8811 * _8811;
                                    bool _8815 = _8811 == 0.0f;
                                    precise float _8817 = ((0.0f <= _8794) ? _8808 : _8807) + _8794;
                                    float _8820 = rsqrt(mad(_8800, _8800, mad(_8817, _8817, _8815 ? 0.0f : _8814)));
                                    precise float _8821 = _8817 * _8820;
                                    bool _8823 = _8820 == 0.0f;
                                    precise float _8827 = _8811 * _8820;
                                    precise float _8831 = _8820 * _8800;
                                    _10084 = asuint(((_8817 == 0.0f) || _8823) ? 0.0f : _8821);
                                    _10086 = asuint((_8815 || _8823) ? 0.0f : _8827);
                                    _10088 = asuint(_8811);
                                    _10090 = asuint((_8823 || (_8800 == 0.0f)) ? 0.0f : _8831);
                                    _10092 = _8788;
                                }
                                _10085 = _10084;
                                _10087 = _10086;
                                _10089 = _10088;
                                _10091 = _10090;
                                _10093 = _10092;
                            }
                            _8841 = _10085;
                            _8842 = _10087;
                            _8843 = _10089;
                            _8844 = _10091;
                            _8845 = _10093;
                        }
                        else
                        {
                            _8841 = _7661;
                            _8842 = _7676;
                            _8843 = _8500;
                            _8844 = _8499;
                            _8845 = _7778;
                        }
                        uint _8870;
                        uint _8871;
                        uint _8872;
                        if (_7780)
                        {
                            _8870 = _8841;
                            _8871 = _8842;
                            _8872 = _8844;
                        }
                        else
                        {
                            uint _8848 = min(min((_8845 >> 5u), TITLE_LIMIT), NULL_SLOT);
                            uint _8855 = asuint(asfloat(heap_srv_raw_nu(_8848).Load<uint>(shifted(_8848, (min(_8843, 2147483584u) >> 2u) * 4 + 0))));
                            _8870 = asuint(mad(0.00195503421127796173095703125f, float(1023u & _8855), -1.0f));
                            _8871 = asuint(mad(0.00195503421127796173095703125f, float((_8855 >> 10u) & 1023u), -1.0f));
                            _8872 = asuint(mad(0.00195503421127796173095703125f, float((_8855 >> 20u) & 1023u), -1.0f));
                        }
                        float _8873 = asfloat(_8146);
                        precise float _8874 = _8873 * _7679;
                        bool _8876 = _7679 == 0.0f;
                        float _8879 = asfloat(_8147);
                        precise float _8880 = _8879 * _7679;
                        float _8884 = asfloat(_8148);
                        precise float _8885 = _8884 * _7679;
                        precise float _8889 = _3893 - _3930;
                        precise float _8896 = 0.00999999977648258209228515625f * _1467;
                        float _8899 = (_1467 == 0.0f) ? 0.0f : _8896;
                        float _8901 = mad(asfloat(_8870), _7678, mad(asfloat(_8496), _7597, ((_8873 == 0.0f) || _8876) ? 0.0f : _8874));
                        float _8903 = mad(asfloat(_8871), _7678, mad(asfloat(_8497), _7597, ((_8879 == 0.0f) || _8876) ? 0.0f : _8880));
                        float _8905 = mad(asfloat(_8872), _7678, mad(asfloat(_8498), _7597, ((_8884 == 0.0f) || _8876) ? 0.0f : _8885));
                        precise float _8907 = (-0.00999999977648258209228515625f) + asfloat(_7473);
                        precise float _8911 = _8899 * _1021;
                        float _8915 = ((_8899 == 0.0f) || (_1021 == 0.0f)) ? 0.0f : _8911;
                        uint _8916 = asuint(_8915);
                        float _8920 = ((asuint(_8907) & 2147483647u) == 0u) ? 0.0f : max(0.0f, _8907);
                        bool _8921 = 0u == (64u & asuint(asfloat(heap_srv_raw(_7553).Load<uint>(shifted(_7553, (min(_7484, 2147483584u) >> 2u) * 4 + 0)))));
                        precise float _8922 = _8903 * _8903;
                        bool _8923 = _8903 == 0.0f;
                        precise float _8925 = _3894 - _3950;
                        float _8927 = mad(_8920, _4042, _8889);
                        uint _8933 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        float _8944 = rsqrt(mad(_8905, _8905, mad(_8901, _8901, _8923 ? 0.0f : _8922)));
                        precise float _8946 = _8944 * _8901;
                        bool _8947 = _8944 == 0.0f;
                        float _8950 = (_8947 || (_8901 == 0.0f)) ? 0.0f : _8946;
                        precise float _8951 = _8944 * _8903;
                        float _8953 = (_8947 || _8923) ? 0.0f : _8951;
                        precise float _8954 = _8905 * _8944;
                        float _8957 = ((_8905 == 0.0f) || _8947) ? 0.0f : _8954;
                        uint _8958 = 4091440799u + _995;
                        precise float _8961 = _8950 * _7629;
                        bool _8962 = _8950 == 0.0f;
                        precise float _8966 = _8950 * _7613;
                        precise float _8970 = _8950 * _7645;
                        uint _8977 = (12616645u * ((_8958 << 8u) >> 8u)) + 1468103443u;
                        bool _8983 = (1u & (asuint(asfloat(heap_srv_raw(_8933).Load<uint>(shifted(_8933, (min((_527 + 900u), 2147483584u) >> 2u) * 4 + 0)))) >> 16u)) == 1u;
                        float _8985 = mad(_7628.z, _8957, mad(_7628.y, _8953, (_8962 || (_7629 == 0.0f)) ? 0.0f : _8961));
                        float _8986 = mad(_7612.z, _8957, mad(_7612.y, _8953, (_8962 || (_7613 == 0.0f)) ? 0.0f : _8966));
                        float _8987 = mad(_7644.z, _8957, mad(_7644.y, _8953, (_8962 || (_7645 == 0.0f)) ? 0.0f : _8970));
                        precise float _8988 = _3892 - _3939;
                        uint _8991 = (_8977 >> 12u) ^ _8977;
                        uint _8995 = (12616645u * ((_8991 << 8u) >> 8u)) + ((_8958 >> 12u) ^ _8958);
                        uint _8999 = (12616645u * ((_8995 << 8u) >> 8u)) + _8991;
                        float _9007 = mad(1.1920928955078125e-07f, float((16777215u & _8995) ^ (_8995 >> 12u)), -1.0f);
                        precise float _9010 = _9007 * _1458;
                        bool _9012 = _1458 == 0.0f;
                        float _9014 = ((_9007 == 0.0f) || _9012) ? 0.0f : _9010;
                        precise float _9015 = _8985 * _8985;
                        bool _9016 = _8985 == 0.0f;
                        float _9018 = mad(1.1920928955078125e-07f, float((16777215u & _8999) ^ (_8999 >> 12u)), -1.0f);
                        precise float _9020 = _9018 * _1458;
                        float _9023 = ((_9018 == 0.0f) || _9012) ? 0.0f : _9020;
                        float _9025 = rsqrt(mad(_8987, _8987, mad(_8986, _8986, _9016 ? 0.0f : _9015)));
                        precise float _9026 = _9025 * _8985;
                        bool _9027 = _9025 == 0.0f;
                        float _9029 = (_9027 || _9016) ? 0.0f : _9026;
                        precise float _9030 = _9025 * _8986;
                        float _9033 = (_9027 || (_8986 == 0.0f)) ? 0.0f : _9030;
                        precise float _9034 = _9025 * _8987;
                        float _9037 = (_9027 || (_8987 == 0.0f)) ? 0.0f : _9034;
                        float _9038 = asfloat(_360);
                        precise float _9039 = _9038 * _9029;
                        bool _9041 = _9029 == 0.0f;
                        precise float _9044 = _8927 * _9029;
                        float _9048 = asfloat(_359);
                        float _9051 = asfloat(_361);
                        precise float _9053 = mad(_9051, _9037, mad(_9048, _9033, ((_9038 == 0.0f) || _9041) ? 0.0f : _9039)) * 2.0f;
                        float _9055 = mad(mad(_8920, _4047, _8925), _9037, mad(mad(_8920, _4038, _8988), _9033, ((_8927 == 0.0f) || _9041) ? 0.0f : _9044));
                        uint _9056 = 2u | _351;
                        precise float _9057 = (-0.0f) - _9053;
                        float _9058 = mad(_9057, _9033, _9048);
                        float _9060 = mad(_9057, _9029, _9038);
                        float _9062 = mad(_9057, _9037, _9051);
                        precise float _9064 = (-0.0f) - _9023;
                        precise float _9066 = _9058 * _9029;
                        bool _9067 = _9058 == 0.0f;
                        precise float _9070 = _9060 * _9037;
                        bool _9071 = _9060 == 0.0f;
                        precise float _9075 = _9062 * _9033;
                        bool _9076 = _9062 == 0.0f;
                        precise float _9080 = (-0.0f) - _9014;
                        float _9081 = mad(_9080, _9014, mad(_9064, _9023, 1.0f));
                        uint _9082 = asuint(_9081);
                        precise float _9083 = (-0.0f) - ((_9067 || _9041) ? 0.0f : _9066);
                        float _9084 = mad(_9060, _9033, _9083);
                        precise float _9085 = (-0.0f) - ((_9071 || (_9037 == 0.0f)) ? 0.0f : _9070);
                        float _9086 = mad(_9062, _9029, _9085);
                        precise float _9087 = (-0.0f) - ((_9076 || (_9033 == 0.0f)) ? 0.0f : _9075);
                        float _9088 = mad(_9058, _9037, _9087);
                        float _9097 = sqrt((((981668463u | _9082) & 2147483647u) == 0u) ? asfloat(981668463u & _9082) : max(0.001000000047497451305389404296875f, _9081));
                        precise float _9098 = _9097 * _9058;
                        bool _9099 = _9097 == 0.0f;
                        precise float _9102 = _9097 * _9060;
                        precise float _9105 = _9097 * _9062;
                        precise float _9111 = _9086 * _9062;
                        precise float _9115 = (-0.0f) - (((_9086 == 0.0f) || _9076) ? 0.0f : _9111);
                        precise float _9117 = _9084 * _9060;
                        float _9121 = mad(_9023, mad(_9084, _9058, _9115), mad(_9014, _9088, (_9099 || _9071) ? 0.0f : _9102));
                        precise float _9122 = (-0.0f) - (((_9084 == 0.0f) || _9071) ? 0.0f : _9117);
                        precise float _9124 = _9088 * _9058;
                        precise float _9128 = _9121 * _9121;
                        bool _9129 = _9121 == 0.0f;
                        float _9131 = mad(_9023, mad(_9088, _9062, _9122), mad(_9014, _9086, (_9099 || _9067) ? 0.0f : _9098));
                        precise float _9132 = (-0.0f) - (((_9088 == 0.0f) || _9067) ? 0.0f : _9124);
                        float _9135 = mad(_9023, mad(_9086, _9060, _9132), mad(_9014, _9084, (_9099 || _9076) ? 0.0f : _9105));
                        float _9137 = rsqrt(mad(_9135, _9135, mad(_9131, _9131, _9129 ? 0.0f : _9128)));
                        precise float _9138 = _9121 * _9137;
                        bool _9139 = _9137 == 0.0f;
                        float _9141 = (_9129 || _9139) ? 0.0f : _9138;
                        precise float _9143 = _9131 * _9137;
                        float _9146 = ((_9131 == 0.0f) || _9139) ? 0.0f : _9143;
                        precise float _9148 = _9135 * _9137;
                        float _9151 = ((_9135 == 0.0f) || _9139) ? 0.0f : _9148;
                        precise float _9153 = _9141 * _9029;
                        bool _9159 = 0.0f > mad(_9151, _9037, mad(_9146, _9033, ((_9141 == 0.0f) || _9041) ? 0.0f : _9153));
                        uint _9188;
                        uint _9189;
                        if (_8921 ? false : (!_8983))
                        {
                            _9188 = _8916;
                            _9189 = _9056;
                        }
                        else
                        {
                            precise float _9167 = _8915 * _8915;
                            uint _9175 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                            bool _9183 = asfloat(heap_srv_raw(_9175).Load<uint>(shifted(_9175, (min((_527 + 884u), 2147483584u) >> 2u) * 4 + 0))) < ((_8915 == 0.0f) ? 0.0f : _9167);
                            bool _9185 = _8921 ? _9183 : (_8983 && _9183);
                            _9188 = _9185 ? _8916 : 0u;
                            _9189 = _9185 ? _9056 : (6u | _351);
                        }
                        uint _9198 = 3899767858u + _995;
                        uint _9203 = (12616645u * ((_9198 << 8u) >> 8u)) + 1606886538u;
                        uint _9211 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
                        uint _9224 = (12616645u * ((((_9203 >> 12u) ^ _9203) << 8u) >> 8u)) + ((_9198 >> 12u) ^ _9198);
                        float _9229 = float((16777215u & _9224) ^ (_9224 >> 12u));
                        precise float _9230 = 5.9604644775390625e-08f * _9229;
                        bool _9233 = asfloat(heap_srv_raw(_9211).Load<uint>(shifted(_9211, (min((_527 + 888u), 2147483584u) >> 2u) * 4 + 0))) >= ((_9229 == 0.0f) ? 0.0f : _9230);
                        _10057 = _9233 ? (8u | _9189) : _9189;
                        _10060 = _9159 ? asuint(_9058) : asuint(_9146);
                        _10063 = _9159 ? asuint(_9060) : asuint(_9141);
                        _10066 = _9159 ? asuint(_9062) : asuint(_9151);
                        _10069 = _9188;
                        _10072 = asuint(mad(_9055, _9033, _3939));
                        _10075 = asuint(mad(_9055, _9029, _3930));
                        _10078 = asuint(mad(_9055, _9037, _3950));
                        _10081 = uint(_9233);
                    }
                    else
                    {
                        _10057 = _351;
                        _10060 = _359;
                        _10063 = _360;
                        _10066 = _361;
                        _10069 = _362;
                        _10072 = _369;
                        _10075 = _370;
                        _10078 = _371;
                        _10081 = 0u;
                    }
                    _10058 = _10057;
                    _10061 = _10060;
                    _10064 = _10063;
                    _10067 = _10066;
                    _10070 = _10069;
                    _10073 = _10072;
                    _10076 = _10075;
                    _10079 = _10078;
                    _10082 = _10081;
                }
                else
                {
                    _10058 = _351;
                    _10061 = _359;
                    _10064 = _360;
                    _10067 = _361;
                    _10070 = _362;
                    _10073 = _369;
                    _10076 = _370;
                    _10079 = _371;
                    _10082 = 0u;
                }
                _10059 = _10058;
                _10062 = _10061;
                _10065 = _10064;
                _10068 = _10067;
                _10071 = _10070;
                _10074 = _10073;
                _10077 = _10076;
                _10080 = _10079;
                _10083 = _10082;
            }
            _9236 = _10059;
            _9237 = _10062;
            _9238 = _10065;
            _9239 = _10068;
            _9240 = _10071;
            _9241 = _10074;
            _9242 = _10077;
            _9243 = _10080;
            _9244 = _10083;
        }
        uint _9251 = min(asuint(asfloat(_35.Load<uint>((_519 >> 2u) * 4 + 0))), NULL_SLOT);
        uint _9384;
        if ((asuint(asfloat(heap_srv_raw(_9251).Load<uint>(shifted(_9251, (min((_527 + 900u), 2147483584u) >> 2u) * 4 + 0)))) & 16u) == 0u)
        {
            _9384 = _358;
        }
        else
        {
            uint _9373;
            if (1u == (1u & (_9236 >> 2u)))
            {
                uint _9268 = min((((_132 + 1600u) >> 5u) << 2u), 2147483584u);
                uint _9274 = min(asuint(asfloat(_35.Load<uint>((_9268 >> 2u) * 4 + 0))), NULL_SLOT);
                float _9293 = asfloat(heap_srv_raw(_9274).Load<uint>(shifted(_9274, (min(640u, 2147483584u) >> 2u) * 4 + 0)));
                float _9299 = asfloat(heap_srv_raw(_9274).Load<uint>(shifted(_9274, (min(644u, 2147483584u) >> 2u) * 4 + 0)));
                precise float _9301 = (-0.0f) - _9293;
                float _9302 = mad(asfloat(_9242), _9301, asfloat(heap_srv_raw(_9274).Load<uint>(shifted(_9274, (min(636u, 2147483584u) >> 2u) * 4 + 0))));
                float _9304 = mad(_9293, asfloat(_9241), asfloat(heap_srv_raw(_9274).Load<uint>(shifted(_9274, (min(632u, 2147483584u) >> 2u) * 4 + 0))));
                precise float _9305 = 1.0f / _9299;
                precise float _9306 = _9299 + (-1.0f);
                float _9307 = mad(_9302, 2.0f, -1.0f);
                float _9308 = mad(_9304, 2.0f, -1.0f);
                precise float _9309 = _9307 * _9307;
                precise float _9314 = _9306 + sqrt(mad(_9308, _9308, (_9307 == 0.0f) ? 0.0f : _9309));
                precise float _9315 = (-0.0f) - _9314;
                precise float _9316 = _9315 * _9305;
                precise float _9321 = (((_9315 == 0.0f) || (_9305 == 0.0f)) ? 0.0f : _9316) + 1.0f;
                float _9322 = clamp(_9321, 0.0f, 1.0f);
                uint _10056;
                if (0.0f < _9322)
                {
                    uint _9329 = min(asuint(asfloat(_35.Load<uint>((_9268 >> 2u) * 4 + 0))), NULL_SLOT);
                    precise float _9356 = asfloat(heap_srv_raw(_9329).Load<uint>(shifted(_9329, (min(652u, 2147483584u) >> 2u) * 4 + 0))) + _9302;
                    precise float _9357 = asfloat(heap_srv_raw(_9329).Load<uint>(shifted(_9329, (min(648u, 2147483584u) >> 2u) * 4 + 0))) + _9304;
                    float _9363 = mad(heap_tex2d(min(asuint(asfloat(_35.Load<uint>((min((((_98 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).SampleLevel(_57, float2(_9357, _9356), 0.0f).x, 2.0f, -1.0f);
                    precise float _9364 = _9322 * _9363;
                    precise float _9369 = 127.0f * (((_9322 == 0.0f) || (_9363 == 0.0f)) ? 0.0f : _9364);
                    precise float _9371 = _9369 + 127.0f;
                    _10056 = asuint(_9371);
                }
                else
                {
                    _10056 = 1123942400u;
                }
                _9373 = _10056;
            }
            else
            {
                _9373 = 1123942400u;
            }
            _9384 = (_358 & 16777215u) | (uint(min(max(round(asfloat(_9373)), 0.0f), 255.0f)) << 24u);
        }
        uint _9385 = _348 * 96u;
        uint _9391 = min(asuint(asfloat(_35.Load<uint>((_122 >> 2u) * 4 + 0))), NULL_SLOT);
        uint _9394 = min(_9385, 2147483584u) >> 2u;
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, _9394 * 4 + 0), _9241);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9394 + 1u) * 4 + 0), _9242);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9394 + 2u) * 4 + 0), _9243);
        uint _9402 = min((_9385 + 12u), 2147483584u) >> 2u;
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, _9402 * 4 + 0), _366);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9402 + 1u) * 4 + 0), _367);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9402 + 2u) * 4 + 0), _368);
        uint _9410 = min((_9385 + 24u), 2147483584u) >> 2u;
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, _9410 * 4 + 0), _363);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9410 + 1u) * 4 + 0), _364);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9410 + 2u) * 4 + 0), _365);
        uint _9418 = min((_9385 + 36u), 2147483584u) >> 2u;
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, _9418 * 4 + 0), _9237);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9418 + 1u) * 4 + 0), _9238);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9418 + 2u) * 4 + 0), _9239);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9418 + 3u) * 4 + 0), _9240);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (min((_9385 + 52u), 2147483584u) >> 2u) * 4 + 0), _9384);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (min((_9385 + 56u), 2147483584u) >> 2u) * 4 + 0), _357);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (min((_9385 + 60u), 2147483584u) >> 2u) * 4 + 0), _356);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (min((_9385 + 64u), 2147483584u) >> 2u) * 4 + 0), _355);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (min((_9385 + 68u), 2147483584u) >> 2u) * 4 + 0), _354);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (min((_9385 + 72u), 2147483584u) >> 2u) * 4 + 0), _349);
        uint _9452 = min((_9385 + 76u), 2147483584u) >> 2u;
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, _9452 * 4 + 0), _9236);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9452 + 1u) * 4 + 0), _352);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (_9452 + 2u) * 4 + 0), _353);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (min((_9385 + 88u), 2147483584u) >> 2u) * 4 + 0), _350);
        heap_uav_raw(_9391).Store<uint>(shifted(_9391, (min((_9385 + 92u), 2147483584u) >> 2u) * 4 + 0), _347);
        _9466 = _9244;
    }
    else
    {
        _9466 = 0u;
    }
    GroupMemoryBarrierWithGroupSync();
    bool _9473 = 0u != _9466;
    uint _9477 = _145 + (_140 >> 5u);
    _61[_9477] = WaveActiveBallot(true).x;
    GroupMemoryBarrierWithGroupSync();
    uint _9479 = _145 + 1u;
    uint _9482 = _61[_145];
    uint _9483 = _61[_9479];
    GroupMemoryBarrierWithGroupSync();
    uint _9485 = firstbitlow(_9483);
    uint _9493 = (_140 < 32u) ? 0u : (_140 - 32u);
    _61[_9477] = WaveActiveBallot(_9473).x;
    GroupMemoryBarrierWithGroupSync();
    uint _9504 = _61[_145];
    uint _9505 = _61[_9479];
    GroupMemoryBarrierWithGroupSync();
    if (((_9482 != 0u) ? firstbitlow(_9482) : ((_9483 == 0u) ? _9485 : (_9485 + 32u))) == (countbits((_9493 >= 32u) ? 4294967295u : ((1u << (_9493 & 31u)) - 1u)) + countbits((_140 >= 32u) ? 4294967295u : ((1u << (_140 & 31u)) - 1u))))
    {
        uint _9526;
        heap_uav_raw(min(asuint(asfloat(_35.Load<uint>((min((((_98 + 352u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).InterlockedAdd(shifted(min(asuint(asfloat(_35.Load<uint>((min((((_98 + 352u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT), (min((_99 * 4u), 2147483584u) >> 2u) * 4 + 0), -(countbits(_9504) + countbits(_9505)), _9526);
    }
}

[WaveSize(32)]
[numthreads(64, 1, 1)]
void main(SPIRV_Cross_Input stage_input)
{
    gl_WorkGroupID = stage_input.gl_WorkGroupID;
    comp_main();
}
