use std::cell::RefCell;
use std::mem::ManuallyDrop;
use std::path::Path;
use std::time::{SystemTime, UNIX_EPOCH};

use windows::Win32::Foundation::{CloseHandle, WAIT_OBJECT_0};
use windows::Win32::Graphics::Direct3D::D3D_FEATURE_LEVEL_12_0;
use windows::Win32::Graphics::Direct3D12::*;
use windows::Win32::Graphics::Dxgi::Common::{DXGI_FORMAT_R32_TYPELESS, DXGI_SAMPLE_DESC};
use windows::Win32::Graphics::Dxgi::{
    CreateDXGIFactory2, DXGI_ADAPTER_FLAG_SOFTWARE, DXGI_CREATE_FACTORY_FLAGS, IDXGIAdapter3,
    IDXGIFactory4,
};
use windows::Win32::System::Threading::{CreateEventW, WaitForSingleObject};
use windows::core::{Interface, s};

use super::{RETAINED_MB_DEFAULT, Scope, Store, cached_blob, end, name, path_of, pipeline_in};
use crate::host;

const WORDS: usize = 64;
const BYTES: u64 = size_of::<[u32; WORDS]>() as u64;
const SHADER: &str = "
RWByteAddressBuffer output : register(u0);
[numthreads(64, 1, 1)]
void main(uint3 id : SV_DispatchThreadID) {
    output.Store(4 * id.x, 3 * id.x + 1);
}
";

fn buffer(
    device: &ID3D12Device,
    heap: D3D12_HEAP_TYPE,
    flags: D3D12_RESOURCE_FLAGS,
    initial_state: D3D12_RESOURCE_STATES,
) -> ID3D12Resource {
    let desc = D3D12_RESOURCE_DESC {
        Dimension: D3D12_RESOURCE_DIMENSION_BUFFER,
        Width: BYTES,
        Height: 1,
        DepthOrArraySize: 1,
        MipLevels: 1,
        SampleDesc: DXGI_SAMPLE_DESC {
            Count: 1,
            Quality: 0,
        },
        Layout: D3D12_TEXTURE_LAYOUT_ROW_MAJOR,
        Flags: flags,
        ..Default::default()
    };
    let heap = D3D12_HEAP_PROPERTIES {
        Type: heap,
        CreationNodeMask: 1,
        VisibleNodeMask: 1,
        ..Default::default()
    };
    let mut resource = None;
    // SAFETY: the descriptors and the out pointer are live through creation.
    unsafe {
        device.CreateCommittedResource(
            &heap,
            D3D12_HEAP_FLAG_NONE,
            &desc,
            initial_state,
            None,
            &mut resource,
        )
    }
    .unwrap();
    resource.unwrap()
}

fn compute_pipeline(
    device: &ID3D12Device,
    root: &ID3D12RootSignature,
    code: &[u8],
    store: Option<&Store>,
    name: &str,
) -> (ID3D12PipelineState, Vec<bool>) {
    let attempts = RefCell::new(Vec::new());
    let pipeline = pipeline_in(
        store,
        name,
        "compute",
        |cached| {
            attempts.borrow_mut().push(cached.is_some());
            let desc = D3D12_COMPUTE_PIPELINE_STATE_DESC {
                pRootSignature: ManuallyDrop::new(Some(root.clone())),
                CS: D3D12_SHADER_BYTECODE {
                    pShaderBytecode: code.as_ptr().cast(),
                    BytecodeLength: code.len(),
                },
                CachedPSO: cached.map_or_else(D3D12_CACHED_PIPELINE_STATE::default, |bytes| {
                    D3D12_CACHED_PIPELINE_STATE {
                        pCachedBlob: bytes.as_ptr().cast(),
                        CachedBlobSizeInBytes: bytes.len(),
                    }
                }),
                ..Default::default()
            };
            // SAFETY: the root signature, shader and optional blob stay live through the call.
            let result = unsafe { device.CreateComputePipelineState(&desc) };
            drop(ManuallyDrop::into_inner(desc.pRootSignature));
            result
        },
        cached_blob,
    )
    .expect("create test compute PSO");
    (pipeline, attempts.into_inner())
}

fn dispatch(
    device: &ID3D12Device,
    root: &ID3D12RootSignature,
    pipeline: &ID3D12PipelineState,
    output: &ID3D12Resource,
    input: Option<(&ID3D12DescriptorHeap, u32)>,
) -> [u32; WORDS] {
    let readback = buffer(
        device,
        D3D12_HEAP_TYPE_READBACK,
        D3D12_RESOURCE_FLAG_NONE,
        D3D12_RESOURCE_STATE_COPY_DEST,
    );
    let list_type = D3D12_COMMAND_LIST_TYPE_DIRECT;
    // SAFETY: the queue, allocator, list, PSO and each referenced resource
    // stay live until the fence completes. CPU reads only the mapped range.
    unsafe {
        let queue: ID3D12CommandQueue = device
            .CreateCommandQueue(&D3D12_COMMAND_QUEUE_DESC {
                Type: list_type,
                ..Default::default()
            })
            .unwrap();
        let allocator: ID3D12CommandAllocator = device.CreateCommandAllocator(list_type).unwrap();
        let list: ID3D12GraphicsCommandList = device
            .CreateCommandList(0, list_type, &allocator, pipeline)
            .unwrap();
        let fence: ID3D12Fence = device.CreateFence(0, D3D12_FENCE_FLAG_NONE).unwrap();
        list.SetComputeRootSignature(root);
        list.SetComputeRootUnorderedAccessView(0, output.GetGPUVirtualAddress());
        if let Some((heap, last_offset)) = input {
            list.SetDescriptorHeaps(&[Some(heap.clone())]);
            list.SetComputeRootDescriptorTable(1, heap.GetGPUDescriptorHandleForHeapStart());
            list.SetComputeRoot32BitConstant(2, last_offset, 0);
        }
        list.Dispatch(1, 1, 1);
        list.ResourceBarrier(&[host::transition(
            output,
            D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
            D3D12_RESOURCE_STATE_COPY_SOURCE,
        )]);
        list.CopyBufferRegion(&readback, 0, output, 0, BYTES);
        list.Close().unwrap();
        queue.ExecuteCommandLists(&[Some(list.cast().unwrap())]);
        queue.Signal(&fence, 1).unwrap();
        let event = CreateEventW(None, false, false, None).unwrap();
        let registered = fence.SetEventOnCompletion(1, event);
        let waited = registered.map(|()| WaitForSingleObject(event, 10_000));
        CloseHandle(event).unwrap();
        assert_eq!(
            waited.unwrap(),
            WAIT_OBJECT_0,
            "compute readback fence wait"
        );
        device.GetDeviceRemovedReason().unwrap();
        assert_eq!(fence.GetCompletedValue(), 1);

        let mut mapped = std::ptr::null_mut();
        readback
            .Map(
                0,
                Some(&D3D12_RANGE {
                    Begin: 0,
                    End: BYTES as usize,
                }),
                Some(&mut mapped),
            )
            .unwrap();
        let words = mapped.cast::<[u32; WORDS]>().read_unaligned();
        readback.Unmap(0, Some(&D3D12_RANGE { Begin: 0, End: 0 }));
        words
    }
}

#[test]
#[ignore = "requires a D3D12 host and mapped scratch buffers"]
fn packed_scratch_words_read_through_the_raw_srv() {
    let host = host::host().expect("a D3D12 host");
    let device = &host.device;
    // SAFETY: the host device is live, and the factory lookup uses its LUID.
    let adapter = unsafe {
        let factory: IDXGIFactory4 = CreateDXGIFactory2(DXGI_CREATE_FACTORY_FLAGS(0)).unwrap();
        let adapter: IDXGIAdapter3 = factory.EnumAdapterByLuid(device.GetAdapterLuid()).unwrap();
        adapter.GetDesc1().unwrap()
    };
    let adapter_name = String::from_utf16_lossy(&adapter.Description);
    eprintln!("D3D12 adapter: {}", adapter_name.trim_end_matches('\0'));
    let scratch = host.new_list().unwrap();
    let (first, _, _) = scratch.scratch_words(1).unwrap();
    let (second, offset, packed) = scratch.scratch_words(1).unwrap();
    assert_eq!(first.as_raw(), second.as_raw());
    assert_eq!(offset, 4);
    // SAFETY: the scratch list holds the buffer for the duration of the test.
    let width = unsafe { first.GetDesc() }.Width;
    scratch.scratch_words(((width - 12) / 4) as usize).unwrap();
    let (last, offset, tail) = scratch.scratch_words(1).unwrap();
    assert_eq!(first.as_raw(), last.as_raw());
    assert_eq!(offset, width - 4);
    // SAFETY: each pointer names a distinct mapped dword in the live list.
    unsafe {
        packed.write(0x7856_3412);
        tail.write(0xfedc_ba98);
    }
    // SAFETY: an ordinary one-entry shader-visible heap and a live buffer.
    let heap: ID3D12DescriptorHeap = unsafe {
        device
            .CreateDescriptorHeap(&D3D12_DESCRIPTOR_HEAP_DESC {
                Type: D3D12_DESCRIPTOR_HEAP_TYPE_CBV_SRV_UAV,
                NumDescriptors: 1,
                Flags: D3D12_DESCRIPTOR_HEAP_FLAG_SHADER_VISIBLE,
                NodeMask: 0,
            })
            .unwrap()
    };
    let view = D3D12_SHADER_RESOURCE_VIEW_DESC {
        Format: DXGI_FORMAT_R32_TYPELESS,
        ViewDimension: D3D12_SRV_DIMENSION_BUFFER,
        Shader4ComponentMapping: D3D12_DEFAULT_SHADER_4_COMPONENT_MAPPING,
        Anonymous: D3D12_SHADER_RESOURCE_VIEW_DESC_0 {
            Buffer: D3D12_BUFFER_SRV {
                NumElements: (width / 4) as u32,
                Flags: D3D12_BUFFER_SRV_FLAG_RAW,
                ..Default::default()
            },
        },
    };
    // SAFETY: heap is live and the CPU descriptor address is its only slot.
    crate::byteviews::srv(device, &first, &view, 4, unsafe {
        heap.GetCPUDescriptorHandleForHeapStart()
    });
    let range = D3D12_DESCRIPTOR_RANGE {
        RangeType: D3D12_DESCRIPTOR_RANGE_TYPE_SRV,
        NumDescriptors: 1,
        ..Default::default()
    };
    let table = D3D12_ROOT_PARAMETER {
        ParameterType: D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE,
        Anonymous: D3D12_ROOT_PARAMETER_0 {
            DescriptorTable: D3D12_ROOT_DESCRIPTOR_TABLE {
                NumDescriptorRanges: 1,
                pDescriptorRanges: &range,
            },
        },
        ShaderVisibility: D3D12_SHADER_VISIBILITY_ALL,
    };
    let root = host::root_signature_from_params(
        device,
        &[
            host::root_param_descriptor(D3D12_ROOT_PARAMETER_TYPE_UAV, 0),
            table,
            host::root_param_constants(0, 1),
        ],
    )
    .unwrap();
    let code = host::compile(
        "ByteAddressBuffer input_data : register(t0);
         RWByteAddressBuffer output_data : register(u0);
         cbuffer Offsets : register(b0) { uint tail; }
         [numthreads(64, 1, 1)]
         void main(uint3 id : SV_DispatchThreadID) {
             output_data.Store(4 * id.x, input_data.Load((id.x & 1) != 0 ? tail : 4));
         }",
        s!("main"),
        s!("cs_5_1"),
    )
    .unwrap();
    let (pipeline, _) = compute_pipeline(device, &root, &code, None, "packed-scratch");
    let output = buffer(
        device,
        D3D12_HEAP_TYPE_DEFAULT,
        D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS,
        D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
    );
    assert_eq!(
        dispatch(
            device,
            &root,
            &pipeline,
            &output,
            Some((&heap, offset as u32))
        ),
        std::array::from_fn(|i| if i % 2 == 0 { 0x7856_3412 } else { 0xfedc_ba98 }),
    );
}

#[test]
#[ignore = "requires a native Windows D3D12 hardware adapter with persistent identity"]
fn native_windows_compute_blob_dispatch() {
    assert!(!host::on_wine(), "this test requires native Windows");
    // SAFETY: the default adapter selection matches the host, and the DXGI
    // lookup uses the LUID of that device.
    let (device, adapter, desc) = unsafe {
        let mut device: Option<ID3D12Device> = None;
        D3D12CreateDevice(None, D3D_FEATURE_LEVEL_12_0, &mut device).unwrap();
        let device = device.unwrap();
        let factory: IDXGIFactory4 = CreateDXGIFactory2(DXGI_CREATE_FACTORY_FLAGS(0)).unwrap();
        let adapter: IDXGIAdapter3 = factory.EnumAdapterByLuid(device.GetAdapterLuid()).unwrap();
        let desc = adapter.GetDesc1().unwrap();
        (device, adapter, desc)
    };
    assert_eq!(
        desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE.0 as u32,
        0,
        "the selected adapter must be hardware"
    );
    let description = String::from_utf16_lossy(&desc.Description);
    eprintln!("D3D12 adapter: {}", description.trim_end_matches('\0'));
    let identity = host::windows_pipeline_identity(&adapter, false)
        .expect("hardware adapter and driver identity");
    eprintln!("D3D12 driver version: {:016x}", identity.driver);
    let stamp = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let dir = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../target")
        .join(format!("pso-dispatch-{}-{stamp}", std::process::id()));
    let store = Store::new(
        &dir,
        Scope::NativeWindows(Some(identity)),
        RETAINED_MB_DEFAULT << 20,
    );
    let root = host::root_signature_from_params(
        &device,
        &[host::root_param_descriptor(
            D3D12_ROOT_PARAMETER_TYPE_UAV,
            0,
        )],
    )
    .unwrap();
    let code = host::compile(SHADER, s!("main"), s!("cs_5_1")).unwrap();
    let name = name(
        "compute",
        b"u0",
        &crate::pipeline::samplers::Places::none(),
        &[&code],
        "",
    );
    let output = || {
        buffer(
            &device,
            D3D12_HEAP_TYPE_DEFAULT,
            D3D12_RESOURCE_FLAG_ALLOW_UNORDERED_ACCESS,
            D3D12_RESOURCE_STATE_UNORDERED_ACCESS,
        )
    };
    let cold_output = output();
    let warm_output = output();
    let expected = std::array::from_fn(|i| 3 * i as u32 + 1);

    let (cold, cold_attempts) = compute_pipeline(&device, &root, &code, Some(&store), &name);
    assert_eq!(
        cold_attempts,
        [false],
        "cold PSO creation attempts with a blob"
    );
    assert_eq!(
        dispatch(&device, &root, &cold, &cold_output, None),
        expected,
        "cold readback"
    );
    drop(cold);
    end(std::time::Duration::from_secs(2));
    let entry = path_of(store.entries.as_ref().unwrap(), &name);
    assert!(
        entry.is_file(),
        "the driver's cached blob was published on disk"
    );
    drop(store);

    let store = Store::new(
        &dir,
        Scope::NativeWindows(Some(identity)),
        RETAINED_MB_DEFAULT << 20,
    );
    let (warm, warm_attempts) = compute_pipeline(&device, &root, &code, Some(&store), &name);
    assert_eq!(
        warm_attempts,
        [true],
        "warm PSO must succeed with its disk blob on the first attempt"
    );
    assert_eq!(
        dispatch(&device, &root, &warm, &warm_output, None),
        expected,
        "warm readback"
    );
    eprintln!(
        "Cold and warm readbacks: all {WORDS} words matched (1, 4, …, 190); warm PSO accepted the disk blob"
    );

    std::fs::remove_file(&entry).unwrap();
    std::fs::remove_dir(entry.parent().unwrap()).unwrap();
    std::fs::remove_dir(store.entries.as_ref().unwrap()).unwrap();
    std::fs::remove_dir(dir).unwrap();
}
