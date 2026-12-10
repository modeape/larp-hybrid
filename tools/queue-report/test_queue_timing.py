import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

import queue_timing
from queue_timing import summarize


def histogram(n, draws, submits):
    return (f"\x1b[2m2026-01-01T12:00:00\x1b[0m framewaits: per frame over {n} frames, "
            f"draws and dispatches recorded: {draws}; ExecuteCommandLists begun: {submits}")


class QueueTests(unittest.TestCase):
    def test_weighted_tail_and_truncated_bins(self):
        tail = "1 " + "0 " * 46 + "3"
        lines = [
            histogram(2, tail, tail),
            histogram(6, "1", "1 1"),
            "2026-01-01T12:00:01 framewaits: per frame over 2 frames: its calls as ms inside: "
            "ExecuteCommandLists 11 (1); the present 3 (1)",
        ]
        result = summarize(lines, "2026", "2027")
        self.assertEqual(result["approx_pct_submits_from_ms_47"], 30)
        self.assertEqual(result["execute_ms"], 11)
        self.assertEqual(result["duration_frames"]["execute_ms"], 2)
        self.assertIsNone(result["event_wait_ms"])

    def test_empty_side_and_exclusive_end(self):
        lines = [histogram(2, "", "0.2")]
        self.assertIsNone(summarize(lines, "2026", "2027")["approx_pct_records_from_ms_47"])
        with self.assertRaises(ValueError):
            summarize(lines, "2026", "2026-01-01T12:00:00")

    def test_a_zoned_interval_is_moved_to_utc(self):
        # frame_report takes these bounds; the same ones must select the same lines here.
        lines = [histogram(2, "1", "1")]  # at 12:00:00 UTC
        for start, end in (
            ("2026-01-01T09:00:00-03:00", "2026-01-01T09:00:01-03:00"),
            ("2026-01-01T12:00:00Z", "2026-01-01T12:00:01Z"),
            ("2026-01-01T13:00:00+01:00", "2026-01-01T13:00:00.5+01:00"),
        ):
            with self.subTest(start=start, end=end):
                self.assertEqual(summarize(lines, start, end)["histogram_frames"], 2)
        with self.assertRaises(ValueError):
            summarize(lines, "2026-01-01T12:00:00-03:00", "2026-01-01T12:00:01-03:00")

    def test_powershell_round_trip_bounds_select_what_frame_report_selects(self):
        # frame_report also takes the seven fractional digits of PowerShell's ToString('o'); the log has six.
        def line(stamp, draws=1):
            return (f"\x1b[2m{stamp}\x1b[0m  INFO framewaits: per frame over 2 frames, "
                    f"draws and dispatches recorded: {draws}; ExecuteCommandLists begun: 1")
        lines = [line("2026-01-01T23:59:59.999999Z"), line("2026-01-02T00:00:00.000000Z"),
                 line("2026-01-02T00:00:00.000001Z")]
        for start, end, first in (
            ("2026-01-02T07:59:59.9999999+08:00", "2026-01-02T00:00:00.0000010Z", 1),
            ("2026-01-02T00:00:00.0000000Z", "2026-01-02T00:00:00.0000001Z", 1),
            ("2026-01-02T00:00:00.0000001Z", "2026-01-02T00:00:00.0000011Z", 2),
        ):
            with self.subTest(start=start, end=end):
                self.assertEqual(summarize(lines, start, end)["histogram_frames"], 2)
                self.assertEqual(summarize(lines[first:first + 1], start, end)["histogram_frames"], 2)
        # A zoned bound is not compared as written: three hours west, the line three hours later is the one.
        late = [line("2026-01-02T09:00:00.000000Z", 3), line("2026-01-02T12:00:00.000000Z")]
        result = summarize(late, "2026-01-02T09:00:00.0000000-03:00", "2026-01-02T09:00:01.0000000-03:00")
        self.assertEqual(result["histogram_frames"], 2)
        self.assertEqual(result["records_per_frame"], 1)
        with self.assertRaises(ValueError):
            summarize(late[:1], "2026-01-02T09:00:00.0000000-03:00", "2026-01-02T09:00:01.0000000-03:00")

    def test_changed_layout(self):
        with self.assertRaises(ValueError):
            summarize([histogram(2, "1 " * 49, "0")], "2026", "2027")

    def test_cli_reads_a_log_whatever_its_byte_order_mark(self):
        # The launchers log through Windows PowerShell's Tee-Object, which writes UTF-16 LE with a mark.
        tail = "1 " + "0 " * 46 + "3"
        text = histogram(2, tail, tail) + "\r\n"
        logs = {
            "utf-8": text.encode("utf-8"),
            "utf-8 with a mark": b"\xef\xbb\xbf" + text.encode("utf-8"),
            "utf-16 le": b"\xff\xfe" + text.encode("utf-16-le"),
            "utf-16 be": b"\xfe\xff" + text.encode("utf-16-be"),
        }
        for name, data in logs.items():
            with self.subTest(log=name), tempfile.TemporaryDirectory() as folder:
                log = Path(folder) / "run.log"
                log.write_bytes(data)
                result = subprocess.run(
                    [sys.executable, queue_timing.__file__, log, "2026-01-01T00:00:00", "2026-01-02T00:00:00"],
                    capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                summary = json.loads(result.stdout)
                self.assertEqual(summary["histogram_frames"], 2)
                self.assertEqual(summary["approx_pct_submits_from_ms_47"], 75)

    def test_a_bound_that_is_not_a_utc_time_is_refused(self):
        # Compared as text these select the wrong lines and still print a count; frame_report refuses them.
        for text in ("09:00:00Z", "2026-01-01 09:00", "2026-1-1", "yesterday"):
            with self.subTest(text=text):
                with self.assertRaises(ValueError):
                    summarize([histogram(2, "1", "1")], text, "2026-01-02")

    def test_a_prefix_of_a_utc_time_is_still_compared_as_written(self):
        lines = [histogram(2, "1", "1")]  # at 12:00:00
        for prefix in ("2026", "2026-01", "2026-01-01", "2026-01-01T12", "2026-01-01T12:00:00"):
            with self.subTest(prefix=prefix):
                self.assertEqual(summarize(lines, prefix, "2026-01-02")["histogram_frames"], 2)

    def test_cli_names_a_bound_it_cannot_compare(self):
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder) / "run.log"
            log.write_text(histogram(2, "1", "1") + "\n", encoding="utf-8")
            result = subprocess.run(
                [sys.executable, queue_timing.__file__, log, "09:00:00Z", "2027"],
                capture_output=True, text=True,
            )
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("not a UTC time or a prefix of one", result.stderr)
        self.assertEqual(result.stdout, "")


if __name__ == "__main__":
    unittest.main()
