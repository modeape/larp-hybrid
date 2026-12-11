# D3D12 backend

- Follow resources and descriptors from [device creation](src/device.rs) to
  [recording](src/list.rs), [submission](src/queue.rs), and
  [fences](src/fence.rs). Check pending work before reusing a descriptor or
  backing allocation. Keep guest addresses distinct from host resources.
- The [pipeline code](src/pipeline/) handles host pipeline creation and reuse.
  When measuring a renderer change, distinguish cold pipeline work from
  steady-state presentation and record which heap layout was used.
- [Host diagnostics](src/host.rs) report timing and
  [capture](src/capture.rs) performs readbacks. Take visual captures and
  performance measurements in separate runs. Match scene, camera, shaders,
  and output settings when comparing images or timings.
