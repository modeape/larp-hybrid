from __future__ import annotations

import csv
import errno
import json
import sys
import tempfile
import unittest
from unittest.mock import patch
from pathlib import Path

MEASURE_DIR = Path(__file__).resolve().parent.parent
if str(MEASURE_DIR) not in sys.path:
    sys.path.insert(0, str(MEASURE_DIR))

import sample_memory_linux as sampler


class ProcfsParserTests(unittest.TestCase):
    def test_status_kib_fields_are_converted_to_bytes_and_missing_stays_none(self):
        parsed = sampler.parse_kb_fields(
            "Name:\tlarp.exe\nVmRSS:\t2048 kB\nRssAnon:\t1024 kB\nRssFile:\t512 kB\n",
            {"VmRSS", "RssAnon", "RssFile", "VmSwap"},
        )
        self.assertEqual(parsed["VmRSS"], 2048 * 1024)
        self.assertEqual(parsed["RssAnon"], 1024 * 1024)
        self.assertEqual(parsed["RssFile"], 512 * 1024)
        self.assertIsNone(parsed["VmSwap"])

    def test_vmstat_counters_parse_as_integers_and_missing_stays_none(self):
        parsed = sampler.parse_counter_fields(
            "pswpin 12\npswpout 34\npgmajfault 56\npgscan_kswapd 78\n",
            {"pswpin", "pswpout", "pgmajfault", "pgscan_kswapd", "pgscan_direct"},
        )
        self.assertEqual(parsed["pswpin"], 12)
        self.assertEqual(parsed["pswpout"], 34)
        self.assertEqual(parsed["pgmajfault"], 56)
        self.assertEqual(parsed["pgscan_kswapd"], 78)
        self.assertIsNone(parsed["pgscan_direct"])

    def test_psi_parser_keeps_percent_and_microsecond_units_separate(self):
        parsed = sampler.parse_psi(
            "some avg10=12.50 avg60=3.25 avg300=1.00 total=123456\n"
            "full avg10=4.00 avg60=1.50 avg300=0.25 total=6543\n"
        )
        self.assertEqual(parsed["psi_some_avg10_percent"], 12.5)
        self.assertEqual(parsed["psi_some_total_us"], 123456)
        self.assertEqual(parsed["psi_full_avg10_percent"], 4.0)
        self.assertEqual(parsed["psi_full_total_us"], 6543)

    def test_psi_non_finite_values_are_null(self):
        parsed = sampler.parse_psi(
            "some avg10=nan avg60=inf avg300=-inf total=nan\n"
            "full avg10=nan avg60=inf avg300=-inf total=nan\n"
        )
        for key, value in parsed.items():
            self.assertIsNone(value, key)
    def test_psi_missing_line_is_null_not_zero(self):
        parsed = sampler.parse_psi("some avg10=0.00 avg60=0.00 avg300=0.00 total=0\n")
        self.assertEqual(parsed["psi_some_avg10_percent"], 0.0)
        self.assertIsNone(parsed["psi_full_avg10_percent"])
        self.assertIsNone(parsed["psi_full_total_us"])

    def test_smaps_rollup_kib_fields_are_converted_to_bytes(self):
        parsed = sampler.parse_smaps_rollup(
            "Rss: 4096 kB\nPss: 2048 kB\nPss_Anon: 1024 kB\n"
            "Pss_File: 512 kB\nPss_Shmem: 512 kB\nPrivate_Dirty: 768 kB\nSwap: 256 kB\n"
        )
        self.assertEqual(parsed["smaps_pss_bytes"], 2048 * 1024)
        self.assertEqual(parsed["smaps_pss_anon_bytes"], 1024 * 1024)
        self.assertEqual(parsed["smaps_pss_file_bytes"], 512 * 1024)
        self.assertEqual(parsed["smaps_pss_shmem_bytes"], 512 * 1024)
        self.assertEqual(parsed["smaps_private_dirty_bytes"], 768 * 1024)
        self.assertEqual(parsed["smaps_swap_bytes"], 256 * 1024)
        self.assertIsNone(parsed["smaps_swap_pss_bytes"])

    def test_capture_intervals_must_be_positive_and_finite(self):
        for value in (0.0, -1.0, float("nan"), float("inf"), float("-inf")):
            with self.subTest(value=value):
                with self.assertRaises(ValueError):
                    sampler.validate_positive_finite(value, "interval")
    def test_summary_converts_swap_rates_to_mib_per_second(self):
        summary = sampler.summarize(
            1234,
            1,
            1.0,
            "duration_reached",
            {
                "pswpin_bytes_per_sec": 2 * 1024 * 1024,
                "pswpout_bytes_per_sec": 4 * 1024 * 1024,
                "process_rss_bytes": 5 * 1024 * 1024,
                "psi_some_avg10_percent": 12.5,
            },
            {"system_mem_available_bytes": 3 * 1024 * 1024},
        )
        self.assertEqual(summary["peak_pswpin_mib_per_sec"], 2.0)
        self.assertEqual(summary["peak_pswpout_mib_per_sec"], 4.0)
        self.assertEqual(summary["peak_process_rss_mib"], 5.0)
        self.assertEqual(summary["peak_psi_some_avg10_percent"], 12.5)
        self.assertEqual(summary["min_system_mem_available_mib"], 3.0)
    def test_vmstat_rates_use_elapsed_time_and_system_page_size(self):
        before = {"pswpin": 100, "pswpout": 200, "pgmajfault": 30}
        after = {"pswpin": 104, "pswpout": 206, "pgmajfault": 36}
        rates = sampler.counter_rates(before, after, elapsed_sec=2.0, page_size=4096)
        self.assertEqual(rates["pswpin_bytes_per_sec"], 8192)
        self.assertEqual(rates["pswpout_bytes_per_sec"], 12288)
        self.assertEqual(rates["pgmajfault_per_sec"], 3.0)

    def test_vmstat_counter_reset_does_not_emit_negative_rate(self):
        rates = sampler.counter_rates(
            {"pswpin": 100, "pswpout": 100, "pgmajfault": 100},
            {"pswpin": 2, "pswpout": 4, "pgmajfault": 6},
            elapsed_sec=1.0,
            page_size=4096,
        )
        self.assertIsNone(rates["pswpin_bytes_per_sec"])
        self.assertIsNone(rates["pswpout_bytes_per_sec"])
        self.assertIsNone(rates["pgmajfault_per_sec"])

    def _write_proc_fixture(self, root: Path, pid: int = 1234) -> Path:
        process = root / str(pid)
        process.mkdir(parents=True)
        (process / "status").write_text(
            "VmPeak: 9000 kB\nVmSize: 8000 kB\nVmRSS: 6000 kB\n"
            "RssAnon: 3000 kB\nRssFile: 2000 kB\nRssShmem: 1000 kB\n"
            "VmSwap: 7000 kB\nThreads: 22\n",
            encoding="utf-8",
        )
        (process / "smaps_rollup").write_text("Pss: 2048 kB\nSwap: 256 kB\n", encoding="utf-8")
        (root / "meminfo").write_text(
            "MemTotal: 16384000 kB\nMemAvailable: 1024000 kB\n"
            "SwapTotal: 8192000 kB\nSwapFree: 2048000 kB\n"
            "CommitLimit: 24576000 kB\nCommitted_AS: 18432000 kB\n",
            encoding="utf-8",
        )
        (root / "vmstat").write_text(
            "pswpin 20\npswpout 40\npgmajfault 60\npgscan_kswapd 80\n"
            "pgscan_direct 10\npgsteal_kswapd 70\npgsteal_direct 5\n",
            encoding="utf-8",
        )
        (root / "pressure").mkdir()
        (root / "pressure" / "memory").write_text(
            "some avg10=7.50 avg60=2.00 avg300=0.50 total=12345\n"
            "full avg10=1.25 avg60=0.25 avg300=0.05 total=2345\n",
            encoding="utf-8",
        )
        return process

    def test_collect_sample_correlates_process_system_swap_and_psi(self):
        with tempfile.TemporaryDirectory(prefix="larp-procfs-") as temp:
            root = Path(temp)
            self._write_proc_fixture(root)
            row, current_vmstat, sampled_at = sampler.collect_sample(
                1234, root, previous_vmstat=None, previous_at=None, now=10.0, page_size=4096
            )
            self.assertEqual(row["process_rss_bytes"], 6000 * 1024)
            self.assertEqual(row["process_swap_bytes"], 7000 * 1024)
            self.assertEqual(row["process_rss_anon_bytes"], 3000 * 1024)
            self.assertEqual(row["process_rss_file_bytes"], 2000 * 1024)
            self.assertEqual(row["process_rss_shmem_bytes"], 1000 * 1024)
            self.assertEqual(row["process_threads"], 22)
            self.assertEqual(row["system_mem_available_bytes"], 1000 * 1024 * 1024)
            self.assertEqual(row["system_swap_used_bytes"], 6000 * 1024 * 1024)
            self.assertEqual(row["system_commit_used_bytes"], 18000 * 1024 * 1024)
            self.assertEqual(row["psi_some_avg10_percent"], 7.5)
            self.assertEqual(row["psi_full_total_us"], 2345)
            self.assertIsNone(row["pswpin_bytes_per_sec"])
            self.assertEqual(current_vmstat["pswpin"], 20)
            self.assertEqual(sampled_at, 10.0)

    def test_missing_system_procfs_files_stay_null(self):
        with tempfile.TemporaryDirectory(prefix="larp-procfs-partial-") as temp:
            root = Path(temp)
            process = root / "1234"
            process.mkdir()
            (process / "status").write_text("VmRSS: 512 kB\n", encoding="utf-8")
            row, _, _ = sampler.collect_sample(
                1234, root, previous_vmstat=None, previous_at=None, now=0.0, page_size=4096
            )
            self.assertEqual(row["process_rss_bytes"], 512 * 1024)
            self.assertIsNone(row["system_mem_available_bytes"])
            self.assertIsNone(row["system_swap_used_bytes"])
            self.assertIsNone(row["pswpin_bytes_per_sec"])
            self.assertIsNone(row["psi_some_avg10_percent"])
    def test_collect_sample_raises_when_target_status_is_gone(self):
        with tempfile.TemporaryDirectory(prefix="larp-procfs-gone-") as temp:
            with self.assertRaises(FileNotFoundError):
                sampler.collect_sample(
                    1234, Path(temp), previous_vmstat=None, previous_at=None,
                    now=0.0, page_size=4096,
                )

    def test_run_capture_writes_csv_and_online_summary(self):
        with tempfile.TemporaryDirectory(prefix="larp-procfs-capture-") as temp:
            root = Path(temp) / "proc"
            root.mkdir()
            self._write_proc_fixture(root)
            output = Path(temp) / "capture.csv"
            class FakeClock:
                def __init__(self):
                    self.now = 100.0

                def monotonic(self):
                    return self.now

                def sleep(self, seconds):
                    self.now += seconds

            clock = FakeClock()
            with patch.object(sampler.time, "monotonic", clock.monotonic), patch.object(
                sampler.time, "sleep", clock.sleep
            ):
                summary = sampler.run_capture(
                    1234, output, duration_sec=0.025, interval_sec=0.01,
                    smaps_interval_sec=1.0, proc_root=root,
                )
            with output.open(encoding="utf-8", newline="") as stream:
                rows = list(csv.DictReader(stream))
            self.assertGreaterEqual(len(rows), 2)
            self.assertEqual(summary["samples"], len(rows))
            self.assertEqual(summary["stop_reason"], "duration_reached")
            self.assertEqual(summary["peak_process_rss_mib"], 5.86)
            self.assertEqual(summary["peak_process_swap_mib"], 6.84)
            self.assertEqual(summary["peak_system_swap_used_mib"], 6000.0)
            self.assertEqual(summary["peak_system_commit_used_mib"], 18000.0)
            self.assertEqual(summary["min_system_mem_available_mib"], 1000.0)
            self.assertEqual(summary["min_system_commit_headroom_mib"], 6000.0)
            self.assertEqual(rows[0]["smaps_pss_bytes"], str(2048 * 1024))
            self.assertGreater(float(rows[1]["smaps_age_sec"]), 0.0)
            self.assertTrue(output.with_name("capture.summary.json").is_file())
            self.assertEqual(
                json.loads(output.with_name("capture.summary.json").read_text(encoding="utf-8")),
                summary,
            )

    def test_run_capture_preserves_header_and_summary_if_process_already_exited(self):
        with tempfile.TemporaryDirectory(prefix="larp-procfs-exited-") as temp:
            root = Path(temp) / "proc"
            root.mkdir()
            output = Path(temp) / "exited.csv"
            summary = sampler.run_capture(
                9999, output, duration_sec=0.01, interval_sec=0.01,
                smaps_interval_sec=0.01, proc_root=root,
            )
            self.assertEqual(summary["samples"], 0)
            self.assertEqual(summary["stop_reason"], "process_exited")
            with output.open(encoding="utf-8", newline="") as stream:
                self.assertEqual(next(csv.reader(stream)), list(sampler.CSV_FIELDS))
            self.assertTrue(output.with_name("exited.summary.json").is_file())

    def test_run_capture_preserves_rows_when_process_exits_during_status_read(self):
        with tempfile.TemporaryDirectory(prefix="larp-procfs-esrch-") as temp:
            root = Path(temp) / "proc"
            root.mkdir()
            process = self._write_proc_fixture(root)
            output = Path(temp) / "esrch.csv"
            original_read_text = Path.read_text
            status_reads = 0

            def read_text(path, *args, **kwargs):
                nonlocal status_reads
                if path == process / "status":
                    status_reads += 1
                    if status_reads == 2:
                        raise ProcessLookupError(errno.ESRCH, "No such process")
                return original_read_text(path, *args, **kwargs)

            class FakeClock:
                def __init__(self):
                    self.now = 100.0

                def monotonic(self):
                    return self.now

                def sleep(self, seconds):
                    self.now += seconds

            clock = FakeClock()
            with patch.object(Path, "read_text", new=read_text), patch.object(
                sampler.time, "monotonic", clock.monotonic
            ), patch.object(sampler.time, "sleep", clock.sleep):
                summary = sampler.run_capture(
                    1234, output, duration_sec=0.025, interval_sec=0.01,
                    smaps_interval_sec=1.0, proc_root=root,
                )

            with output.open(encoding="utf-8", newline="") as stream:
                rows = list(csv.DictReader(stream))
            self.assertEqual(len(rows), 1)
            self.assertEqual(summary["samples"], 1)
            self.assertEqual(summary["stop_reason"], "process_exited")
            self.assertTrue(summary["process_exited"])
            self.assertTrue(output.with_name("esrch.summary.json").is_file())


if __name__ == "__main__":
    unittest.main()
