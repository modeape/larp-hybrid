from __future__ import annotations

import importlib.util
import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
SPEC = importlib.util.spec_from_file_location("correlate_memory", ROOT / "correlate_memory.py")
MODULE = importlib.util.module_from_spec(SPEC)
assert SPEC.loader is not None
SPEC.loader.exec_module(MODULE)


class MemoryCorrelationTests(unittest.TestCase):
    def test_naive_perfmon_timestamps_require_an_explicit_offset(self):
        with self.assertRaisesRegex(ValueError, "no timezone"):
            MODULE.parse_timestamp("2026-12-07 22:00:00")
        offset = MODULE.parse_timezone_offset("+03:00")
        parsed = MODULE.parse_timestamp("2026-12-07T22:00:00", offset)
        self.assertEqual(parsed.isoformat(), "2026-12-07T19:00:00+00:00")

    def test_invalid_timezone_offset_is_rejected(self):
        for value in ("UTC", "3", "+24:00", "+03:60"):
            with self.subTest(value=value), self.assertRaises(ValueError):
                MODULE.parse_timezone_offset(value)

    def test_csv_loader_keeps_missing_counters_null_and_converts_available_mb(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "memory.csv"
            path.write_text(
                "timestamp_utc,process_private_bytes,process_working_set_bytes,"
                "commit_used_bytes,commit_limit_bytes,Available MBytes,Pages Input/sec\n"
                "2026-12-07T19:00:00Z,10485760,8388608,52428800,104857600,128,4\n"
                "2026-12-07T19:00:01Z,12582912,,62914560,104857600,96,\n",
                encoding="utf-8",
            )
            rows = MODULE.load_memory_samples(path)
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0]["physical_available_bytes"], 128 * 1024 * 1024)
        self.assertIsNone(rows[1]["process_working_set_bytes"])
        self.assertIsNone(rows[1]["pages_input_per_sec"])
        self.assertEqual(rows[0]["commit_headroom_bytes"], 50 * 1024 * 1024)

    def test_perfmon_counter_paths_are_matched_without_guessing_timezone(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "perfmon.csv"
            path.write_text(
                '"Timestamp","\\\\Process(larp)\\\\Private Bytes",'
                '"\\\\Process(larp)\\\\Working Set - Private",'
                '"\\\\Memory\\\\Committed Bytes","\\\\Memory\\\\Commit Limit"\n'
                '"2026-12-07 22:00:00","1048576","524288","8388608","16777216"\n',
                encoding="utf-8",
            )
            with self.assertRaisesRegex(ValueError, "no timezone"):
                MODULE.load_memory_samples(path)
            rows = MODULE.load_memory_samples(path, MODULE.parse_timezone_offset("+03:00"))
        self.assertEqual(rows[0]["process_private_bytes"], 1048576)
        self.assertEqual(rows[0]["process_private_working_set_bytes"], 524288)
        self.assertEqual(rows[0]["commit_used_bytes"], 8388608)

    def test_correlator_uses_nearest_sample_and_rejects_stale_matches(self):
        base = MODULE.parse_timestamp("2026-12-07T19:00:00Z")
        samples = [
            {"timestamp_utc": base, "process_private_bytes": 10 * 1024 * 1024},
            {"timestamp_utc": base.replace(second=2), "process_private_bytes": 20 * 1024 * 1024},
        ]
        events = [
            {"timestamp_utc": base.replace(second=1), "line": 4, "kind": "warning", "message": "memory warning"},
            {"timestamp_utc": base.replace(second=10), "line": 9, "kind": "error", "message": "device removed"},
        ]
        report = MODULE.correlate(events, samples, window_seconds=1.1)
        self.assertEqual(report["event_count"], 2)
        self.assertEqual(report["events"][0]["sample_delta_ms"], 1000.0)
        self.assertEqual(report["events"][0]["nearest_memory_sample"]["process_private_bytes"], 10 * 1024 * 1024)
        self.assertIsNone(report["events"][1]["nearest_memory_sample"])
        self.assertIsNone(report["events"][1]["sample_delta_ms"])

    def test_log_events_are_timestamped_filtered_and_redacted(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "play.log"
            path.write_text(
                "2026-12-07T19:00:00Z INFO ordinary frame report\n"
                "2026-12-07T19:00:01Z WARN memory pressure at C:\\\\Users\\\\Alice\\\\AppData\n"
                "2026-12-07T19:00:02Z ERROR device removed\n"
                "not a timestamp WARN skipped\n",
                encoding="utf-8",
            )
            events = MODULE.load_log_events(path)
            all_events = MODULE.load_log_events(path, all_events=True)
        self.assertEqual(len(events), 2)
        self.assertEqual(len(all_events), 3)
        self.assertEqual(events[0]["kind"], "warning")
        self.assertNotIn("Alice", events[0]["message"])
        self.assertEqual(events[1]["kind"], "error")

    def test_summary_never_turns_missing_counters_into_zero(self):
        summary = MODULE.summarize(
            [
                {"process_private_bytes": None, "pages_input_per_sec": None},
                {"process_private_bytes": None, "pages_input_per_sec": None},
            ]
        )
        self.assertIsNone(summary["peak_process_private_mib"])
        self.assertIsNone(summary["peak_pages_input_per_sec"])

    def test_report_is_json_serializable_and_includes_window(self):
        timestamp = MODULE.parse_timestamp("2026-12-07T19:00:00Z")
        report = MODULE.correlate(
            [{"timestamp_utc": timestamp, "line": 1, "kind": "memory", "message": "sample"}],
            [{"timestamp_utc": timestamp, "commit_used_bytes": 10}],
            0.5,
        )
        decoded = json.loads(json.dumps(report, allow_nan=False))
        self.assertEqual(decoded["schema"], "larp-memory-correlation@1")
        self.assertEqual(decoded["window_seconds"], 0.5)
        self.assertEqual(decoded["events"][0]["sample_delta_ms"], 0.0)


    def test_standard_pdh_csv_uses_the_header_bias_and_local_timestamp(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "perfmon.csv"
            path.write_text(
                '"(PDH-CSV 4.0) (Belarus Standard Time)(-180)",'
                '"\\\\WIN\\Memory\\Committed Bytes",'
                '"\\\\WIN\\Memory\\Commit Limit",'
                '"\\\\WIN\\Process(larp)\\Private Bytes",'
                '"\\\\WIN\\Memory\\Pages Input/sec",'
                '"\\\\WIN\\Paging File(_Total)\\% Usage"\n'
                '"12/08/2026 01:52:03.489","29423767552","119991791616",'
                '"12201271296","0","0"\n',
                encoding="utf-8",
            )
            rows = MODULE.load_memory_samples(path)
        self.assertEqual(rows[0]["timestamp_utc"].isoformat(), "2026-12-07T22:52:03.489000+00:00")
        self.assertEqual(rows[0]["commit_used_bytes"], 29423767552)
        self.assertEqual(rows[0]["commit_limit_bytes"], 119991791616)
        self.assertEqual(rows[0]["process_private_bytes"], 12201271296)
        self.assertEqual(rows[0]["pages_input_per_sec"], 0)
        self.assertEqual(rows[0]["pagefile_usage_percent"], 0)



class PdhMetricMatchingTests(unittest.TestCase):
    def _write_pdh(self, directory, header, row):
        path = Path(directory) / "perfmon.csv"
        path.write_text(header + row, encoding="utf-8")
        return path

    def test_pdh_percent_committed_is_not_commit_used_and_available_mb_is_converted(
        self,
    ):
        header = (
            '"(PDH-CSV 4.0) (UTC)(0)",'
            '"\\\\PC\\Memory\\Commit Limit",'
            '"\\\\PC\\Memory\\Available MBytes",'
            '"\\\\PC\\Memory\\% Committed Bytes In Use"\n'
        )
        row = '"12/11/2026 10:49:02.059","1073741824","410","50"\n'
        with tempfile.TemporaryDirectory() as directory:
            samples = MODULE.load_memory_samples(self._write_pdh(directory, header, row))

        self.assertIsNone(samples[0].get("commit_used_bytes"))
        self.assertIsNone(samples[0]["commit_headroom_bytes"])
        self.assertEqual(samples[0]["physical_available_bytes"], 410 * 1024 * 1024)

    def test_multiple_process_instances_are_rejected_instead_of_silently_choosing_one(
        self,
    ):
        header = (
            '"(PDH-CSV 4.0) (UTC)(0)",'
            '"\\\\PC\\Process(larp)\\Private Bytes",'
            '"\\\\PC\\Process(other)\\Private Bytes"\n'
        )
        row = '"12/11/2026 10:49:02.059","1048576","2097152"\n'
        with tempfile.TemporaryDirectory() as directory:
            path = self._write_pdh(directory, header, row)
            with self.assertRaisesRegex(
                ValueError, "multiple CSV columns match process_private_bytes"
            ):
                MODULE.load_memory_samples(path)

    def test_german_pdh_csv_matches_localized_counters_and_timezone_bias(self):
        header = (
            '"(PDH-CSV 4.0) (Mitteleuropäische Zeit)(-60)",'
            '"\\\\TEST-PC\\Memory\\Zugesicherte Bytes",'
            '"\\\\TEST-PC\\Memory\\Zusagegrenze",'
            '"\\\\TEST-PC\\Memory\\Verfügbare MB",'
            '"\\\\TEST-PC\\Memory\\Seiteneingabe/s",'
            '"\\\\TEST-PC\\Memory\\Seitenlesevorgänge/s"\n'
        )
        row = '"11/17/2026 09:00:00.000","123","456","512","7","9"\n'
        with tempfile.TemporaryDirectory() as directory:
            samples = MODULE.load_memory_samples(self._write_pdh(directory, header, row))

        sample = samples[0]
        self.assertEqual(
            sample["timestamp_utc"].isoformat(),
            "2026-11-17T08:00:00+00:00",
        )
        self.assertEqual(sample["commit_used_bytes"], 123.0)
        self.assertEqual(sample["commit_limit_bytes"], 456.0)
        self.assertEqual(sample["commit_headroom_bytes"], 333.0)
        self.assertEqual(sample["physical_available_bytes"], 512 * 1024 * 1024)
        self.assertEqual(sample["pages_input_per_sec"], 7.0)
        self.assertEqual(sample["page_reads_per_sec"], 9.0)

    def test_localized_pdh_counters_fail_with_a_language_independent_collection_hint(self):
        header = (
            '"(PDH-CSV 4.0) (LocaleX)(-60)",'
            '"\\\\PC\\Memory\\LocalizedCounterA",'
            '"\\\\PC\\Memory\\LocalizedCounterB"\n'
        )
        row = '"12/11/2026 10:49:02.059","44766248960","410"\n'
        with tempfile.TemporaryDirectory() as directory:
            path = self._write_pdh(directory, header, row)
            with self.assertRaisesRegex(ValueError, "use sample_memory.py"):
                MODULE.load_memory_samples(path)


if __name__ == "__main__":
    unittest.main()
