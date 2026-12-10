//! Typed buffer accesses as the console's buffer unit makes them, after
//! cool_fox 9a6c829d6 (whose `valu_tests` these follow):
//!
//! - Normalized buffer codes load as the float nearest their quotient
//!   (`lower.rs` `norm_quotient`, `exact_norm`; VIctory da82e444). The
//!   method itself is checked for every code of every width it takes, on
//!   the CPU, by a model of the emitted arithmetic (`u32` integers,
//!   conversions of integers below 2^24 to `f32`).
//! - d16 data through a typed view of an integer format the program picks
//!   from the view heap keeps its 16 bits (`lower.rs` `integer_view`,
//!   `shader.rs` `VIEW_INTEGER`; VIctory 4243a96a).
//!
//! On Windows, synthetic console programs are translated and run on the
//! host GPU and on WARP, their results compared bit for bit.

/// `(Q, r)`: `Q = floor(a * 2^32 / d)` as the translation computes it in
/// 32 bits, `d = 2^w - 1`, and the remainder of `a * (2^32 mod d)` by `d`.
fn quotient(a: u32, w: u32) -> (u32, u32) {
    let d = (1u64 << w) - 1;
    let (kk, r) = ((1u64 << 32) / d, (1u64 << 32) % d);
    let mut q = a.wrapping_mul(kk as u32);
    let mut rem = a;
    if r != 1 {
        let t = a.wrapping_mul(r as u32);
        q = q.wrapping_add(t / d as u32);
        rem = t % d as u32;
    }
    (q, rem)
}

/// A model of `Lower::norm_quotient` (widths but 11 and 12).
fn model_quotient(a: u32, w: u32) -> u32 {
    let (q, _) = quotient(a, w);
    let top = ((q >> 8) as f32).to_bits();
    let e = top >> 23;
    let shift = if q < 1 << 24 { 0 } else { e.wrapping_sub(127 + 15) };
    let up = (q << 1) >> shift & 1;
    let m = (q >> shift) + up;
    let scale = f32::from_bits((shift + 127 - 32) << 23);
    (m as f32 * scale).to_bits()
}

/// A model of `Lower::exact_norm`.
fn model_exact(a: u32, w: u32) -> u32 {
    let d = (1u64 << w) - 1;
    let kk = (1u64 << 32) / d;
    let (mut q, mut rem) = quotient(a, w);
    let mut bias = 127 + 23 - 32u32;
    if kk < 1 << 24 && q < 1 << 24 {
        let t = rem << 8;
        q = (q << 8) | (t / d as u32);
        rem = t % d as u32;
        bias = 127 + 23 - 40;
    }
    let shift = 1 + (25..32).filter(|&bit| q >= 1 << bit).count() as u32;
    let mant = q >> shift;
    let half = q >> (shift - 1) & 1;
    let rest = (q & ((1 << (shift - 1)) - 1)) | rem;
    let up = half & if rest != 0 { 1 } else { mant & 1 };
    let mant = mant + up;
    let carry = mant >> 24;
    let mant = mant >> carry;
    let bits = (bias + shift + carry) << 23 | (mant & 0x7F_FFFF);
    if a == 0 { 0 } else { bits }
}

/// The bits of the float nearest to `a / d`, ties to even, by exact
/// integer comparison of the candidates around the host's quotient.
fn nearest(a: u32, d: u32) -> u32 {
    if a == 0 {
        return 0;
    }
    let f = (f64::from(a) / f64::from(d)) as f32;
    // |m * 2^e * d - a| as an exact rational over 2^-e: compare
    // |m * d - a * 2^-e| at a common scale (the floats here lie in (0, 1)).
    let error = |bits: u32| -> u128 {
        let (exp, frac) = (bits >> 23 & 0xFF, bits & 0x7F_FFFF);
        let m = u128::from(frac | 0x80_0000);
        let k = 150 - exp; // value = m / 2^k
        let lhs = m * u128::from(d);
        let rhs = u128::from(a) << k;
        lhs.abs_diff(rhs)
    };
    let b = f.to_bits();
    let mut best = b;
    for c in [b - 1, b + 1] {
        let (ec, eb) = (error(c), error(best));
        if ec < eb || (ec == eb && c & 1 == 0) {
            best = c;
        }
    }
    best
}

/// Every code of every width from 2 to 16 gives the nearest float by the
/// method `norm_quotient` takes for its width, and by `exact_norm` for any.
#[test]
fn normalized_quotients_are_nearest_for_every_code() {
    for w in 2..=16u32 {
        let d = (1u32 << w) - 1;
        for a in 0..d {
            let want = nearest(a, d);
            let exact = model_exact(a, w);
            assert_eq!(exact, want, "exact_norm: {w}-bit code {a}: {exact:#010x}, want {want:#010x}");
            if !matches!(w, 11 | 12) {
                let got = model_quotient(a, w);
                assert_eq!(got, want, "norm_quotient: {w}-bit code {a}: {got:#010x}, want {want:#010x}");
            }
        }
    }
}

#[cfg(windows)]
mod gpu {
    use windows::Win32::Graphics::Direct3D::D3D_FEATURE_LEVEL_12_0;
    use windows::Win32::Graphics::Direct3D12::*;
    use windows::Win32::Graphics::Dxgi::Common::*;
    use windows::Win32::Graphics::Dxgi::*;
    use windows::core::Interface;

    use super::super::host::Host;
    use super::super::{HostShader, lower, validator};
    use crate::native::{ComputeIo, HwStage, NativeProgram, ResourceType, RootParam, RootType, StageIo, UsedResource};
    use crate::{io, ir, resource, structure};

    const S_ENDPGM: u32 = 0xBF81_0000;

    /// SOP1 `s_mov_b32 sdst, src0`.
    const fn s_mov_b32(sdst: u8, src0: u8) -> u32 {
        0xBE80_0000 | (sdst as u32) << 16 | 0x03 << 8 | src0 as u32
    }

    /// SMEM `s_load_dwordx4 s[dst:dst+3], s[base:base+1], 0` (soffset = null).
    const fn s_load_dwordx4(dst: u8, base: u8) -> [u32; 2] {
        [0x3D << 26 | 0x02 << 18 | (dst as u32) << 6 | (base as u32 >> 1), 125 << 25]
    }

    /// VOP1 `op vdst, src0` (`src0`: 0..105 = SGPR, 256..511 = VGPR).
    const fn vop1(op: u16, vdst: u8, src0: u16) -> u32 {
        0x7E00_0000 | (vdst as u32) << 17 | (op as u32) << 9 | (src0 as u32 & 0x1FF)
    }

    /// MUBUF `buffer_store_dword vdata, off, s[srsrc:srsrc+3], 0 offset:byte_off`.
    const fn buffer_store_dword(vdata: u8, srsrc: u8, byte_off: u16) -> [u32; 2] {
        [
            0x38 << 26 | 0x1C << 18 | (byte_off as u32 & 0xFFF),
            0x80 << 24 | ((srsrc as u32 >> 2) & 0x1F) << 16 | (vdata as u32) << 8,
        ]
    }

    /// MTBUF `op vdata, off, s[srsrc:srsrc+3], 0 format:format` (at byte 0).
    const fn mtbuf(op: u8, vdata: u8, srsrc: u8, format: u8) -> [u32; 2] {
        [
            0x3A << 26 | (format as u32 & 0x7F) << 19 | (op as u32 & 7) << 16,
            0x80 << 24 | (op as u32 >> 3 & 1) << 21 | (srsrc as u32 >> 2 & 0x1F) << 16 | (vdata as u32) << 8,
        ]
    }

    const fn sgpr(n: u8) -> u16 {
        n as u16
    }

    const fn vgpr(n: u8) -> u16 {
        256 + n as u16
    }

    /// MUBUF `op vdata, vaddr, s[srsrc:srsrc+3], 0 [idxen] offset:byte_off`
    /// (soffset the inline constant 0).
    const fn mubuf(op: u8, vdata: u8, vaddr: u8, srsrc: u8, idxen: bool, byte_off: u16) -> [u32; 2] {
        [
            0x38 << 26 | (op as u32 >> 7 & 1) << 25 | (op as u32 & 0x7F) << 18 | (idxen as u32) << 13 | (byte_off as u32 & 0xFFF),
            0x80 << 24 | ((srsrc as u32 >> 2) & 0x1F) << 16 | (vdata as u32) << 8 | vaddr as u32,
        ]
    }

    /// SMEM `s_load_dwordx4 s[dst:dst+3], s[base:base+1], s<soffset>`.
    const fn s_load_dwordx4_at(dst: u8, base: u8, soffset: u8) -> [u32; 2] {
        [0x3D << 26 | 0x02 << 18 | (dst as u32) << 6 | (base as u32 >> 1), (soffset as u32) << 25]
    }

    /// A one-thread console compute program: 4 dwords of root constants in
    /// `s0..s3` (copied to `v1..v4`), the descriptor of a raw buffer from a
    /// table (user data `s4`) in `s[8:11]`; runs `body`, then stores `v0` to
    /// byte 0 of the buffer. Translated, and validated where `dxil.dll` is.
    fn build_valu_cs(body: &[u32]) -> HostShader {
        build_cs(body, false)
    }

    /// [`build_valu_cs`], with `heap` the view heap's address in `s6` (a
    /// `ResourceHeap` parameter; the body sets `s7`), for descriptors the
    /// body picks from it.
    fn build_cs(body: &[u32], heap: bool) -> HostShader {
        build_cs_full(body, heap, [1, 1, 1], false, false, None, |_| {})
    }

    /// [`build_cs`] for `threads`, a wave64 program with `wave64`; `emitted`: through
    /// [`super::super::emit`] (its retries included, such as taking per-lane branches
    /// wave-wide), else lowered once.
    fn build_cs_with(body: &[u32], heap: bool, threads: [u32; 3], wave64: bool, emitted: bool) -> HostShader {
        build_cs_full(body, heap, threads, wave64, emitted, None, |_| {})
    }

    fn build_cs_with_table_entry(
        body: &[u32],
        heap: bool,
        extra_view: Option<(u32, ResourceType)>,
        check: impl FnOnce(&lower::Lowered),
    ) -> HostShader {
        build_cs_full(body, heap, [1, 1, 1], false, false, extra_view, check)
    }

    fn build_cs_full(
        body: &[u32],
        heap: bool,
        threads: [u32; 3],
        wave64: bool,
        emitted: bool,
        extra_view: Option<(u32, ResourceType)>,
        check: impl FnOnce(&lower::Lowered),
    ) -> HostShader {
        let mut words = vec![s_mov_b32(5, 0x80)];
        words.extend_from_slice(&s_load_dwordx4(8, 4));
        for i in 0..4u8 {
            words.push(vop1(0x001, i + 1, sgpr(i)));
        }
        words.extend_from_slice(body);
        words.extend_from_slice(&buffer_store_dword(0, 8, 0));
        words.push(S_ENDPGM);
        let mut native = NativeProgram {
            stage: HwStage::Cs,
            wave64,
            vgprs: 8,
            layout: vec![
                RootParam {
                    root: RootType::Constants,
                    table_offset_dwords: 0,
                    sgprs: 4,
                    base_register: 0,
                    user_data: 0,
                    slot: 0,
                },
                RootParam {
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    sgprs: 1,
                    base_register: 0,
                    user_data: 4,
                    slot: 1,
                },
            ],
            used: vec![UsedResource {
                kind: ResourceType::Uav,
                root: RootType::Table,
                table_offset_dwords: 0,
                lower_bound: 0,
                stride: 0,
                dwords: 4,
                user_data: 4,
                slot: 1,
            }],
            io: StageIo::Cs(ComputeIo {
                rsrc2: 5 << 1, // 5 user SGPRs: s0..s4
                threads,
            }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        if let Some((table_offset_dwords, kind)) = extra_view {
            native.used.push(UsedResource { table_offset_dwords, kind, ..native.used[0] });
        }
        if heap {
            native.layout.push(RootParam {
                root: RootType::ResourceHeap,
                table_offset_dwords: 0,
                sgprs: 1,
                base_register: 0,
                user_data: 6,
                slot: 2,
            });
            native.io = StageIo::Cs(ComputeIo {
                rsrc2: 8 << 1, // 8 user SGPRs: s0..s7
                threads,
            });
        }
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let io = io::raise(&p, &native).expect("io::raise");
        if emitted {
            let c = crate::dxbc::Container { digest: [0; 16], version: (0, 0), size: 0, parts: Vec::new(), raw: &[] };
            let shader = super::super::emit(&c, &native, &p, &st, &io, &res).expect("emit");
            if let Ok(mut v) = validator::Validator::load(validator::Validator::default_path().as_deref()) {
                let mut copy = shader.dxil.clone();
                v.validate(&mut copy).expect("DXIL validation failed");
            }
            return shader;
        }
        let l = lower::lower(&lower::Parts {
            native: &native,
            p: &p,
            st: &st,
            io: &io,
            res: &res,
            inputs: Vec::new(),
            outputs: Vec::new(),
            prims: Vec::new(),
            mesh_stride: 0,
        })
        .expect("lower");
        check(&l);
        let shader = HostShader {
            stage: HwStage::Cs,
            dxil: l.dxil,
            user_data: l.user_data,
            static_samplers: Vec::new(),
            samplers: l.samplers,
            root_cbvs: l.root_cbvs,
            root_srvs: l.root_srvs,
            root_uavs: l.root_uavs,
            root_indexed_views: res.root_indexed_views.clone(),
            half_views: l.half_views,
            half_accesses: l.half_accesses,
            lds_meetings: l.lds_meetings,
            constant_reads: l.constant_reads,
            slot_views: l.slot_views,
        };
        if let Ok(mut v) = validator::Validator::load(validator::Validator::default_path().as_deref()) {
            let mut copy = shader.dxil.clone();
            v.validate(&mut copy).expect("DXIL validation failed");
        }
        shader
    }

    /// Stores `v1` to the buffer, then reads it back into `v0` with the
    /// tbuffer load `op` in buffer format `format`.
    fn tbuffer_load_of_v1(op: u8, format: u8) -> HostShader {
        let mut body = buffer_store_dword(1, 8, 0).to_vec();
        body.extend(mtbuf(op, 0, 8, format));
        build_valu_cs(&body)
    }

    #[test]
    fn scalar_table_srv_reads_at_computed_offsets_take_a_bounded_view_by_hash() {
        use super::super::by_hash::{Lowering, enter_lowering};

        let mut descriptor = s_load_dwordx4(12, 4);
        descriptor[1] |= 32; // table slot 1, entry 1
        // s_buffer_load_dwordx2 s[16:17], s[12:15], immediate 8 or register s0.
        for listed in [false, true] {
            let _lowering = enter_lowering(Lowering {
                bounded_scalar_reads: listed,
                ..Lowering::default()
            });
            for (offset, computed) in [((125 << 25) | 8, false), (0, true)] {
                let mut body = descriptor.to_vec();
                body.extend([0xf424_0406, offset]);
                body.push(vop1(0x001, 0, sgpr(17)));
                build_cs_with_table_entry(&body, false, Some((8, ResourceType::Srv)), |lowered| {
                    // Only a read the code places may pass the view's end, and only a
                    // program `by_hash` names is bound by it: every other keeps the heap form.
                    assert_eq!(
                        lowered.slot_views.contains(&(1, 1)),
                        listed && computed,
                        "listed {listed}, computed {computed}"
                    );
                });
                build_cs_with_table_entry(&body, false, Some((8, ResourceType::Cbv)), |lowered| {
                    assert!(!lowered.slot_views.contains(&(1, 1)));
                });
            }
        }
    }

    #[test]
    fn scalar_uint_table_uav_emits_integer_load_and_full_mask_store() {
        use super::super::by_hash::{Lowering, enter_lowering};

        let _lowering = enter_lowering(Lowering {
            uint_buffer: Some((4, 480)),
            ..Lowering::default()
        });
        for (dword, format, ty) in [(480, 0x105, "i32"), (484, 0x409, "f32")] {
            let mut body = vec![vop1(0x001, 5, 128)]; // element 0
            let mut descriptor = s_load_dwordx4(12, 4);
            descriptor[1] |= dword * 4;
            body.extend(descriptor);
            body.extend(mubuf(0x07, 1, 5, 12, true, 0));
            body.extend(mubuf(0x00, 0, 5, 12, true, 0));
            // Put the next descriptor inside the same declared UAV range; it is not the UINT view.
            build_cs_with_table_entry(&body, false, Some((480, ResourceType::Uav)), |lowered| {
                assert_eq!(
                    lowered.typed_buffer_accesses,
                    [
                        (format!("dx.op.bufferStore.{ty}"), [0x100a, format], Some(15)),
                        (format!("dx.op.bufferLoad.{ty}"), [0x100a, format], None),
                    ],
                    "table dword {dword}"
                );
            });
        }
    }

    /// One GPU test at a time (several at once on WARP have hung or
    /// crashed the test process in cool_fox's runs).
    static ONE_AT_A_TIME: std::sync::Mutex<()> = std::sync::Mutex::new(());

    fn device(warp: bool) -> Result<Host, String> {
        let err = |e: windows::core::Error| e.message().to_string();
        // SAFETY: plain D3D12/DXGI calls with valid out pointers.
        unsafe {
            let factory: IDXGIFactory4 = CreateDXGIFactory2(DXGI_CREATE_FACTORY_FLAGS(0)).map_err(err)?;
            let mut device: Option<ID3D12Device> = None;
            if warp {
                let adapter: IDXGIAdapter = factory.EnumWarpAdapter().map_err(err)?;
                D3D12CreateDevice(&adapter, D3D_FEATURE_LEVEL_12_0, &mut device).map_err(err)?;
            } else {
                D3D12CreateDevice(None, D3D_FEATURE_LEVEL_12_0, &mut device).map_err(err)?;
                if let Some(made) = &device
                    && let Ok(adapter) = factory.EnumAdapterByLuid::<IDXGIAdapter1>(made.GetAdapterLuid())
                    && let Ok(desc) = adapter.GetDesc1()
                    && (desc.Flags & 2 != 0 || (desc.VendorId == 0x1414 && desc.DeviceId == 0x8c))
                {
                    return Err("the default device is the software adapter".to_owned());
                }
            }
            let device = device.ok_or("no device")?;
            let mut sm = D3D12_FEATURE_DATA_SHADER_MODEL { HighestShaderModel: D3D_SHADER_MODEL_6_6 };
            device
                .CheckFeatureSupport(D3D12_FEATURE_SHADER_MODEL, (&raw mut sm).cast(), size_of_val(&sm) as u32)
                .map_err(err)?;
            if sm.HighestShaderModel.0 < D3D_SHADER_MODEL_6_6.0 {
                return Err(format!("SM {:#x} only", sm.HighestShaderModel.0));
            }
            Ok(Host { device })
        }
    }

    fn buffer(device: &ID3D12Device, bytes: u64, heap: D3D12_HEAP_TYPE, state: D3D12_RESOURCE_STATES) -> ID3D12Resource {
        let props = D3D12_HEAP_PROPERTIES { Type: heap, ..Default::default() };
        let desc = D3D12_RESOURCE_DESC {
            Dimension: D3D12_RESOURCE_DIMENSION_BUFFER,
            Width: bytes,
            Height: 1,
            DepthOrArraySize: 1,
            MipLevels: 1,
            SampleDesc: DXGI_SAMPLE_DESC { Count: 1, Quality: 0 },
            Layout: D3D12_TEXTURE_LAYOUT_ROW_MAJOR,
            Flags: if heap == D3D12_HEAP_TYPE_DEFAULT {
                D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS
            } else {
                D3D12_RESOURCE_FLAG_NONE
            },
            ..Default::default()
        };
        let mut r: Option<ID3D12Resource> = None;
        // SAFETY: valid descriptions and out pointer.
        unsafe { device.CreateCommittedResource(&props, D3D12_HEAP_FLAG_NONE, &desc, state, None, &mut r) }
            .expect("CreateCommittedResource");
        r.expect("a buffer")
    }

    fn transition(r: &ID3D12Resource, from: D3D12_RESOURCE_STATES, to: D3D12_RESOURCE_STATES) -> D3D12_RESOURCE_BARRIER {
        D3D12_RESOURCE_BARRIER {
            Type: D3D12_RESOURCE_BARRIER_TYPE_TRANSITION,
            Flags: D3D12_RESOURCE_BARRIER_FLAG_NONE,
            Anonymous: D3D12_RESOURCE_BARRIER_0 {
                Transition: std::mem::ManuallyDrop::new(D3D12_RESOURCE_TRANSITION_BARRIER {
                    // SAFETY: a borrowed pointer the barrier never releases.
                    pResource: unsafe { std::mem::transmute_copy(r) },
                    Subresource: D3D12_RESOURCE_BARRIER_ALL_SUBRESOURCES,
                    StateBefore: from,
                    StateAfter: to,
                }),
            },
        }
    }

    /// What the view heap holds besides the raw view of the buffer at slot
    /// 0: at `slot`, a typed view of `format` of 4 elements, and the host's
    /// table of strides by slot ([`super::super::SLOT_STRIDES`]) its
    /// `stride` there. An unordered view of the buffer from byte 64 (for
    /// stores; the translation reads a view the program picks from the heap
    /// and does not write as a shader resource), or with `read` a shader
    /// resource view of other memory whose first two dwords are those.
    #[derive(Clone, Copy)]
    struct Typed {
        slot: u32,
        format: DXGI_FORMAT,
        stride: u32,
        read: Option<[u32; 2]>,
    }

    /// Runs `shader` once per case (the case in its root constants) on
    /// `host`; the dword it stores, per case. The table's list (t252), the
    /// shifts (t253) and every other root view the translation declares
    /// read zeros (the table's descriptor is the raw view at heap slot 0),
    /// but the table of strides, which holds `typed`'s.
    fn run(host: &Host, shader: &HostShader, cases: &[[u32; 4]], typed: Option<Typed>) -> Result<Vec<u32>, String> {
        let (root, pso) = host.compute_pipeline(shader)?;
        let device = &host.device;
        let n = cases.len() as u64;
        // SAFETY: D3D12 calls on live objects with valid descriptions; the
        // list's resources outlive its execution (waited for below).
        unsafe {
            let queue: ID3D12CommandQueue = device
                .CreateCommandQueue(&D3D12_COMMAND_QUEUE_DESC {
                    Type: D3D12_COMMAND_LIST_TYPE_DIRECT,
                    ..Default::default()
                })
                .map_err(|e| e.to_string())?;
            let alloc: ID3D12CommandAllocator =
                device.CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT).map_err(|e| e.to_string())?;
            let list: ID3D12GraphicsCommandList = device
                .CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, &alloc, None)
                .map_err(|e| e.to_string())?;
            let target = buffer(device, 256, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
            let zeros = buffer(device, 1 << 16, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
            let back = buffer(device, 4 * n.max(1), D3D12_HEAP_TYPE_READBACK, D3D12_RESOURCE_STATE_COPY_DEST);
            let heap: ID3D12DescriptorHeap = device
                .CreateDescriptorHeap(&D3D12_DESCRIPTOR_HEAP_DESC {
                    Type: D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV,
                    NumDescriptors: 16,
                    Flags: D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE,
                    NodeMask: 0,
                })
                .map_err(|e| e.to_string())?;
            let uav = D3D12_UNORDERED_ACCESS_VIEW_DESC {
                Format: DXGI_FORMAT_R32_TYPELESS,
                ViewDimension: D3D12_UAV_DIMENSION_BUFFER,
                Anonymous: D3D12_UNORDERED_ACCESS_VIEW_DESC_0 {
                    Buffer: D3D12_BUFFER_UAV {
                        FirstElement: 0,
                        NumElements: 64,
                        Flags: D3D12_BUFFER_UAV_FLAG_RAW,
                        ..Default::default()
                    },
                },
            };
            let step = device.GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV) as usize;
            let cpu = heap.GetCPUDescriptorHandleForHeapStart();
            device.CreateUnorderedAccessView(&target, None, Some(&uav), cpu);
            for k in 1..16 {
                let at = D3D12_CPU_DESCRIPTOR_HANDLE { ptr: cpu.ptr + k * step };
                device.CreateUnorderedAccessView(&target, None, Some(&uav), at);
            }
            let strides = buffer(device, 1 << 16, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
            let mut p = std::ptr::null_mut();
            strides.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            std::ptr::write_bytes(p.cast::<u8>(), 0, 1 << 16);
            let mut _source = None;
            if let Some(t) = typed {
                p.cast::<u32>().add(t.slot as usize).write(t.stride);
                let at = D3D12_CPU_DESCRIPTOR_HANDLE { ptr: cpu.ptr + t.slot as usize * step };
                match t.read {
                    None => {
                        let view = D3D12_UNORDERED_ACCESS_VIEW_DESC {
                            Format: t.format,
                            ViewDimension: D3D12_UAV_DIMENSION_BUFFER,
                            Anonymous: D3D12_UNORDERED_ACCESS_VIEW_DESC_0 {
                                Buffer: D3D12_BUFFER_UAV { FirstElement: 8, NumElements: 4, ..Default::default() },
                            },
                        };
                        device.CreateUnorderedAccessView(&target, None, Some(&view), at);
                    }
                    Some(words) => {
                        let b = buffer(device, 256, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
                        let mut q = std::ptr::null_mut();
                        b.Map(0, None, Some(&mut q)).map_err(|e| e.to_string())?;
                        std::ptr::write_bytes(q.cast::<u8>(), 0, 256);
                        std::ptr::copy_nonoverlapping(words.as_ptr(), q.cast::<u32>(), 2);
                        b.Unmap(0, None);
                        let view = D3D12_SHADER_RESOURCE_VIEW_DESC {
                            Format: t.format,
                            ViewDimension: D3D12_SRV_DIMENSION_BUFFER,
                            Shader4ComponentMapping: D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING,
                            Anonymous: D3D12_SHADER_RESOURCE_VIEW_DESC_0 {
                                Buffer: D3D12_BUFFER_SRV { FirstElement: 0, NumElements: 4, ..Default::default() },
                            },
                        };
                        device.CreateShaderResourceView(&b, Some(&view), at);
                        _source = Some(b);
                    }
                }
            }
            strides.Unmap(0, None);
            list.SetDescriptorHeaps(&[Some(heap.clone())]);
            list.SetComputeRootSignature(&root);
            list.SetPipelineState(&pso);
            // Root views after the user data, by slot then kind, as
            // `Host::root_signature_for` declares them.
            let mut views: Vec<(u8, u8)> = shader
                .root_cbvs
                .iter()
                .map(|&r| (r, 0))
                .chain(shader.root_srvs.iter().map(|&r| (r, 1)))
                .chain(shader.root_uavs.iter().map(|&r| (r, 2)))
                .collect();
            views.sort_unstable();
            views.dedup();
            let zero_va = zeros.GetGPUVirtualAddress();
            let mut scratch = Vec::new();
            for (k, &(slot, kind)) in views.iter().enumerate() {
                let param = 1 + k as u32;
                match kind {
                    0 => list.SetComputeRootConstantBufferView(param, zero_va),
                    1 if slot == super::super::SLOT_STRIDES => {
                        list.SetComputeRootShaderResourceView(param, strides.GetGPUVirtualAddress())
                    }
                    1 => list.SetComputeRootShaderResourceView(param, zero_va),
                    _ => {
                        let b = buffer(device, 1 << 16, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
                        list.SetComputeRootUnorderedAccessView(param, b.GetGPUVirtualAddress());
                        scratch.push(b);
                    }
                }
            }
            let dwords = shader.user_data_dwords().max(1) as usize;
            for (i, case) in cases.iter().enumerate() {
                let mut ud = vec![0u32; dwords];
                for u in &shader.user_data {
                    ud[u.index as usize] = match (u.root, u.slot) {
                        (RootType::Constants, 0) => case[u.dword as usize],
                        (RootType::Table, 1) | (RootType::ResourceHeap, 2) => 0,
                        (RootType::Other(crate::emit::USER_ZERO), 0) => 0,
                        other => return Err(format!("unexpected user data {other:?}")),
                    };
                }
                list.SetComputeRoot32BitConstants(0, ud.len() as u32, ud.as_ptr().cast(), 0);
                list.Dispatch(1, 1, 1);
                list.ResourceBarrier(&[transition(
                    &target,
                    D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
                    D3D12_RESOURCE_STATE_COPY_SOURCE,
                )]);
                list.CopyBufferRegion(&back, 4 * i as u64, &target, 0, 4);
                list.ResourceBarrier(&[transition(
                    &target,
                    D3D12_RESOURCE_STATE_COPY_SOURCE,
                    D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
                )]);
            }
            list.Close().map_err(|e| e.to_string())?;
            queue.ExecuteCommandLists(&[Some(list.cast().map_err(|e| e.to_string())?)]);
            let fence: ID3D12Fence = device.CreateFence(0, D3D12_FENCE_FLAG_NONE).map_err(|e| e.to_string())?;
            queue.Signal(&fence, 1).map_err(|e| e.to_string())?;
            let start = std::time::Instant::now();
            while fence.GetCompletedValue() < 1 {
                if let Err(e) = device.GetDeviceRemovedReason() {
                    return Err(format!("device removed: {e}"));
                }
                if start.elapsed().as_secs() > 60 {
                    return Err("the dispatches did not complete".to_owned());
                }
                std::thread::yield_now();
            }
            let mut p = std::ptr::null_mut();
            back.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            let out = std::slice::from_raw_parts(p.cast::<u32>(), cases.len()).to_vec();
            back.Unmap(0, None);
            Ok(out)
        }
    }

    /// [`run`] on the hardware adapter and WARP (those there are), checking
    /// each result with `check(backend, case, result)`.
    fn run_cases(shader: &HostShader, cases: &[[u32; 4]], check: impl FnMut(&str, [u32; 4], u32)) {
        run_cases_with(shader, cases, None, check);
    }

    /// [`run_cases`] with a typed view in the heap ([`Typed`]).
    fn run_cases_with(
        shader: &HostShader,
        cases: &[[u32; 4]],
        typed: Option<Typed>,
        mut check: impl FnMut(&str, [u32; 4], u32),
    ) {
        let _one = super::super::host::GPU_TEST_LOCK
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let mut ran = 0;
        for (label, warp) in [("hardware", false), ("warp", true)] {
            let host = match device(warp) {
                Ok(host) => host,
                Err(e) => {
                    eprintln!("no SM 6.6 {label} device ({e}); skipped");
                    continue;
                }
            };
            let got = run(&host, shader, cases, typed).unwrap_or_else(|e| panic!("{label}: {e}"));
            for (case, got) in cases.iter().zip(got) {
                check(label, *case, got);
            }
            ran += 1;
        }
        assert!(ran > 0, "no SM 6.6 device");
    }

    /// Codes of the normalized formats sampled below: every code of up to
    /// 10 bits; for 16 bits a stride, the RX 6700 XT's division misses
    /// (257, 261, ...) and the ends.
    fn normalized_codes(bits: u32) -> Vec<u32> {
        if bits <= 10 {
            return (0..1 << bits).collect();
        }
        let edges = [1, 2, 3, 255, 256, 257, 261, 265, 269, 511, 512, 1000, 0x7FFF, 0x8000, 0x8001, 0xFFFE, 0xFFFF];
        (0..=0xFFFF).step_by(257).chain(edges).collect()
    }

    /// A normalized format's ends load as exactly 1.0 and -1.0, the signed
    /// formats' two lowest codes both -1.0.
    #[test]
    fn normalized_buffer_formats_load_their_ends_exactly() {
        // tbuffer_load_format_x; (format, dword stored, value loaded).
        let cases: &[(u8, u32, f32)] = &[
            (1, 0xFF, 1.0),   // 8_UNORM
            (7, 0xFFFF, 1.0), // 16_UNORM
            (2, 0x7F, 1.0),   // 8_SNORM: the top, the one above the lowest, the lowest
            (2, 0x81, -1.0),
            (2, 0x80, -1.0),
            (8, 0x7FFF, 1.0), // 16_SNORM
            (8, 0x8001, -1.0),
            (8, 0x8000, -1.0),
        ];
        for &(format, stored, want) in cases {
            let shader = tbuffer_load_of_v1(0, format);
            run_cases(&shader, &[[stored, 0, 0, 0]], |backend, _, got| {
                assert_eq!(got, want.to_bits(), "{backend}: format {format} of {stored:#x} = {got:#010x}, want {want}");
            });
        }
    }

    /// Every normalized code loads as the float nearest its exact quotient,
    /// as the console's buffer unit converts it, not as the host divides:
    /// unsigned and signed, 8, 10 (the x channel of 2_10_10_10) and 16
    /// bits, the signed formats' two lowest codes -1.0.
    #[test]
    fn normalized_buffer_formats_load_correctly_rounded_quotients() {
        // (format, bits, signed): 8_UNORM, 16_UNORM, 8_SNORM, 16_SNORM,
        // 2_10_10_10_UNORM and _SNORM.
        for (format, bits, signed) in [(1u8, 8u32, false), (7, 16, false), (2, 8, true), (8, 16, true), (50, 10, false), (51, 10, true)] {
            let shader = tbuffer_load_of_v1(0, format);
            let cases: Vec<[u32; 4]> = normalized_codes(bits).iter().map(|&a| [a, 0, 0, 0]).collect();
            run_cases(&shader, &cases, |backend, [a, ..], got| {
                // The magnitude's nearest quotient, its sign; the ends 1.0
                // and -1.0 (and the lowest code -1.0 too).
                let (m, d, negative) = if signed {
                    let top = (1i32 << (bits - 1)) - 1;
                    let s = (((a << (32 - bits)) as i32) >> (32 - bits)).max(-top);
                    (s.unsigned_abs(), top as u32, s < 0)
                } else {
                    (a, (1u32 << bits) - 1, false)
                };
                let q = if m == d { 1.0f32.to_bits() } else { super::nearest(m, d) };
                let want = if negative { q | 0x8000_0000 } else { q };
                let sign = if signed { "signed" } else { "unsigned" };
                assert_eq!(got, want, "{backend}: {bits}-bit {sign} normalized {a:#x} loads as {got:#010x}, want {want:#010x}");
            });
        }
    }

    /// A title truncates `x * (2^n - 1)` back to the code it stored (a
    /// material index read from a vertex colour's alpha, as
    /// `v_mul_legacy_f32` by 255.0 then `v_cvt_u32_f32`): every code comes
    /// back as itself, which a quotient one ulp low breaks.
    #[test]
    fn normalized_codes_truncate_back_to_themselves() {
        for (format, bits) in [(1u8, 8u32), (7, 16)] {
            let scale = (((1u32 << bits) - 1) as f32).to_bits();
            let mut body = buffer_store_dword(1, 8, 0).to_vec();
            body.extend(mtbuf(0, 0, 8, format));
            // v_mul_legacy_f32 v0, literal, v0; v_cvt_u32_f32 v0, v0.
            body.extend([0x07 << 25 | 0xFF, scale]);
            body.push(vop1(0x07, 0, vgpr(0)));
            let shader = build_valu_cs(&body);
            let cases: Vec<[u32; 4]> = normalized_codes(bits).iter().map(|&a| [a, 0, 0, 0]).collect();
            run_cases(&shader, &cases, |backend, [a, ..], got| {
                assert_eq!(got, a, "{backend}: {bits}-bit code {a} comes back as {got}");
            });
        }
    }

    /// d16 data through a typed view the program picks from the view heap,
    /// as the face network keeps its tensors (`R16G16B16A16_UINT`): stored
    /// (`buffer_store_format_d16_xyzw` at element 0 of the unordered view at
    /// slot 1, then the memory read back raw) and loaded
    /// (`buffer_load_format_d16_xyzw` of the view at slot 2), each channel's
    /// 16 bits through a view of an integer format, unsigned or signed, as
    /// they are; through a float view (`R16G16B16A16_FLOAT`) halves, as
    /// before.
    #[test]
    fn d16_data_of_integer_views_picked_from_the_heap_keeps_its_bits() {
        use super::super::{VIEW_INTEGER, VIEW_SIGNED};
        // s7 = 0, the heap address's high half; v_mov_b32 v5, 0: element 0;
        // s[12:15] the descriptor at byte s3 of the view heap.
        let program = |access: [u32; 2], out: [u32; 2]| {
            let mut body = vec![s_mov_b32(7, 0x80), vop1(0x001, 5, 128)];
            body.extend(s_load_dwordx4_at(12, 6, 3));
            body.extend(access);
            body.extend(out);
            build_cs(&body, true)
        };
        // buffer_store_format_d16_xyzw v[1:2], v5, s[12:15] idxen, then
        // buffer_load_dword v0, off, s[8:11] offset:64 / 68.
        let store = mubuf(0x87, 1, 5, 12, true, 0);
        let stores = [mubuf(0x0C, 0, 0, 8, false, 64), mubuf(0x0C, 0, 0, 8, false, 68)];
        // buffer_load_format_d16_xyzw v[6:7], v5, s[12:15] idxen, then
        // v_mov_b32 v0, v6 / v7 (and once more, for two words).
        let load = mubuf(0x83, 6, 5, 12, true, 0);
        let loads = [6, 7].map(|r| [vop1(0x001, 0, vgpr(r)), vop1(0x001, 0, vgpr(r))]);
        // (format, the table's dword, two dwords of data)
        let views = [
            (DXGI_FORMAT_R16G16B16A16_UINT, 8 | VIEW_INTEGER, [0xBEEF_1234u32, 0x8001_7FFF]),
            (DXGI_FORMAT_R16G16B16A16_SINT, 8 | VIEW_INTEGER | VIEW_SIGNED, [0xBEEF_1234, 0x8001_7FFF]),
            (DXGI_FORMAT_R16G16B16A16_FLOAT, 8, [0x4000_3C00, 0x3555_C200]),
        ];
        let mut wrong = Vec::new();
        for (format, stride, data) in views {
            for k in 0..2 {
                for (what, slot, access, out, read) in [
                    ("stored", 1u32, store, stores[k], None),
                    ("loaded", 2, load, loads[k], Some(data)),
                ] {
                    let typed = Typed { slot, format, stride, read };
                    let case = [data[0], data[1], 0, 32 * slot];
                    run_cases_with(&program(access, out), &[case], Some(typed), |backend, _, got| {
                        let want = data[k];
                        if got != want {
                            wrong.push(format!(
                                "{backend}: {format:?} ({stride:#x}), dword {k} {what}: {got:#010x}, want {want:#010x}"
                            ));
                        }
                    });
                }
            }
        }
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }

    mod host_float_tests {
        use super::*;

        struct ResetFloatBits(Option<u32>);
        impl Drop for ResetFloatBits {
            fn drop(&mut self) {
                crate::emit::lower::set_test_host_float_bits(self.0);
            }
        }

        fn with_float_bits<R>(bits: u32, f: impl FnOnce() -> R) -> R {
            let prev = crate::emit::lower::set_test_host_float_bits(Some(bits));
            let _guard = ResetFloatBits(prev);
            f()
        }

        const fn vop2(op: u32, vdst: u8, vsrc1: u8, src0: u16) -> u32 {
            (op << 25) | ((vdst as u32) << 17) | ((vsrc1 as u32) << 9) | (src0 as u32 & 0x1FF)
        }

        const fn v_mov_lit(vdst: u8, lit: u32) -> [u32; 2] {
            [vop1(0x01, vdst, 0xFF), lit]
        }

        const fn vop3_med3(vdst: u8, src0: u16, src1: u16, src2: u16) -> [u32; 2] {
            [
                (0x35 << 26) | (0x157 << 16) | (vdst as u32),
                ((src2 as u32) << 18) | ((src1 as u32) << 9) | (src0 as u32),
            ]
        }

        fn eval_shader(bits: u32, body: &[u32], cases: &[[u32; 4]]) -> Vec<(&'static str, Vec<u32>)> {
            let shader = with_float_bits(bits, || build_valu_cs(body));
            let mut by_backend: Vec<(&'static str, Vec<u32>)> = Vec::new();
            run_cases(&shader, cases, |label, _, got| {
                let static_label: &'static str = match label {
                    "hardware" => "hardware",
                    "warp" => "warp",
                    other => panic!("unexpected backend {other}"),
                };
                if let Some((_, vec)) = by_backend.iter_mut().find(|(l, _)| *l == static_label) {
                    vec.push(got);
                } else {
                    let mut vec = Vec::with_capacity(cases.len());
                    vec.push(got);
                    by_backend.push((static_label, vec));
                }
            });
            by_backend
        }

        const EDGE_F32: [u32; 13] = [
            0x0000_0000, // +0.0
            0x8000_0000, // -0.0
            0x3F80_0000, // 1.0
            0xBF80_0000, // -1.0
            0x3F00_0000, // 0.5
            0x4000_0000, // 2.0
            f32::MIN_POSITIVE.to_bits(),
            0x0000_0001, // +subnormal
            0x8000_0001, // -subnormal
            f32::INFINITY.to_bits(),
            f32::NEG_INFINITY.to_bits(),
            0x7FC0_0000, // +qNaN
            0xFFC0_0001, // -qNaN
        ];

        fn bits_match_nan_aware(got: u32, want: u32) -> bool {
            if f32::from_bits(got).is_nan() && f32::from_bits(want).is_nan() {
                true
            } else {
                got == want
            }
        }

        #[test]
        fn bitmask_isolates_each_fast_path_in_emitted_dxil() {
            // 1. FMax/FMin: only bit 0 changes emitted DXIL.
            let max_body = [vop2(0x10, 0, 2, vgpr(1))];
            let dxil_0 = with_float_bits(0, || build_valu_cs(&max_body).dxil);
            let dxil_1 = with_float_bits(1, || build_valu_cs(&max_body).dxil);
            let dxil_2 = with_float_bits(2, || build_valu_cs(&max_body).dxil);
            let dxil_4 = with_float_bits(4, || build_valu_cs(&max_body).dxil);
            assert_ne!(dxil_0, dxil_1, "bit 0 must affect v_max_f32 lowering");
            assert_eq!(dxil_0, dxil_2, "bit 1 must not affect v_max_f32 lowering");
            assert_eq!(dxil_0, dxil_4, "bit 2 must not affect v_max_f32 lowering");

            // 2. legacy_mul (dynamic): bit 1 only optimizes constant factors; two dynamic operands stay unchanged.
            let mul_body = [vop2(0x07, 0, 2, vgpr(1))];
            let m0 = with_float_bits(0, || build_valu_cs(&mul_body).dxil);
            let m1 = with_float_bits(1, || build_valu_cs(&mul_body).dxil);
            let m2 = with_float_bits(2, || build_valu_cs(&mul_body).dxil);
            let m4 = with_float_bits(4, || build_valu_cs(&mul_body).dxil);
            assert_eq!(m0, m1, "bit 0 must not affect v_mul_legacy_f32 lowering");
            assert_eq!(m0, m2, "bit 1 must leave dynamic v_mul_legacy_f32 unchanged");
            assert_eq!(m0, m4, "bit 2 must not affect v_mul_legacy_f32 lowering");

            // 3. legacy_mul with inline normal constant vs subnormal literal:
            // normal constant skips its own zero check; subnormal literal must NOT.
            let sub_const_body = [vop2(0x07, 0, 1, 0xFF), 0x0000_0001];
            let norm_const_body = [vop2(0x07, 0, 1, 244)]; // 2.0 inline float
            let sub_dxil = with_float_bits(2, || build_valu_cs(&sub_const_body).dxil);
            let norm_base = with_float_bits(0, || build_valu_cs(&norm_const_body).dxil);
            let norm_dxil = with_float_bits(2, || build_valu_cs(&norm_const_body).dxil);
            assert_ne!(sub_dxil, norm_dxil, "subnormal constant must not use normal-constant shortcut");
            assert!(norm_dxil.len() <= norm_base.len(), "bit 1 constant shortcut must not bloat DXIL");

            // 4. med3 with two non-NaN inline constants in all 3 permutations: only bit 2 changes emitted DXIL.
            for perm in [
                [vgpr(1), 128u16, 242u16], // (v, 0.0, 1.0)
                [128u16, vgpr(1), 242u16], // (0.0, v, 1.0)
                [128u16, 242u16, vgpr(1)], // (0.0, 1.0, v)
            ] {
                let med_body = vop3_med3(0, perm[0], perm[1], perm[2]);
                let d0 = with_float_bits(0, || build_valu_cs(&med_body).dxil);
                let d1 = with_float_bits(1, || build_valu_cs(&med_body).dxil);
                let d2 = with_float_bits(2, || build_valu_cs(&med_body).dxil);
                let d4 = with_float_bits(4, || build_valu_cs(&med_body).dxil);
                assert_eq!(d0, d1, "bit 0 must not affect med3 lowering");
                assert_eq!(d0, d2, "bit 1 must not affect med3 lowering");
                assert_ne!(d0, d4, "bit 2 must affect two-constant med3 lowering");
            }

            // 5. med3 with a NaN constant or 3 dynamic operands stays byte-identical under bit 2.
            let mut nan_med = v_mov_lit(2, 0x7FC0_0000).to_vec();
            nan_med.extend_from_slice(&v_mov_lit(3, 1.0f32.to_bits()));
            nan_med.extend_from_slice(&vop3_med3(0, vgpr(1), vgpr(2), vgpr(3)));
            assert_eq!(
                with_float_bits(0, || build_valu_cs(&nan_med).dxil),
                with_float_bits(4, || build_valu_cs(&nan_med).dxil),
                "NaN constant in med3 must fall back to baseline lowering"
            );
            let dyn_med = vop3_med3(0, vgpr(1), vgpr(2), vgpr(3));
            assert_eq!(
                with_float_bits(0, || build_valu_cs(&dyn_med).dxil),
                with_float_bits(4, || build_valu_cs(&dyn_med).dxil),
                "dynamic med3 must fall back to baseline lowering"
            );
        }

        #[test]
        fn fmax_fmin_bit0_matches_baseline_across_edge_cases() {
            let mut cases = Vec::new();
            for &a in &EDGE_F32 {
                for &b in &EDGE_F32 {
                    cases.push([a, b, 0, 0]);
                }
            }
            for (op, name) in [(0x10u32, "v_max_f32"), (0x0F, "v_min_f32")] {
                let body = [vop2(op, 0, 2, vgpr(1))];
                let base = eval_shader(0, &body, &cases);
                let fast = eval_shader(1, &body, &cases);
                for ((label_b, b_res), (label_f, f_res)) in base.iter().zip(fast.iter()) {
                    assert_eq!(label_b, label_f);
                    for (idx, (&[a, b, ..], (&g0, &g1))) in cases.iter().zip(b_res.iter().zip(f_res.iter())).enumerate() {
                        let both_zero = (a & 0x7FFF_FFFF) == 0 && (b & 0x7FFF_FFFF) == 0;
                        if both_zero && *label_f == "warp" {
                            // DXIL FMax/FMin leaves +0 vs -0 sign unspecified when both inputs are zero;
                            // verify both results are zero.
                            assert_eq!(g1 & 0x7FFF_FFFF, 0, "warp {name} case {idx} ({a:#010x}, {b:#010x}): got {g1:#010x}");
                        } else {
                            assert!(
                                bits_match_nan_aware(g1, g0),
                                "{label_f} {name} mismatch at ({a:#010x}, {b:#010x}): fast={g1:#010x}, base={g0:#010x}"
                            );
                        }
                    }
                }
            }
        }

        #[test]
        fn legacy_mul_bit1_matches_baseline_across_edge_cases_and_constants() {
            let mut pair_cases = Vec::new();
            for &a in &EDGE_F32 {
                for &b in &EDGE_F32 {
                    pair_cases.push([a, b, 0, 0]);
                }
            }
            let dyn_body = [vop2(0x07, 0, 2, vgpr(1))];
            let base = eval_shader(0, &dyn_body, &pair_cases);
            let fast = eval_shader(2, &dyn_body, &pair_cases);
            for ((label_b, b_res), (label_f, f_res)) in base.iter().zip(fast.iter()) {
                assert_eq!(label_b, label_f);
                for (&[a, b, ..], (&g0, &g1)) in pair_cases.iter().zip(b_res.iter().zip(f_res.iter())) {
                    assert!(
                        bits_match_nan_aware(g1, g0),
                        "{label_f} dynamic legacy_mul ({a:#010x}, {b:#010x}): fast={g1:#010x}, base={g0:#010x}"
                    );
                }
            }

            let single_cases: Vec<[u32; 4]> = EDGE_F32.iter().map(|&a| [a, 0, 0, 0]).collect();
            for (cname, cbits) in [
                ("normal +2.0", 2.0f32.to_bits()),
                ("normal -0.5", (-0.5f32).to_bits()),
                ("subnormal", 0x0000_0001),
                ("zero", 0.0f32.to_bits()),
                ("inf", f32::INFINITY.to_bits()),
                ("qNaN", 0x7FC0_0000),
            ] {
                let body = [vop2(0x07, 0, 1, 0xFF), cbits];
                let base_c = eval_shader(0, &body, &single_cases);
                let fast_c = eval_shader(2, &body, &single_cases);
                for ((_, b_res), (label_f, f_res)) in base_c.iter().zip(fast_c.iter()) {
                    for (&[a, ..], (&g0, &g1)) in single_cases.iter().zip(b_res.iter().zip(f_res.iter())) {
                        assert!(
                            bits_match_nan_aware(g1, g0),
                            "{label_f} const({cname}) legacy_mul ({a:#010x}): fast={g1:#010x}, base={g0:#010x}"
                        );
                    }
                }
            }
        }

        #[test]
        fn med3_bit2_matches_baseline_for_all_permutations_and_edge_cases() {
            let single_cases: Vec<[u32; 4]> = EDGE_F32.iter().map(|&a| [a, 0, 0, 0]).collect();
            let configs: [(&str, u32, u32, [u32; 2]); 5] = [
                ("perm0 (v, 0, 1)", 0.0f32.to_bits(), 1.0f32.to_bits(), vop3_med3(0, vgpr(1), 128, 242)),
                ("perm1 (0, v, 1)", 0.0f32.to_bits(), 1.0f32.to_bits(), vop3_med3(0, 128, vgpr(1), 242)),
                ("perm2 (0, 1, v)", 0.0f32.to_bits(), 1.0f32.to_bits(), vop3_med3(0, 128, 242, vgpr(1))),
                ("reversed (v, 1, -1)", 1.0f32.to_bits(), (-1.0f32).to_bits(), vop3_med3(0, vgpr(1), 242, 243)),
                ("signed zeros (v, -0, +0)", 0x8000_0000, 0x0000_0000, vop3_med3(0, vgpr(1), 240, 128)),
            ];
            for (label, c1, c2, body) in configs {
                // For the signed-zeros check use v_mov_lit(-0.0) + inline +0.0 (`128`);
                // for the first four inline-constant configs, emit `vop3_med3` directly.
                let body_vec: Vec<u32> = if c1 == 0x8000_0000 {
                    let mut v = v_mov_lit(2, 0x8000_0000).to_vec();
                    v.extend_from_slice(&vop3_med3(0, vgpr(1), vgpr(2), 128));
                    v
                } else {
                    body.to_vec()
                };
                let base = eval_shader(0, &body_vec, &single_cases);
                let fast = eval_shader(4, &body_vec, &single_cases);
                let lo_bits = if f32::from_bits(c1).total_cmp(&f32::from_bits(c2)).is_le() { c1 } else { c2 };
                for ((_, b_res), (backend, f_res)) in base.iter().zip(fast.iter()) {
                    for (&[a, ..], (&g0, &g1)) in single_cases.iter().zip(b_res.iter().zip(f_res.iter())) {
                        if f32::from_bits(a).is_nan() {
                            if (lo_bits & 0x7FFF_FFFF) == 0 && (c2 & 0x7FFF_FFFF) == 0 && *backend == "warp" {
                                assert_eq!(g1 & 0x7FFF_FFFF, 0, "warp med3 {label} NaN input {a:#010x}: got {g1:#010x}");
                            } else {
                                // For med3(NaN, lo, hi), clamp yields lo (the non-NaN minimum), matching RDNA2.
                                assert_eq!(
                                    g1, lo_bits,
                                    "{backend} med3 {label} NaN input {a:#010x}: expected lo={lo_bits:#010x}, got {g1:#010x}"
                                );
                            }
                        } else if (g0 & 0x7FFF_FFFF) == 0
                            && (g1 & 0x7FFF_FFFF) == 0
                            && (*backend == "warp" || ((c1 & 0x7FFF_FFFF) == 0 && (c2 & 0x7FFF_FFFF) == 0))
                        {
                            // WARP's DXIL FMax/FMin and raw hardware FMin(FMax)/FMax(FMin) on (-0.0, +0.0)
                            // may differ in zero sign.
                        } else {
                            assert_eq!(
                                g1, g0,
                                "{backend} med3 {label} input {a:#010x}: fast={g1:#010x}, base={g0:#010x}"
                            );
                        }
                    }
                }
            }
        }

        #[test]
        fn all_bitmask_combinations_match_baseline_on_combined_shader() {
            // Exercises v_max_f32, v_min_f32, v_mul_legacy_f32, and med3(x, -1.0, 1.0) together.
            let body = [
                vop2(0x10, 5, 2, vgpr(1)), // v5 = max(v1, v2)
                vop2(0x0F, 6, 2, vgpr(1)), // v6 = min(v1, v2)
                vop2(0x07, 7, 6, vgpr(5)), // v7 = legacy_mul(v5, v6)
                vop3_med3(0, vgpr(7), 243, 242)[0], // v0 = med3(v7, -1.0, 1.0)
                vop3_med3(0, vgpr(7), 243, 242)[1],
            ];

            let mut cases = Vec::new();
            for &a in &EDGE_F32 {
                for &b in &EDGE_F32 {
                    cases.push([a, b, 0, 0]);
                }
            }
            let base = eval_shader(0, &body, &cases);
            for mask in 1..=7u32 {
                let fast = eval_shader(mask, &body, &cases);
                for ((_, b_res), (backend, f_res)) in base.iter().zip(fast.iter()) {
                    for (&[a, b, ..], (&g0, &g1)) in cases.iter().zip(b_res.iter().zip(f_res.iter())) {
                        // When bit 2 is set and v7 is NaN, clamp produces -1.0 while baseline returns min = -1.0 too;
                        // if WARP leaves +/-0 sign unspecified under bit 0, check magnitude for all-zero pairs.
                        let both_zero = (a & 0x7FFF_FFFF) == 0 && (b & 0x7FFF_FFFF) == 0;
                        if both_zero && *backend == "warp" && (mask & 1 != 0) {
                            assert_eq!(g1 & 0x7FFF_FFFF, 0);
                        } else if f32::from_bits(g0).is_nan() && (mask & 4 != 0) {
                            assert_eq!(g1, (-1.0f32).to_bits());
                        } else {
                            assert!(
                                bits_match_nan_aware(g1, g0),
                                "{backend} combined mask={mask} ({a:#010x}, {b:#010x}): fast={g1:#010x}, base={g0:#010x}"
                            );
                        }
                    }
                }
            }
        }

        #[test]
        fn wave32_non_nvidia_keeps_host_float_disabled_while_nvidia_enables_it() {
            assert_eq!(crate::emit::lower::resolve_host_float_bits(0b111, false), 0);
            assert_eq!(crate::emit::lower::resolve_host_float_bits(0b111, true), 0b111);
            assert_eq!(crate::emit::lower::resolve_host_float_bits(0b101, true), 0b101);

            let max_body = [vop2(0x10, 0, 2, vgpr(1))];
            let prev_wave = crate::emit::lower::TEST_HOST_WAVE.replace(Some(32));
            let base_w32 = with_float_bits(0, || build_valu_cs(&max_body).dxil);
            let non_nv_w32 = with_float_bits(
                crate::emit::lower::resolve_host_float_bits(0b111, false),
                || build_valu_cs(&max_body).dxil,
            );
            let nv_w32 = with_float_bits(
                crate::emit::lower::resolve_host_float_bits(0b111, true),
                || build_valu_cs(&max_body).dxil,
            );
            crate::emit::lower::TEST_HOST_WAVE.set(prev_wave);

            assert_eq!(base_w32, non_nv_w32, "wave32 non-NVIDIA must match baseline DXIL");
            assert_ne!(base_w32, nv_w32, "wave32 NVIDIA with LARP_HOST_FLOAT must emit optimized DXIL");
        }
    }

    const VCC_LO: u32 = 106;
    const EXEC_LO: u32 = 126;
    /// VOPC `v_cmp_eq_u32 vcc_lo, k, v0` (`k` an inline constant 0..=64; v0: the thread's id).
    const fn v_cmp_eq_v0(k: u32) -> u32 {
        0x7C00_0000 | 0xC2 << 17 | (128 + k)
    }
    /// SOP1 `s_and_saveexec_b32 s<sdst>, vcc_lo`.
    const fn s_and_saveexec_vcc(sdst: u32) -> u32 {
        0xBE80_0000 | sdst << 16 | 0x3C << 8 | VCC_LO
    }
    /// SOP2 `s_or_b32 exec_lo, exec_lo, s<s>`.
    const fn s_or_exec(s: u32) -> u32 {
        0x8000_0000 | 0x10 << 23 | EXEC_LO << 16 | s << 8 | EXEC_LO
    }
    /// SOPP `s_cbranch_execz` `skip` dwords ahead of the next instruction.
    const fn s_cbranch_execz(skip: u32) -> u32 {
        0xBF80_0000 | 8 << 16 | skip
    }

    /// SOPP `s_barrier`.
    const S_BARRIER: u32 = 0xBF8A_0000;
    /// SOP1 `s_and_saveexec_b64 s[sdst:sdst+1], vcc`.
    const fn s_and_saveexec_vcc64(sdst: u32) -> u32 {
        0xBE80_0000 | sdst << 16 | 0x24 << 8 | VCC_LO
    }
    /// SOP2 `s_or_b64 exec, exec, s[s:s+1]`.
    const fn s_or_exec64(s: u32) -> u32 {
        0x8000_0000 | 0x11 << 23 | EXEC_LO << 16 | s << 8 | EXEC_LO
    }

    /// The heap handles (`(sampler, nonuniform)`) that translating `body` (a wave64 program
    /// with `wave64`) in a group of `threads` as `emit` does makes, and how many branches it
    /// took wave-wide. `host_wave32`: on a host whose widest wave is 32 lanes.
    fn translated(body: &[u32], threads: u32, wave64: bool, host_wave32: bool) -> (Vec<(bool, bool)>, usize) {
        super::super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().clear());
        super::super::WIDENED.set(0);
        let was = lower::TEST_HOST_WAVE.replace(Some(if host_wave32 { 32 } else { 64 }));
        build_cs_with(body, false, [threads, 1, 1], wave64, true);
        lower::TEST_HOST_WAVE.set(was);
        let handles = super::super::shader::HEAP_HANDLES.with(|h| h.take());
        assert!(!handles.is_empty(), "no heap handle made");
        (handles, super::super::WIDENED.get())
    }

    /// [`translated`] for a wave32 program in a group of 32 threads.
    fn handles_of(body: &[u32]) -> (Vec<(bool, bool)>, usize) {
        translated(body, 32, false, false)
    }

    fn all_uniform(handles: &[(bool, bool)]) -> bool {
        handles.iter().all(|&(_, nonuniform)| !nonuniform)
    }

    fn all_non_uniform(handles: &[(bool, bool)]) -> bool {
        handles.iter().all(|&(_, nonuniform)| nonuniform)
    }

    /// A descriptor loaded again in a region that lanes skip on their own (`s_and_saveexec`
    /// of a per-lane compare, `s_cbranch_execz`), used after the join: a phi of two edges,
    /// the skip's and the region's.
    fn per_lane_skip() -> Vec<u32> {
        let mut body = vec![v_cmp_eq_v0(0), s_and_saveexec_vcc(20), s_cbranch_execz(2)];
        body.extend_from_slice(&s_load_dwordx4(8, 4));
        body.push(s_or_exec(20));
        body
    }

    /// [`per_lane_skip`] in wave64 form (`s_and_saveexec_b64`, `s_or_b64 exec`).
    fn per_lane_skip64() -> Vec<u32> {
        let mut body = vec![v_cmp_eq_v0(0), s_and_saveexec_vcc64(20), s_cbranch_execz(2)];
        body.extend_from_slice(&s_load_dwordx4(8, 4));
        body.push(s_or_exec64(20));
        body
    }

    /// [`per_lane_skip`]: the descriptor phi joins the skip's edge and the region's. On the
    /// console the region's scalar load runs once for the wave; the lowering asks for the skip
    /// to be the wave's, the retry takes that one branch wave-wide, and the joined descriptor
    /// is the wave's one, a uniform handle.
    #[test]
    fn a_descriptor_joined_from_two_edges_after_a_per_lane_skip_takes_the_skip_wave_wide() {
        let (handles, widened) = handles_of(&per_lane_skip());
        assert_eq!(widened, 1, "{handles:?}");
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// Per-lane skips one inside the other, each loading the descriptor: both taken
    /// wave-wide, uniform.
    #[test]
    fn a_descriptor_joined_after_nested_per_lane_skips_takes_both_wave_wide() {
        let mut body = vec![v_cmp_eq_v0(0), s_and_saveexec_vcc(20), s_cbranch_execz(8)];
        body.extend_from_slice(&s_load_dwordx4(8, 4));
        body.extend([v_cmp_eq_v0(1), s_and_saveexec_vcc(21), s_cbranch_execz(2)]);
        body.extend_from_slice(&s_load_dwordx4(8, 4));
        body.extend([s_or_exec(21), s_or_exec(20)]);
        let (handles, widened) = handles_of(&body);
        assert_eq!(widened, 2, "{handles:?}");
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// A wave32 program on a wave32 host in a group of one wave: the console wave is the
    /// host's, the skip is taken wave-wide.
    #[test]
    fn a_wave32_join_on_a_wave32_host_takes_the_skip_wave_wide() {
        let (handles, widened) = translated(&per_lane_skip(), 32, false, true);
        assert_eq!(widened, 1, "{handles:?}");
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// A wave64 program on a host of 64-lane waves in a group of one wave: the console wave is
    /// the host's, the skip is taken wave-wide.
    #[test]
    fn a_wave64_join_on_a_wave64_host_takes_the_skip_wave_wide() {
        let (handles, widened) = translated(&per_lane_skip64(), 64, true, false);
        assert_eq!(widened, 1, "{handles:?}");
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// The same joins in groups of several console waves (four of 32 lanes, on either host;
    /// two of 64 on a wave64 host): each wave would take the skip on its own, so it is not
    /// taken wave-wide. Each lane keeps its own descriptor (non-uniform), nothing is asked of
    /// the retry, and the program is still translated.
    #[test]
    fn a_join_in_a_group_of_several_waves_falls_back_to_non_uniform() {
        for (body, threads, wave64, host_wave32) in [
            (per_lane_skip(), 128, false, true),
            (per_lane_skip(), 128, false, false),
            (per_lane_skip64(), 128, true, false),
        ] {
            let (handles, widened) = translated(&body, threads, wave64, host_wave32);
            let case = format!("{threads} threads, wave64 {wave64}, wave32 host {host_wave32}");
            assert_eq!(widened, 0, "{case}: {handles:?}");
            assert!(all_non_uniform(&handles), "{case}: {handles:?}");
        }
    }

    /// [`per_lane_skip`] with a group barrier (`s_barrier`) in the skipped region, in a group of
    /// four waves: taking the skip wave-wide would leave the barrier to the waves with a lane
    /// in the region, and the group would wait for the others forever. Not widened: each
    /// lane's own descriptor, non-uniform, and still a translation.
    #[test]
    fn a_join_after_a_skip_holding_a_group_barrier_in_several_waves_falls_back_to_non_uniform() {
        let mut body = vec![v_cmp_eq_v0(0), s_and_saveexec_vcc(20), s_cbranch_execz(3)];
        body.extend_from_slice(&s_load_dwordx4(8, 4));
        body.extend([S_BARRIER, s_or_exec(20)]);
        for host_wave32 in [true, false] {
            let (handles, widened) = translated(&body, 128, false, host_wave32);
            assert_eq!(widened, 0, "wave32 host {host_wave32}: {handles:?}");
            assert!(all_non_uniform(&handles), "wave32 host {host_wave32}: {handles:?}");
        }
    }

    /// A panic inside [`lower::with_split_joins`] (caught, as a compile worker does) leaves the
    /// setting it found: the next program on the thread is widened again, and inside an outer
    /// `with_split_joins` it stays per-lane.
    #[test]
    fn a_panic_inside_with_split_joins_restores_the_setting_before() {
        let caught = std::panic::catch_unwind(|| lower::with_split_joins(|| panic!("a lowering that panics")));
        assert!(caught.is_err());
        let (handles, widened) = handles_of(&per_lane_skip());
        assert_eq!(widened, 1, "{handles:?}");
        assert!(all_uniform(&handles), "{handles:?}");
        lower::with_split_joins(|| {
            let caught = std::panic::catch_unwind(|| lower::with_split_joins(|| panic!("a lowering that panics")));
            assert!(caught.is_err());
            let (handles, widened) = handles_of(&per_lane_skip());
            assert_eq!(widened, 0, "{handles:?}");
            assert!(all_non_uniform(&handles), "{handles:?}");
        });
    }

    /// A console mesh program of one wave of 32 lanes with a raw buffer view in its table (user
    /// data 0, so `s8` after the 8 system SGPRs: [`HwStage::user_sgpr`]): `s[12:15]` holds the
    /// view's descriptor, the lane's number is in `v0`, then `body` runs and every lane stores
    /// `v0` through `s[12:15]`. It exports nothing. Translated as `emit` does, and validated
    /// where `dxil.dll` is. The heap handles it made.
    fn mesh_handles_of(body: &[u32]) -> Vec<(bool, bool)> {
        let mut words = vec![s_mov_b32(9, 0x80)];
        words.extend_from_slice(&s_load_dwordx4(12, 8));
        // v_mbcnt_lo_u32_b32 v0, -1, 0
        words.extend([0xD765_0000, 193 | 128 << 9]);
        words.extend_from_slice(body);
        words.extend_from_slice(&buffer_store_dword(0, 12, 0));
        words.push(S_ENDPGM);
        let native = NativeProgram {
            stage: HwStage::Ms,
            wave64: false,
            vgprs: 8,
            layout: vec![RootParam {
                root: RootType::Table,
                table_offset_dwords: 0,
                sgprs: 1,
                base_register: 0,
                user_data: 0,
                slot: 0,
            }],
            used: vec![UsedResource {
                kind: ResourceType::Uav,
                root: RootType::Table,
                table_offset_dwords: 0,
                lower_bound: 0,
                stride: 0,
                dwords: 4,
                user_data: 0,
                slot: 0,
            }],
            io: StageIo::Ms(crate::native::MeshIo {
                outputs: Vec::new(),
                clip_cntl: 0,
                threads: 32,
                max_vertices: 3,
                max_primitives: 1,
                topology: 2,
                lds_bytes: 0,
            }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let io = io::raise(&p, &native).expect("io::raise");
        let c = crate::dxbc::Container { digest: [0; 16], version: (0, 0), size: 0, parts: Vec::new(), raw: &[] };
        super::super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().clear());
        super::super::WIDENED.set(0);
        let shader = super::super::emit(&c, &native, &p, &st, &io, &res).expect("emit");
        assert_eq!(shader.stage, HwStage::Ms);
        assert_eq!(super::super::WIDENED.get(), 0, "a mesh program is not widened");
        if let Ok(mut v) = validator::Validator::load(validator::Validator::default_path().as_deref()) {
            let mut copy = shader.dxil.clone();
            v.validate(&mut copy).expect("DXIL validation failed");
        }
        let handles = super::super::shader::HEAP_HANDLES.with(|h| h.take());
        assert!(!handles.is_empty(), "no heap handle made");
        handles
    }

    /// [`per_lane_skip`] in a mesh program (the descriptor `s[12:15]`, loaded again in the
    /// region from the table at `s[8:9]`): only compute programs take a skip wave-wide, so each
    /// lane keeps its own descriptor (non-uniform) and the mesh program still translates.
    #[test]
    fn a_descriptor_joined_after_a_per_lane_skip_in_a_mesh_program_is_non_uniform() {
        let mut body = vec![v_cmp_eq_v0(0), s_and_saveexec_vcc(20), s_cbranch_execz(2)];
        body.extend_from_slice(&s_load_dwordx4(12, 8));
        body.push(s_or_exec(20));
        let handles = mesh_handles_of(&body);
        assert!(all_non_uniform(&handles), "{handles:?}");
    }

    /// The control for [`a_descriptor_joined_after_a_per_lane_skip_in_a_mesh_program_is_non_uniform`]:
    /// the same mesh program without the skip makes a uniform handle.
    #[test]
    fn a_descriptor_loaded_once_in_a_mesh_program_is_uniform() {
        let handles = mesh_handles_of(&[]);
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// A wave64 program on a wave32 host, in a group of one console wave and of two: each
    /// console wave is two host waves, and such programs go through the forms of their own
    /// (`emit_forms`), so the skip is not taken wave-wide. Each lane keeps its own descriptor
    /// (non-uniform), nothing is asked of the retry, and the program is still translated.
    #[test]
    fn a_wave64_join_split_across_wave32_halves_falls_back_to_non_uniform() {
        for threads in [64, 128] {
            let (handles, widened) = translated(&per_lane_skip64(), threads, true, true);
            assert_eq!(widened, 0, "{threads} threads: {handles:?}");
            assert!(all_non_uniform(&handles), "{threads} threads: {handles:?}");
        }
    }

    /// [`per_lane_skip`] where the skip is not taken wave-wide (the form after the retry
    /// failed): each lane's own descriptor, a non-uniform handle, and still a translation.
    #[test]
    fn a_descriptor_joined_after_a_skip_left_per_lane_falls_back_to_non_uniform() {
        let (handles, widened) = lower::with_split_joins(|| handles_of(&per_lane_skip()));
        assert_eq!(widened, 0, "{handles:?}");
        assert!(all_non_uniform(&handles), "{handles:?}");
    }

    /// The same join after a branch on SCC of a scalar compare: the whole wave goes one way;
    /// uniform, nothing asked.
    #[test]
    fn a_descriptor_joined_after_a_scalar_branch_stays_uniform() {
        let mut body = vec![
            // s_cmp_eq_u32 s0, 0
            0xBF00_0000 | 0x06 << 16 | 128 << 8,
            // s_cbranch_scc0 over the load
            0xBF80_0000 | 4 << 16 | 2,
        ];
        body.extend_from_slice(&s_load_dwordx4(8, 4));
        let (handles, widened) = handles_of(&body);
        assert_eq!(widened, 0, "{handles:?}");
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// [`per_lane_skip`] with another scalar the region writes (`s12`) read past the join: with
    /// the skip the wave's, every lane holds the wave's `s12` as on the console; uniform.
    #[test]
    fn a_descriptor_joined_beside_another_escaping_scalar_is_uniform_once_the_skip_is_the_waves() {
        let mut body = vec![s_mov_b32(12, 128), v_cmp_eq_v0(0), s_and_saveexec_vcc(20), s_cbranch_execz(3)];
        body.extend_from_slice(&s_load_dwordx4(8, 4));
        body.extend([s_mov_b32(12, 133), s_or_exec(20), vop1(0x001, 0, sgpr(12))]);
        let (handles, widened) = handles_of(&body);
        assert_eq!(widened, 1, "{handles:?}");
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// [`per_lane_skip`] taken by `s_cbranch_execnz` (the region runs only when no lane is left
    /// in the mask): wave-wide too, uniform.
    #[test]
    fn a_descriptor_joined_after_an_execnz_skip_is_uniform_once_the_skip_is_the_waves() {
        let mut body = vec![v_cmp_eq_v0(0), s_and_saveexec_vcc(20), 0xBF80_0000 | 9 << 16 | 2];
        body.extend_from_slice(&s_load_dwordx4(8, 4));
        body.push(s_or_exec(20));
        let (handles, widened) = handles_of(&body);
        assert_eq!(widened, 1, "{handles:?}");
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// VOP3 `op dst, src0, src1, src2`.
    const fn vop3(op: u16, vdst: u8, src0: u16, src1: u16, src2: u16) -> [u32; 2] {
        [
            0xD400_0000 | (op as u32 & 0x3FF) << 16 | vdst as u32,
            src0 as u32 & 0x1FF | (src1 as u32 & 0x1FF) << 9 | (src2 as u32 & 0x1FF) << 18,
        ]
    }

    /// A scalar `s_cbranch_scc0` on a uniform root constant, `v_readfirstlane_b32`, or
    /// `v_readlane_b32` with a uniform lane selector inside an outer per-lane skip resolves to
    /// one wave-wide descriptor at its join without widening the outer skip or marking the
    /// handle non-uniform (across one-wave compute, multi-wave compute, and mesh).
    #[test]
    fn a_scalar_branch_inside_an_outer_per_lane_skip_stays_uniform_without_widening() {
        let mut cs_body = Vec::new();
        cs_body.extend_from_slice(&s_load_dwordx4(12, 4));
        cs_body.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(6),
            // s_cmp_eq_u32 s0, 0; s_cbranch_scc0 +2
            0xBF00_0000 | 0x06 << 16 | 128 << 8,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        cs_body.extend_from_slice(&s_load_dwordx4(12, 4));
        cs_body.extend_from_slice(&buffer_store_dword(0, 12, 4));
        cs_body.push(s_or_exec(20));

        for threads in [32, 128] {
            let (handles, widened) = translated(&cs_body, threads, false, true);
            assert_eq!(widened, 0, "{threads} threads: {handles:?}");
            assert!(all_uniform(&handles), "{threads} threads: {handles:?}");
        }

        let mut ms_body = Vec::new();
        ms_body.extend_from_slice(&s_load_dwordx4(16, 8));
        ms_body.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(6),
            // s_cmp_eq_u32 s8, 0; s_cbranch_scc0 +2
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 8,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        ms_body.extend_from_slice(&s_load_dwordx4(16, 8));
        ms_body.extend_from_slice(&buffer_store_dword(0, 16, 4));
        ms_body.push(s_or_exec(20));
        let ms_handles = mesh_handles_of(&ms_body);
        assert!(all_uniform(&ms_handles), "{ms_handles:?}");

        // Also test a `v_readfirstlane_b32` scalar test with an unrelated inner per-lane skip
        // inside the taken arm before the descriptor join.
        let mut rf_body = Vec::new();
        rf_body.extend_from_slice(&s_load_dwordx4(12, 4));
        rf_body.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(12),
            // v_readfirstlane_b32 s16, v0; s_cmp_eq_u32 s16, 0; s_cbranch_scc0 +7
            0x7E00_0000 | 16 << 17 | 0x02 << 9 | u32::from(vgpr(0)),
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 16,
            0xBF80_0000 | 4 << 16 | 7,
            // inner unrelated per-lane skip that rejoins before the outer scalar join
            v_cmp_eq_v0(1),
            s_and_saveexec_vcc(21),
            s_cbranch_execz(1),
            vop1(0x001, 2, 129),
            s_or_exec(21),
        ]);
        rf_body.extend_from_slice(&s_load_dwordx4(12, 4));
        rf_body.extend_from_slice(&buffer_store_dword(0, 12, 4));
        rf_body.push(s_or_exec(20));
        for threads in [32, 128] {
            let (handles, widened) = translated(&rf_body, threads, false, true);
            assert_eq!(widened, 0, "readfirstlane {threads} threads: {handles:?}");
            assert!(all_uniform(&handles), "readfirstlane {threads} threads: {handles:?}");
        }

        // Also test `v_readlane_b32` with a constant (uniform) lane selector in compute.
        let mut rl_body = Vec::new();
        rl_body.extend_from_slice(&s_load_dwordx4(12, 4));
        rl_body.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(8),
        ]);
        // v_readlane_b32 s16, v0, 0
        rl_body.extend_from_slice(&vop3(0x360, 16, vgpr(0), 128, 0));
        rl_body.extend([
            // s_cmp_eq_u32 s16, 0; s_cbranch_scc0 +2
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 16,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        rl_body.extend_from_slice(&s_load_dwordx4(12, 4));
        rl_body.extend_from_slice(&buffer_store_dword(0, 12, 4));
        rl_body.push(s_or_exec(20));
        for threads in [32, 128] {
            let (handles, widened) = translated(&rl_body, threads, false, true);
            assert_eq!(widened, 0, "readlane {threads} threads: {handles:?}");
            assert!(all_uniform(&handles), "readlane {threads} threads: {handles:?}");
        }
    }

    /// Soundness guard: if an `s_cbranch_scc0` inside an outer per-lane skip tests an SGPR that
    /// escaped from an earlier per-lane skip (`s16`), lanes can disagree on SCC at that branch,
    /// so its descriptor join must NOT be treated as wave-uniform.
    #[test]
    fn a_branch_on_an_escaping_per_lane_scalar_is_not_mistaken_for_a_uniform_join() {
        let mut body = Vec::new();
        body.extend_from_slice(&s_load_dwordx4(12, 4));
        body.extend([
            s_mov_b32(16, 128),
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(1),
            s_mov_b32(16, 129),
            s_or_exec(20),
            v_cmp_eq_v0(1),
            s_and_saveexec_vcc(21),
            s_cbranch_execz(6),
            // s_cmp_eq_u32 s16, 0; s_cbranch_scc0 +2
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 16,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        body.extend_from_slice(&s_load_dwordx4(12, 4));
        body.extend_from_slice(&buffer_store_dword(0, 12, 4));
        body.push(s_or_exec(21));

        let (handles_1w, widened_1w) = translated(&body, 32, false, true);
        assert!(widened_1w >= 1, "expected widening on 1-wave CS: {handles_1w:?}");
        assert!(all_uniform(&handles_1w), "{handles_1w:?}");

        let (handles_4w, widened_4w) = translated(&body, 128, false, true);
        assert_eq!(widened_4w, 0, "{handles_4w:?}");
        assert!(
            handles_4w.iter().any(|&(_, nonuniform)| nonuniform),
            "expected non-uniform handle on multi-wave CS: {handles_4w:?}"
        );
    }

    /// Several independent per-lane descriptor joins in one compute shader gather all split-join
    /// predecessors in a single lowering scan and widen together in one `widen` iteration.
    #[test]
    fn multiple_sequential_per_lane_descriptor_joins_widen_in_a_single_pass() {
        let mut body = Vec::new();
        for k in 0..4u32 {
            body.extend([v_cmp_eq_v0(k), s_and_saveexec_vcc(20), s_cbranch_execz(2)]);
            body.extend_from_slice(&s_load_dwordx4(8, 4));
            body.push(s_or_exec(20));
            body.extend_from_slice(&buffer_store_dword(0, 8, (4 * (k + 1)) as u16));
        }
        super::super::WIDEN_PASSES.set(0);
        let (handles, widened) = handles_of(&body);
        assert_eq!(widened, 4, "{handles:?}");
        assert_eq!(super::super::WIDEN_PASSES.get(), 1, "expected 1 widened pass");
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// A one-wave compute program that both joins a descriptor across a per-lane skip and needs
    /// `threading::constant_edges` to separate an unsupported SGPR on a mutually exclusive path
    /// widens cleanly on the threaded form without falling back to non-uniform handles.
    #[test]
    fn a_per_lane_descriptor_join_widens_cleanly_after_constant_edge_threading() {
        let mut body = per_lane_skip();
        body.extend([
            // v6 = 0; v7 = 0
            vop1(0x001, 6, 128),
            vop1(0x001, 7, 128),
            // s_cmp_eq_u32 s0, 0; s_cbranch_scc0 +2
            0xBF00_0000 | 0x06 << 16 | 128 << 8,
            0xBF80_0000 | 4 << 16 | 2,
            // taken arm: v6 = 1; v7 = s30 (unsupported hardware SGPR unless threaded away)
            vop1(0x001, 6, 129),
            vop1(0x001, 7, sgpr(30)),
            // join: if (v6 == 0) v0 = v7
            0x7C00_0000 | 0xC2 << 17 | 6 << 9 | 128,
            s_and_saveexec_vcc(22),
            s_cbranch_execz(1),
            vop1(0x001, 0, vgpr(7)),
            s_or_exec(22),
        ]);
        let (handles, widened) = handles_of(&body);
        assert_eq!(widened, 1, "{handles:?}");
        assert!(all_uniform(&handles), "{handles:?}");
    }

    /// Negative control (bug 1): lane-mask reads (`vcc_lo` ballot mask and `exec_lo`) must fail
    /// closed as non-uniform in `UniformJoins` rather than proving an inner scalar join uniform.
    #[test]
    fn a_lane_mask_read_branch_is_not_treated_as_a_uniform_join() {
        // Case A: ballot-popcount on `vcc_lo` inside an outer per-lane skip.
        let mut vcc_body = Vec::new();
        vcc_body.extend_from_slice(&s_load_dwordx4(12, 4));
        vcc_body.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(8),
            v_cmp_eq_v0(0),
            // s_bcnt1_i32_b32 s16, vcc_lo; s_cmp_eq_u32 s16, 0; s_cbranch_scc0 +2
            0xBE80_0000 | 16 << 16 | 0x0F << 8 | VCC_LO,
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 16,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        vcc_body.extend_from_slice(&s_load_dwordx4(12, 4));
        vcc_body.extend_from_slice(&buffer_store_dword(0, 12, 4));
        vcc_body.push(s_or_exec(20));

        // Case B: direct `exec_lo` popcount inside an outer per-lane skip.
        let mut exec_body = Vec::new();
        exec_body.extend_from_slice(&s_load_dwordx4(12, 4));
        exec_body.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(7),
            // s_bcnt1_i32_b32 s16, exec_lo; s_cmp_eq_u32 s16, 0; s_cbranch_scc0 +2
            0xBE80_0000 | 16 << 16 | 0x0F << 8 | EXEC_LO,
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 16,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        exec_body.extend_from_slice(&s_load_dwordx4(12, 4));
        exec_body.extend_from_slice(&buffer_store_dword(0, 12, 4));
        exec_body.push(s_or_exec(20));

        for (label, body) in [("vcc_lo", &vcc_body), ("exec_lo", &exec_body)] {
            let (handles_4w, widened_4w) = translated(body, 128, false, true);
            assert_eq!(widened_4w, 0, "{label} 128t: {handles_4w:?}");
            assert!(
                handles_4w.iter().any(|&(_, nonuniform)| nonuniform),
                "{label} 128t: lane-mask read must fail closed as non-uniform: {handles_4w:?}"
            );

            let (handles_1w, widened_1w) = translated(body, 32, false, true);
            assert!(
                widened_1w >= 1,
                "{label} 32t: lane-mask read must not bypass widening: {handles_1w:?}"
            );
        }
    }

    /// A minimal pixel shader (wave32) with root constants `s0..s3`, table UAV at `s4`,
    /// per-lane `v0` from `v_mbcnt_lo_u32_b32`, initial descriptor in `s[8:11]`, running `body`
    /// and exporting `mrt0`. Returns the heap handles emitted.
    fn pixel_handles_of(body: &[u32]) -> Vec<(bool, bool)> {
        let mut words = vec![s_mov_b32(5, 0x80)];
        words.extend_from_slice(&s_load_dwordx4(8, 4));
        // v_mbcnt_lo_u32_b32 v0, -1, 0 (per-lane value, not in `vgpr_uniform`)
        words.extend([0xD765_0000, 193 | 128 << 9]);
        words.extend_from_slice(body);
        words.extend_from_slice(&[0xF800_180F, 0x0000_0000, S_ENDPGM]);
        let native = NativeProgram {
            stage: HwStage::Ps,
            wave64: false,
            vgprs: 8,
            layout: vec![
                RootParam {
                    root: RootType::Constants,
                    table_offset_dwords: 0,
                    sgprs: 4,
                    base_register: 0,
                    user_data: 0,
                    slot: 0,
                },
                RootParam {
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    sgprs: 1,
                    base_register: 0,
                    user_data: 4,
                    slot: 1,
                },
            ],
            used: vec![UsedResource {
                kind: ResourceType::Uav,
                root: RootType::Table,
                table_offset_dwords: 0,
                lower_bound: 0,
                stride: 0,
                dwords: 4,
                user_data: 4,
                slot: 1,
            }],
            io: StageIo::Ps {
                inputs: Vec::new(),
                input_addr: 0,
                db_shader_control: 0,
                cb_shader_mask: 0xf,
                patches: Vec::new(),
            },
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let io = io::raise(&p, &native).expect("io::raise");
        let c = crate::dxbc::Container { digest: [0; 16], version: (0, 0), size: 0, parts: Vec::new(), raw: &[] };
        super::super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().clear());
        super::super::WIDENED.set(0);
        let shader = super::super::emit(&c, &native, &p, &st, &io, &res).expect("emit");
        assert_eq!(shader.stage, HwStage::Ps);
        assert_eq!(super::super::WIDENED.get(), 0, "a pixel program is not widened");
        if let Ok(mut v) = validator::Validator::load(validator::Validator::default_path().as_deref()) {
            let mut copy = shader.dxil.clone();
            v.validate(&mut copy).expect("DXIL validation failed");
        }
        let handles = super::super::shader::HEAP_HANDLES.with(|h| h.take());
        assert!(!handles.is_empty(), "no heap handle made");
        handles
    }

    /// Negative controls (bug 2): in a pixel shader, BOTH `v_readfirstlane_b32` and
    /// `v_readlane_b32` on a per-lane VGPR (`v0`) must fail closed due to helper-lane divergence,
    /// and `v_readlane_b32` with a non-uniform lane selector must fail closed in compute too.
    #[test]
    fn pixel_shader_readfirstlane_and_readlane_on_per_lane_vgpr_are_not_uniform_joins() {
        // PS control: uniform root constant `s0` inside an outer per-lane skip stays uniform.
        let mut ps_uniform = Vec::new();
        ps_uniform.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_uniform.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(6),
            0xBF00_0000 | 0x06 << 16 | 128 << 8,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        ps_uniform.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_uniform.extend_from_slice(&buffer_store_dword(0, 12, 4));
        ps_uniform.push(s_or_exec(20));
        let ctrl = pixel_handles_of(&ps_uniform);
        assert!(all_uniform(&ctrl), "PS uniform root-constant control: {ctrl:?}");

        // PS negative control A: `v_readfirstlane_b32 s16, v0` on per-lane `v0`.
        let mut ps_rf = Vec::new();
        ps_rf.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_rf.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(7),
            // v_readfirstlane_b32 s16, v0; s_cmp_eq_u32 s16, 0; s_cbranch_scc0 +2
            0x7E00_0000 | 16 << 17 | 0x02 << 9 | u32::from(vgpr(0)),
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 16,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        ps_rf.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_rf.extend_from_slice(&buffer_store_dword(0, 12, 4));
        ps_rf.push(s_or_exec(20));
        let rf_handles = pixel_handles_of(&ps_rf);
        assert!(
            rf_handles.iter().any(|&(_, nonuniform)| nonuniform),
            "PS v_readfirstlane_b32 on per-lane VGPR must fail closed: {rf_handles:?}"
        );

        // PS negative control B: `v_readlane_b32 s16, v0, s0` on per-lane `v0` with wave-uniform
        // dynamic lane selector `s0` (lowers to `WaveReadLaneAt` in PS; helper lanes can diverge).
        let mut ps_rl = Vec::new();
        ps_rl.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_rl.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(8),
        ]);
        ps_rl.extend_from_slice(&vop3(0x360, 16, vgpr(0), sgpr(0), 0));
        ps_rl.extend([
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 16,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        ps_rl.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_rl.extend_from_slice(&buffer_store_dword(0, 12, 4));
        ps_rl.push(s_or_exec(20));
        let rl_handles = pixel_handles_of(&ps_rl);
        assert!(
            rl_handles.iter().any(|&(_, nonuniform)| nonuniform),
            "PS v_readlane_b32 on per-lane VGPR must fail closed: {rl_handles:?}"
        );

        // CS negative control C: `v_readlane_b32 s16, v0, s17` with non-uniform escaping `s17`.
        let mut cs_rl_nonuniform = Vec::new();
        cs_rl_nonuniform.extend_from_slice(&s_load_dwordx4(12, 4));
        cs_rl_nonuniform.extend([
            s_mov_b32(17, 128),
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(1),
            s_mov_b32(17, 129),
            s_or_exec(20),
            v_cmp_eq_v0(1),
            s_and_saveexec_vcc(21),
            s_cbranch_execz(8),
        ]);
        cs_rl_nonuniform.extend_from_slice(&vop3(0x360, 16, vgpr(0), sgpr(17), 0));
        cs_rl_nonuniform.extend([
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 16,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        cs_rl_nonuniform.extend_from_slice(&s_load_dwordx4(12, 4));
        cs_rl_nonuniform.extend_from_slice(&buffer_store_dword(0, 12, 4));
        cs_rl_nonuniform.push(s_or_exec(21));
        let (handles_4w, widened_4w) = translated(&cs_rl_nonuniform, 128, false, true);
        assert_eq!(widened_4w, 0, "{handles_4w:?}");
        assert!(
            handles_4w.iter().any(|&(_, nonuniform)| nonuniform),
            "CS v_readlane_b32 with non-uniform lane selector must fail closed: {handles_4w:?}"
        );
    }

    /// Negative controls (bug 4): `UniformJoins` must be disabled for wave64-on-wave32,
    /// `LOCAL_WAVES`, and `LANE_PAIRS` forms (matching the `split_join` comment 100%).
    #[test]
    fn wave64_on_wave32_local_waves_and_lane_pairs_disable_uniform_joins() {
        // Wave64 uniform-join body.
        let mut body64 = Vec::new();
        body64.extend_from_slice(&s_load_dwordx4(12, 4));
        body64.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc64(20),
            s_cbranch_execz(6),
            0xBF00_0000 | 0x06 << 16 | 128 << 8,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        body64.extend_from_slice(&s_load_dwordx4(12, 4));
        body64.extend_from_slice(&buffer_store_dword(0, 12, 4));
        body64.push(s_or_exec64(20));

        // Control: wave64 on wave64 host keeps the join uniform with 0 widening.
        for threads in [64, 128] {
            let (handles, widened) = translated(&body64, threads, true, false);
            assert_eq!(widened, 0, "w64/w64 {threads}t: {handles:?}");
            assert!(all_uniform(&handles), "w64/w64 {threads}t: {handles:?}");
        }
        // Negative control: wave64 on wave32 host excludes `UniformJoins` -> non-uniform.
        for threads in [64, 128] {
            let (handles, widened) = translated(&body64, threads, true, true);
            assert_eq!(widened, 0, "w64/w32 {threads}t: {handles:?}");
            assert!(
                handles.iter().any(|&(_, nonuniform)| nonuniform),
                "w64/w32 {threads}t must disable UniformJoins: {handles:?}"
            );
        }

        // Wave32 uniform-join body under `with_local_waves` and `with_lane_pairs`.
        let mut body32 = Vec::new();
        body32.extend_from_slice(&s_load_dwordx4(12, 4));
        body32.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(6),
            0xBF00_0000 | 0x06 << 16 | 128 << 8,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        body32.extend_from_slice(&s_load_dwordx4(12, 4));
        body32.extend_from_slice(&buffer_store_dword(0, 12, 4));
        body32.push(s_or_exec(20));

        let (local_handles, local_widened) =
            lower::with_local_waves(|| translated(&body32, 32, false, true));
        assert_eq!(local_widened, 0, "local_waves: {local_handles:?}");
        assert!(
            local_handles.iter().any(|&(_, nonuniform)| nonuniform),
            "with_local_waves must disable UniformJoins: {local_handles:?}"
        );

        // Lane-pairs control: wave64 on wave64 host (`wave64 && host_uses_wave32()` is false, so
        // ONLY `LANE_PAIRS` disables `UniformJoins`), with `v_mbcnt_lo` so `wave_size == Some(64)`.
        let mut body64_pairs = vec![0xD765_0005, 193 | 128 << 9];
        body64_pairs.extend_from_slice(&body64);
        let (pair_ctrl_handles, pair_ctrl_widened) = translated(&body64_pairs, 64, true, false);
        assert_eq!(pair_ctrl_widened, 0, "lane_pairs control: {pair_ctrl_handles:?}");
        assert!(all_uniform(&pair_ctrl_handles), "lane_pairs control: {pair_ctrl_handles:?}");

        let (pair_handles, pair_widened) =
            lower::with_lane_pairs(|| translated(&body64_pairs, 64, true, false));
        assert_eq!(pair_widened, 0, "lane_pairs: {pair_handles:?}");
        assert!(
            pair_handles.iter().any(|&(_, nonuniform)| nonuniform),
            "with_lane_pairs must disable UniformJoins: {pair_handles:?}"
        );
    }

    /// Negative controls: a barrier inside a per-lane skip in multi-wave compute and a
    /// waterfall-loop descriptor load inside a per-lane/uniform region must stay non-uniform.
    #[test]
    fn barrier_and_waterfall_inside_per_lane_region_are_not_uniform_joins() {
        // Barrier negative control: outer per-lane skip + inner per-lane skip holding `s_barrier`
        // + descriptor load in 128-thread (4-wave) compute.
        let mut barrier_body = Vec::new();
        barrier_body.extend_from_slice(&s_load_dwordx4(12, 4));
        barrier_body.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(9),
            v_cmp_eq_v0(1),
            s_and_saveexec_vcc(21),
            s_cbranch_execz(3),
        ]);
        barrier_body.extend_from_slice(&s_load_dwordx4(12, 4));
        barrier_body.extend([S_BARRIER, s_or_exec(21)]);
        barrier_body.extend_from_slice(&buffer_store_dword(0, 12, 4));
        barrier_body.push(s_or_exec(20));
        for host_wave32 in [true, false] {
            let (handles, widened) = translated(&barrier_body, 128, false, host_wave32);
            assert_eq!(widened, 0, "barrier host32={host_wave32}: {handles:?}");
            assert!(
                handles.iter().any(|&(_, nonuniform)| nonuniform),
                "barrier host32={host_wave32} must stay non-uniform: {handles:?}"
            );
        }

        // Waterfall negative control: outer per-lane skip + inner uniform branch whose arm
        // runs a single-block waterfall loop (`v_readfirstlane_b32`, `v_cmp_eq_u32`,
        // `s_and_saveexec_b32`, `s_load_dwordx4`, `buffer_store_dword`, `s_xor_b32`,
        // `s_cbranch_execnz`) indexing the table per lane (`v5 = v0 << 5`).
        let mut wf_body = Vec::new();
        wf_body.extend([
            // v5 = v0 << 5 (v_lshlrev_b32 v5, 5, v0)
            0x1A << 25 | 5 << 17 | (128 + 5),
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(14),
            // s_cmp_eq_u32 s0, 0; s_cbranch_scc0 +11
            0xBF00_0000 | 0x06 << 16 | 128 << 8,
            0xBF80_0000 | 4 << 16 | 11,
            // s_mov_b32 s22, exec_lo
            s_mov_b32(22, EXEC_LO as u8),
            // waterfall loop block (9 dwords):
            // 0: v_readfirstlane_b32 s17, v5
            0x7E00_0000 | 17 << 17 | 0x02 << 9 | u32::from(vgpr(5)),
            // 1: v_cmp_eq_u32 vcc_lo, s17, v5
            0x7C00_0000 | 0xC2 << 17 | 5 << 9 | 17,
            // 2: s_and_saveexec_b32 s23, vcc_lo
            s_and_saveexec_vcc(23),
        ]);
        // 3..5: s_load_dwordx4 s[12:15], s[4:5], s17
        wf_body.extend_from_slice(&s_load_dwordx4_at(12, 4, 17));
        // 5..7: buffer_store_dword v0, 0, s[12:15], 0 offset:4
        wf_body.extend_from_slice(&buffer_store_dword(0, 12, 4));
        wf_body.extend([
            // 7: s_xor_b32 exec_lo, exec_lo, s23
            0x8000_0000 | 0x12 << 23 | EXEC_LO << 16 | 23 << 8 | EXEC_LO,
            // 8: s_cbranch_execnz -9 (back to v_readfirstlane_b32)
            0xBF80_0000 | 9 << 16 | ((-9i16) as u16 as u32),
            // restore exec_lo from s22
            s_mov_b32(EXEC_LO as u8, 22),
            // close outer skip
            s_or_exec(20),
        ]);

        // Verify `resource::track` actually recognized the waterfall load in this shader.
        let mut wf_words = vec![s_mov_b32(5, 0x80)];
        wf_words.extend_from_slice(&s_load_dwordx4(8, 4));
        for i in 0..4u8 {
            wf_words.push(vop1(0x001, i + 1, sgpr(i)));
        }
        wf_words.extend_from_slice(&wf_body);
        wf_words.extend_from_slice(&buffer_store_dword(0, 8, 0));
        wf_words.push(S_ENDPGM);
        let wf_code: Vec<u8> = wf_words.iter().flat_map(|w| w.to_le_bytes()).collect();
        let wf_p = ir::build(&wf_code, false, 8).expect("ir::build");
        let wf_st = structure::structure(&wf_p).expect("structure");
        let wf_layout = vec![
            RootParam { root: RootType::Constants, table_offset_dwords: 0, sgprs: 4, base_register: 0, user_data: 0, slot: 0 },
            RootParam { root: RootType::Table, table_offset_dwords: 0, sgprs: 1, base_register: 0, user_data: 4, slot: 1 },
        ];
        let wf_res = resource::track(&wf_p, &wf_layout, HwStage::Cs, Some(&wf_st)).expect("resource::track");
        assert!(
            !wf_res.waterfall.loads.is_empty(),
            "test setup: expected a proved waterfall load"
        );

        for threads in [32, 128] {
            let (handles, widened) = translated(&wf_body, threads, false, true);
            assert_eq!(widened, 0, "waterfall {threads}t: {handles:?}");
            assert!(
                handles.iter().any(|&(_, nonuniform)| nonuniform),
                "waterfall {threads}t must emit a non-uniform handle: {handles:?}"
            );
        }
    }

    /// Negative control (bug 5): an internal cycle inside one arm of a dominator hammock that
    /// does NOT touch `dom` or `join` violates the acyclic-hammock invariant and must fail closed.
    #[test]
    fn internal_hammock_loop_cycle_not_touching_dom_or_join_is_not_uniform() {
        let build_body = |with_internal_cycle: bool| {
            let mut body = Vec::new();
            body.extend_from_slice(&s_load_dwordx4(12, 4));
            body.extend([
                v_cmp_eq_v0(0),
                s_and_saveexec_vcc(20),
                s_cbranch_execz(10),
                // dom: s_cmp_eq_u32 s0, 0; s_cbranch_scc0 +6 (to join)
                0xBF00_0000 | 0x06 << 16 | 128 << 8,
                0xBF80_0000 | 4 << 16 | 6,
                // arm entry (separate from dom so the internal loop touches neither dom nor join):
                // s_mov_b32 s16, 1
                s_mov_b32(16, 129),
                // internal loop L (3 dwords): s_sub_u32 s16, s16, 1; s_cmp_lg_u32 s16, 0; s_cbranch_scc1 -3
                0x8000_0000 | 0x01 << 23 | 16 << 16 | 129 << 8 | 16,
                0xBF00_0000 | 0x07 << 16 | 128 << 8 | 16,
                if with_internal_cycle {
                    // s_cbranch_scc1 -3 (back to s_sub_u32, not touching dom or join)
                    0xBF80_0000 | 5 << 16 | ((-3i16) as u16 as u32)
                } else {
                    // s_nop 0 (acyclic control)
                    0xBF80_0000
                },
                // post-loop load before join (2 dwords):
            ]);
            body.extend_from_slice(&s_load_dwordx4(12, 4));
            // join:
            body.extend_from_slice(&buffer_store_dword(0, 12, 4));
            body.push(s_or_exec(20));
            body
        };

        // Acyclic control: stays uniform with 0 widening on both 32 and 128 threads.
        let acyclic = build_body(false);
        for threads in [32, 128] {
            let (handles, widened) = translated(&acyclic, threads, false, true);
            assert_eq!(widened, 0, "acyclic control {threads}t: {handles:?}");
            assert!(all_uniform(&handles), "acyclic control {threads}t: {handles:?}");
        }

        // Internal cycle: must be rejected by strict 3-color DFS acyclicity check!
        let cyclic = build_body(true);
        let (handles_4w, widened_4w) = translated(&cyclic, 128, false, true);
        assert_eq!(widened_4w, 0, "cyclic 128t: {handles_4w:?}");
        assert!(
            handles_4w.iter().any(|&(_, nonuniform)| nonuniform),
            "cyclic hammock (not touching dom/join) must fail closed on 128t: {handles_4w:?}"
        );
        let (handles_1w, widened_1w) = translated(&cyclic, 32, false, true);
        assert!(
            widened_1w >= 1,
            "cyclic hammock (not touching dom/join) must widen on 32t instead of being proved uniform: {handles_1w:?}"
        );
    }

    /// Negative control (bug 6): a genuine `Stop::Fail` after a deferred split-join must be
    /// preserved with its real error and non-zero byte offset, NEVER rewritten to `LANE_MASK`
    /// at offset `0`.
    #[test]
    fn genuine_stop_fail_after_deferred_split_join_is_not_rewritten_to_lane_mask() {
        // Construct a 1-wave (32-thread) CS where:
        // 1. `per_lane_skip()` + `buffer_store_dword` triggers `split_join` (`split_join_needed = true`).
        // 2. A subsequent effect instruction reads an unsupported hardware SGPR (`s108` / `ttmp0`
        //    -> `v2` -> `buffer_store_dword`), triggering a genuine `Stop::Fail` at
        //    `expected_offset > 0` with `what == "a hardware SGPR input"`.
        let mut words = vec![s_mov_b32(5, 0x80)];
        words.extend_from_slice(&s_load_dwordx4(8, 4));
        words.extend_from_slice(&per_lane_skip());
        words.extend_from_slice(&buffer_store_dword(0, 8, 4));
        words.push(vop1(0x001, 2, sgpr(108)));
        let expected_offset = words.len() * 4;
        words.extend_from_slice(&buffer_store_dword(2, 8, 8));
        words.push(S_ENDPGM);

        let native = NativeProgram {
            stage: HwStage::Cs,
            wave64: false,
            vgprs: 8,
            layout: vec![
                RootParam { root: RootType::Constants, table_offset_dwords: 0, sgprs: 4, base_register: 0, user_data: 0, slot: 0 },
                RootParam { root: RootType::Table, table_offset_dwords: 0, sgprs: 1, base_register: 0, user_data: 4, slot: 1 },
            ],
            used: vec![UsedResource {
                kind: ResourceType::Uav,
                root: RootType::Table,
                table_offset_dwords: 0,
                lower_bound: 0,
                stride: 0,
                dwords: 4,
                user_data: 4,
                slot: 1,
            }],
            io: StageIo::Cs(ComputeIo { rsrc2: 5 << 1, threads: [32, 1, 1] }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let io = io::raise(&p, &native).expect("io::raise");
        let c = crate::dxbc::Container { digest: [0; 16], version: (0, 0), size: 0, parts: Vec::new(), raw: &[] };

        // Direct `lower::lower` check:
        lower::take_needs();
        let lower_err = lower::lower(&lower::Parts {
            native: &native,
            p: &p,
            st: &st,
            io: &io,
            res: &res,
            inputs: Vec::new(),
            outputs: Vec::new(),
            prims: Vec::new(),
            mesh_stride: 0,
        })
        .err()
        .expect("expected genuine failure from lower::lower");
        assert!(
            !lower::take_needs().is_empty(),
            "test setup: split_join must have recorded needs before the genuine failure"
        );
        match lower_err {
            crate::ShaderError::Unsupported { offset, what } => {
                assert_eq!(offset, expected_offset, "real failure offset must not be zeroed");
                assert_ne!(what, lower::LANE_MASK, "real Stop::Fail must not be rewritten to LANE_MASK");
                assert_eq!(what, "a hardware SGPR input");
            }
            other => panic!("unexpected error variant: {other:?}"),
        }

        // End-to-end `emit` check:
        let emit_err = super::super::emit(&c, &native, &p, &st, &io, &res)
            .expect_err("expected genuine failure from emit");
        match emit_err {
            crate::ShaderError::Unsupported { offset, what } => {
                assert_eq!(offset, expected_offset, "emit must preserve real failure offset");
                assert_ne!(what, lower::LANE_MASK, "emit must not rewrite Stop::Fail to LANE_MASK");
                assert_eq!(what, "a hardware SGPR input");
            }
            other => panic!("unexpected error variant: {other:?}"),
        }
    }

    /// GPU + WARP output-equivalence test: a compute shader with an outer per-lane skip
    /// (`v0 < 16`) and two inner wave-uniform scalar descriptor joins (`s0 == 0` -> View B,
    /// `s0 == 1` -> stays View A) produces bit-for-bit identical output across:
    /// 1. `UniformJoins` fast-path (`widened == 0`, uniform handles)
    /// 2. Widened fallback (`TEST_DISABLE_UNIFORM_JOINS = true`, `widened >= 1`, uniform handles)
    /// 3. Split-joins non-uniform fallback (`TEST_DISABLE_UNIFORM_JOINS = true` + `with_split_joins`)
    ///
    /// Runs on both hardware D3D12 and WARP, checking exact expected View A / View B contents.
    #[test]
    fn uniform_join_matches_widened_fallback_bit_for_bit_on_gpu_and_warp() {
        let gbv = std::env::var_os("LARP_TEST_GBV").is_some();
        let body = [
            // Copy initial View A descriptor s[8:11] -> s[12:15] (by loading View A into s[12:15])
            // and prepare table offset s13 = 32 (View B).
            s_mov_b32(13, 128 + 32),
            // v1 = (v0 + 1) * 4 (byte offset for lane v0)
            0x1A << 25 | 1 << 17 | (128 + 2),          // v_lshlrev_b32 v1, 2, v0
            0x25 << 25 | 1 << 17 | 1 << 9 | (128 + 4), // v_add_nc_u32 v1, 4, v1
            // Outer per-lane skip: only lanes 0..15 enter (`v_cmp_gt_u32 vcc_lo, 16, v0`).
            0x7C00_0000 | 0xC4 << 17 | (128 + 16),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(17),
            // First inner uniform scalar branch: `s0 == 0` is true (root constant 0 is 0),
            // so fallthrough loads View B (offset 32) into s[8:11].
            0xBF00_0000 | 0x06 << 16 | 128 << 8, // s_cmp_eq_u32 s0, 0
            0xBF80_0000 | 4 << 16 | 2,           // s_cbranch_scc0 +2
            s_load_dwordx4_at(8, 4, 13)[0],      // s_load_dwordx4 s[8:11], s[4:5], s13 (View B)
            s_load_dwordx4_at(8, 4, 13)[1],
            // v2 = v0 + 17; store v2 through joined s[8:11] (View B) at byte `v1`
            0x25 << 25 | 2 << 17 | (128 + 17), // v_add_nc_u32 v2, 17, v0
            0x38 << 26 | 0x1C << 18 | 1 << 12, // buffer_store_dword v2, v1, s[8:11], 0 offen
            0x80 << 24 | (8 >> 2) << 16 | 2 << 8 | 1,
            // Reload View A into s[8:11] for the second uniform join test.
            s_load_dwordx4(8, 4)[0],
            s_load_dwordx4(8, 4)[1],
            // Second inner uniform scalar branch: `s0 == 1` is false, so branch skips loading
            // View B and keeps View A.
            0xBF00_0000 | 0x06 << 16 | 129 << 8, // s_cmp_eq_u32 s0, 1
            0xBF80_0000 | 4 << 16 | 2,           // s_cbranch_scc0 +2
            s_load_dwordx4_at(8, 4, 13)[0],      // skipped
            s_load_dwordx4_at(8, 4, 13)[1],
            // v3 = v0 + 49; store v3 through joined s[8:11] (View A) at byte `v1`
            0x25 << 25 | 3 << 17 | (128 + 49), // v_add_nc_u32 v3, 49, v0
            0x38 << 26 | 0x1C << 18 | 1 << 12, // buffer_store_dword v3, v1, s[8:11], 0 offen
            0x80 << 24 | (8 >> 2) << 16 | 3 << 8 | 1,
            // Rejoin outer per-lane skip.
            s_or_exec(20),
        ];

        // 1. Uniform-join path (`widened == 0`, uniform handles).
        super::super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().clear());
        super::super::WIDENED.set(0);
        let uniform_shader = build_two_view_cs(&body);
        let uniform_handles = super::super::shader::HEAP_HANDLES.with(|h| h.take());
        assert_eq!(super::super::WIDENED.get(), 0, "uniform-join path must not widen");
        assert!(all_uniform(&uniform_handles), "uniform-join handles: {uniform_handles:?}");

        // 2. Widened-fallback path (`UniformJoins` disabled -> widens outer skip).
        // 3. Split-joins non-uniform fallback path (`UniformJoins` disabled + `with_split_joins`).
        // Restore `TEST_DISABLE_UNIFORM_JOINS` via a `Drop` guard so panics cannot leak it.
        let (widened_shader, widened_handles, widened_count, split_shader, split_handles, split_widened) = {
            struct DisableUniformJoinsGuard(bool);
            impl Drop for DisableUniformJoinsGuard {
                fn drop(&mut self) {
                    lower::TEST_DISABLE_UNIFORM_JOINS.set(self.0);
                }
            }
            let _guard = DisableUniformJoinsGuard(lower::TEST_DISABLE_UNIFORM_JOINS.replace(true));
            super::super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().clear());
            super::super::WIDENED.set(0);
            let widened_shader = build_two_view_cs(&body);
            let widened_handles = super::super::shader::HEAP_HANDLES.with(|h| h.take());
            let widened_count = super::super::WIDENED.get();

            super::super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().clear());
            super::super::WIDENED.set(0);
            let split_shader = lower::with_split_joins(|| build_two_view_cs(&body));
            let split_handles = super::super::shader::HEAP_HANDLES.with(|h| h.take());
            let split_widened = super::super::WIDENED.get();
            (widened_shader, widened_handles, widened_count, split_shader, split_handles, split_widened)
        };

        assert!(widened_count >= 1, "widened fallback must widen: {widened_handles:?}");
        assert!(all_uniform(&widened_handles), "widened fallback handles: {widened_handles:?}");
        assert_eq!(split_widened, 0, "split-joins fallback must not widen");
        assert!(
            split_handles.iter().any(|&(_, nonuniform)| nonuniform),
            "split-joins fallback must emit non-uniform handles: {split_handles:?}"
        );

        let mut expected = vec![0u32; 128];
        for lane in 0..16u32 {
            expected[(lane + 1) as usize] = lane + 49; // View A
            expected[(64 + lane + 1) as usize] = lane + 17; // View B
        }

        let mut wrong = Vec::new();
        let mut ran = Vec::new();
        let mut skipped = Vec::new();
        for (backend, warp) in [("hardware", false), ("WARP", true)] {
            let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
            let host = match checked_device(warp) {
                Ok(host) => host,
                Err(e) => {
                    eprintln!("{backend}: no device: {e}");
                    skipped.push(format!("{backend}: no device: {e}"));
                    continue;
                }
            };
            clear_debug_messages(&host);
            let uniform_out = match run_two_views(&host, &uniform_shader) {
                Ok(out) => out,
                Err(e) => {
                    eprintln!("{backend}: uniform_shader failed/refused: {e}");
                    skipped.push(format!("{backend}: uniform: {e}"));
                    continue;
                }
            };
            let widened_out = match run_two_views(&host, &widened_shader) {
                Ok(out) => out,
                Err(e) => {
                    // WARP may refuse WaveSize(32) required by widened_shader; still verify
                    // uniform_shader vs expected and split_shader on WARP!
                    eprintln!("{backend}: widened_shader refused (e.g. wave size on WARP): {e}");
                    let split_out = run_two_views(&host, &split_shader)
                        .unwrap_or_else(|se| panic!("{backend}: split_shader failed: {se}"));
                    if uniform_out != expected {
                        wrong.push(format!("{backend}: uniform_out != expected"));
                    }
                    if uniform_out != split_out {
                        wrong.push(format!("{backend}: uniform_out != split_out"));
                    }
                    ran.push(backend);
                    continue;
                }
            };
            let split_out = run_two_views(&host, &split_shader)
                .unwrap_or_else(|e| panic!("{backend}: split_shader failed: {e}"));
            let messages = match debug_messages(&host) {
                Ok(messages) => messages,
                Err(e) if gbv => panic!("{backend}: LARP_TEST_GBV: {e}"),
                Err(_) => Vec::new(),
            };
            for (severity, m) in messages {
                eprintln!("{backend} debug layer ({severity}): {m}");
                if gbv && severity <= 2 {
                    wrong.push(format!("{backend}: debug layer message of severity {severity}: {m}"));
                }
            }
            ran.push(backend);
            if uniform_out != expected {
                wrong.push(format!("{backend}: uniform_out != expected"));
            }
            if uniform_out != widened_out {
                wrong.push(format!("{backend}: uniform_out != widened_out"));
            }
            if uniform_out != split_out {
                wrong.push(format!("{backend}: uniform_out != split_out"));
            }
        }
        assert!(
            !ran.is_empty(),
            "expected at least one GPU/WARP backend to execute ({})",
            skipped.join("; ")
        );
        if gbv {
            assert!(
                ran.contains(&"hardware"),
                "LARP_TEST_GBV: hardware backend did not run ({})",
                skipped.join("; ")
            );
        }
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }

    /// Regression test (Critical #1): a hammock with a side-exit cycle `B -> y -> dom`
    /// (`y ∉ masks`, `y != join`) must be rejected by `hammock_is_uniform` even when every
    /// branch inside `masks` is uniform, `masks` itself is acyclic, and `join` cannot reach `dom`.
    #[test]
    fn hammock_side_exit_cycle_back_to_dom_is_not_uniform() {
        let build_body = |side_exit_loops_to_dom: bool| {
            let mut body = Vec::new();
            body.extend_from_slice(&s_load_dwordx4(12, 4));
            body.extend([
                v_cmp_eq_v0(0),
                s_and_saveexec_vcc(20),
                // Outer skip jumps over indices 0..11 to `s_or_exec(20)` at 11.
                s_cbranch_execz(11),
                // 0 (dom): s_cmp_eq_u32 s0, 0
                0xBF00_0000 | 0x06 << 16 | 128 << 8,
                // 1: s_cbranch_scc0 +7 (-> join at 9)
                0xBF80_0000 | 4 << 16 | 7,
                // 2 (B): s_cmp_eq_u32 s1, 0
                0xBF00_0000 | 0x06 << 16 | 128 << 8 | 1,
                // 3: s_cbranch_scc0 +3 (-> side-exit y at 7)
                0xBF80_0000 | 4 << 16 | 3,
            ]);
            // 4..6 (B2): s_load_dwordx4 s[12:15], s[4:5], 0
            body.extend_from_slice(&s_load_dwordx4(12, 4));
            body.extend([
                // 6: s_branch +2 (-> join at 9)
                0xBF80_0000 | 2 << 16 | 2,
                // 7 (y): s_nop 0
                0xBF80_0000,
                // 8: s_branch -9 (back to dom at 0) OR s_branch +2 (forward to s_or_exec at 11)
                if side_exit_loops_to_dom {
                    0xBF80_0000 | 2 << 16 | ((-9i16) as u16 as u32)
                } else {
                    0xBF80_0000 | 2 << 16 | 2
                },
            ]);
            // 9..11 (join): buffer_store_dword v0, 0, s[12:15], 0 offset:4
            body.extend_from_slice(&buffer_store_dword(0, 12, 4));
            // 11: s_or_exec(20)
            body.push(s_or_exec(20));
            body
        };

        // Positive control: forward side exit `B -> y -> after_join` stays uniform with 0 widening.
        let acyclic = build_body(false);
        for threads in [32, 128] {
            let (handles, widened) = translated(&acyclic, threads, false, true);
            assert_eq!(widened, 0, "acyclic side-exit {threads}t: {handles:?}");
            assert!(all_uniform(&handles), "acyclic side-exit {threads}t: {handles:?}");
        }

        // Negative control: side-exit cycle `B -> y -> dom` must fail closed.
        let cyclic = build_body(true);
        let (handles_4w, widened_4w) = translated(&cyclic, 128, false, true);
        assert_eq!(widened_4w, 0, "side-exit cycle 128t: {handles_4w:?}");
        assert!(
            handles_4w.iter().any(|&(_, nonuniform)| nonuniform),
            "side-exit cycle B -> y -> dom must fail closed on 128t: {handles_4w:?}"
        );
        let (handles_1w, widened_1w) = translated(&cyclic, 32, false, true);
        assert!(
            widened_1w >= 1,
            "side-exit cycle B -> y -> dom must widen on 32t: {handles_1w:?}"
        );
    }

    /// Regression test (High #2): in a pixel shader, copying a non-uniform SGPR (from a rejected
    /// `v_readfirstlane_b32` or a lane-mask `s_bcnt1_i32_b32`) into a VGPR via `v_mov_b32 v2, s16`
    /// and reading it back via `v_readfirstlane_b32 s17, v2` must NOT bypass `ps_src0_is_uniform`
    /// and enter `wave_uniform`, while copying a genuine uniform SGPR (`s0`) stays uniform.
    #[test]
    fn pixel_shader_nonuniform_sgpr_copied_through_vgpr_is_not_uniform() {
        // Positive control: uniform root constant `s0` -> `v_mov_b32 v2, s0` -> `v_readfirstlane_b32 s17, v2`.
        let mut ps_uniform = Vec::new();
        ps_uniform.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_uniform.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(8),
            vop1(0x001, 2, sgpr(0)),
            0x7E00_0000 | 17 << 17 | 0x02 << 9 | u32::from(vgpr(2)),
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 17,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        ps_uniform.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_uniform.extend_from_slice(&buffer_store_dword(0, 12, 4));
        ps_uniform.push(s_or_exec(20));
        let ctrl = pixel_handles_of(&ps_uniform);
        assert!(all_uniform(&ctrl), "PS uniform s0 -> v2 -> s17 control: {ctrl:?}");

        // Negative control A: rejected `v_readfirstlane_b32 s16, v0` -> `v_mov_b32 v2, s16` -> `v_readfirstlane_b32 s17, v2`.
        let mut ps_rf_bounce = Vec::new();
        ps_rf_bounce.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_rf_bounce.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(9),
            0x7E00_0000 | 16 << 17 | 0x02 << 9 | u32::from(vgpr(0)),
            vop1(0x001, 2, sgpr(16)),
            0x7E00_0000 | 17 << 17 | 0x02 << 9 | u32::from(vgpr(2)),
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 17,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        ps_rf_bounce.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_rf_bounce.extend_from_slice(&buffer_store_dword(0, 12, 4));
        ps_rf_bounce.push(s_or_exec(20));
        let rf_handles = pixel_handles_of(&ps_rf_bounce);
        assert!(
            rf_handles.iter().any(|&(_, nonuniform)| nonuniform),
            "PS rejected v_readfirstlane -> v_mov -> v_readfirstlane must fail closed: {rf_handles:?}"
        );

        // Negative control B: lane-mask `s_bcnt1_i32_b32 s16, vcc_lo` -> `v_mov_b32 v2, s16` -> `v_readfirstlane_b32 s17, v2`.
        let mut ps_bcnt_bounce = Vec::new();
        ps_bcnt_bounce.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_bcnt_bounce.extend([
            v_cmp_eq_v0(0),
            s_and_saveexec_vcc(20),
            s_cbranch_execz(10),
            v_cmp_eq_v0(0),
            0xBE80_0000 | 16 << 16 | 0x0F << 8 | VCC_LO,
            vop1(0x001, 2, sgpr(16)),
            0x7E00_0000 | 17 << 17 | 0x02 << 9 | u32::from(vgpr(2)),
            0xBF00_0000 | 0x06 << 16 | 128 << 8 | 17,
            0xBF80_0000 | 4 << 16 | 2,
        ]);
        ps_bcnt_bounce.extend_from_slice(&s_load_dwordx4(12, 4));
        ps_bcnt_bounce.extend_from_slice(&buffer_store_dword(0, 12, 4));
        ps_bcnt_bounce.push(s_or_exec(20));
        let bcnt_handles = pixel_handles_of(&ps_bcnt_bounce);
        assert!(
            bcnt_handles.iter().any(|&(_, nonuniform)| nonuniform),
            "PS s_bcnt1(vcc_lo) -> v_mov -> v_readfirstlane must fail closed: {bcnt_handles:?}"
        );
    }

    /// Regression test (High #3): an escaping per-lane scalar (`s16`) driving a whole-wave
    /// `s_cbranch_scc0` around `s_mov_b32 s17, 1` must NOT let `s17_phi` enter `wave_uniform`
    /// even though both incoming values are constants and `all_lane_blocks` marks both
    /// predecessors `whole`.
    #[test]
    fn escaping_per_lane_scalar_branch_does_not_poison_whole_wave_scalar_phi() {
        let build_body = |use_escaping_scalar: bool| {
            let mut body = Vec::new();
            body.extend_from_slice(&s_load_dwordx4(12, 4));
            body.extend([
                s_mov_b32(16, 128),
                v_cmp_eq_v0(0),
                s_and_saveexec_vcc(20),
                s_cbranch_execz(1),
                s_mov_b32(16, 129),
                s_or_exec(20),
                s_mov_b32(17, 128),
                0xBF00_0000 | 0x06 << 16 | 128 << 8 | if use_escaping_scalar { 16 } else { 0 },
                0xBF80_0000 | 4 << 16 | 1,
                s_mov_b32(17, 129),
                v_cmp_eq_v0(1),
                s_and_saveexec_vcc(21),
                s_cbranch_execz(6),
                0xBF00_0000 | 0x06 << 16 | 128 << 8 | 17,
                0xBF80_0000 | 4 << 16 | 2,
            ]);
            body.extend_from_slice(&s_load_dwordx4(12, 4));
            body.extend_from_slice(&buffer_store_dword(0, 12, 4));
            body.push(s_or_exec(21));
            body
        };

        // Positive control: uniform `s0` driving `s_cbranch_scc0` around `s_mov_b32 s17, 1`.
        let uniform = build_body(false);
        for threads in [32, 128] {
            let (handles, widened) = translated(&uniform, threads, false, true);
            assert_eq!(widened, 0, "uniform scalar phi {threads}t: {handles:?}");
            assert!(all_uniform(&handles), "uniform scalar phi {threads}t: {handles:?}");
        }

        // Negative control: escaping per-lane `s16` driving `s_cbranch_scc0` around `s_mov_b32 s17, 1`.
        let poisoned = build_body(true);
        let (handles_4w, widened_4w) = translated(&poisoned, 128, false, true);
        assert_eq!(widened_4w, 0, "poisoned scalar phi 128t: {handles_4w:?}");
        assert!(
            handles_4w.iter().any(|&(_, nonuniform)| nonuniform),
            "escaping per-lane s16 branch must not put s17_phi into wave_uniform on 128t: {handles_4w:?}"
        );
        let (handles_1w, widened_1w) = translated(&poisoned, 32, false, true);
        assert!(
            widened_1w >= 1,
            "escaping per-lane s16 branch must widen on 32t: {handles_1w:?}"
        );
    }

    /// Regression test (Medium #4, end-to-end): a standalone `Source::Select { scc, .. }` inside
    /// a per-lane skip (`!whole[at_block]`) with a non-uniform `scc` must emit a non-uniform
    /// handle, while the same `Source::Select` with a uniform `scc` stays uniform. (Nested
    /// `Source::Select` inside `Source::Phi` is also tested directly on `Lower::joined_alike_at`
    /// in `lower::tests::source_select_with_nonuniform_scc_inside_phi_is_rejected_by_joined_alike_at`.)
    #[test]
    fn source_select_with_nonuniform_scc_inside_per_lane_skip_is_nonuniform() {
        const fn s_cselect_b64(sdst: u8, src0: u8, src1: u8) -> u32 {
            0x8000_0000 | 0x0B << 23 | (sdst as u32) << 16 | (src1 as u32) << 8 | src0 as u32
        }
        let build_body = |nonuniform_scc: bool| {
            let mut body = Vec::new();
            body.push(s_mov_b32(23, 128 + 32));
            body.extend_from_slice(&s_load_dwordx4(12, 4));
            body.extend_from_slice(&s_load_dwordx4_at(16, 4, 23));
            body.extend([
                s_mov_b32(22, 128),
                v_cmp_eq_v0(0),
                s_and_saveexec_vcc(20),
                s_cbranch_execz(1),
                s_mov_b32(22, 129),
                s_or_exec(20),
                v_cmp_eq_v0(1),
                s_and_saveexec_vcc(21),
                s_cbranch_execz(5),
                // Select condition inside per-lane skip (`!whole[at_block]`): non-uniform `s22` vs uniform `s1`.
                0xBF00_0000 | 0x06 << 16 | 128 << 8 | if nonuniform_scc { 22 } else { 1 },
                s_cselect_b64(12, 16, 12),
                s_cselect_b64(14, 18, 14),
            ]);
            body.extend_from_slice(&buffer_store_dword(0, 12, 4));
            body.push(s_or_exec(21));
            body
        };

        // Both descriptor loads are read as operands of `s_cselect_b64`, so `size_view_handle`
        // emits two non-uniform size-query handles regardless; the `Source::Select` store handle
        // itself is uniform for `s1` (2 uniform handles total) and non-uniform for `s22` (1 total).
        let uniform = build_body(false);
        let nonuniform = build_body(true);
        for threads in [32, 128] {
            let (u_handles, u_widened) = translated(&uniform, threads, false, true);
            assert_eq!(u_widened, 0, "uniform standalone select {threads}t: {u_handles:?}");
            let (nu_handles, nu_widened) = translated(&nonuniform, threads, false, true);
            assert_eq!(nu_widened, 0, "nonuniform standalone select {threads}t: {nu_handles:?}");
            let u_uniform_count = u_handles.iter().filter(|&&(_, nu)| !nu).count();
            let nu_uniform_count = nu_handles.iter().filter(|&&(_, nu)| !nu).count();
            assert_eq!(
                u_uniform_count, 2,
                "uniform standalone Source::Select must emit a uniform store handle on {threads}t: {u_handles:?}"
            );
            assert_eq!(
                nu_uniform_count, 1,
                "non-uniform standalone Source::Select must emit a non-uniform store handle on {threads}t: {nu_handles:?}"
            );
        }
    }

    /// Regression test (Medium #5): `SMEM` loads with `cache.glc`, loads targeting writable
    /// `MEMORY` UAVs (`Address::param == MEMORY`), and `s_buffer_load_*` reading a `ResourceType::Uav`
    /// must be excluded from `wave_uniform`, while non-`glc` read-only `CODE` and `ResourceType::Srv`
    /// `SMEM` loads remain uniform.
    #[test]
    fn smem_glc_memory_and_uav_loads_are_excluded_from_wave_uniform() {
        const fn s_getpc_b64(sdst: u8) -> u32 {
            0xBE80_0000 | (sdst as u32) << 16 | 0x1F << 8
        }
        const fn s_load_dword(dst: u8, base: u8, glc: bool) -> [u32; 2] {
            [
                0x3D << 26 | (glc as u32) << 16 | (dst as u32) << 6 | (base as u32 >> 1),
                125 << 25,
            ]
        }
        const fn s_buffer_load_dword(dst: u8, base: u8, glc: bool) -> [u32; 2] {
            [
                0x3D << 26
                    | 0x08 << 18
                    | (glc as u32) << 16
                    | (dst as u32) << 6
                    | (base as u32 >> 1),
                125 << 25,
            ]
        }

        let wrap_branch_on_s16 = |load_s16: &[u32]| {
            let mut body = Vec::new();
            body.extend_from_slice(&s_load_dwordx4(12, 4));
            body.extend_from_slice(load_s16);
            body.extend([
                v_cmp_eq_v0(0),
                s_and_saveexec_vcc(20),
                s_cbranch_execz(6),
                0xBF00_0000 | 0x06 << 16 | 128 << 8 | 16,
                0xBF80_0000 | 4 << 16 | 2,
            ]);
            body.extend_from_slice(&s_load_dwordx4(12, 4));
            body.extend_from_slice(&buffer_store_dword(0, 12, 4));
            body.push(s_or_exec(20));
            body
        };

        // 1. Read-only CODE `s_load_dword` without `glc` (positive control) vs with `glc` (rejected).
        let mut code_no_glc = vec![s_getpc_b64(24)];
        code_no_glc.extend_from_slice(&s_load_dword(16, 24, false));
        let body_code_ok = wrap_branch_on_s16(&code_no_glc);
        for threads in [32, 128] {
            let (handles, widened) = translated(&body_code_ok, threads, false, true);
            assert_eq!(widened, 0, "CODE s_load_dword no-glc {threads}t: {handles:?}");
            assert!(all_uniform(&handles), "CODE s_load_dword no-glc {threads}t: {handles:?}");
        }

        let mut code_glc = vec![s_getpc_b64(24)];
        code_glc.extend_from_slice(&s_load_dword(16, 24, true));
        let body_code_glc = wrap_branch_on_s16(&code_glc);
        let (glc_4w, glc_w4) = translated(&body_code_glc, 128, false, true);
        assert_eq!(glc_w4, 0, "CODE s_load_dword glc 128t: {glc_4w:?}");
        assert!(
            glc_4w.iter().any(|&(_, nu)| nu),
            "SMEM cache.glc must be excluded from wave_uniform on 128t: {glc_4w:?}"
        );
        let (glc_1w, glc_w1) = translated(&body_code_glc, 32, false, true);
        assert!(glc_w1 >= 1, "SMEM cache.glc must widen on 32t: {glc_1w:?}");

        // 2. Writable MEMORY UAV `s_load_dword s16, s[0:1], 0` (`s[0:1]` are root constants -> `MEMORY`).
        let body_memory = wrap_branch_on_s16(&s_load_dword(16, 0, false));
        let mut mem_words = vec![s_mov_b32(5, 0x80)];
        mem_words.extend_from_slice(&s_load_dwordx4(8, 4));
        mem_words.extend_from_slice(&body_memory);
        mem_words.extend_from_slice(&buffer_store_dword(0, 8, 0));
        mem_words.push(S_ENDPGM);
        let mem_code: Vec<u8> = mem_words.iter().flat_map(|w| w.to_le_bytes()).collect();
        let mem_p = ir::build(&mem_code, false, 8).expect("ir::build");
        let mem_st = structure::structure(&mem_p).expect("structure");
        let mem_layout = vec![
            RootParam { root: RootType::Constants, table_offset_dwords: 0, sgprs: 4, base_register: 0, user_data: 0, slot: 0 },
            RootParam { root: RootType::Table, table_offset_dwords: 0, sgprs: 1, base_register: 0, user_data: 4, slot: 1 },
        ];
        let mem_res =
            resource::track(&mem_p, &mem_layout, HwStage::Cs, Some(&mem_st)).expect("resource::track");
        assert!(
            mem_res.scalar.iter().any(|&(_, a)| a.param == crate::resource::MEMORY),
            "test setup: expected s_load_dword targeting MEMORY"
        );
        let (mem_4w, mem_w4) = translated(&body_memory, 128, false, true);
        assert_eq!(mem_w4, 0, "MEMORY s_load_dword 128t: {mem_4w:?}");
        assert!(
            mem_4w.iter().any(|&(_, nu)| nu),
            "MEMORY s_load_dword must be excluded from wave_uniform on 128t: {mem_4w:?}"
        );
        let (mem_1w, mem_w1) = translated(&body_memory, 32, false, true);
        assert!(mem_w1 >= 1, "MEMORY s_load_dword must widen on 32t: {mem_1w:?}");

        // 3. `s_buffer_load_dword` from `ResourceType::Srv` (no-glc uniform, glc rejected) vs
        //    `ResourceType::Uav` (rejected even without glc).
        let run_sbuf = |kind: ResourceType, glc: bool, threads: u32| -> (Vec<(bool, bool)>, usize) {
            let mut load = vec![s_mov_b32(23, 128 + 32)];
            load.extend_from_slice(&s_load_dwordx4_at(24, 4, 23));
            load.extend_from_slice(&s_buffer_load_dword(16, 24, glc));
            let body = wrap_branch_on_s16(&load);
            let mut words = vec![s_mov_b32(5, 0x80)];
            words.extend_from_slice(&s_load_dwordx4(8, 4));
            words.extend_from_slice(&body);
            words.extend_from_slice(&buffer_store_dword(0, 8, 0));
            words.push(S_ENDPGM);
            let native = NativeProgram {
                stage: HwStage::Cs,
                wave64: false,
                vgprs: 8,
                layout: vec![
                    RootParam { root: RootType::Constants, table_offset_dwords: 0, sgprs: 4, base_register: 0, user_data: 0, slot: 0 },
                    RootParam { root: RootType::Table, table_offset_dwords: 0, sgprs: 1, base_register: 0, user_data: 4, slot: 1 },
                ],
                used: vec![
                    UsedResource { kind: ResourceType::Uav, root: RootType::Table, table_offset_dwords: 0, lower_bound: 0, stride: 0, dwords: 4, user_data: 4, slot: 1 },
                    UsedResource { kind, root: RootType::Table, table_offset_dwords: 8, lower_bound: 1, stride: 0, dwords: 4, user_data: 4, slot: 1 },
                ],
                io: StageIo::Cs(ComputeIo { rsrc2: 5 << 1, threads: [threads, 1, 1] }),
                code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
            };
            let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
            let st = structure::structure(&p).expect("structure");
            let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
            let io = io::raise(&p, &native).expect("io::raise");
            let c = crate::dxbc::Container { digest: [0; 16], version: (0, 0), size: 0, parts: Vec::new(), raw: &[] };
            super::super::shader::HEAP_HANDLES.with(|h| h.borrow_mut().clear());
            super::super::WIDENED.set(0);
            let shader = super::super::emit(&c, &native, &p, &st, &io, &res).expect("emit");
            if let Ok(mut v) = validator::Validator::load(validator::Validator::default_path().as_deref()) {
                let mut copy = shader.dxil.clone();
                v.validate(&mut copy).expect("DXIL validation failed");
            }
            (super::super::shader::HEAP_HANDLES.with(|h| h.take()), super::super::WIDENED.get())
        };

        for threads in [32, 128] {
            let (srv_h, srv_w) = run_sbuf(ResourceType::Srv, false, threads);
            assert_eq!(srv_w, 0, "SRV s_buffer_load no-glc {threads}t: {srv_h:?}");
            assert!(all_uniform(&srv_h), "SRV s_buffer_load no-glc {threads}t: {srv_h:?}");
        }
        let (srv_glc_h, srv_glc_w) = run_sbuf(ResourceType::Srv, true, 128);
        assert_eq!(srv_glc_w, 0, "SRV s_buffer_load glc 128t: {srv_glc_h:?}");
        assert!(
            srv_glc_h.iter().any(|&(_, nu)| nu),
            "SRV s_buffer_load with glc must fail closed on 128t: {srv_glc_h:?}"
        );
        let (uav_4w, uav_w4) = run_sbuf(ResourceType::Uav, false, 128);
        assert_eq!(uav_w4, 0, "UAV s_buffer_load 128t: {uav_4w:?}");
        assert!(
            uav_4w.iter().any(|&(_, nu)| nu),
            "UAV s_buffer_load must be excluded from wave_uniform on 128t: {uav_4w:?}"
        );
        let (uav_1w, uav_w1) = run_sbuf(ResourceType::Uav, false, 32);
        assert!(uav_w1 >= 1, "UAV s_buffer_load must widen on 32t: {uav_1w:?}");
    }

    /// A one-group console compute program of 32 threads (wave32) with two raw buffer views in
    /// its table, at table bytes 0 and 32 (`s4` the table, `s0..s3` root constants): `s[8:11]`
    /// holds the first view's descriptor, then `body` runs. Translated as `emit` does, and
    /// validated where `dxil.dll` is.
    fn build_two_view_cs(body: &[u32]) -> HostShader {
        let mut words = vec![s_mov_b32(5, 0x80)];
        words.extend_from_slice(&s_load_dwordx4(8, 4));
        words.extend_from_slice(body);
        words.push(S_ENDPGM);
        let used = |at: u32| UsedResource {
            kind: ResourceType::Uav,
            root: RootType::Table,
            table_offset_dwords: at,
            lower_bound: at / 8,
            stride: 0,
            dwords: 4,
            user_data: 4,
            slot: 1,
        };
        let native = NativeProgram {
            stage: HwStage::Cs,
            wave64: false,
            vgprs: 8,
            layout: vec![
                RootParam { root: RootType::Constants, table_offset_dwords: 0, sgprs: 4, base_register: 0, user_data: 0, slot: 0 },
                RootParam { root: RootType::Table, table_offset_dwords: 0, sgprs: 1, base_register: 0, user_data: 4, slot: 1 },
            ],
            used: vec![used(0), used(8)],
            io: StageIo::Cs(ComputeIo { rsrc2: 5 << 1, threads: [32, 1, 1] }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let io = io::raise(&p, &native).expect("io::raise");
        // (as `emit` translates it, its retries included)
        let c = crate::dxbc::Container { digest: [0; 16], version: (0, 0), size: 0, parts: Vec::new(), raw: &[] };
        let shader = super::super::emit(&c, &native, &p, &st, &io, &res).expect("emit");
        if let Ok(mut v) = validator::Validator::load(validator::Validator::default_path().as_deref()) {
            let mut copy = shader.dxil.clone();
            v.validate(&mut copy).expect("DXIL validation failed");
        }
        shader
    }

    /// A device as [`device`] makes it, with the debug layer and GPU-based validation on when
    /// `LARP_TEST_GBV` is set: then an error if either cannot be turned on or the device has no
    /// info queue (no debug layer on it), rather than a device without them.
    fn checked_device(warp: bool) -> Result<Host, String> {
        let gbv = std::env::var_os("LARP_TEST_GBV").is_some();
        if gbv {
            // SAFETY: a plain D3D12 call with a valid out pointer, before any device is made.
            unsafe {
                let mut debug: Option<ID3D12Debug1> = None;
                D3D12GetDebugInterface(&mut debug)
                    .map_err(|e| format!("LARP_TEST_GBV: no debug interface: {}", e.message()))?;
                let d = debug.ok_or("LARP_TEST_GBV: no ID3D12Debug1 for GPU-based validation")?;
                d.EnableDebugLayer();
                d.SetEnableGPUBasedValidation(true);
            }
        }
        let host = device(warp)?;
        if gbv {
            host.device
                .cast::<ID3D12InfoQueue>()
                .map_err(|e| format!("LARP_TEST_GBV: the device has no info queue: {}", e.message()))?;
        }
        Ok(host)
    }

    /// Forgets the debug layer's stored messages on `host`'s device.
    fn clear_debug_messages(host: &Host) {
        if let Ok(queue) = host.device.cast::<ID3D12InfoQueue>() {
            // SAFETY: a plain call on a live info queue.
            unsafe { queue.ClearStoredMessages() };
        }
    }

    /// The debug layer's stored messages on `host`'s device (none without it), each with its
    /// severity (`D3D12_MESSAGE_SEVERITY`: 0 corruption, 1 error, 2 warning, 3 info, 4 message).
    /// An error if the device has no info queue (no debug layer).
    fn debug_messages(host: &Host) -> Result<Vec<(i32, String)>, String> {
        let queue = host.device.cast::<ID3D12InfoQueue>().map_err(|e| format!("no info queue: {}", e.message()))?;
        let mut out = Vec::new();
        // SAFETY: the message is read into a buffer of the length the queue reports.
        unsafe {
            for i in 0..queue.GetNumStoredMessages() {
                let mut len = 0usize;
                let _ = queue.GetMessage(i, None, &mut len);
                let mut buffer = vec![0u64; len.div_ceil(8)];
                let m = buffer.as_mut_ptr().cast::<D3D12_MESSAGE>();
                if queue.GetMessage(i, Some(m), &mut len).is_ok() {
                    let m = &*m;
                    let b = std::slice::from_raw_parts(m.pDescription, m.DescriptionByteLength.saturating_sub(1));
                    out.push((m.Severity.0, String::from_utf8_lossy(b).into_owned()));
                }
            }
        }
        Ok(out)
    }

    /// Runs `shader` (from [`build_two_view_cs`]) as one group of 32 threads on `host`, the
    /// table's first view the raw buffer view of bytes 0..256 of a buffer (heap slot 0), the
    /// second that of bytes 256..512 (slot 1); the table's list (t252) names them. The buffer's
    /// 128 dwords after the run.
    fn run_two_views(host: &Host, shader: &HostShader) -> Result<Vec<u32>, String> {
        let (root, pso) = host.compute_pipeline(shader)?;
        let device = &host.device;
        // SAFETY: D3D12 calls on live objects with valid descriptions; the list's resources
        // outlive its execution (waited for below).
        unsafe {
            let queue: ID3D12CommandQueue = device
                .CreateCommandQueue(&D3D12_COMMAND_QUEUE_DESC { Type: D3D12_COMMAND_LIST_TYPE_DIRECT, ..Default::default() })
                .map_err(|e| e.to_string())?;
            let alloc: ID3D12CommandAllocator =
                device.CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT).map_err(|e| e.to_string())?;
            let list: ID3D12GraphicsCommandList =
                device.CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, &alloc, None).map_err(|e| e.to_string())?;
            let target = buffer(device, 512, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
            let zeros = buffer(device, 1 << 16, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
            let back = buffer(device, 512, D3D12_HEAP_TYPE_READBACK, D3D12_RESOURCE_STATE_COPY_DEST);
            let heap: ID3D12DescriptorHeap = device
                .CreateDescriptorHeap(&D3D12_DESCRIPTOR_HEAP_DESC {
                    Type: D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV,
                    NumDescriptors: 2,
                    Flags: D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE,
                    NodeMask: 0,
                })
                .map_err(|e| e.to_string())?;
            // (the root signature indexes the sampler heap too: one must be bound)
            let samplers: ID3D12DescriptorHeap = device
                .CreateDescriptorHeap(&D3D12_DESCRIPTOR_HEAP_DESC {
                    Type: D3D12_DESCRIPTOR_HEAP_TYPE_SAMPLER,
                    NumDescriptors: 1,
                    Flags: D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE,
                    NodeMask: 0,
                })
                .map_err(|e| e.to_string())?;
            let step = device.GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV) as usize;
            let cpu = heap.GetCPUDescriptorHandleForHeapStart();
            for k in 0..2u64 {
                let uav = D3D12_UNORDERED_ACCESS_VIEW_DESC {
                    Format: DXGI_FORMAT_R32_TYPELESS,
                    ViewDimension: D3D12_UAV_DIMENSION_BUFFER,
                    Anonymous: D3D12_UNORDERED_ACCESS_VIEW_DESC_0 {
                        Buffer: D3D12_BUFFER_UAV {
                            FirstElement: 64 * k,
                            NumElements: 64,
                            Flags: D3D12_BUFFER_UAV_FLAG_RAW,
                            ..Default::default()
                        },
                    },
                };
                let at = D3D12_CPU_DESCRIPTOR_HANDLE { ptr: cpu.ptr + k as usize * step };
                device.CreateUnorderedAccessView(&target, None, Some(&uav), at);
            }
            // the table's list: the descriptor at table byte b is the view at the slot in dword b / 32
            let lists = buffer(device, 256, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
            let mut p = std::ptr::null_mut();
            lists.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            std::ptr::write_bytes(p.cast::<u8>(), 0, 256);
            p.cast::<u32>().add(1).write(1);
            lists.Unmap(0, None);
            list.SetDescriptorHeaps(&[Some(heap.clone()), Some(samplers.clone())]);
            list.SetComputeRootSignature(&root);
            list.SetPipelineState(&pso);
            let mut views: Vec<(u8, u8)> = shader
                .root_cbvs
                .iter()
                .map(|&r| (r, 0))
                .chain(shader.root_srvs.iter().map(|&r| (r, 1)))
                .chain(shader.root_uavs.iter().map(|&r| (r, 2)))
                .collect();
            views.sort_unstable();
            views.dedup();
            let zero_va = zeros.GetGPUVirtualAddress();
            let mut scratch = Vec::new();
            for (k, &(slot, kind)) in views.iter().enumerate() {
                let param = 1 + k as u32;
                match kind {
                    0 => list.SetComputeRootConstantBufferView(param, zero_va),
                    1 if slot == super::super::SLOT_TABLES => list.SetComputeRootShaderResourceView(param, lists.GetGPUVirtualAddress()),
                    1 => list.SetComputeRootShaderResourceView(param, zero_va),
                    _ => {
                        let b = buffer(device, 1 << 16, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
                        list.SetComputeRootUnorderedAccessView(param, b.GetGPUVirtualAddress());
                        scratch.push(b);
                    }
                }
            }
            let dwords = shader.user_data_dwords().max(1) as usize;
            let mut ud = vec![0u32; dwords];
            for u in &shader.user_data {
                ud[u.index as usize] = match (u.root, u.slot) {
                    (RootType::Constants, 0) | (RootType::Table, 1) => 0,
                    (RootType::Other(crate::emit::USER_ZERO), 0) => 0,
                    other => return Err(format!("unexpected user data {other:?}")),
                };
            }
            list.SetComputeRoot32BitConstants(0, ud.len() as u32, ud.as_ptr().cast(), 0);
            list.Dispatch(1, 1, 1);
            list.ResourceBarrier(&[transition(&target, D3D12_RESOURCE_STATE_UNORDERED_ACCESS, D3D12_RESOURCE_STATE_COPY_SOURCE)]);
            list.CopyBufferRegion(&back, 0, &target, 0, 512);
            list.Close().map_err(|e| e.to_string())?;
            queue.ExecuteCommandLists(&[Some(list.cast().map_err(|e| e.to_string())?)]);
            let fence: ID3D12Fence = device.CreateFence(0, D3D12_FENCE_FLAG_NONE).map_err(|e| e.to_string())?;
            queue.Signal(&fence, 1).map_err(|e| e.to_string())?;
            let start = std::time::Instant::now();
            while fence.GetCompletedValue() < 1 {
                if let Err(e) = device.GetDeviceRemovedReason() {
                    return Err(format!("device removed: {e}"));
                }
                if start.elapsed().as_secs() > 60 {
                    return Err("the dispatch did not complete".to_owned());
                }
                std::thread::yield_now();
            }
            let mut p = std::ptr::null_mut();
            back.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            let out = std::slice::from_raw_parts(p.cast::<u32>(), 128).to_vec();
            back.Unmap(0, None);
            Ok(out)
        }
    }

    /// Lanes 0..7 of a wave of 32 load the table's second descriptor in a region the others
    /// skip (`s_and_saveexec` of `v_cmp_gt_u32 8, v0`, `s_cbranch_execz`), and after the join
    /// every lane stores 1 at byte `4 * (lane + 1)` through `s[8:11]`. On the console the
    /// region's scalar load runs once for the wave, so every lane stores through the second
    /// view. Per backend (hardware, WARP): the view each lane stored through. With
    /// `LARP_TEST_GBV` (the debug layer and GPU-based validation) the hardware backend must run
    /// and the debug layer must report no corruption, error or warning; WARP may refuse the
    /// console's wave size.
    #[test]
    fn lanes_that_skipped_a_region_store_through_the_descriptor_it_loaded() {
        let gbv = std::env::var_os("LARP_TEST_GBV").is_some();
        const VCC_LO: u32 = 106;
        const EXEC_LO: u32 = 126;
        let body = [
            // v_cmp_gt_u32 vcc_lo, 8, v0
            0x7C00_0000 | 0xC4 << 17 | (128 + 8),
            // s_mov_b32 s13, 32
            s_mov_b32(13, 128 + 32),
            // s_and_saveexec_b32 s20, vcc_lo
            0xBE80_0000 | 20 << 16 | 0x3C << 8 | VCC_LO,
            // s_cbranch_execz over the load
            0xBF80_0000 | 8 << 16 | 2,
            // s_load_dwordx4 s[8:11], s[4:5], s13 (the table's second descriptor)
            s_load_dwordx4_at(8, 4, 13)[0],
            s_load_dwordx4_at(8, 4, 13)[1],
            // s_or_b32 exec_lo, exec_lo, s20
            0x8000_0000 | 0x10 << 23 | EXEC_LO << 16 | 20 << 8 | EXEC_LO,
            // v_lshlrev_b32 v1, 2, v0; v_add_nc_u32 v1, 4, v1; v_mov_b32 v2, 1
            0x1A << 25 | 1 << 17 | (128 + 2), // (vsrc1 v0: 0 in bits 9..17)
            0x25 << 25 | 1 << 17 | 1 << 9 | (128 + 4),
            vop1(0x001, 2, 128 + 1),
            // buffer_store_dword v2, v1, s[8:11], 0 offen
            0x38 << 26 | 0x1C << 18 | 1 << 12,
            0x80 << 24 | (8 >> 2) << 16 | 2 << 8 | 1,
        ];
        let shader = build_two_view_cs(&body);
        let mut wrong = Vec::new();
        let mut ran = Vec::new();
        let mut skipped = Vec::new();
        for (backend, warp) in [("hardware", false), ("WARP", true)] {
            let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
            let host = match checked_device(warp) {
                Ok(host) => host,
                Err(e) => {
                    eprintln!("{backend}: no device: {e}");
                    skipped.push(format!("{backend}: no device: {e}"));
                    continue;
                }
            };
            // (what the debug layer said of making the device, such as CheckFeatureSupport being
            // superseded under the Agility SDK, is not this program's)
            clear_debug_messages(&host);
            // (WARP's waves are not of 32 lanes: a pipeline that keeps the console's wave of 32
            // is refused there)
            if let Err(e) = host.compute_pipeline(&shader) {
                eprintln!("{backend}: no pipeline: {e}");
                skipped.push(format!("{backend}: no pipeline: {e}"));
                continue;
            }
            let got = run_two_views(&host, &shader);
            let messages = match debug_messages(&host) {
                Ok(messages) => messages,
                Err(e) if gbv => panic!("{backend}: LARP_TEST_GBV: {e}"),
                Err(_) => Vec::new(),
            };
            for (severity, m) in messages {
                eprintln!("{backend} debug layer ({severity}): {m}");
                if gbv && severity <= 2 {
                    wrong.push(format!("{backend}: debug layer message of severity {severity}: {m}"));
                }
            }
            ran.push(backend);
            let words = match got {
                Ok(words) => words,
                Err(e) => panic!("{backend}: {e}"),
            };
            let by: Vec<char> = (0..32)
                .map(|lane| match (words[lane + 1], words[64 + lane + 1]) {
                    (0, 1) => 'B',
                    (1, 0) => 'A',
                    (0, 0) => '-',
                    _ => '?',
                })
                .collect();
            let by: String = by.into_iter().collect();
            eprintln!("{backend}: lanes 0..31 stored through {by}");
            if by != "B".repeat(32) {
                wrong.push(format!("{backend}: a lane that skipped the region stored through another view: {by}"));
            }
        }
        if gbv {
            assert!(ran.contains(&"hardware"), "LARP_TEST_GBV: the hardware backend did not run ({})", skipped.join("; "));
        }
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }

    /// Builds a 1-thread compute shader with table entry 0 as a raw UAV
    /// (`s[8:11]`) and table entry 1 (`byte 32`) as a raw SRV (`s[12:15]`),
    /// copying 1 dword from byte 0 of the SRV to byte 0 of the UAV.
    fn build_table_copy_cs() -> HostShader {
        let mut words = vec![
            // s5 = 0 (table high dword), s6 = 32 (entry 1 byte offset)
            s_mov_b32(5, 0x80),
            s_mov_b32(6, 128 + 32),
        ];
        words.extend_from_slice(&s_load_dwordx4(8, 4));
        words.extend_from_slice(&s_load_dwordx4_at(12, 4, 6));
        // buffer_load_dword v0, off, s[12:15], 0 offset:0
        words.extend_from_slice(&mubuf(0x0C, 0, 0, 12, false, 0));
        // buffer_store_dword v0, off, s[8:11], 0 offset:0
        words.extend_from_slice(&buffer_store_dword(0, 8, 0));
        words.push(S_ENDPGM);
        let native = NativeProgram {
            stage: HwStage::Cs,
            wave64: false,
            vgprs: 4,
            layout: vec![
                RootParam {
                    root: RootType::Constants,
                    table_offset_dwords: 0,
                    sgprs: 4,
                    base_register: 0,
                    user_data: 0,
                    slot: 0,
                },
                RootParam {
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    sgprs: 1,
                    base_register: 0,
                    user_data: 4,
                    slot: 1,
                },
            ],
            used: vec![
                UsedResource {
                    kind: ResourceType::Uav,
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    lower_bound: 0,
                    stride: 0,
                    dwords: 4,
                    user_data: 4,
                    slot: 1,
                },
                UsedResource {
                    kind: ResourceType::Srv,
                    root: RootType::Table,
                    table_offset_dwords: 8,
                    lower_bound: 0,
                    stride: 0,
                    dwords: 4,
                    user_data: 4,
                    slot: 1,
                },
            ],
            io: StageIo::Cs(ComputeIo {
                threads: [1, 1, 1],
                rsrc2: 0,
            }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let io = io::raise(&p, &native).expect("io::raise");
        let c = crate::dxbc::Container {
            digest: [0; 16],
            version: (0, 0),
            size: 0,
            parts: Vec::new(),
            raw: &[],
        };
        let shader = super::super::emit(&c, &native, &p, &st, &io, &res).expect("emit");
        if let Ok(mut v) = validator::Validator::load(validator::Validator::default_path().as_deref()) {
            let mut copy = shader.dxil.clone();
            v.validate(&mut copy).expect("DXIL validation failed");
        }
        shader
    }

    /// Table-bound raw SRV/UAV shaders unpack their raw-view alignment shift
    /// directly from `SLOT_TABLES` (`t252`) and no longer declare `SLOT_SHIFTS`
    /// (`t253`), whereas bindless `ResourceHeap` buffer accesses still declare
    /// `SLOT_SHIFTS`.
    #[test]
    fn table_bound_raw_views_omit_slot_shifts_while_heap_views_keep_it() {
        let table_shader = build_table_copy_cs();
        assert!(table_shader.root_srvs.contains(&super::super::SLOT_TABLES));
        assert!(
            !table_shader.root_srvs.contains(&super::super::SLOT_SHIFTS),
            "pure table-bound shader must not declare SLOT_SHIFTS: {:?}",
            table_shader.root_srvs
        );

        // Bindless ResourceHeap buffer load through s[12:15] must still declare SLOT_SHIFTS.
        let mut heap_body = vec![s_mov_b32(7, 0x80)];
        heap_body.extend_from_slice(&s_load_dwordx4_at(12, 6, 3));
        heap_body.extend_from_slice(&mubuf(0x0C, 0, 0, 12, false, 0));
        let heap_shader = build_cs(&heap_body, true);
        assert!(
            heap_shader.root_srvs.contains(&super::super::SLOT_SHIFTS),
            "bindless ResourceHeap shader must still declare SLOT_SHIFTS: {:?}",
            heap_shader.root_srvs
        );
    }

    /// Builds a 1-thread compute shader where `s[8:11]` is table entry 0
    /// (raw UAV) and `s[12:15]` is a mixed `Source::Phi` merging table entry 1
    /// (raw SRV, taken when `s0 != 0`) and a bindless `ResourceHeap` descriptor
    /// at byte offset `s1` (taken when `s0 == 0`), copying 1 dword to the UAV.
    fn build_mixed_phi_copy_cs() -> HostShader {
        let mut words = vec![
            // s5 = 0 (table high dword), s7 = 0 (heap high dword), s16 = 32 (table entry 1)
            s_mov_b32(5, 0x80),
            s_mov_b32(7, 0x80),
            s_mov_b32(16, 128 + 32),
        ];
        words.extend_from_slice(&s_load_dwordx4(8, 4));
        words.extend_from_slice(&s_load_dwordx4_at(12, 4, 16));
        // s_cmp_eq_u32 s0, 0; s_cbranch_scc0 +2 (skip heap load when s0 != 0)
        words.push(0xBF00_0000 | 0x06 << 16 | 128 << 8);
        words.push(0xBF80_0000 | 4 << 16 | 2);
        words.extend_from_slice(&s_load_dwordx4_at(12, 6, 1));
        // buffer_load_dword v0, off, s[12:15], 0 offset:0
        words.extend_from_slice(&mubuf(0x0C, 0, 0, 12, false, 0));
        // buffer_store_dword v0, off, s[8:11], 0 offset:0
        words.extend_from_slice(&buffer_store_dword(0, 8, 0));
        words.push(S_ENDPGM);
        let native = NativeProgram {
            stage: HwStage::Cs,
            wave64: false,
            vgprs: 4,
            layout: vec![
                RootParam {
                    root: RootType::Constants,
                    table_offset_dwords: 0,
                    sgprs: 4,
                    base_register: 0,
                    user_data: 0,
                    slot: 0,
                },
                RootParam {
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    sgprs: 1,
                    base_register: 0,
                    user_data: 4,
                    slot: 1,
                },
                RootParam {
                    root: RootType::ResourceHeap,
                    table_offset_dwords: 0,
                    sgprs: 1,
                    base_register: 0,
                    user_data: 6,
                    slot: 2,
                },
            ],
            used: vec![
                UsedResource {
                    kind: ResourceType::Uav,
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    lower_bound: 0,
                    stride: 0,
                    dwords: 4,
                    user_data: 4,
                    slot: 1,
                },
                UsedResource {
                    kind: ResourceType::Srv,
                    root: RootType::Table,
                    table_offset_dwords: 8,
                    lower_bound: 0,
                    stride: 0,
                    dwords: 4,
                    user_data: 4,
                    slot: 1,
                },
            ],
            io: StageIo::Cs(ComputeIo {
                threads: [1, 1, 1],
                rsrc2: 8 << 1,
            }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let io = io::raise(&p, &native).expect("io::raise");
        let c = crate::dxbc::Container {
            digest: [0; 16],
            version: (0, 0),
            size: 0,
            parts: Vec::new(),
            raw: &[],
        };
        let shader = super::super::emit(&c, &native, &p, &st, &io, &res).expect("emit");
        if let Ok(mut v) = validator::Validator::load(validator::Validator::default_path().as_deref()) {
            let mut copy = shader.dxil.clone();
            v.validate(&mut copy).expect("DXIL validation failed");
        }
        shader
    }

    /// Runs `shader` (`build_table_copy_cs` or `build_mixed_phi_copy_cs`) on
    /// `host` with `table_words` in `SLOT_TABLES` (and optional `shifts_words`
    /// in `SLOT_SHIFTS`), placing:
    /// - slot 0: raw UAV over a zero-initialized 64-byte DEFAULT output buffer
    /// - slot `heap_view_slot()`: raw SRV over DEFAULT `heap_words` (`BYTES_IN_HEAP`)
    /// - slot `heap_view_slot() + 1`: raw SRV over DEFAULT `src_words`
    fn run_packed_shift_copy(
        host: &Host,
        shader: &HostShader,
        src_words: &[u32; 16],
        heap_words: &[u32; 16],
        table_words: [u32; 2],
        shifts_words: Option<&[u32]>,
        user_consts: [u32; 4],
    ) -> Result<[u32; 4], String> {
        let (root, pso) = host.compute_pipeline(shader)?;
        let device = &host.device;
        let heap_slot = super::super::heap_view_slot();
        let srv_slot = heap_slot + 1;
        // SAFETY: self-contained single-dispatch compute test.
        unsafe {
            let queue: ID3D12CommandQueue = device
                .CreateCommandQueue(&D3D12_COMMAND_QUEUE_DESC {
                    Type: D3D12_COMMAND_LIST_TYPE_DIRECT,
                    ..Default::default()
                })
                .map_err(|e| e.to_string())?;
            let alloc: ID3D12CommandAllocator = device
                .CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT)
                .map_err(|e| e.to_string())?;
            let list: ID3D12GraphicsCommandList = device
                .CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, &alloc, None)
                .map_err(|e| e.to_string())?;
            let dst = buffer(device, 64, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
            let zeros = buffer(device, 64, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
            let src = buffer(device, 64, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
            let src_stage = buffer(device, 64, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
            let heap_buf = buffer(device, 64, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
            let heap_stage = buffer(device, 64, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
            let lists = buffer(device, 256, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
            let lists_stage = buffer(device, 256, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
            let shifts_buf = buffer(device, 256, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
            let shifts_stage = buffer(device, 256, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
            let back = buffer(device, 64, D3D12_HEAP_TYPE_READBACK, D3D12_RESOURCE_STATE_COPY_DEST);

            let mut p = std::ptr::null_mut();
            zeros.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            std::ptr::write_bytes(p.cast::<u8>(), 0, 64);
            zeros.Unmap(0, None);

            src_stage.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            std::ptr::copy_nonoverlapping(src_words.as_ptr(), p.cast::<u32>(), src_words.len());
            src_stage.Unmap(0, None);

            heap_stage.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            std::ptr::copy_nonoverlapping(heap_words.as_ptr(), p.cast::<u32>(), heap_words.len());
            heap_stage.Unmap(0, None);

            lists_stage.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            std::ptr::write_bytes(p.cast::<u8>(), 0, 256);
            p.cast::<u32>().add(0).write(table_words[0]);
            p.cast::<u32>().add(1).write(table_words[1]);
            lists_stage.Unmap(0, None);

            shifts_stage.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            std::ptr::write_bytes(p.cast::<u8>(), 0, 256);
            if let Some(sw) = shifts_words {
                let count = sw.len().min(64);
                std::ptr::copy_nonoverlapping(sw.as_ptr(), p.cast::<u32>(), count);
            }
            shifts_stage.Unmap(0, None);

            let heap: ID3D12DescriptorHeap = device
                .CreateDescriptorHeap(&D3D12_DESCRIPTOR_HEAP_DESC {
                    Type: D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV,
                    NumDescriptors: (srv_slot + 2).max(8),
                    Flags: D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE,
                    NodeMask: 0,
                })
                .map_err(|e| e.to_string())?;
            let samplers: ID3D12DescriptorHeap = device
                .CreateDescriptorHeap(&D3D12_DESCRIPTOR_HEAP_DESC {
                    Type: D3D12_DESCRIPTOR_HEAP_TYPE_SAMPLER,
                    NumDescriptors: 1,
                    Flags: D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE,
                    NodeMask: 0,
                })
                .map_err(|e| e.to_string())?;
            let step = device.GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV) as usize;
            let cpu = heap.GetCPUDescriptorHandleForHeapStart();

            let uav = D3D12_UNORDERED_ACCESS_VIEW_DESC {
                Format: DXGI_FORMAT_R32_TYPELESS,
                ViewDimension: D3D12_UAV_DIMENSION_BUFFER,
                Anonymous: D3D12_UNORDERED_ACCESS_VIEW_DESC_0 {
                    Buffer: D3D12_BUFFER_UAV {
                        FirstElement: 0,
                        NumElements: 16,
                        Flags: D3D12_BUFFER_UAV_FLAG_RAW,
                        ..Default::default()
                    },
                },
            };
            device.CreateUnorderedAccessView(&dst, None, Some(&uav), cpu);

            let raw_srv = D3D12_SHADER_RESOURCE_VIEW_DESC {
                Format: DXGI_FORMAT_R32_TYPELESS,
                ViewDimension: D3D12_SRV_DIMENSION_BUFFER,
                Shader4ComponentMapping: D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING,
                Anonymous: D3D12_SHADER_RESOURCE_VIEW_DESC_0 {
                    Buffer: D3D12_BUFFER_SRV {
                        FirstElement: 0,
                        NumElements: 16,
                        Flags: D3D12_BUFFER_SRV_FLAG_RAW,
                        ..Default::default()
                    },
                },
            };
            device.CreateShaderResourceView(
                &heap_buf,
                Some(&raw_srv),
                D3D12_CPU_DESCRIPTOR_HANDLE { ptr: cpu.ptr + heap_slot as usize * step },
            );
            device.CreateShaderResourceView(
                &src,
                Some(&raw_srv),
                D3D12_CPU_DESCRIPTOR_HANDLE { ptr: cpu.ptr + srv_slot as usize * step },
            );

            // Populate DEFAULT buffers from UPLOAD staging before dispatching.
            list.CopyBufferRegion(&dst, 0, &zeros, 0, 64);
            list.CopyBufferRegion(&src, 0, &src_stage, 0, 64);
            list.CopyBufferRegion(&heap_buf, 0, &heap_stage, 0, 64);
            list.CopyBufferRegion(&lists, 0, &lists_stage, 0, 256);
            list.CopyBufferRegion(&shifts_buf, 0, &shifts_stage, 0, 256);
            list.ResourceBarrier(&[
                transition(&dst, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_UNORDERED_ACCESS),
                transition(&src, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE),
                transition(&heap_buf, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE),
                transition(&lists, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE),
                transition(&shifts_buf, D3D12_RESOURCE_STATE_COPY_DEST, D3D12_RESOURCE_STATE_NON_PIXEL_SHADER_RESOURCE),
            ]);
            list.SetDescriptorHeaps(&[Some(heap.clone()), Some(samplers.clone())]);
            list.SetComputeRootSignature(&root);
            list.SetPipelineState(&pso);
            let mut views: Vec<(u8, u8)> = shader
                .root_cbvs
                .iter()
                .map(|&r| (r, 0))
                .chain(shader.root_srvs.iter().map(|&r| (r, 1)))
                .chain(shader.root_uavs.iter().map(|&r| (r, 2)))
                .collect();
            views.sort_unstable();
            views.dedup();
            for (k, &(slot, kind)) in views.iter().enumerate() {
                let param = 1 + k as u32;
                match (kind, slot) {
                    (1, s) if s == super::super::SLOT_TABLES => {
                        list.SetComputeRootShaderResourceView(param, lists.GetGPUVirtualAddress());
                    }
                    (1, s) if s == super::super::SLOT_SHIFTS => {
                        list.SetComputeRootShaderResourceView(param, shifts_buf.GetGPUVirtualAddress());
                    }
                    other => return Err(format!("unexpected root view {other:?}")),
                }
            }
            let dwords = shader.user_data_dwords().max(1) as usize;
            let mut ud = vec![0u32; dwords];
            for u in &shader.user_data {
                ud[u.index as usize] = match (u.root, u.slot) {
                    (RootType::Constants, 0) => user_consts[u.dword as usize],
                    (RootType::Table, 1) | (RootType::ResourceHeap, 2) => 0,
                    _ => 0,
                };
            }
            list.SetComputeRoot32BitConstants(0, ud.len() as u32, ud.as_ptr().cast(), 0);
            list.Dispatch(1, 1, 1);
            list.ResourceBarrier(&[transition(
                &dst,
                D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
                D3D12_RESOURCE_STATE_COPY_SOURCE,
            )]);
            list.CopyBufferRegion(&back, 0, &dst, 0, 64);
            list.Close().map_err(|e| e.to_string())?;
            queue.ExecuteCommandLists(&[Some(list.cast().map_err(|e| e.to_string())?)]);
            let fence: ID3D12Fence = device.CreateFence(0, D3D12_FENCE_FLAG_NONE).map_err(|e| e.to_string())?;
            queue.Signal(&fence, 1).map_err(|e| e.to_string())?;
            let start = std::time::Instant::now();
            while fence.GetCompletedValue() < 1 {
                if let Err(e) = device.GetDeviceRemovedReason() {
                    return Err(format!("device removed: {e}"));
                }
                if start.elapsed().as_secs() > 60 {
                    return Err("the dispatch did not complete".to_owned());
                }
                std::thread::yield_now();
            }
            back.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
            let slice = std::slice::from_raw_parts(p.cast::<u32>(), 4);
            let out = [slice[0], slice[1], slice[2], slice[3]];
            back.Unmap(0, None);
            Ok(out)
        }
    }

    /// Verifies on hardware + WARP (and under `LARP_TEST_GBV=1` Debug Layer)
    /// that packed 2-bit alignment shifts in `SLOT_TABLES` bits 29..=30 apply
    /// to both raw SRVs and raw UAVs (0, 4, 8, 12 bytes) without binding
    /// `SLOT_SHIFTS`, and that `BYTES_IN_HEAP` entries continue to read from
    /// `heap_view_slot()` at `units * 16`.
    #[test]
    fn packed_table_shifts_apply_to_raw_srv_uav_and_in_heap_without_slot_shifts() {
        let gbv = std::env::var_os("LARP_TEST_GBV").is_some();
        let shader = build_table_copy_cs();
        assert!(!shader.root_srvs.contains(&super::super::SLOT_SHIFTS));
        let srv_slot = super::super::heap_view_slot() + 1;
        let src_words: [u32; 16] = std::array::from_fn(|i| 0xA000_0000 | (i as u32 * 4));
        let heap_words: [u32; 16] = std::array::from_fn(|i| 0xB000_0000 | (i as u32 * 4));

        let cases: [(&str, [u32; 2], [u32; 4]); 5] = [
            ("srv=0,uav=0", [0, srv_slot], [src_words[0], 0, 0, 0]),
            ("srv=4,uav=12", [12 << 27, srv_slot | (4 << 27)], [0, 0, 0, src_words[1]]),
            ("srv=8,uav=8", [8 << 27, srv_slot | (8 << 27)], [0, 0, src_words[2], 0]),
            ("srv=12,uav=4", [4 << 27, srv_slot | (12 << 27)], [0, src_words[3], 0, 0]),
            (
                "in_heap=32B,uav=8",
                [8 << 27, super::super::BYTES_IN_HEAP | 2],
                [0, 0, heap_words[8], 0],
            ),
        ];

        let mut wrong = Vec::new();
        let mut ran = Vec::new();
        for (backend, warp) in [("hardware", false), ("WARP", true)] {
            let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
            let host = match checked_device(warp) {
                Ok(host) => host,
                Err(e) => {
                    eprintln!("{backend}: no device: {e}");
                    continue;
                }
            };
            clear_debug_messages(&host);
            for (label, table_words, expected) in cases {
                match run_packed_shift_copy(&host, &shader, &src_words, &heap_words, table_words, None, [0; 4]) {
                    Ok(got) if got != expected => {
                        wrong.push(format!("{backend} {label}: got {got:#x?}, want {expected:#x?}"));
                    }
                    Ok(_) => {}
                    Err(e) => wrong.push(format!("{backend} {label}: {e}")),
                }
            }
            let messages = match debug_messages(&host) {
                Ok(messages) => messages,
                Err(e) if gbv => panic!("{backend}: LARP_TEST_GBV: {e}"),
                Err(_) => Vec::new(),
            };
            for (severity, m) in messages {
                eprintln!("{backend} debug layer ({severity}): {m}");
                if gbv && severity <= 2 {
                    wrong.push(format!("{backend}: debug layer message of severity {severity}: {m}"));
                }
            }
            ran.push(backend);
        }
        assert!(!ran.is_empty(), "neither hardware nor WARP D3D12 backend ran");
        if gbv {
            assert!(ran.contains(&"hardware"), "LARP_TEST_GBV: hardware backend did not run");
        }
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }

    /// Verifies on hardware + WARP (and under `LARP_TEST_GBV=1` Debug Layer)
    /// that a mixed `Table` + `ResourceHeap` `Source::Phi` keeps `SLOT_SHIFTS`
    /// (`t253`), masks bits 29..=30 via `in_heap` before indexing `t253` and
    /// the view heap on the table arm, handles `BYTES_IN_HEAP` on the table
    /// arm, and reads `t253` normally on the `ResourceHeap` arm.
    #[test]
    fn mixed_table_and_heap_phi_masks_packed_shift_before_reading_slot_shifts() {
        let gbv = std::env::var_os("LARP_TEST_GBV").is_some();
        let shader = build_mixed_phi_copy_cs();
        assert!(shader.root_srvs.contains(&super::super::SLOT_TABLES));
        assert!(
            shader.root_srvs.contains(&super::super::SLOT_SHIFTS),
            "mixed Table + ResourceHeap phi must keep SLOT_SHIFTS: {:?}",
            shader.root_srvs
        );
        let srv_slot = super::super::heap_view_slot() + 1;
        let src_words: [u32; 16] = std::array::from_fn(|i| 0xC000_0000 | (i as u32 * 4));
        let heap_words: [u32; 16] = std::array::from_fn(|i| 0xD000_0000 | (i as u32 * 4));

        let mut shifts_4 = vec![0u32; (srv_slot + 2) as usize];
        shifts_4[srv_slot as usize] = 4;
        let mut shifts_8 = vec![0u32; (srv_slot + 2) as usize];
        shifts_8[srv_slot as usize] = 8;

        let cases: [(&str, [u32; 2], &[u32], [u32; 4], [u32; 4]); 3] = [
            (
                "table_packed_shift",
                [4 << 27, srv_slot | (4 << 27)],
                &shifts_4,
                [1, 0, 0, 0],
                [0, src_words[1], 0, 0],
            ),
            (
                "table_in_heap",
                [8 << 27, super::super::BYTES_IN_HEAP | 2],
                &shifts_4,
                [1, 0, 0, 0],
                [0, 0, heap_words[8], 0],
            ),
            (
                "heap_arm",
                [0, 0],
                &shifts_8,
                [0, srv_slot * 32, 0, 0],
                [src_words[2], 0, 0, 0],
            ),
        ];

        let mut wrong = Vec::new();
        let mut ran = Vec::new();
        for (backend, warp) in [("hardware", false), ("WARP", true)] {
            let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
            let host = match checked_device(warp) {
                Ok(host) => host,
                Err(e) => {
                    eprintln!("{backend}: no device: {e}");
                    continue;
                }
            };
            clear_debug_messages(&host);
            for &(label, table_words, shifts_words, user_consts, expected) in &cases {
                match run_packed_shift_copy(
                    &host,
                    &shader,
                    &src_words,
                    &heap_words,
                    table_words,
                    Some(shifts_words),
                    user_consts,
                ) {
                    Ok(got) if got != expected => {
                        wrong.push(format!("{backend} {label}: got {got:#x?}, want {expected:#x?}"));
                    }
                    Ok(_) => {}
                    Err(e) => wrong.push(format!("{backend} {label}: {e}")),
                }
            }
            let messages = match debug_messages(&host) {
                Ok(messages) => messages,
                Err(e) if gbv => panic!("{backend}: LARP_TEST_GBV: {e}"),
                Err(_) => Vec::new(),
            };
            for (severity, m) in messages {
                eprintln!("{backend} debug layer ({severity}): {m}");
                if gbv && severity <= 2 {
                    wrong.push(format!("{backend}: debug layer message of severity {severity}: {m}"));
                }
            }
            ran.push(backend);
        }
        assert!(!ran.is_empty(), "neither hardware nor WARP D3D12 backend ran");
        if gbv {
            assert!(ran.contains(&"hardware"), "LARP_TEST_GBV: hardware backend did not run");
        }
        assert!(wrong.is_empty(), "{}", wrong.join("\n"));
    }

    /// MUBUF `buffer_atomic_add` (0x32) or `buffer_atomic_cmpswap` (0x31)
    /// `vdata, vaddr, s[srsrc:srsrc+3], 0 [idxen]`, returning the memory's
    /// value with `glc`.
    const fn buffer_atomic(op: u8, vdata: u8, vaddr: u8, srsrc: u8, idxen: bool, glc: bool) -> [u32; 2] {
        let [w0, w1] = mubuf(op, vdata, vaddr, srsrc, idxen, 0);
        [w0 | (glc as u32) << 14, w1]
    }

    /// A buffer atomic (`op`) through a view picked from the heap, at
    /// element 1 of the slot in root constant 3, or at byte 0 of the
    /// table's raw view (`heap` false): the `dx.op` calls and handles it
    /// emits.
    fn atomic_ops(op: u8, heap: bool) -> Vec<String> {
        // s7 = 0 (the heap's high dword), v5 = 1 (the element), v0 = 7, v1 = 3.
        let mut body = vec![s_mov_b32(7, 0x80), vop1(0x001, 5, 129), vop1(0x001, 0, 135), vop1(0x001, 1, 131)];
        let srsrc = if heap {
            body.extend(s_load_dwordx4_at(12, 6, 3));
            12
        } else {
            8
        };
        body.extend(buffer_atomic(op, 0, 5, srsrc, heap, true));
        let (_, ops) = super::super::shader::recording(|| build_cs(&body, heap));
        ops
    }

    fn after<'a>(ops: &'a [String], handle: &str) -> Vec<&'a str> {
        let at = ops.iter().position(|o| o == handle).unwrap_or_else(|| panic!("no {handle} in {ops:?}"));
        ops[at + 1..].iter().map(String::as_str).collect()
    }

    /// An atomic through a view the program picks from the heap is a typed
    /// one at the element where the host's table marks the slot's view as
    /// one of a 32-bit integer format (a typed view on the host, unsigned
    /// or signed as the table says), raw
    /// elsewhere; one through the table's view stays raw alone.
    #[test]
    fn heap_atomics_go_typed_through_integer_views_and_raw_elsewhere() {
        for (op, name) in [(0x32, "atomicBinOp.i32"), (0x31, "atomicCompareExchange.i32")] {
            let ops = atomic_ops(op, true);
            for handle in ["handle 0x100a 0x105", "handle 0x100a 0x104"] {
                let typed = after(&ops, handle);
                assert_eq!(typed.iter().find(|o| o.starts_with("atomic")), Some(&name), "{handle}: {ops:?}");
            }
            assert_eq!(ops.iter().filter(|o| *o == name).count(), 3, "two typed and a raw {name}: {ops:?}");
            assert!(ops.iter().any(|o| o == "handle 0x100b 0x0"), "the raw handle: {ops:?}");

            let ops = atomic_ops(op, false);
            assert!(!ops.iter().any(|o| o.starts_with("handle 0x100a")), "no typed handle: {ops:?}");
            assert_eq!(ops.iter().filter(|o| *o == name).count(), 1, "{ops:?}");
        }
    }

    /// SMEM `s_buffer_load_dword{,x2,x4,x8,x16} s[dst..], s[base:base+3], s<soffset> offset:imm`
    /// (`op`: 0x08=x1, 0x09=x2, 0x0a=x4, 0x0b=x8, 0x0c=x16; `soffset`: 125 for NULL).
    const fn s_buffer_load(op: u8, dst: u8, base: u8, soffset: u8, offset: u32) -> [u32; 2] {
        [
            0x3D << 26 | (op as u32) << 18 | (dst as u32) << 6 | (base as u32 >> 1),
            (soffset as u32) << 25 | (offset & 0x1F_FFFF),
        ]
    }

    /// Builds a 1-thread compute shader with table entry 0 as a raw UAV
    /// (`s[8:11]`) and table entry 1 (`byte offset 32`) as `read_kind`
    /// (`s[12:15]`), loading `count` dwords via `s_buffer_load` (`op`) at byte
    /// offset `s0` into `s[16..16+count]` and storing all `count` dwords to
    /// bytes `0..4*count` of the UAV.
    fn build_sbuffer_load_cs(op: u8, count: u8, read_kind: ResourceType) -> (HostShader, Vec<String>) {
        let mut words = vec![
            // s5 = 0 (table high dword), s6 = 32 (entry 1 byte offset)
            s_mov_b32(5, 0x80),
            s_mov_b32(6, 128 + 32),
        ];
        // s[8:11] = table[0] (UAV), s[12:15] = table[1] (SRV or CBV)
        words.extend_from_slice(&s_load_dwordx4(8, 4));
        words.extend_from_slice(&s_load_dwordx4_at(12, 4, 6));
        // s[16..16+count] = s_buffer_load(s[12:15], soffset=s0, offset=0)
        words.extend_from_slice(&s_buffer_load(op, 16, 12, 0, 0));
        for k in 0..count {
            words.push(vop1(0x001, 0, sgpr(16 + k)));
            words.extend_from_slice(&buffer_store_dword(0, 8, 4 * u16::from(k)));
        }
        words.push(S_ENDPGM);
        let native = NativeProgram {
            stage: HwStage::Cs,
            wave64: false,
            vgprs: 4,
            layout: vec![
                RootParam {
                    root: RootType::Constants,
                    table_offset_dwords: 0,
                    sgprs: 4,
                    base_register: 0,
                    user_data: 0,
                    slot: 0,
                },
                RootParam {
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    sgprs: 1,
                    base_register: 0,
                    user_data: 4,
                    slot: 1,
                },
            ],
            used: vec![
                UsedResource {
                    kind: ResourceType::Uav,
                    root: RootType::Table,
                    table_offset_dwords: 0,
                    lower_bound: 0,
                    stride: 0,
                    dwords: 4,
                    user_data: 4,
                    slot: 1,
                },
                UsedResource {
                    kind: read_kind,
                    root: RootType::Table,
                    table_offset_dwords: 8,
                    lower_bound: 0,
                    stride: 0,
                    dwords: 4,
                    user_data: 4,
                    slot: 1,
                },
            ],
            io: StageIo::Cs(ComputeIo {
                rsrc2: 5 << 1, // 5 user SGPRs: s0..s4
                threads: [1, 1, 1],
            }),
            code: words.iter().flat_map(|w| w.to_le_bytes()).collect(),
        };
        let p = ir::build(&native.code, native.wave64, native.vgprs).expect("ir::build");
        let st = structure::structure(&p).expect("structure");
        let res = resource::track(&p, &native.layout, native.stage, Some(&st)).expect("resource::track");
        let io = io::raise(&p, &native).expect("io::raise");
        let (l, ops) = super::super::shader::recording(|| {
            lower::lower(&lower::Parts {
                native: &native,
                p: &p,
                st: &st,
                io: &io,
                res: &res,
                inputs: Vec::new(),
                outputs: Vec::new(),
                prims: Vec::new(),
                mesh_stride: 0,
            })
            .expect("lower")
        });
        let shader = HostShader {
            stage: HwStage::Cs,
            dxil: l.dxil,
            user_data: l.user_data,
            static_samplers: Vec::new(),
            samplers: l.samplers,
            root_cbvs: l.root_cbvs,
            root_srvs: l.root_srvs,
            root_uavs: l.root_uavs,
            root_indexed_views: res.root_indexed_views.clone(),
            half_views: l.half_views,
            half_accesses: l.half_accesses,
            lds_meetings: l.lds_meetings,
            constant_reads: l.constant_reads,
            slot_views: l.slot_views,
        };
        if let Ok(mut v) = validator::Validator::load(validator::Validator::default_path().as_deref()) {
            let mut copy = shader.dxil.clone();
            v.validate(&mut copy).expect("DXIL validation failed");
        }
        (shader, ops)
    }

    #[test]
    fn s_buffer_load_vectorizes_srv_and_dynamic_cbv_into_wide_raw_loads() {
        let count_raw_loads = |op: u8, count: u8, kind: ResourceType| -> usize {
            let (_, ops) = build_sbuffer_load_cs(op, count, kind);
            ops.iter().filter(|o| o.as_str() == "rawBufferLoad.f32").count()
        };
        // Relative to x1 (1 data rawBufferLoad), x2 and x4 still emit 1 data
        // rawBufferLoad (mask 3 / 15), x8 emits 2 (+1), and x16 emits 4 (+3).
        let srv_x1 = count_raw_loads(0x08, 1, ResourceType::Srv);
        assert_eq!(count_raw_loads(0x09, 2, ResourceType::Srv), srv_x1, "s_buffer_load_dwordx2 SRV");
        assert_eq!(count_raw_loads(0x0a, 4, ResourceType::Srv), srv_x1, "s_buffer_load_dwordx4 SRV");
        assert_eq!(count_raw_loads(0x0b, 8, ResourceType::Srv), srv_x1 + 1, "s_buffer_load_dwordx8 SRV");
        assert_eq!(count_raw_loads(0x0c, 16, ResourceType::Srv), srv_x1 + 3, "s_buffer_load_dwordx16 SRV");

        // Dynamic-offset table CBV vectorizes identically in 4-dword chunks.
        let cbv_x1 = count_raw_loads(0x08, 1, ResourceType::Cbv);
        assert_eq!(count_raw_loads(0x09, 2, ResourceType::Cbv), cbv_x1, "s_buffer_load_dwordx2 CBV");
        assert_eq!(count_raw_loads(0x0a, 4, ResourceType::Cbv), cbv_x1, "s_buffer_load_dwordx4 CBV");
        assert_eq!(count_raw_loads(0x0b, 8, ResourceType::Cbv), cbv_x1 + 1, "s_buffer_load_dwordx8 CBV");
    }

    #[test]
    fn s_buffer_load_vector_loads_match_d3d12_for_aligned_and_partial_oob() {
        let src_words: [u32; 6] = [
            0x1122_3344,
            0x5566_7788,
            0x99AA_BBCC,
            0xDDEE_FF00,
            0x1357_9BDF,
            0x2468_ACE0,
        ];
        let (shader_x4, _) = build_sbuffer_load_cs(0x0a, 4, ResourceType::Srv);
        let (shader_x8, _) = build_sbuffer_load_cs(0x0b, 8, ResourceType::Srv);

        let run_case = |host: &Host, shader: &HostShader, byte_offset: u32, out_dwords: usize| -> Result<Vec<u32>, String> {
            let (root, pso) = host.compute_pipeline(shader)?;
            let device = &host.device;
            // SAFETY: D3D12 calls on live objects with valid descriptions;
            // resources outlive execution (fenced before readback).
            unsafe {
                let queue: ID3D12CommandQueue = device
                    .CreateCommandQueue(&D3D12_COMMAND_QUEUE_DESC {
                        Type: D3D12_COMMAND_LIST_TYPE_DIRECT,
                        ..Default::default()
                    })
                    .map_err(|e| e.to_string())?;
                let alloc: ID3D12CommandAllocator =
                    device.CreateCommandAllocator(D3D12_COMMAND_LIST_TYPE_DIRECT).map_err(|e| e.to_string())?;
                let list: ID3D12GraphicsCommandList =
                    device.CreateCommandList(0, D3D12_COMMAND_LIST_TYPE_DIRECT, &alloc, None).map_err(|e| e.to_string())?;
                let target = buffer(device, 256, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_UNORDERED_ACCESS);
                let src = buffer(device, 24, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
                let lists = buffer(device, 256, D3D12_HEAP_TYPE_UPLOAD, D3D12_RESOURCE_STATE_GENERIC_READ);
                let zeros = buffer(device, 1 << 16, D3D12_HEAP_TYPE_DEFAULT, D3D12_RESOURCE_STATE_COMMON);
                let back = buffer(device, (4 * out_dwords) as u64, D3D12_HEAP_TYPE_READBACK, D3D12_RESOURCE_STATE_COPY_DEST);

                let mut p = std::ptr::null_mut();
                src.Map(0, None, Some(&mut p)).map_err(|e| e.to_string())?;
                std::ptr::copy_nonoverlapping(src_words.as_ptr(), p.cast::<u32>(), src_words.len());
                src.Unmap(0, None);

                let mut lp = std::ptr::null_mut();
                lists.Map(0, None, Some(&mut lp)).map_err(|e| e.to_string())?;
                std::ptr::write_bytes(lp.cast::<u8>(), 0, 256);
                // table[0] -> heap slot 0 (UAV), table[1] -> heap slot 2 (24-byte raw SRV)
                lp.cast::<u32>().write(0);
                lp.cast::<u32>().add(1).write(2);
                lists.Unmap(0, None);

                let heap: ID3D12DescriptorHeap = device
                    .CreateDescriptorHeap(&D3D12_DESCRIPTOR_HEAP_DESC {
                        Type: D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV,
                        NumDescriptors: 8,
                        Flags: D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE,
                        NodeMask: 0,
                    })
                    .map_err(|e| e.to_string())?;
                let step = device.GetDescriptorHandleIncrementSize(D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV) as usize;
                let cpu = heap.GetCPUDescriptorHandleForHeapStart();
                let uav = D3D12_UNORDERED_ACCESS_VIEW_DESC {
                    Format: DXGI_FORMAT_R32_TYPELESS,
                    ViewDimension: D3D12_UAV_DIMENSION_BUFFER,
                    Anonymous: D3D12_UNORDERED_ACCESS_VIEW_DESC_0 {
                        Buffer: D3D12_BUFFER_UAV {
                            FirstElement: 0,
                            NumElements: 64,
                            Flags: D3D12_BUFFER_UAV_FLAG_RAW,
                            ..Default::default()
                        },
                    },
                };
                device.CreateUnorderedAccessView(&target, None, Some(&uav), cpu);
                let srv = D3D12_SHADER_RESOURCE_VIEW_DESC {
                    Format: DXGI_FORMAT_R32_TYPELESS,
                    ViewDimension: D3D12_SRV_DIMENSION_BUFFER,
                    Shader4ComponentMapping: D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING,
                    Anonymous: D3D12_SHADER_RESOURCE_VIEW_DESC_0 {
                        Buffer: D3D12_BUFFER_SRV {
                            FirstElement: 0,
                            NumElements: src_words.len() as u32,
                            Flags: D3D12_BUFFER_SRV_FLAG_RAW,
                            ..Default::default()
                        },
                    },
                };
                device.CreateShaderResourceView(&src, Some(&srv), D3D12_CPU_DESCRIPTOR_HANDLE { ptr: cpu.ptr + 2 * step });

                list.SetDescriptorHeaps(&[Some(heap.clone())]);
                list.SetComputeRootSignature(&root);
                list.SetPipelineState(&pso);
                let mut views: Vec<(u8, u8)> = shader
                    .root_cbvs
                    .iter()
                    .map(|&r| (r, 0))
                    .chain(shader.root_srvs.iter().map(|&r| (r, 1)))
                    .chain(shader.root_uavs.iter().map(|&r| (r, 2)))
                    .collect();
                views.sort_unstable();
                views.dedup();
                let zero_va = zeros.GetGPUVirtualAddress();
                for (k, &(slot, kind)) in views.iter().enumerate() {
                    let param = 1 + k as u32;
                    match kind {
                        0 => list.SetComputeRootConstantBufferView(param, zero_va),
                        1 if slot == super::super::SLOT_TABLES => {
                            list.SetComputeRootShaderResourceView(param, lists.GetGPUVirtualAddress())
                        }
                        1 => list.SetComputeRootShaderResourceView(param, zero_va),
                        _ => unreachable!(),
                    }
                }
                let dwords = shader.user_data_dwords().max(1) as usize;
                let mut ud = vec![0u32; dwords];
                for u in &shader.user_data {
                    ud[u.index as usize] = match (u.root, u.slot) {
                        (RootType::Constants, 0) if u.dword == 0 => byte_offset,
                        _ => 0,
                    };
                }
                list.SetComputeRoot32BitConstants(0, ud.len() as u32, ud.as_ptr().cast(), 0);
                list.Dispatch(1, 1, 1);
                list.ResourceBarrier(&[transition(
                    &target,
                    D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
                    D3D12_RESOURCE_STATE_COPY_SOURCE,
                )]);
                list.CopyBufferRegion(&back, 0, &target, 0, (4 * out_dwords) as u64);
                list.Close().map_err(|e| e.to_string())?;
                queue.ExecuteCommandLists(&[Some(list.cast().map_err(|e| e.to_string())?)]);
                let fence: ID3D12Fence = device.CreateFence(0, D3D12_FENCE_FLAG_NONE).map_err(|e| e.to_string())?;
                queue.Signal(&fence, 1).map_err(|e| e.to_string())?;
                while fence.GetCompletedValue() < 1 {
                    if let Err(e) = device.GetDeviceRemovedReason() {
                        return Err(format!("device removed: {e}"));
                    }
                    std::thread::yield_now();
                }
                let mut rp = std::ptr::null_mut();
                back.Map(0, None, Some(&mut rp)).map_err(|e| e.to_string())?;
                let out = std::slice::from_raw_parts(rp.cast::<u32>(), out_dwords).to_vec();
                back.Unmap(0, None);
                Ok(out)
            }
        };

        let mut ran = 0usize;
        for (backend, warp) in [("hardware", false), ("WARP", true)] {
            let _one = ONE_AT_A_TIME.lock().unwrap_or_else(|e| e.into_inner());
            let Ok(host) = device(warp) else { continue };
            ran += 1;
            assert_eq!(
                run_case(&host, &shader_x4, 8, 4).expect(backend),
                vec![0x99AA_BBCC, 0xDDEE_FF00, 0x1357_9BDF, 0x2468_ACE0],
                "{backend}: aligned x4"
            );
            assert_eq!(
                run_case(&host, &shader_x4, 16, 4).expect(backend),
                vec![0x1357_9BDF, 0x2468_ACE0, 0, 0],
                "{backend}: partial OOB x4 must zero trailing components"
            );
            assert_eq!(
                run_case(&host, &shader_x4, 64, 4).expect(backend),
                vec![0, 0, 0, 0],
                "{backend}: full OOB x4"
            );
            assert_eq!(
                run_case(&host, &shader_x8, 0, 8).expect(backend),
                vec![0x1122_3344, 0x5566_7788, 0x99AA_BBCC, 0xDDEE_FF00, 0x1357_9BDF, 0x2468_ACE0, 0, 0],
                "{backend}: x8 spanning buffer end"
            );
        }
        assert!(ran > 0, "expected at least one D3D12 backend (hardware or WARP)");
    }

    #[test]
    fn scoped_reachability_witness() {
        let plain: Vec<u32> = Vec::new();
        let skip32 = per_lane_skip();
        let skip64 = per_lane_skip64();
        // `v_mbcnt_lo_u32_b32 v1, -1, 0`: crosses 32-lane halves so wave64>32 on a
        // wave32 host enters split-wave lowering and calls `own_bits::find`.
        let cross_half = [0xD765_0001u32, 193 | (128 << 9)];
        let mut saw_own_positive = false;
        for wave64 in [false, true] {
            let skip = if wave64 { &skip64 } else { &skip32 };
            let bodies: [(&str, &[u32]); 3] = [
                ("plain", &plain),
                ("per_lane_skip", skip),
                ("cross_half", &cross_half),
            ];
            for threads in [32u32, 64, 128] {
                for host_wave32 in [false, true] {
                    for (label, body) in bodies {
                        super::super::own_bits::FIND_HITS.set(0);
                        super::super::alike::FIND_HITS.set(0);
                        lower::rayquery::SYNTHETIC_HITS.set(0);
                        let was = lower::TEST_HOST_WAVE.replace(Some(if host_wave32 { 32 } else { 64 }));
                        let _ = build_cs_with(body, false, [threads, 1, 1], wave64, true);
                        lower::TEST_HOST_WAVE.set(was);

                        let program = NativeProgram {
                            stage: HwStage::Cs,
                            wave64,
                            vgprs: 8,
                            layout: Vec::new(),
                            used: Vec::new(),
                            io: StageIo::Cs(ComputeIo { rsrc2: 0, threads: [threads, 1, 1] }),
                            code: Vec::new(),
                        };
                        let gate13 = super::super::by_hash::tag13_gate(&program, host_wave32);
                        let own_hits = super::super::own_bits::FIND_HITS.get();
                        let alike_hits = super::super::alike::FIND_HITS.get();
                        let syn_hits = lower::rayquery::SYNTHETIC_HITS.get();
                        assert!(
                            own_hits == 0 || gate13,
                            "own_bits ran without tag 13 gate ({label}, wave64={wave64}, threads={threads}, host32={host_wave32})"
                        );
                        if own_hits > 0 {
                            saw_own_positive = true;
                        }
                        assert_eq!(alike_hits, 0, "alike ran for unlisted shader");
                        assert_eq!(syn_hits, 0, "synthetic ran for unlisted shader");
                    }
                }
            }
        }
        assert!(saw_own_positive, "expected at least one wave64>32 on wave32-host case to run own_bits::find");
    }
}
