// 5f13c9550dc4ab39, compute: IrradianceCache_ShadowTrace.
//
// The layer's translation of the console program with its query sites as host ray queries (the translator's
// substitution of the walks, emit/sites.rs, by the program's entry in emit/sites/table.rs), turned into
// HLSL (dxil-spirv, then SPIRV-Cross) with its bindings restored as
// the translation makes them (README "Bindings"): heap views through ResourceDescriptorHeap typed as the
// translation's handles, at the slots it reads from the table lists (t252 space1), with this host's view
// heap clamps (null slot 999999); user data b0 space0, 16 dwords as the translation without a table entry
// numbers them (the substituted translation numbers every dword the code reads the same); each RayQuery
// with the flags the DXIL allocates it with; [WaveSize(32)] [numthreads(32, 1, 1)]; the structure views in
// 5f13c9550dc4ab39.compute.views (view 0 at t248 space1, table at root parameter 1 dword 32). Every name is
// a number of the decompile. Each TraceRayInline is marked with its site.
//
// The reading of the sites:
//
// # Query sites: 5f13c9550dc4ab39 (IrradianceCache_ShadowTrace) [V unless marked]
// Offsets are the console program's. Branch targets are offset + 4 + 4 · simm16. Wave32, 64-bit form,
// one node test (0x618), one site, no body. f607780aa8e502d0's near site without the far one; the code before the walk
// differs only in register allocation and the far query's setup.
//
// ## Resources
// - Slot 1 (the table at s5, s[24:25]): +0x40 count buffer (0x28); +0x20 CB s[0:3] (0x54; +0x110 the light vector);
//   +0x80 structure view s[16:19] (0x5c); +0xa0 index buffer (0x84, read only when s6 != 16); +0xc0 output UAV s[8:11]
//   (0x6c, store 0xb04); +0xe0 CB s[12:15] (0x74; +0x14 a row length, +0x44 t max); +0x00 probe list (0x114).
// - Slot 0 (the table at s4): +0x280 CB s[20:23] (0x64; +0x58c two grid dims, +0x594/+0x5f0 per-cascade
//   origin and spacing [I]).
//
// ## Prologue
// - Lanes: group · 32 + lane < count buffer [s6] (0x30-0x48). Probe index v0 = the lane's index, or from the index
//   buffer (0x84-0x110), then from the probe list's word bits 0-27, cascade bits 29-31 (0x114-0x138).
// - Origin v9, v7, v8 (0x380-0x394): the probe's grid cell (divisions by the dims, 0x190-0x2f4) mapped to [-1, 1]
//   and scaled by the cascade's row (0x154, 0x15c) [I: a probe position on a cascade grid]. Copied to v16, v41, v46.
// - Direction v17, v5, v45 = -(CB +0x110 .xyz) (0x1b8, 0x1c0, 0x34c); copied to v24, v40, v23.
// - t max v12 = CB(+0xe0) +0x44 (0x2d8, 0x3a4).
//
// ## The site
// | | |
// |---|---|
// | View | table +0x80, `s_load_dwordx4 s[16:19]` at 0x5c; base (s16 & ~0xff, s17 & 0xff) |
// | Root | `global_load_dword v2` at 0x17c, header +48 (s18 \| 48); copied to v28 (0x3b0) |
// | E, X | E 0x3c8 (from the `s_branch` at 0x3bc). The head 0x3c0 (`s_and_b32 exec_lo, s0, s6`) is reached only by the back edge `s_cbranch_scc1` at 0xacc. X 0xad0 (puts back EXEC saved in s5 at 0x378) |
// | Node test | 0x618 `image_bvh64_intersect_ray v[32:35], [v32, v33, v12, v16, v41, v46, v24, v40, v23, v34, v35, v36]`; descriptor the constant (0, 0x80000000, -1, 0x890003ff), 0x5e0-0x5f8; node address (base >> 8) << 5 plus the pointer (0x5ec, 0x60c) |
// | Ray | t max v12; origin v16, v41, v46; direction v24, v40, v23 |
// | Mask | instance +48 (`global_load_dwordx4 v[19:22]` at 0x674, `|48`), bit 30 (0x760-0x77c): 0x40 |
// | Culling | state word v15 bits 2-3 = the instance's cull bits times the constant 0 (0x8d8): none |
// | Opacity | the triangle path (0x938-0x99c) has no opaque test: force opaque |
// | Triangle test | t = v32 / v33 (0x960-0x964); rejected when t < 0 (0x970), the cull product < 0 (0x980), or t >= v12 (0x988). Taken: v10 = v3 (the triangle's pointer, 0x690), v12 = t, v26 = 0 |
// | First hit | v26 != 3 leaves the loop (0xac0-0xacc): a commit ends the lane's walk |
// | t min | 0 |
// | Outputs | v10: the committed triangle's node pointer, 0 before the walk (0x354, 0x398): Hit |
// | Field loads | none outside W |
//
// ## After X
// v2..v5 = 0.5 where v10 == 0, else 0 (0xadc-0xaf0); stored to slot 1 +0xc0 at probe + row · v1 (0xb04). Nothing else
// of W is read.

#include "view_heap_layout.hlsli"

static uint _160;

ByteAddressBuffer table_lists : register(t252, space1);
ByteAddressBuffer view_shifts : register(t253, space1);
cbuffer _35_37 : register(b0, space0)
{
    float4 _37_m0[4] : packoffset(c0);
};

// The host top level of structure view 0 (table at root parameter 1, dword 32; site 1).
uniform RaytracingAccelerationStructure _31 : register(t248, space1);

// The views the code takes from the view heap by index, typed as the translation's handles.
Buffer<float4> heap_Buffer_float4(uint i) { Buffer<float4> r = ResourceDescriptorHeap[i]; return r; }
ByteAddressBuffer heap_ByteAddressBuffer(uint i) { ByteAddressBuffer r = ResourceDescriptorHeap[i]; return r; }
RWBuffer<float4> heap_RWBuffer_float4(uint i) { RWBuffer<float4> r = ResourceDescriptorHeap[i]; return r; }

static uint3 gl_WorkGroupID;
static uint gl_LocalInvocationIndex;
struct SPIRV_Cross_Input
{
    uint3 gl_WorkGroupID : SV_GroupID;
    uint gl_LocalInvocationIndex : SV_GroupIndex;
};

groupshared uint _41[512];
static RayQuery<RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES> _531;

void comp_main()
{
    uint _59 = WaveReadLaneFirst(gl_LocalInvocationIndex);
    uint4 _70 = asuint(_37_m0[1u]);
    uint _71 = _70.y;
    uint _72 = _70.z;
    uint _94 = ((gl_WorkGroupID.x + asuint(_37_m0[3u]).x) << 5u) + (((_59 & 4294967264u) + WaveGetLaneIndex()) % 32u);
    if (asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_71 + 64u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(_72, 134217727u)).x) > _94)
    {
        uint _226;
        uint _227;
        if (_72 != 16u)
        {
            uint _221 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min(((_71 >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(_94, 134217727u)).x);
            _226 = 268435455u & _221;
            _227 = _221 >> 29u;
        }
        else
        {
            uint _136 = asuint(heap_Buffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_71 + 160u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT)).Load(min(_94, 134217727u)).x);
            uint _146 = asuint(asfloat(table_lists.Load<uint>((min((((_71 + 224u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
            bool _149 = (_146 >> 31u) != 0u;
            uint _154 = min((_149 ? HEAP_VIEW_SLOT : _146), NULL_SLOT);
            uint _169 = asuint(asfloat(uint2(_160, heap_ByteAddressBuffer(_154).Load<uint>(((min(((_149 ? (_146 << 4u) : 0u) + 16u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y);
            precise float _172 = 1.0f / float(_169);
            precise float _174 = 4294966784.0f * _172;
            uint _180 = WaveReadLaneFirst(uint((_172 == 0.0f) ? 0.0f : _174));
            uint _194 = uint((uint64_t(_136) * uint64_t(_180 + uint((uint64_t(_180) * uint64_t((-_169) * _180)) >> 32ull))) >> 32ull);
            uint _197 = _136 - (_194 * _169);
            bool _198 = _169 <= _197;
            uint _200 = _198 ? (1u + _194) : _194;
            uint _201 = _198 ? (_197 - _169) : _197;
            bool _203 = _169 <= _201;
            _226 = _203 ? (_201 - _169) : _201;
            _227 = _203 ? (1u + _200) : _200;
        }
        uint _228 = _227 << 4u;
        uint _229 = 1428u + _228;
        uint _235 = asuint(asfloat(table_lists.Load<uint>((min((((_70.x + 640u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _244 = asuint(asfloat(view_shifts.Load<uint>((min((min(_235, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _245 = _229 + _244;
        uint _248 = min(_235, NULL_SLOT);
        uint _251 = min(((_245 < _244) ? _229 : _245), 2147483584u) >> 2u;
        float4 _264 = asfloat(uint4(heap_ByteAddressBuffer(_248).Load<uint>(_251 * 4 + 0), heap_ByteAddressBuffer(_248).Load<uint>((_251 + 1u) * 4 + 0), heap_ByteAddressBuffer(_248).Load<uint>((_251 + 2u) * 4 + 0), heap_ByteAddressBuffer(_248).Load<uint>((_251 + 3u) * 4 + 0)));
        float _268 = _264.w;
        uint _269 = 1520u + _228;
        uint _271 = _269 + _244;
        uint _279 = 1420u + _244;
        uint _288 = asuint(asfloat(heap_ByteAddressBuffer(_248).Load<uint>((min(((_279 < _244) ? 1420u : _279), 2147483584u) >> 2u) * 4 + 0)));
        uint _289 = 1424u + _244;
        uint _298 = asuint(asfloat(heap_ByteAddressBuffer(_248).Load<uint>((min(((_289 < _244) ? 1424u : _289), 2147483584u) >> 2u) * 4 + 0)));
        uint _303 = asuint(asfloat(table_lists.Load<uint>((min((((_71 + 32u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _304 = min(_303, NULL_SLOT);
        uint _313 = asuint(asfloat(view_shifts.Load<uint>((min((min(_303, 2097151u) << 2u), 2147483584u) >> 2u) * 4 + 0)));
        uint _314 = 272u + _313;
        uint _323 = 276u + _313;
        uint _332 = 280u + _313;
        uint _343 = _298 * _288;
        precise float _346 = 1.0f / float(_298);
        precise float _349 = 1.0f / float(_288);
        precise float _350 = 1.0f / float(_343);
        precise float _351 = 0.0f - asfloat(heap_ByteAddressBuffer(_304).Load<uint>((min(((_332 < _313) ? 280u : _332), 2147483584u) >> 2u) * 4 + 0));
        precise float _352 = 0.0f - asfloat(heap_ByteAddressBuffer(_304).Load<uint>((min(((_314 < _313) ? 272u : _314), 2147483584u) >> 2u) * 4 + 0));
        precise float _353 = 4294966784.0f * _346;
        bool _354 = _346 == 0.0f;
        precise float _356 = 4294966784.0f * _349;
        bool _357 = _349 == 0.0f;
        precise float _359 = 4294966784.0f * _350;
        uint _365 = WaveReadLaneFirst(uint(_354 ? 0.0f : _353));
        uint _373 = WaveReadLaneFirst(uint(_357 ? 0.0f : _356));
        uint64_t _374 = uint64_t(_226);
        uint _378 = uint((_374 * uint64_t(_365 + uint((uint64_t(_365) * uint64_t((-_298) * _365)) >> 32ull))) >> 32ull);
        uint _379 = WaveReadLaneFirst(uint((_350 == 0.0f) ? 0.0f : _359));
        uint _396 = _226 - (_378 * _298);
        bool _397 = _298 <= _396;
        uint _399 = _397 ? (1u + _378) : _378;
        uint _400 = _397 ? (_396 - _298) : _396;
        bool _402 = _298 <= _400;
        uint _403 = _402 ? (1u + _399) : _399;
        uint _407 = uint((_374 * uint64_t(_379 + uint((uint64_t(_379) * uint64_t((-_343) * _379)) >> 32ull))) >> 32ull);
        uint _415 = _226 - (_407 * _343);
        uint _416 = _403 - (uint((uint64_t(_403) * uint64_t(_373 + uint((uint64_t(_373) * uint64_t((-_288) * _373)) >> 32ull))) >> 32ull) * _288);
        bool _418 = _343 <= _415;
        uint _421 = _418 ? (1u + _407) : _407;
        uint _423 = (_288 <= _416) ? (_416 - _288) : _416;
        uint _434 = min((((_71 + 224u) >> 5u) << 2u), 2147483584u);
        uint _439 = asuint(asfloat(table_lists.Load<uint>((_434 >> 2u) * 4 + 0)));
        bool _441 = (_439 >> 31u) != 0u;
        uint _445 = min((_441 ? HEAP_VIEW_SLOT : _439), NULL_SLOT);
        float2 _454 = asfloat(uint2(_160, heap_ByteAddressBuffer(_445).Load<uint>(((min(((_441 ? (_439 << 4u) : 0u) + 64u), 2147483584u) >> 2u) + 1u) * 4 + 0)));
        float _455 = _454.y;
        precise float _469 = 0.5f + float(_402 ? (_400 - _298) : _400);
        precise float _472 = 0.5f + float((_288 <= _423) ? (_423 - _288) : _423);
        precise float _473 = 0.5f + float((_343 <= (_418 ? (_415 - _343) : _415)) ? (1u + _421) : _421);
        precise float _474 = _469 * _346;
        _41[(countbits((WaveGetLaneIndex() >= 32u) ? 4294967295u : ((1u << (WaveGetLaneIndex() & 31u)) - 1u)) << 2u) >> 2u] = 4294967295u;
        precise float _481 = _472 * _349;
        precise float _485 = _473 * _349;
        precise float _492 = 0.0f - asfloat(heap_ByteAddressBuffer(_304).Load<uint>((min(((_323 < _313) ? 276u : _323), 2147483584u) >> 2u) * 4 + 0));
        float _495 = mad(_268, mad(((_472 == 0.0f) || _357) ? 0.0f : _481, 2.0f, -1.0f), _264.y);
        float _496 = mad(asfloat(heap_ByteAddressBuffer(_248).Load<uint>((min(((_271 < _244) ? _269 : _271), 2147483584u) >> 2u) * 4 + 0)), mad(((_469 == 0.0f) || _354) ? 0.0f : _474, 2.0f, -1.0f), _264.z);
        float _497 = mad(_268, mad(((_473 == 0.0f) || _357) ? 0.0f : _485, 2.0f, -1.0f), _264.x);
        bool _538;
        if (((((((0.0f <= _455) && (!(isnan(_497) || isnan(_497)))) && (!(isnan(_495) || isnan(_495)))) && (!(isnan(_496) || isnan(_496)))) && (!(isnan(_352) || isnan(_352)))) && (!(isnan(_492) || isnan(_492)))) && (!(isnan(_351) || isnan(_351))))
        {
            RayDesc _1ident = {float3(_497, _495, _496), 0.0f, float3(_352, _492, _351), _455};
            // Site 1 (console entry 0x3c8): structure view 0, flags RAY_FLAG_FORCE_OPAQUE | RAY_FLAG_ACCEPT_FIRST_HIT_AND_END_SEARCH, mask 0x40.
            _531.TraceRayInline(_31, 5u | RAY_FLAG_SKIP_PROCEDURAL_PRIMITIVES, 64u, _1ident);
            bool _535;
            do
            {
                _535 = _531.Proceed();
            } while (_535);
            uint _536 = _531.CommittedStatus();
            _538 = _536 == 1u;
        }
        else
        {
            _538 = false;
        }
        uint _545 = asuint(asfloat(table_lists.Load<uint>((_434 >> 2u) * 4 + 0)));
        bool _547 = (_545 >> 31u) != 0u;
        uint _551 = min((_547 ? HEAP_VIEW_SLOT : _545), NULL_SLOT);
        heap_RWBuffer_float4(min(asuint(asfloat(table_lists.Load<uint>((min((((_71 + 192u) >> 5u) << 2u), 2147483584u) >> 2u) * 4 + 0))), NULL_SLOT))[min(((asuint(asfloat(uint2(_160, heap_ByteAddressBuffer(_551).Load<uint>(((min(((_547 ? (_545 << 4u) : 0u) + 16u), 2147483584u) >> 2u) + 1u) * 4 + 0))).y) * _227) + _226), 134217727u)] = asfloat((0u == uint(_538)) ? 1056964608u : 0u).xxxx;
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
