"""Synthetic tests for the Windows memory-pressure sampler."""

from __future__ import annotations

import csv
import ctypes
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stderr
from io import StringIO
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from sample_memory import (
    CSV_FIELDS,
    PDH_COUNTER_PATHS,
    PDH_CSTATUS_VALID_DATA,
    PDH_FMT_COUNTERVALUE,
    PROCESS_MEMORY_COUNTERS_EX,
    PROCESS_MEMORY_COUNTERS_EX2,
    WindowsSampler,
    capture,
    read_process_memory_counters,
    summarize,
)


class SummarizeTests(unittest.TestCase):
    def test_peak_and_floor_metrics_are_reported_in_mib(self):
        rows = [
            {
                "process_working_set_bytes": 100 * 1024 * 1024,
                "process_private_bytes": 120 * 1024 * 1024,
                "process_private_working_set_bytes": 80 * 1024 * 1024,
                "physical_available_bytes": 8 * 1024 * 1024 * 1024,
                "commit_used_bytes": 20 * 1024 * 1024 * 1024,
                "commit_headroom_bytes": 12 * 1024 * 1024 * 1024,
                "process_page_faults": 100,
                "pages_input_per_sec": 0.0,
                "page_reads_per_sec": 0.0,
                "disk_read_bytes_per_sec": 1024 * 1024,
                "disk_read_latency_ms": 1.0,
            },
            {
                "process_working_set_bytes": 150 * 1024 * 1024,
                "process_private_bytes": 180 * 1024 * 1024,
                "process_private_working_set_bytes": 130 * 1024 * 1024,
                "physical_available_bytes": 6 * 1024 * 1024 * 1024,
                "commit_used_bytes": 24 * 1024 * 1024 * 1024,
                "commit_headroom_bytes": 8 * 1024 * 1024 * 1024,
                "process_page_faults": 175,
                "pages_input_per_sec": 42.5,
                "page_reads_per_sec": 8.0,
                "disk_read_bytes_per_sec": 4 * 1024 * 1024,
                "disk_read_latency_ms": 12.5,
            },
        ]

        result = summarize(rows)

        self.assertEqual(result["samples"], 2)
        self.assertEqual(result["peak_process_working_set_mib"], 150.0)
        self.assertEqual(result["peak_process_private_mib"], 180.0)
        self.assertEqual(result["peak_process_private_working_set_mib"], 130.0)
        self.assertEqual(result["peak_system_commit_mib"], 24576.0)
        self.assertEqual(result["min_commit_headroom_mib"], 8192.0)
        self.assertEqual(result["min_physical_available_mib"], 6144.0)
        self.assertEqual(result["peak_pages_input_per_sec"], 42.5)
        self.assertEqual(result["peak_page_reads_per_sec"], 8.0)
        self.assertEqual(result["peak_disk_read_mib_per_sec"], 4.0)
        self.assertEqual(result["peak_disk_read_latency_ms"], 12.5)
        self.assertEqual(result["process_page_faults_delta"], 75)

    def test_page_fault_delta_accumulates_multiple_dword_rollovers(self):
        rows = [
            {"process_page_faults": 0xFFFFFFFE},
            {"process_page_faults": 3},
            {"process_page_faults": 0xFFFFFFFE},
            {"process_page_faults": 3},
        ]

        result = summarize(rows)

        self.assertEqual(result["process_page_faults_delta"], 0x100000005)

    def test_unavailable_optional_counters_stay_null(self):
        result = summarize(
            [
                {
                    "process_working_set_bytes": 10 * 1024 * 1024,
                    "process_private_bytes": 12 * 1024 * 1024,
                    "process_private_working_set_bytes": None,
                    "physical_available_bytes": 2 * 1024 * 1024 * 1024,
                    "commit_used_bytes": 3 * 1024 * 1024 * 1024,
                    "commit_headroom_bytes": 4 * 1024 * 1024 * 1024,
                    "process_page_faults": 7,
                    "pages_input_per_sec": None,
                    "page_reads_per_sec": None,
                    "disk_read_bytes_per_sec": None,
                    "disk_read_latency_ms": None,
                }
            ]
        )

        self.assertIsNone(result["peak_process_private_working_set_mib"])
        self.assertIsNone(result["peak_pages_input_per_sec"])
        self.assertIsNone(result["peak_page_reads_per_sec"])
        self.assertIsNone(result["peak_disk_read_mib_per_sec"])
        self.assertIsNone(result["peak_disk_read_latency_ms"])
        self.assertIsNone(result["process_page_faults_delta"])

    def test_empty_capture_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "at least one"):
            summarize([])

    def test_open_pdh_reports_unavailable_counters_and_lists_available_ones(self):
        def open_query(_source, _userdata, query_ptr):
            ctypes.cast(query_ptr, ctypes.POINTER(ctypes.c_void_p)).contents.value = 1
            return 0

        def add_counter(_query, path, _userdata, counter_ptr):
            if path == PDH_COUNTER_PATHS["pages_input_per_sec"]:
                ctypes.cast(
                    counter_ptr, ctypes.POINTER(ctypes.c_void_p)
                ).contents.value = 2
                return 0
            return ctypes.c_long(0xC0000BB8).value

        pdh = Mock()
        pdh.PdhOpenQueryW = Mock(side_effect=open_query)
        pdh.PdhAddEnglishCounterW = Mock(side_effect=add_counter)
        pdh.PdhCollectQueryData = Mock(return_value=0)
        pdh.PdhCloseQuery = Mock(return_value=0)
        sampler = WindowsSampler.__new__(WindowsSampler)
        sampler.pdh_query = None
        sampler.pdh_counters = {}
        sampler._skip_pdh_rate_sample = True
        stderr = StringIO()

        with (
            patch("sample_memory.ctypes.WinDLL", return_value=pdh, create=True),
            redirect_stderr(stderr),
        ):
            sampler._open_pdh()

        self.assertEqual(sampler.pdh_counters_available, ["pages_input_per_sec"])
        self.assertIn(PDH_COUNTER_PATHS["page_reads_per_sec"], stderr.getvalue())
        self.assertIn("0xC0000BB8", stderr.getvalue())

    def test_first_pdh_rate_sample_is_skipped_until_an_interval_exists(self):
        class FakePdh:
            def PdhCollectQueryData(self, _query):
                return 0

            def PdhGetFormattedCounterValue(self, _counter, _format, _kind, value_ptr):
                value = ctypes.cast(
                    value_ptr, ctypes.POINTER(PDH_FMT_COUNTERVALUE)
                ).contents
                value.CStatus = PDH_CSTATUS_VALID_DATA
                value.Value.doubleValue = 17.5
                return 0

        sampler = WindowsSampler.__new__(WindowsSampler)
        sampler.pdh_query = 1
        sampler.pdh = FakePdh()
        sampler.pdh_counters = {"pages_input_per_sec": 1}
        sampler._skip_pdh_rate_sample = True

        self.assertIsNone(sampler._counter_values()["pages_input_per_sec"])
        self.assertEqual(sampler._counter_values()["pages_input_per_sec"], 17.5)

    def test_capture_writes_csv_and_summary_with_fake_windows_api(self):
        row = {
            "timestamp_utc": "2026-12-08T00:00:00Z",
            "pid": 123,
            "process_working_set_bytes": 20 * 1024 * 1024,
            "process_peak_working_set_bytes": 21 * 1024 * 1024,
            "process_private_bytes": 18 * 1024 * 1024,
            "process_private_working_set_bytes": 16 * 1024 * 1024,
            "process_page_faults": 10,
            "physical_total_bytes": 16 * 1024 * 1024 * 1024,
            "physical_available_bytes": 4 * 1024 * 1024 * 1024,
            "commit_used_bytes": 8 * 1024 * 1024 * 1024,
            "commit_limit_bytes": 24 * 1024 * 1024 * 1024,
            "commit_headroom_bytes": 16 * 1024 * 1024 * 1024,
            "memory_load_percent": 75,
            "pages_input_per_sec": None,
            "page_reads_per_sec": None,
            "disk_read_bytes_per_sec": None,
            "disk_read_latency_ms": None,
        }

        class FakeSampler:
            pdh_counters_available = ("pages_input_per_sec",)

            def __init__(self, _pid):
                pass

            def __enter__(self):
                return self

            def __exit__(self, *_exc):
                pass

            def sample(self):
                return row

        with tempfile.TemporaryDirectory(prefix="larp-memory-test-") as temp_dir:
            output = Path(temp_dir) / "run.memory.csv"
            with patch("sample_memory.WindowsSampler", FakeSampler):
                rows, summary = capture(123, 0.01, 5, output)

            summary_path = output.with_name("run.memory.summary.json")
            with output.open(newline="", encoding="utf-8") as handle:
                records = list(csv.DictReader(handle))
            saved_summary = json.loads(summary_path.read_text(encoding="utf-8"))

            self.assertGreaterEqual(len(rows), 1)
            self.assertEqual(list(records[0]), list(CSV_FIELDS))
            self.assertEqual(saved_summary["pid"], 123)
            self.assertEqual(
                saved_summary["pdh_counters_available"], ["pages_input_per_sec"]
            )
            self.assertEqual(saved_summary["metrics"], summary["metrics"])
            self.assertEqual(summary["metrics"]["peak_process_private_mib"], 18.0)
            self.assertEqual(
                summary["metrics"]["peak_process_private_working_set_mib"], 16.0
            )


class ProcessMemoryCountersTests(unittest.TestCase):
    def test_ex2_reports_private_working_set_without_scanning_pages(self):
        class FakePsapi:
            def GetProcessMemoryInfo(self, _process, counters_ptr, _size):
                counters = counters_ptr._obj
                if type(counters) is PROCESS_MEMORY_COUNTERS_EX2:
                    counters.WorkingSetSize = 200 * 1024 * 1024
                    counters.PrivateUsage = 300 * 1024 * 1024
                    counters.PrivateWorkingSetSize = 120 * 1024 * 1024
                    counters.SharedCommitUsage = 40 * 1024 * 1024
                    return 1
                return 0

        counters = read_process_memory_counters(FakePsapi(), 1, 123)
        self.assertEqual(counters.WorkingSetSize, 200 * 1024 * 1024)
        self.assertEqual(counters.PrivateUsage, 300 * 1024 * 1024)
        self.assertEqual(counters.PrivateWorkingSetSize, 120 * 1024 * 1024)

    def test_ex2_shared_commit_field_uses_ulong64_type(self):
        self.assertIs(
            PROCESS_MEMORY_COUNTERS_EX2._fields_[-1][1], ctypes.c_ulonglong
        )

    def test_older_windows_falls_back_and_keeps_private_working_set_null(self):
        class FakePsapi:
            def GetProcessMemoryInfo(self, _process, counters_ptr, _size):
                counters = counters_ptr._obj
                if type(counters) is PROCESS_MEMORY_COUNTERS_EX2:
                    return 0
                counters.WorkingSetSize = 80 * 1024 * 1024
                counters.PrivateUsage = 100 * 1024 * 1024
                return 1

        counters = read_process_memory_counters(FakePsapi(), 1, 123)
        self.assertIs(type(counters), PROCESS_MEMORY_COUNTERS_EX)
        self.assertIsNone(getattr(counters, "PrivateWorkingSetSize", None))


if __name__ == "__main__":
    unittest.main()
