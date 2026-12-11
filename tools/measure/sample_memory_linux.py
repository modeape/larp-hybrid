#!/usr/bin/env python3
"""Sample Linux process memory, swap activity, and memory pressure during a LARP run.

Linux / Proton only. Uses procfs and the Python standard library; it never
starts, stops, or controls the target process.
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import os
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

STATUS_FIELDS = {
    "VmPeak": "process_vm_peak_bytes",
    "VmSize": "process_vm_size_bytes",
    "VmRSS": "process_rss_bytes",
    "RssAnon": "process_rss_anon_bytes",
    "RssFile": "process_rss_file_bytes",
    "RssShmem": "process_rss_shmem_bytes",
    "VmSwap": "process_swap_bytes",
}
MEMINFO_FIELDS = {
    "MemTotal": "system_mem_total_bytes",
    "MemAvailable": "system_mem_available_bytes",
    "SwapTotal": "system_swap_total_bytes",
    "SwapFree": "system_swap_free_bytes",
    "CommitLimit": "system_commit_limit_bytes",
    "Committed_AS": "system_commit_used_bytes",
}
VMSTAT_FIELDS = (
    "pswpin",
    "pswpout",
    "pgmajfault",
    "pgscan_kswapd",
    "pgscan_direct",
    "pgsteal_kswapd",
    "pgsteal_direct",
)
SMAPS_FIELDS = {
    "Pss": "smaps_pss_bytes",
    "Pss_Anon": "smaps_pss_anon_bytes",
    "Pss_File": "smaps_pss_file_bytes",
    "Pss_Shmem": "smaps_pss_shmem_bytes",
    "Private_Clean": "smaps_private_clean_bytes",
    "Private_Dirty": "smaps_private_dirty_bytes",
    "Shared_Clean": "smaps_shared_clean_bytes",
    "Shared_Dirty": "smaps_shared_dirty_bytes",
    "Swap": "smaps_swap_bytes",
    "SwapPss": "smaps_swap_pss_bytes",
    "Locked": "smaps_locked_bytes",
}
PSI_FIELDS = tuple(
    f"psi_{kind}_{metric}"
    for kind in ("some", "full")
    for metric in ("avg10_percent", "avg60_percent", "avg300_percent", "total_us")
)
RATE_FIELDS = (
    "pswpin_bytes_per_sec",
    "pswpout_bytes_per_sec",
    "pgmajfault_per_sec",
    "pgscan_kswapd_per_sec",
    "pgscan_direct_per_sec",
    "pgsteal_kswapd_per_sec",
    "pgsteal_direct_per_sec",
)
CSV_FIELDS = (
    "timestamp_utc",
    "elapsed_sec",
    "pid",
    *STATUS_FIELDS.values(),
    "process_threads",
    *MEMINFO_FIELDS.values(),
    "system_swap_used_bytes",
    "system_commit_headroom_bytes",
    *(f"vmstat_{name}" for name in VMSTAT_FIELDS),
    *RATE_FIELDS,
    *PSI_FIELDS,
    *SMAPS_FIELDS.values(),
    "smaps_age_sec",
)


def _parse_integer(value: str) -> int | None:
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def validate_positive_finite(value: float, name: str) -> None:
    """Reject zero, negative, NaN, and infinite capture durations/intervals."""
    if not math.isfinite(value) or value <= 0:
        raise ValueError(f"{name} must be a positive finite number")

def parse_kb_fields(text: str, keys: set[str]) -> dict[str, int | None]:
    """Parse Linux kB-valued procfs fields into bytes; missing/invalid fields stay null."""
    values: dict[str, int | None] = {key: None for key in keys}
    for line in text.splitlines():
        name, separator, raw = line.partition(":")
        if not separator or name not in keys:
            continue
        parts = raw.split()
        if len(parts) < 2 or parts[1].lower() != "kb":
            continue
        number = _parse_integer(parts[0])
        values[name] = number * 1024 if number is not None else None
    return values


def parse_counter_fields(text: str, keys: set[str]) -> dict[str, int | None]:
    """Parse integer procfs counters; absent or malformed counters stay null."""
    values: dict[str, int | None] = {key: None for key in keys}
    for line in text.splitlines():
        parts = line.split()
        if len(parts) < 2:
            continue
        name = parts[0].removesuffix(":")
        if name not in keys:
            continue
        values[name] = _parse_integer(parts[1])
    return values


def parse_psi(text: str) -> dict[str, float | int | None]:
    """Parse memory PSI; averages are percentages and totals are microseconds."""
    result: dict[str, float | int | None] = {key: None for key in PSI_FIELDS}
    for line in text.splitlines():
        parts = line.split()
        if not parts or parts[0] not in ("some", "full"):
            continue
        kind = parts[0]
        for item in parts[1:]:
            name, separator, raw = item.partition("=")
            if not separator:
                continue
            key = f"psi_{kind}_{name}"
            if key.endswith("_total"):
                parsed = _parse_integer(raw)
                result[f"psi_{kind}_total_us"] = parsed
            elif key in (
                f"psi_{kind}_avg10",
                f"psi_{kind}_avg60",
                f"psi_{kind}_avg300",
            ):
                try:
                    parsed_float = float(raw)
                    if not math.isfinite(parsed_float):
                        parsed_float = None
                except ValueError:
                    parsed_float = None
                suffix = key.removeprefix(f"psi_{kind}_")
                result[f"psi_{kind}_{suffix}_percent"] = parsed_float
    return result


def parse_smaps_rollup(text: str) -> dict[str, int | None]:
    """Parse selected kB values from /proc/<pid>/smaps_rollup."""
    parsed = parse_kb_fields(text, set(SMAPS_FIELDS))
    return {output: parsed[source] for source, output in SMAPS_FIELDS.items()}


def counter_rates(
    previous: dict[str, int | None] | None,
    current: dict[str, int | None],
    elapsed_sec: float,
    page_size: int,
) -> dict[str, float | int | None]:
    """Convert cumulative vmstat counters to rates; resets and missing data stay null."""
    result: dict[str, float | int | None] = {key: None for key in RATE_FIELDS}
    if previous is None or elapsed_sec <= 0 or page_size <= 0:
        return result
    for counter, output in (
        ("pswpin", "pswpin_bytes_per_sec"),
        ("pswpout", "pswpout_bytes_per_sec"),
        ("pgmajfault", "pgmajfault_per_sec"),
        ("pgscan_kswapd", "pgscan_kswapd_per_sec"),
        ("pgscan_direct", "pgscan_direct_per_sec"),
        ("pgsteal_kswapd", "pgsteal_kswapd_per_sec"),
        ("pgsteal_direct", "pgsteal_direct_per_sec"),
    ):
        before = previous.get(counter)
        after = current.get(counter)
        if before is None or after is None or after < before:
            continue
        delta = after - before
        if counter in ("pswpin", "pswpout"):
            result[output] = delta * page_size / elapsed_sec
        else:
            result[output] = delta / elapsed_sec
    return result


def _read_text(path: Path) -> str:
    try:
        return path.read_text(encoding="ascii", errors="replace")
    except OSError:
        return ""


def collect_sample(
    pid: int,
    proc_root: Path,
    previous_vmstat: dict[str, int | None] | None,
    previous_at: float | None,
    now: float,
    page_size: int,
    smaps: dict[str, int | None] | None = None,
    smaps_age_sec: float | None = None,
) -> tuple[dict[str, Any], dict[str, int | None], float]:
    """Read one process/system sample. A missing process status raises FileNotFoundError."""
    process_root = proc_root / str(pid)
    try:
        status_text = (process_root / "status").read_text(encoding="ascii", errors="replace")
    except PermissionError:
        status_text = ""
    status = parse_kb_fields(status_text, set(STATUS_FIELDS))
    thread_count = parse_counter_fields(status_text, {"Threads"})["Threads"]
    meminfo = parse_kb_fields(_read_text(proc_root / "meminfo"), set(MEMINFO_FIELDS))
    vmstat = parse_counter_fields(_read_text(proc_root / "vmstat"), set(VMSTAT_FIELDS))
    psi = parse_psi(_read_text(proc_root / "pressure" / "memory"))
    elapsed = now - previous_at if previous_at is not None else 0.0
    rates = counter_rates(previous_vmstat, vmstat, elapsed, page_size)

    row: dict[str, Any] = {
        "timestamp_utc": datetime.now(timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
        "elapsed_sec": now,
        "pid": pid,
        **{output: status[source] for source, output in STATUS_FIELDS.items()},
        "process_threads": thread_count,
        **{output: meminfo[source] for source, output in MEMINFO_FIELDS.items()},
        **{f"vmstat_{name}": vmstat[name] for name in VMSTAT_FIELDS},
        **rates,
        **psi,
        **(smaps or {output: None for output in SMAPS_FIELDS.values()}),
        "smaps_age_sec": smaps_age_sec if smaps and any(value is not None for value in smaps.values()) else None,
    }
    swap_total = row["system_swap_total_bytes"]
    swap_free = row["system_swap_free_bytes"]
    row["system_swap_used_bytes"] = max(0, swap_total - swap_free) if swap_total is not None and swap_free is not None else None
    commit_limit = row["system_commit_limit_bytes"]
    commit_used = row["system_commit_used_bytes"]
    row["system_commit_headroom_bytes"] = commit_limit - commit_used if commit_limit is not None and commit_used is not None else None
    return row, vmstat, now


def _mib(value: int | float | None) -> float | None:
    return round(value / (1024 * 1024), 2) if value is not None else None


def summarize(
    pid: int,
    rows: int,
    elapsed_sec: float,
    stop_reason: str,
    peaks: dict[str, int | float | None],
    floors: dict[str, int | float | None],
) -> dict[str, Any]:
    """Build a compact JSON summary from online peak/floor accumulators."""
    peak_fields = {
        "peak_process_rss_mib": "process_rss_bytes",
        "peak_process_swap_mib": "process_swap_bytes",
        "peak_process_rss_anon_mib": "process_rss_anon_bytes",
        "peak_process_rss_file_mib": "process_rss_file_bytes",
        "peak_process_rss_shmem_mib": "process_rss_shmem_bytes",
        "peak_system_swap_used_mib": "system_swap_used_bytes",
        "peak_system_commit_used_mib": "system_commit_used_bytes",
        "peak_pswpin_mib_per_sec": "pswpin_bytes_per_sec",
        "peak_pswpout_mib_per_sec": "pswpout_bytes_per_sec",
        "peak_psi_some_avg10_percent": "psi_some_avg10_percent",
        "peak_psi_full_avg10_percent": "psi_full_avg10_percent",
    }
    floor_fields = {
        "min_system_mem_available_mib": "system_mem_available_bytes",
        "min_system_commit_headroom_mib": "system_commit_headroom_bytes",
    }
    result: dict[str, Any] = {
        "schema": "larp-linux-memory-pressure@1",
        "pid": pid,
        "samples": rows,
        "elapsed_sec": round(elapsed_sec, 3),
        "stop_reason": stop_reason,
        "process_exited": stop_reason == "process_exited",
    }
    for output, field in peak_fields.items():
        value = peaks.get(field)
        result[output] = _mib(value) if "_mib" in output else value
    for output, field in floor_fields.items():
        result[output] = _mib(floors.get(field))
    return result


def _update_extrema(row: dict[str, Any], peaks: dict[str, Any], floors: dict[str, Any]) -> None:
    for key, value in row.items():
        if value is None or not isinstance(value, (int, float)) or isinstance(value, bool):
            continue
        if key.endswith("_bytes_per_sec") or key.endswith("_percent") or key in (
            "process_rss_bytes",
            "process_swap_bytes",
            "process_rss_anon_bytes",
            "process_rss_file_bytes",
            "process_rss_shmem_bytes",
            "system_swap_used_bytes",
            "system_commit_used_bytes",
        ):
            peaks[key] = value if key not in peaks else max(peaks[key], value)
        if key in ("system_mem_available_bytes", "system_commit_headroom_bytes"):
            floors[key] = value if key not in floors else min(floors[key], value)


def run_capture(
    pid: int,
    output: Path,
    duration_sec: float,
    interval_sec: float,
    smaps_interval_sec: float,
    proc_root: Path = Path("/proc"),
) -> dict[str, Any]:
    """Capture procfs samples to CSV and a sibling summary JSON with bounded memory use."""
    if pid <= 0:
        raise ValueError("PID must be positive")
    validate_positive_finite(duration_sec, "duration_sec")
    validate_positive_finite(interval_sec, "interval_sec")
    validate_positive_finite(smaps_interval_sec, "smaps_interval_sec")

    output = Path(output)
    output.parent.mkdir(parents=True, exist_ok=True)
    summary_path = output.with_name(f"{output.stem}.summary.json")
    started_at = time.monotonic()
    last_smaps_at: float | None = None
    smaps: dict[str, int | None] | None = None
    previous_vmstat: dict[str, int | None] | None = None
    previous_at: float | None = None
    sample_count = 0
    peaks: dict[str, int | float | None] = {}
    floors: dict[str, int | float | None] = {}
    stop_reason = "duration_reached"

    with output.open("w", encoding="utf-8", newline="") as stream:
        writer = csv.DictWriter(stream, fieldnames=CSV_FIELDS, extrasaction="ignore")
        writer.writeheader()
        stream.flush()
        while True:
            now = time.monotonic()
            elapsed = now - started_at
            if elapsed >= duration_sec and sample_count:
                break
            if last_smaps_at is None or now - last_smaps_at >= smaps_interval_sec:
                smaps = parse_smaps_rollup(_read_text(proc_root / str(pid) / "smaps_rollup"))
                last_smaps_at = now
            try:
                row, current_vmstat, sampled_at = collect_sample(
                    pid,
                    proc_root,
                    previous_vmstat,
                    previous_at,
                    elapsed,
                    (os.sysconf("SC_PAGE_SIZE") if hasattr(os, "sysconf") else 4096),
                    smaps,
                    now - last_smaps_at if last_smaps_at is not None else None,
                )
            except OSError as exc:
                if isinstance(exc, (FileNotFoundError, ProcessLookupError)):
                    stop_reason = "process_exited"
                    break
                raise
            writer.writerow(row)
            stream.flush()
            sample_count += 1
            _update_extrema(row, peaks, floors)
            previous_vmstat = current_vmstat
            previous_at = sampled_at
            elapsed = time.monotonic() - started_at
            if elapsed >= duration_sec:
                break
            time.sleep(max(0.0, min(interval_sec, duration_sec - elapsed)))

    summary = summarize(
        pid,
        sample_count,
        time.monotonic() - started_at,
        stop_reason,
        peaks,
        floors,
    )
    summary_path.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8", newline="\n")
    return summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Sample Linux process memory and swap pressure from procfs.")
    parser.add_argument("--pid", required=True, type=int, help="host Linux PID of the target process under Proton (not the larp.sh launcher)")
    parser.add_argument("--output", required=True, type=Path, help="CSV output path; a sibling summary JSON is also written")
    parser.add_argument("--duration-sec", type=float, default=300.0, help="capture duration (default: 300)")
    parser.add_argument("--interval-sec", type=float, default=1.0, help="process/system sample interval (default: 1)")
    parser.add_argument("--smaps-interval-sec", type=float, default=10.0, help="smaps_rollup interval (default: 10)")
    args = parser.parse_args(argv)
    try:
        summary = run_capture(
            args.pid,
            args.output,
            args.duration_sec,
            args.interval_sec,
            args.smaps_interval_sec,
        )
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    print(
        f"Captured {summary['samples']} samples for PID {summary['pid']} "
        f"({summary['stop_reason']}); summary: "
        f"{args.output.with_name(args.output.stem + '.summary.json')}"
    )
    return 0 if summary["samples"] else 2


if __name__ == "__main__":
    raise SystemExit(main())
