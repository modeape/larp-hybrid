#!/usr/bin/env python3
"""Sample Windows process and system memory pressure during a larp run.

The CSV is intended to be captured beside a tools/measure PresentMon run.
It records process private bytes, total and private working-set bytes,
system commit and physical-memory headroom, process page faults,
hard-page-in rate, and disk read latency. It
never starts or controls the target process.

Windows 10+; Python 3.10+; standard library only.
"""

from __future__ import annotations

import argparse
import csv
import ctypes
import json
import math
import sys
import time
from ctypes import wintypes
from datetime import datetime, timezone
from itertools import pairwise
from pathlib import Path

CSV_FIELDS = (
    "timestamp_utc",
    "pid",
    "process_working_set_bytes",
    "process_peak_working_set_bytes",
    "process_private_bytes",
    "process_private_working_set_bytes",
    "process_page_faults",
    "physical_total_bytes",
    "physical_available_bytes",
    "commit_used_bytes",
    "commit_limit_bytes",
    "commit_headroom_bytes",
    "memory_load_percent",
    "pages_input_per_sec",
    "page_reads_per_sec",
    "disk_read_bytes_per_sec",
    "disk_read_latency_ms",
)

PROCESS_QUERY_INFORMATION = 0x0400
PROCESS_VM_READ = 0x0010
PDH_FMT_DOUBLE = 0x00000200
PDH_CSTATUS_VALID_DATA = 0
PDH_CSTATUS_NEW_DATA = 1
PDH_COUNTER_PATHS = {
    "pages_input_per_sec": r"\Memory\Pages Input/sec",
    "page_reads_per_sec": r"\Memory\Page Reads/sec",
    "disk_read_bytes_per_sec": r"\PhysicalDisk(_Total)\Disk Read Bytes/sec",
    "disk_read_latency_ms": r"\PhysicalDisk(_Total)\Avg. Disk sec/Read",
}


class MEMORYSTATUSEX(ctypes.Structure):
    _fields_ = [
        ("dwLength", wintypes.DWORD),
        ("dwMemoryLoad", wintypes.DWORD),
        ("ullTotalPhys", ctypes.c_ulonglong),
        ("ullAvailPhys", ctypes.c_ulonglong),
        ("ullTotalPageFile", ctypes.c_ulonglong),
        ("ullAvailPageFile", ctypes.c_ulonglong),
        ("ullTotalVirtual", ctypes.c_ulonglong),
        ("ullAvailVirtual", ctypes.c_ulonglong),
        ("ullAvailExtendedVirtual", ctypes.c_ulonglong),
    ]


class PROCESS_MEMORY_COUNTERS_EX(ctypes.Structure):
    _fields_ = [
        ("cb", wintypes.DWORD),
        ("PageFaultCount", wintypes.DWORD),
        ("PeakWorkingSetSize", ctypes.c_size_t),
        ("WorkingSetSize", ctypes.c_size_t),
        ("QuotaPeakPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPagedPoolUsage", ctypes.c_size_t),
        ("QuotaPeakNonPagedPoolUsage", ctypes.c_size_t),
        ("QuotaNonPagedPoolUsage", ctypes.c_size_t),
        ("PagefileUsage", ctypes.c_size_t),
        ("PeakPagefileUsage", ctypes.c_size_t),
        ("PrivateUsage", ctypes.c_size_t),
    ]


class PROCESS_MEMORY_COUNTERS_EX2(PROCESS_MEMORY_COUNTERS_EX):
    """Extended process counters; private working set requires a recent Windows update."""

    _fields_ = [
        ("PrivateWorkingSetSize", ctypes.c_size_t),
        ("SharedCommitUsage", ctypes.c_ulonglong),
    ]


class PERFORMANCE_INFORMATION(ctypes.Structure):
    _fields_ = [
        ("cb", wintypes.DWORD),
        ("CommitTotal", ctypes.c_size_t),
        ("CommitLimit", ctypes.c_size_t),
        ("CommitPeak", ctypes.c_size_t),
        ("PhysicalTotal", ctypes.c_size_t),
        ("PhysicalAvailable", ctypes.c_size_t),
        ("SystemCache", ctypes.c_size_t),
        ("KernelTotal", ctypes.c_size_t),
        ("KernelPaged", ctypes.c_size_t),
        ("KernelNonpaged", ctypes.c_size_t),
        ("PageSize", ctypes.c_size_t),
        ("HandleCount", wintypes.DWORD),
        ("ProcessCount", wintypes.DWORD),
        ("ThreadCount", wintypes.DWORD),
    ]


class _PDH_VALUE(ctypes.Union):
    _fields_ = [
        ("longValue", ctypes.c_long),
        ("doubleValue", ctypes.c_double),
        ("largeValue", ctypes.c_longlong),
        ("ansiStringValue", ctypes.c_char_p),
        ("wideStringValue", wintypes.LPWSTR),
    ]


class PDH_FMT_COUNTERVALUE(ctypes.Structure):
    _fields_ = [("CStatus", wintypes.DWORD), ("Value", _PDH_VALUE)]


def read_process_memory_counters(psapi, process, pid: int):
    """Prefer EX2 private-working-set counters; fall back on older Windows."""
    extended = PROCESS_MEMORY_COUNTERS_EX2()
    extended.cb = ctypes.sizeof(extended)
    if psapi.GetProcessMemoryInfo(process, ctypes.byref(extended), extended.cb):
        return extended

    legacy = PROCESS_MEMORY_COUNTERS_EX()
    legacy.cb = ctypes.sizeof(legacy)
    if psapi.GetProcessMemoryInfo(process, ctypes.byref(legacy), legacy.cb):
        return legacy
    raise ctypes.WinError(ctypes.get_last_error(), f"GetProcessMemoryInfo({pid}) failed")


def _mib(value: int | float | None) -> float | None:
    return round(value / (1024 * 1024), 2) if value is not None else None


def summarize(rows: list[dict]) -> dict:
    """Summarize samples without treating unavailable counters as zero."""
    if not rows:
        raise ValueError("at least one memory sample is required")

    def values(key: str) -> list[float]:
        result = []
        for row in rows:
            value = row.get(key)
            if isinstance(value, (int, float)) and math.isfinite(value):
                result.append(float(value))
        return result

    def peak(key: str) -> float | None:
        found = values(key)
        return max(found) if found else None

    def floor(key: str) -> float | None:
        found = values(key)
        return min(found) if found else None

    page_faults = [row.get("process_page_faults") for row in rows]
    page_faults_delta = None
    if len(page_faults) >= 2 and all(
        isinstance(value, int)
        and not isinstance(value, bool)
        and 0 <= value <= 0xFFFFFFFF
        for value in page_faults
    ):
        # PageFaultCount is a DWORD; accumulate each interval so multiple
        # counter rollovers within one capture are not lost.
        page_faults_delta = sum(
            (current - previous) & 0xFFFFFFFF
            for previous, current in pairwise(page_faults)
        )
    return {
        "samples": len(rows),
        "peak_process_working_set_mib": _mib(peak("process_working_set_bytes")),
        "peak_process_private_mib": _mib(peak("process_private_bytes")),
        "peak_process_private_working_set_mib": _mib(
            peak("process_private_working_set_bytes")
        ),
        "peak_system_commit_mib": _mib(peak("commit_used_bytes")),
        "min_commit_headroom_mib": _mib(floor("commit_headroom_bytes")),
        "min_physical_available_mib": _mib(floor("physical_available_bytes")),
        "peak_pages_input_per_sec": peak("pages_input_per_sec"),
        "peak_page_reads_per_sec": peak("page_reads_per_sec"),
        "peak_disk_read_mib_per_sec": _mib(peak("disk_read_bytes_per_sec")),
        "peak_disk_read_latency_ms": peak("disk_read_latency_ms"),
        "process_page_faults_delta": page_faults_delta,
    }


class WindowsSampler:
    """Small native sampler; optional PDH counters degrade to null, not zero."""

    def __init__(self, pid: int):
        if sys.platform != "win32":
            raise OSError("sample_memory.py requires Windows")
        self.pid = pid
        self.kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
        self.psapi = ctypes.WinDLL("psapi", use_last_error=True)
        self.kernel32.OpenProcess.argtypes = [
            wintypes.DWORD,
            wintypes.BOOL,
            wintypes.DWORD,
        ]
        self.kernel32.OpenProcess.restype = wintypes.HANDLE
        self.kernel32.CloseHandle.argtypes = [wintypes.HANDLE]
        self.kernel32.CloseHandle.restype = wintypes.BOOL
        self.kernel32.GlobalMemoryStatusEx.argtypes = [ctypes.POINTER(MEMORYSTATUSEX)]
        self.kernel32.GlobalMemoryStatusEx.restype = wintypes.BOOL
        self.psapi.GetProcessMemoryInfo.argtypes = [
            wintypes.HANDLE, ctypes.c_void_p, wintypes.DWORD
        ]
        self.psapi.GetProcessMemoryInfo.restype = wintypes.BOOL
        self.psapi.GetPerformanceInfo.argtypes = [
            ctypes.POINTER(PERFORMANCE_INFORMATION),
            wintypes.DWORD,
        ]
        self.psapi.GetPerformanceInfo.restype = wintypes.BOOL

        self.process = self.kernel32.OpenProcess(
            PROCESS_QUERY_INFORMATION | PROCESS_VM_READ, False, pid
        )
        if not self.process:
            raise ctypes.WinError(ctypes.get_last_error(), f"OpenProcess({pid}) failed")
        self.pdh_query = None
        self.pdh_counters: dict[str, wintypes.HANDLE] = {}
        self._skip_pdh_rate_sample = True
        self._open_pdh()

    def _open_pdh(self) -> None:
        try:
            pdh = ctypes.WinDLL("pdh", use_last_error=True)
            pdh.PdhOpenQueryW.argtypes = [
                wintypes.LPCWSTR,
                ctypes.c_size_t,
                ctypes.POINTER(wintypes.HANDLE),
            ]
            pdh.PdhOpenQueryW.restype = wintypes.LONG
            pdh.PdhAddEnglishCounterW.argtypes = [
                wintypes.HANDLE,
                wintypes.LPCWSTR,
                ctypes.c_size_t,
                ctypes.POINTER(wintypes.HANDLE),
            ]
            pdh.PdhAddEnglishCounterW.restype = wintypes.LONG
            pdh.PdhCollectQueryData.argtypes = [wintypes.HANDLE]
            pdh.PdhCollectQueryData.restype = wintypes.LONG
            pdh.PdhGetFormattedCounterValue.argtypes = [
                wintypes.HANDLE,
                wintypes.DWORD,
                ctypes.POINTER(wintypes.DWORD),
                ctypes.POINTER(PDH_FMT_COUNTERVALUE),
            ]
            pdh.PdhGetFormattedCounterValue.restype = wintypes.LONG
            pdh.PdhCloseQuery.argtypes = [wintypes.HANDLE]
            pdh.PdhCloseQuery.restype = wintypes.LONG
            query = wintypes.HANDLE()
            status = pdh.PdhOpenQueryW(None, 0, ctypes.byref(query))
            if status != 0:
                print(
                    f"sample_memory.py: PDH query unavailable (status 0x{int(status) & 0xFFFFFFFF:08X})",
                    file=sys.stderr,
                )
                return
            self.pdh = pdh
            self.pdh_query = query
            for name, path in PDH_COUNTER_PATHS.items():
                counter = wintypes.HANDLE()
                status = pdh.PdhAddEnglishCounterW(
                    query, path, 0, ctypes.byref(counter)
                )
                if status == 0:
                    self.pdh_counters[name] = counter
                else:
                    print(
                        f"sample_memory.py: PDH counter unavailable: {path} "
                        f"(status 0x{int(status) & 0xFFFFFFFF:08X})",
                        file=sys.stderr,
                    )
            pdh.PdhCollectQueryData(
                query
            )  # prime rate counters; first values may be unavailable
        except (AttributeError, OSError) as exc:
            print(f"sample_memory.py: PDH counters unavailable: {exc}", file=sys.stderr)
            if self.pdh_query is not None:
                self.pdh.PdhCloseQuery(self.pdh_query)
                self.pdh_query = None
            self.pdh_counters.clear()

    @property
    def pdh_counters_available(self) -> list[str]:
        return sorted(self.pdh_counters)

    def _counter_values(self) -> dict:
        result = {
            name: None
            for name in (
                "pages_input_per_sec",
                "page_reads_per_sec",
                "disk_read_bytes_per_sec",
                "disk_read_latency_ms",
            )
        }
        if self.pdh_query is None:
            return result
        if self.pdh.PdhCollectQueryData(self.pdh_query) != 0:
            return result
        if self._skip_pdh_rate_sample:
            self._skip_pdh_rate_sample = False
            return result
        for name, counter in self.pdh_counters.items():
            value = PDH_FMT_COUNTERVALUE()
            counter_type = wintypes.DWORD()
            if self.pdh.PdhGetFormattedCounterValue(
                counter,
                PDH_FMT_DOUBLE,
                ctypes.byref(counter_type),
                ctypes.byref(value),
            ) == 0 and value.CStatus in (PDH_CSTATUS_VALID_DATA, PDH_CSTATUS_NEW_DATA):
                number = float(value.Value.doubleValue)
                if math.isfinite(number):
                    result[name] = (
                        number * 1000.0 if name == "disk_read_latency_ms" else number
                    )
        return result

    def sample(self) -> dict:
        status = MEMORYSTATUSEX()
        status.dwLength = ctypes.sizeof(status)
        if not self.kernel32.GlobalMemoryStatusEx(ctypes.byref(status)):
            raise ctypes.WinError(
                ctypes.get_last_error(), "GlobalMemoryStatusEx failed"
            )

        performance = PERFORMANCE_INFORMATION()
        performance.cb = ctypes.sizeof(performance)
        if not self.psapi.GetPerformanceInfo(ctypes.byref(performance), performance.cb):
            raise ctypes.WinError(ctypes.get_last_error(), "GetPerformanceInfo failed")

        process = read_process_memory_counters(self.psapi, self.process, self.pid)

        page_size = int(performance.PageSize)
        commit_used = int(performance.CommitTotal) * page_size
        commit_limit = int(performance.CommitLimit) * page_size
        physical_available = int(performance.PhysicalAvailable) * page_size
        private_bytes = int(process.PrivateUsage or process.PagefileUsage)
        row = {
            "timestamp_utc": datetime.now(timezone.utc)
            .isoformat()
            .replace("+00:00", "Z"),
            "pid": self.pid,
            "process_working_set_bytes": int(process.WorkingSetSize),
            "process_peak_working_set_bytes": int(process.PeakWorkingSetSize),
            "process_private_bytes": private_bytes,
            "process_private_working_set_bytes": getattr(
                process, "PrivateWorkingSetSize", None
            ),
            "process_page_faults": int(process.PageFaultCount),
            "physical_total_bytes": int(performance.PhysicalTotal) * page_size,
            "physical_available_bytes": physical_available,
            "commit_used_bytes": commit_used,
            "commit_limit_bytes": commit_limit,
            "commit_headroom_bytes": max(0, commit_limit - commit_used),
            "memory_load_percent": int(status.dwMemoryLoad),
        }
        row.update(self._counter_values())
        return row

    def close(self) -> None:
        if self.pdh_query is not None:
            self.pdh.PdhCloseQuery(self.pdh_query)
            self.pdh_query = None
        if self.process:
            self.kernel32.CloseHandle(self.process)
            self.process = None

    def __enter__(self):
        return self

    def __exit__(self, *_exc):
        self.close()


def capture(
    pid: int, duration_sec: float, interval_ms: int, output: Path
) -> tuple[list[dict], dict]:
    output.parent.mkdir(parents=True, exist_ok=True)
    rows: list[dict] = []
    with (
        WindowsSampler(pid) as sampler,
        output.open("w", newline="", encoding="utf-8") as handle,
    ):
        writer = csv.DictWriter(handle, fieldnames=CSV_FIELDS, extrasaction="ignore")
        writer.writeheader()
        handle.flush()
        started = datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")
        start = time.monotonic()
        deadline = start + duration_sec
        next_sample = start
        while True:
            row = sampler.sample()
            rows.append(row)
            writer.writerow(row)
            handle.flush()
            now = time.monotonic()
            if now >= deadline:
                break
            next_sample += interval_ms / 1000.0
            if next_sample <= now:
                next_sample = now + interval_ms / 1000.0
            time.sleep(max(0.0, min(next_sample, deadline) - now))
        pdh_counters_available = list(sampler.pdh_counters_available)

    summary = {
        "schema": "larp-memory-pressure@1",
        "pid": pid,
        "started_utc": started,
        "duration_sec_requested": duration_sec,
        "interval_ms": interval_ms,
        "pdh_counters_available": pdh_counters_available,
        "metrics": summarize(rows),
    }
    summary_path = output.with_name(output.stem + ".summary.json")
    summary_path.write_text(
        json.dumps(summary, indent=2, allow_nan=False) + "\n",
        encoding="utf-8",
        newline="\n",
    )
    return rows, summary


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Sample target-process memory and system commit/page-in pressure while a larp run is active."
    )
    parser.add_argument(
        "--pid", required=True, type=int, help="PID of the running larp.exe process"
    )
    parser.add_argument(
        "--duration-sec",
        type=float,
        default=300.0,
        help="capture duration (default: 300)",
    )
    parser.add_argument(
        "--interval-ms",
        type=int,
        default=1000,
        help="sample interval in milliseconds (default: 1000)",
    )
    parser.add_argument(
        "--out",
        required=True,
        type=Path,
        help="CSV output path; a .summary.json is written beside it",
    )
    args = parser.parse_args(argv)
    if (
        args.pid <= 0
        or not math.isfinite(args.duration_sec)
        or args.duration_sec <= 0
        or args.interval_ms <= 0
    ):
        parser.error("--pid, --duration-sec and --interval-ms must be positive")
    try:
        rows, summary = capture(args.pid, args.duration_sec, args.interval_ms, args.out)
    except (OSError, ValueError) as exc:
        print(f"sample_memory.py: {exc}", file=sys.stderr)
        return 2
    summary_path = args.out.with_name(args.out.stem + ".summary.json")
    print(f"samples: {len(rows)}")
    print(f"CSV: {args.out}")
    print(f"summary: {summary_path}")
    print(json.dumps(summary["metrics"], indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
