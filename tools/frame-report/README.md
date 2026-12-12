# Compare frame timing windows

Run with Python 3.9 or newer. Give the log, a start (inclusive), an end
(exclusive) and a new output stem. Use the same scene and settings for each run.

    python frame_report.py run.log 2026-01-01T09:00:00-03:00 2026-01-01T12:02:00Z sample
    python -m unittest

This example selects two minutes starting at noon UTC. Both boundaries and
the presentation summary timestamps must include `Z` or a numeric offset
such as `+05:30`. Log timestamps may have up to six fractional digits. The
start and end also accept the seven fractional digits that PowerShell writes
with `[DateTime]::UtcNow.ToString('o')`, preserving the exact boundaries. The
tool compares instants in UTC and writes UTC timestamps ending in `Z`.
It rejects missing offsets, invalid timestamps and empty or reversed intervals.

The CSV keeps individual reports, selected by the timestamp of the presentation
summary. The JSON reports two frame rates:

- `fps` uses the host's logged `ms/frame`, rounded to 0.1 ms. The tool weights
  this value by each report's frame count before converting to FPS. Since
  [#2039](https://github.com/larpcity/larp/pull/2039), the host logs the
  average over the whole reporting window. Earlier builds logged the last
  one-second sample in each window.
- `present_fps` divides the number of measured present intervals
  (`present_frames`) by their combined duration in seconds, using the
  microsecond totals directly. Only reports with a positive `total interval`
  count toward `present_frames`. Reports with a missing or zero total still
  contribute to `fps`. Without usable totals, `present_frames` is zero and
  `present_fps` is null.

For example, 60 intervals spanning exactly one second give `present_fps` of
60.00. A logged average of 16.7 ms/frame gives `fps` of 59.88 for that window.
The JSON also gives the median of window P95 values and the largest reported
interval. A full-run P95 cannot be reconstructed from window percentiles.
Boundaries select whole reports.

Compare `interval_change_p95_ms` in the CSV when two windows have similar FPS
but one looks less smooth. It is the 95th percentile of the absolute difference
between consecutive title-present intervals in that window, in milliseconds.
The JSON gives the median of these window P95s and the number of windows with
a measurement. Older logs without the change statistic leave it blank.
These timings describe title presents; display scanout and generated frames
need a separate measurement.

The frame summary reports `gpu_wait_ms`, the host time blocked waiting for the
GPU per frame. It can round to 0.0 while the GPU continues working.
`gpu_busy_pct` estimates the share of time at least one monitored queue had
work queued. Both come from the standard frame summary and do not require
`LARP_CARD_TIMES`.
The JSON summary reports frame-weighted means and unweighted window
distribution (`median_window_gpu_wait_ms`, `p95_window_gpu_wait_ms`,
`peak_window_gpu_wait_ms`, and equivalent `gpu_busy_pct` fields). CSV retains
each window value.

Detailed queue-timing columns need `LARP_CARD_TIMES=1` and a matching frame
count. The logger lists only the heaviest zones. A missing metric stays
unknown and coverage counts reports containing each metric. Queue waits may
overlap.

Use a separate run with `LARP_CARD_TIMES` unset to measure normal FPS. In
one RTX 2060 SUPER test, enabling GPU timestamps in the same scene raised
frame time from about 41 ms to 61–64 ms. The cost can vary with the work
being measured. Keep the switch the same across runs when comparing FPS or
frame time. [Measurements and settings from #4172](https://github.com/larpcity/larp/issues/4172).

When the log includes the card-memory summary, the CSV also records per-window
VRAM and shared GPU-memory use and budgets. The JSON reports peak VRAM and
shared-memory use, their peak budget percentages, and per-field coverage.

## Compare host-memory captures

`memory_ab.py` compares two timestamped `memory.csv` files, such as those
produced by the host-memory sampler. It reports medians and tail/boundary
values for private commit, the sampler's resident-memory field, available physical RAM,
system commit headroom, optional host-allocation counters, and paging counters when present:

```powershell
python memory_ab.py before-memory.csv after-memory.csv --json comparison.json
```

The files are compared as independent captures; timestamps are validated and
used to report each capture's duration, not treated as synchronized events.
A positive delta means the after-run value is larger. Private commit is not
pagefile I/O, and the report deliberately does not infer paging without
paging-specific counters or an ETW/WPR trace. The JSON output is created only
when the destination does not already exist.
