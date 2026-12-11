# Capturing Linux / Proton process memory and swap pressure

`sample_memory_linux.py` records process memory composition and system-wide reclaim/swap pressure while LARP runs under Proton. It uses procfs and Python's standard library only. It does not start, stop, or control the target process.

This complements the Windows sampler in PR #3061. The Linux capture is particularly useful when the target process's private-memory total grows but the host starts swapping: it separates resident anonymous pages from file-backed/shared pages and records the actual swap-in/out and PSI signals.

## Run

Find the host Linux PID of the process that contains the LARP runtime. Do not select `larp.sh`, the LARP launcher, or the Steam client. Substitute the target executable's process name:

```bash
pgrep -af '<target-process-name>'
```

Start the capture in another terminal while reproducing the issue:

```bash
python3 tools/measure/sample_memory_linux.py \
  --pid 12345 \
  --duration-sec 300 \
  --interval-sec 1 \
  --smaps-interval-sec 10 \
  --output /tmp/larp-memory.csv
```

The exact `--output` path receives the CSV. A sibling `larp-memory.summary.json` is written automatically. The sampler flushes every row, so a stopped or exited target process does not discard the samples already captured.

Defaults: 300 seconds, one-second process/system samples, and a ten-second `smaps_rollup` sample. `smaps_rollup` is slower than `status`, so it is intentionally not read on every tick.

## Reading the fields

All memory quantities in the CSV are bytes. The JSON summary uses MiB for memory peaks/floors.

| Field | Meaning |
|---|---|
| `process_rss_bytes` | Resident set size reported by `/proc/<pid>/status` |
| `process_swap_bytes` | Process `VmSwap`, anonymous pages currently swapped out |
| `process_rss_anon_bytes` | Resident anonymous pages, usually private heap/stack/mappings |
| `process_rss_file_bytes` | Resident file-backed mappings, including mapped files and libraries |
| `process_rss_shmem_bytes` | Resident shared-memory pages |
| `smaps_pss_*_bytes` | Proportional set size split into anonymous, file, and shared memory |
| `smaps_private_*_bytes` / `smaps_shared_*_bytes` | Private/shared clean and dirty pages from `smaps_rollup` |
| `smaps_swap_bytes`, `smaps_swap_pss_bytes` | Swap attributed by `smaps_rollup` |
| `system_mem_available_bytes` | Host memory available without swapping, from `MemAvailable` |
| `system_swap_used_bytes` | Host swap used, derived from `SwapTotal - SwapFree` |
| `system_commit_headroom_bytes` | Host commit limit minus committed address space |
| `pswpin_bytes_per_sec`, `pswpout_bytes_per_sec` | Host swap-in/out throughput; vmstat page counters multiplied by page size |
| `pgmajfault_per_sec` | Host major page faults per second |
| `pgscan_*_per_sec`, `pgsteal_*_per_sec` | Host pages scanned/reclaimed per second by direct reclaim and kswapd |
| `psi_*_avg*_percent` | Memory Pressure Stall Information averages, in percent |
| `psi_*_total_us` | Cumulative PSI stall time, in microseconds |

`vmstat_*` columns are cumulative kernel counters. The corresponding `*_per_sec` columns are derived from adjacent samples using the actual monotonic elapsed time. Swap rates are bytes/second; `pgmajfault` is faults/second; `pgscan` and `pgsteal` are pages/second. If a counter is missing or resets, its rate is null rather than negative.

`smaps_age_sec` shows how old the last successful `smaps_rollup` sample is. When procfs fields are unavailable or permission is denied, the corresponding CSV cells and JSON summary values are null/empty, not zero.

## Interpretation

- Rising `process_swap_bytes` together with non-zero `pswpin_bytes_per_sec`, `pswpout_bytes_per_sec`, and memory PSI is evidence of host swap/reclaim pressure during the capture.
- Rising `process_rss_anon_bytes` with stable `process_rss_file_bytes` and `process_rss_shmem_bytes` points toward growth in anonymous process allocations; it does not identify the allocating subsystem by itself.
- Rising file-backed or shared RSS with stable anonymous RSS suggests looking at mapped assets, shared memory, and driver/runtime mappings before calling it a Rust heap leak.
- A high `VmSwap` value alone does not prove active thrashing. Correlate it with swap-in/out rates, PSI, `MemAvailable`, and frame-time spikes.
- `/proc/meminfo`, `/proc/vmstat`, and PSI are system-wide, not attributed to the target PID. Pair this capture with the same route's `play.log` and PresentMon capture.

The sampler is diagnostic. It does not reduce memory use and makes no performance improvement claim. For repeatable comparisons, use the same save, route, settings, driver, and capture duration for A and B.
