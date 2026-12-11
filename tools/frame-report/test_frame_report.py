import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import frame_report


class FrameTests(unittest.TestCase):
    def test_weight_time_by_frames_and_keep_missing_zones_unknown(self):
        lines = [
            "2026-01-01T00:00:00Z times between presents over 10 frames: median 90, 95th percentile 120, longest 150",
            "10 fps, 100 ms/frame, 10 draws/frame; dropped per frame: 0",
            "card's time by what ran, per frame over 10 frames: graphics queue 23 ms",
            "2026-01-01T00:00:01Z times between presents over 30 frames: median 48, 95th percentile 60, longest 80",
            "20 fps, 50 ms/frame, 12 draws/frame; dropped per frame: 0",
            "card's time by what ran, per frame over 29 frames: graphics queue 40 ms",
            "2026-01-01T00:00:02Z times between presents over 2 frames: median 1, 95th percentile 2, longest 2",
        ]
        result = frame_report.summarize(list(frame_report.windows(lines)))
        self.assertEqual(result["frames"], 40)
        self.assertEqual(result["fps"], 16)
        self.assertEqual(result["median_window_p95"], 90)
        self.assertEqual(result["worst"], 150)
        self.assertEqual(result["gpu"], 23)
        self.assertEqual(result["coverage"]["gpu"], 1)
        self.assertIsNone(result["bvh"])
        self.assertEqual(result["dropped"], 0)

    def test_present_rate_uses_interval_totals_and_tracks_legacy_coverage(self):
        header = "2026-01-01T00:00:01Z times between presents over {} frames: "
        stats = "median 50, 95th percentile 75, longest 100"
        host = "100 fps, 10 ms/frame, 8 draws/frame; dropped per frame: 0"
        lines = []
        for count, suffix in [(50, "; total interval 5000000 us"),
                              (150, "; total interval 5000000 us"), (400, "")]:
            lines.extend([header.format(count) + stats + suffix, host])
        rows = list(frame_report.windows(lines))
        result = frame_report.summarize(rows)
        self.assertEqual(result["present_fps"], 20)
        self.assertEqual(result["present_frames"], 200)
        self.assertEqual(result["fps"], 100)
        self.assertEqual(result["frames"], 600)
        legacy = frame_report.summarize(rows[-1:])
        self.assertIsNone(legacy["present_fps"])
        self.assertEqual(legacy["present_frames"], 0)
        zero = dict(rows[0], present_us=0)
        unusable = frame_report.summarize([zero])
        self.assertIsNone(unusable["present_fps"])
        self.assertEqual(unusable["present_frames"], 0)

        mixed = frame_report.summarize([zero, *rows])
        self.assertEqual(mixed["present_fps"], 20)
        self.assertEqual(mixed["present_frames"], 200)
        self.assertEqual(mixed["frames"], 650)

    def test_present_rate_keeps_precision_lost_in_the_logged_window_average(self):
        lines = [
            "2026-01-01T00:00:01Z times between presents over 60 frames: "
            "median 16.7, 95th percentile 16.7, longest 16.7; "
            "change from one to the next: median 0.0 ms, 95th percentile 0.0, largest 0.0; "
            "total interval 1000000 us",
            "60 fps, 16.7 ms/frame, 8 draws/frame; dropped per frame: 0",
        ]
        result = frame_report.summarize(list(frame_report.windows(lines)))
        self.assertEqual(result["fps"], 59.88)
        self.assertEqual(result["present_fps"], 60.0)
        self.assertEqual(result["present_frames"], 60)

    def test_color_missing_and_mismatched_windows(self):
        header = "times between presents over 3 frames: median 22, 95th percentile 23, longest 24"
        lines = [
            "\x1b[2m2026-01-01T00:00:01Z\x1b[0m " + header,
            "40 fps, 25 ms/frame, 100 draws/frame; dropped per frame: 1",
            "card's time by what ran, per frame over 2 frames: graphics queue 21 ms",
            "2026-01-01T00:00:02Z " + header,
            "2026-01-01T00:00:03Z times between presents over 0 frames:",
        ]
        rows = list(frame_report.windows(lines))
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["utc"], "2026-01-01T00:00:01Z")
        self.assertIsNone(frame_report.summarize(rows)["gpu"])
        with self.assertRaises(ValueError):
            frame_report.summarize([])

    def test_interval_changes_are_separate_from_interval_percentiles(self):
        marker = ("2026-01-01T00:00:00Z times between presents over 60 frames: "
                  "median 20, 95th percentile 30, longest 30")
        change = "; change from one to the next: median 0 ms, 95th percentile {}, largest 20"
        fps = "50 fps, 20 ms/frame, 8 draws/frame; dropped per frame: 0"
        rows = list(frame_report.windows([
            marker + change.format(0), fps, marker + change.format(20), fps, marker, fps,
        ]))
        self.assertEqual([r["p95"] for r in rows], [30, 30, 30])
        self.assertEqual([r["interval_change_p95_ms"] for r in rows], [0, 20, None])
        result = frame_report.summarize(rows)
        self.assertEqual(result["median_window_interval_change_p95_ms"], 10)
        self.assertEqual(result["coverage"]["interval_change_p95_ms"], 2)
        self.assertIsNone(frame_report.summarize(rows[-1:])["median_window_interval_change_p95_ms"])
        incomplete = marker.replace("95th percentile 30, ", "") + change.format(20)
        self.assertEqual(list(frame_report.windows([incomplete, fps])), [])

    def test_w6_wrapped_window_marker_is_rejoined(self):
        # Tee-Object wraps a logical line at the console width; the same preprocessing must also cover the
        # fps, card-time and card-memory lines that follow a marker (all are one logical line each).
        import textwrap

        marker = ("2026-01-01T00:00:00Z times between presents over 60 frames: "
                  "median 20, 95th percentile 30, longest 30"
                  "; change from one to the next: median 0 ms, 95th percentile 2, largest 20")
        fps = "50 fps, 20 ms/frame, 8 draws/frame; dropped per frame: 0"
        card = "card's time by what ran, per frame over 60 frames: graphics queue 23 ms"
        memory = ("card memory, the system's count: the card's own in use 4096 MB of a budget of 8192 MB, "
                  "the PC's shared with the card in use 512 MB of 16384 MB")

        def hard(line, width):
            return [line[i:i + width] for i in range(0, len(line), width)]

        def words(line, width):
            return textwrap.wrap(line, width=width, break_long_words=True, break_on_hyphens=False)

        for width in (120, 80):
            for wrap in (hard, words):
                with self.subTest(width=width, wrap=wrap.__name__):
                    rows = list(frame_report.windows(wrap(marker, width) + [fps]))
                    self.assertEqual(len(rows), 1)
                    self.assertEqual(rows[0]["interval_change_p95_ms"], 2.0)
                    self.assertEqual(rows[0]["p95"], 30)
        rows = list(frame_report.windows(hard(marker, 80) + [fps] + hard(card, 80) + hard(memory, 80)))
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["interval_change_p95_ms"], 2.0)
        self.assertEqual(rows[0]["gpu"], 23)
        self.assertEqual(rows[0]["vram_used_mb"], 4096)
        self.assertEqual(rows[0]["vram_budget_mb"], 8192)
        self.assertEqual(rows[0]["shared_used_mb"], 512)
        self.assertEqual(rows[0]["shared_budget_mb"], 16384)

    def test_offsets_midnight_fraction_and_exclusive_end(self):
        lines = []
        for stamp in [
            "2025-12-31T23:59:59.999999Z",
            "2025-12-31T21:00:00-03:00",
            "2026-01-01T05:30:00.249999+05:30",
            "2026-01-01T00:00:00.250Z",
        ]:
            lines.extend([
                stamp + " times between presents over 2 frames: median 1, 95th percentile 2, longest 2",
                "20 fps, 50 ms/frame, 12 draws/frame; dropped per frame: 0",
            ])
        start = frame_report.timestamp("2026-01-01T01:00:00+01:00")
        end = frame_report.timestamp("2025-12-31T21:00:00.25-03:00")
        rows = list(frame_report.windows(lines, start, end))
        self.assertEqual([r["utc"] for r in rows], [
            "2026-01-01T00:00:00Z", "2026-01-01T00:00:00.249999Z",
        ])
        self.assertEqual(frame_report.summarize(rows)["end"], rows[-1]["utc"])

    def test_reject_bad_log_timestamp(self):
        for stamp in ["2026-01-01T00:00:00", "bad", "2026-01-01T00:00:00+03:60"]:
            line = stamp + " times between presents over 2 frames: median 1, 95th percentile 2, longest 2"
            with self.subTest(stamp=stamp), self.assertRaisesRegex(ValueError, "line 1"):
                list(frame_report.windows([line]))

    def test_cli_selects_windows_between_powershell_ticks(self):
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder) / "run.log"
            lines = []
            for stamp in ["2026-01-01T23:59:59.999999Z", "2026-01-02T00:00:00Z", "2026-01-02T00:00:00.000001Z"]:
                lines.extend([
                    stamp + " times between presents over 2 frames: median 1, 95th percentile 2, longest 2",
                    "20 fps, 50 ms/frame, 12 draws/frame; dropped per frame: 0",
                ])
            log.write_text("\n".join(lines), encoding="utf-8")
            args = [sys.executable, frame_report.__file__, log]
            for index, (start, end, expected) in enumerate([
                ("2026-01-02T07:59:59.9999999+08:00", "2026-01-02T00:00:00.0000010Z", "2026-01-02T00:00:00Z"),
                ("2026-01-02T00:00:00.0000000Z", "2026-01-02T00:00:00.0000001Z", "2026-01-02T00:00:00Z"),
                ("2026-01-02T00:00:00.0000001Z", "2026-01-02T00:00:00.0000011Z", "2026-01-02T00:00:00.000001Z"),
            ]):
                with self.subTest(start=start, end=end):
                    result = subprocess.run([*args, start, end, Path(folder) / str(index)],
                                            capture_output=True, text=True)
                    self.assertEqual(result.returncode, 0, result.stderr)
                    summary = json.loads(result.stdout)
                    self.assertEqual(summary["frames"], 2)
                    self.assertEqual(summary["start"], expected)

    def test_cli_preserves_dotted_output_stems(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            log = root / "run.log"
            log.write_text(
                "2026-01-01T00:00:01Z times between presents over 2 frames: "
                "median 10, 95th percentile 12, longest 15\n"
                "100 fps, 10 ms/frame, 8 draws/frame; dropped per frame: 0\n",
                encoding="utf-8",
            )
            args = [sys.executable, frame_report.__file__, log,
                    "2026-01-01T00:00:00Z", "2026-01-01T00:01:00Z"]
            for stem in ("build-1.2.1", "build-1.2.2"):
                subprocess.run([*args, root / stem], check=True, capture_output=True)
                for ext in (".csv", ".json"):
                    self.assertTrue((root / (stem + ext)).is_file())
            repeat = subprocess.run([*args, root / stem], capture_output=True, text=True)
            self.assertEqual(repeat.returncode, 2)
            self.assertIn("Choose a new output name", repeat.stderr)

    def test_cli_rejects_invalid_intervals_before_writing(self):
        start = "2026-01-01T00:00:00Z"
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder) / "run.log"
            log.write_text("", encoding="utf-8")
            for end, message in [
                ("2026-01-01T01:00:00", "timestamp"),
                ("2026-02-30T01:00:00Z", "timestamp"),
                ("2026-01-01T01:00:00+01:00", "earlier"),
                ("2026-01-01T01:00:00+02:00", "earlier"),
            ]:
                with self.subTest(end=end):
                    result = subprocess.run(
                        [sys.executable, frame_report.__file__, log, start, end, Path(folder) / "out"],
                        capture_output=True, text=True,
                    )
                    self.assertEqual(result.returncode, 2)
                    self.assertIn(message, result.stderr)
            self.assertEqual(list(Path(folder).iterdir()), [log])

    def test_card_memory_is_recorded_and_peak_usage_is_reported(self):
        lines = [
            "2026-01-01T00:00:00Z times between presents over 60 frames: median 16, 95th percentile 20, longest 24",
            "60 fps, 16.7 ms/frame, 4000 draws/frame; dropped per frame: 0",
            "card memory, the system's count: the card's own in use 4096 MB of a budget of 8192 MB, the PC's shared with the card in use 512 MB of 16384 MB",
            "2026-01-01T00:00:02Z times between presents over 60 frames: median 17, 95th percentile 21, longest 25",
            "59 fps, 16.9 ms/frame, 4100 draws/frame; dropped per frame: 0",
            "card memory, the system's count: the card's own in use 7168 MB of a budget of 8192 MB, the PC's shared with the card in use 1024 MB of 16384 MB",
            "2026-01-01T00:00:04Z times between presents over 60 frames: median 18, 95th percentile 22, longest 26",
            "58 fps, 17.2 ms/frame, 4200 draws/frame; dropped per frame: 0",
        ]
        rows = list(frame_report.windows(lines))
        self.assertEqual(len(rows), 3)
        self.assertEqual(rows[0]["vram_used_mb"], 4096)
        self.assertEqual(rows[1]["shared_used_mb"], 1024)
        self.assertNotIn("vram_used_mb", rows[2])

        result = frame_report.summarize(rows)
        self.assertEqual(result["peak_vram_used_mb"], 7168)
        self.assertEqual(result["peak_vram_budget_percent"], 87.5)
        self.assertEqual(result["peak_shared_used_mb"], 1024)
        self.assertEqual(result["peak_shared_budget_percent"], 6.25)
        self.assertEqual(result["coverage"]["vram_used_mb"], 2)
        self.assertEqual(result["coverage"]["shared_used_mb"], 2)

    def test_fps_without_marker_cannot_supply_memory_to_previous_window(self):
        marker = " times between presents over 60 frames: median 16, 95th percentile 20, longest 24"
        fps = "60 fps, 16.7 ms/frame, 4000 draws/frame; dropped per frame: 0"
        memory = ("card memory, the system's count: the card's own in use {} MB of a budget of 8192 MB, "
                  "the PC's shared with the card in use 512 MB of 16384 MB")
        end = frame_report.timestamp("2026-01-01T00:00:05Z")
        for original in (4096, None):
            with self.subTest(original=original):
                lines = ["2026-01-01T00:00:00Z" + marker, fps]
                if original is not None:
                    lines.append(memory.format(original))
                lines.extend([
                    "2026-01-01T00:00:06Z " + fps,
                    "2026-01-01T00:00:06Z " + memory.format(7168),
                    "2026-01-01T00:00:08Z" + marker, fps, memory.format(2048),
                ])
                result = frame_report.summarize(list(frame_report.windows(lines, end=end)))
                self.assertEqual(result["peak_vram_used_mb"], original)
                self.assertEqual(result["coverage"]["vram_used_mb"], int(original is not None))
                rows = list(frame_report.windows(lines))
                self.assertEqual([r.get("vram_used_mb") for r in rows], [original, 2048])

    def test_cli_reads_a_log_whatever_its_byte_order_mark(self):
        # The launchers log through Windows PowerShell's Tee-Object, which writes UTF-16 LE with a mark.
        text = (
            "2026-01-01T00:00:00Z times between presents over 10 frames: median 90, 95th percentile 120, longest 150\n"
            "10 fps, 100 ms/frame, 10 draws/frame; dropped per frame: 0\n"
            "card memory, the system's count: the card's own in use 4096 MB of a budget of 8192 MB,"
            " the PC's shared with the card in use 512 MB of 16384 MB\n"
        )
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
                    [sys.executable, frame_report.__file__, log, "2026-01-01T00:00:00Z", "2026-01-01T00:01:00Z",
                     Path(folder) / "out"],
                    capture_output=True, text=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                summary = json.loads(result.stdout)
                self.assertEqual(summary["frames"], 10)
                self.assertEqual(summary["peak_vram_used_mb"], 4096)
                self.assertEqual(summary["peak_vram_budget_percent"], 50.0)
                self.assertEqual(summary["peak_shared_used_mb"], 512)


if __name__ == "__main__":
    unittest.main()
