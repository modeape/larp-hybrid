# Sampling process and system memory pressure

Run this alongside the `tools/measure` PresentMon capture to record memory
pressure over the same scene window. It uses Python's standard library and
Windows APIs; it does not start, pause, or control the game.

```powershell
$gamePid = (Get-Process larp | Select-Object -First 1 -ExpandProperty Id)
python tools\measure\sample_memory.py --pid $gamePid --duration-sec 300 `
  --interval-ms 1000 --out measure-out\town.memory.csv
```

The sampler writes a CSV and a sibling `town.memory.summary.json`. The CSV
contains process working set/private bytes/private working set/page-fault
count, system physical availability and commit usage/headroom, plus optional
PDH rates for hard-page input, page reads, disk read throughput and disk read
latency. These PDH
counters are system-wide, not attributed to the process or specifically to
the pagefile volume. Optional PDH counters remain `null` when Windows does
not expose them; they are never reported as zero. The first rate sample is
also `null` while PDH establishes its interval.

The summary JSON's `pdh_counters_available` list names the counters that PDH
successfully registered. If a counter is absent from that list, it was not
measured; a null first rate sample for a listed counter is expected. Failed
counter registrations are reported to stderr with the counter path and status.
If the paging and disk columns are empty and `pdh_counters_available` is
empty, the performance counters on this PC are unavailable; `lodctr /R` from
an elevated prompt rebuilds the counter settings.

`process_page_faults` is cumulative and includes soft faults. Its summary
delta accumulates each adjacent sample interval modulo the 32-bit counter
range, so DWORD rollovers are counted even when they happen more than once
during a capture. Use `pages_input_per_sec` as the system hard-page-in signal;
it includes hard page-ins from mapped files as well as the pagefile. Commit is
system-wide, not attributed to the target process. Run the same save/route and
capture window for both A and B builds; compare peak private bytes, minimum
commit headroom, hard-page-in rate and disk latency together with PresentMon
p95/p99.

`process_private_working_set_bytes` is read from `PROCESS_MEMORY_COUNTERS_EX2`.
It is available on Windows 10 22H2 and Windows 11 22H2 with the September 2023
cumulative update or newer. On older Windows builds the sampler falls back to
`PROCESS_MEMORY_COUNTERS_EX`; the private-working-set column stays `null` rather
than being estimated from total working set.

The sampler requires Windows 10+ and a PID that remains alive for the capture.
It can be stopped with Ctrl+C; the CSV is flushed after every sample, though a
summary JSON is written only after a normal completion.
