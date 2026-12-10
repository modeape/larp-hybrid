# Pending-command capacity benchmark

Run alone, in an optimized build:

```text
cargo test --release -p larp-hle --lib benchmark_submit_capacity_with_real_commands -- --ignored --nocapture --test-threads=1
```

The ignored test lives in `crates/larp-hle/src/modules/dstorage/submit_bench.rs`.
It stays out of normal test runs because it measures wall-clock timings and
should run alone; `--ignored` opts into that measurement and `--test-threads=1`
keeps the test harness serial.

The ignored test exercises the actual `Lanes::submit` implementation using actual
`Command` values, the real scheduler mutex, and batches of 1, 64 and 4,095 reads.
Ten warmup rounds are excluded. It reports actual element size, retained capacity
and bytes, vector capacity-growth events, submit p50/p99 and mutex-body hold
p50/p99. Each enqueue takes its own scheduler lock; Submit takes a separate lock,
matching the API's locking boundaries. Capacity growth is the vector-allocation/
reallocation proxy; it is not a process-wide allocator trace. The hold sample
covers the Submit critical-section body, including timing/capacity checks. It
excludes lock acquisition/unlock and has no contending worker threads.
Clearing the read queue in a separate critical section between batches models
completion without performing file I/O, decompression, resource operations or
worker scheduling. Fairness, cancellation and status ordering have separate tests.

It measures 2,000 rounds at batch sizes 1 and 64, and 300 rounds at batch size
4,095; the ten warmup rounds are additional.

For a control, copy this test code onto the pinned parent tree and restore only
the `Lanes::submit` iteration to `std::mem::take(&mut lane.unsubmitted)`. Keep the
same toolchain, release settings, CPU load and batch counts. Repeat after all
builds/compilers have stopped. Report retained memory as well as allocator churn;
the optimization intentionally keeps a live lane's high-water allocation.

These are scheduler-replay measurements, not game FPS, storage throughput, mutex
contention under multiple producers, or an end-to-end streaming benchmark.
