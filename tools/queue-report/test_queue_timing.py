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


def plain_histogram(stamp, draws="1", submits="1"):
    return (f"{stamp}  INFO framewaits: per frame over 2 frames, "
            f"draws and dispatches recorded: {draws}; ExecuteCommandLists begun: {submits}")


# A report as Windows PowerShell 5.1 wrote it through `2>&1 | Tee-Object`, ANSI codes included: a Python
# stand-in for larp.exe printed it, the console was 120 columns wide, and the block's command line is replaced.
WRAPPED_REPORT = [
    "\x1b[2m2026-01-01T12:00:00\x1b[0m  INFO framewaits: the title's frame by the millisecond after its present ",
    '(LARP_CARD_TIMES), per frame over 2 frames, from the first millisecond on (the 48th has all that came later): draws ',
    'and dispatches recorded: 1 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 ',
    '3; ExecuteCommandLists begun: 0.5 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 ',
    '0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.0 0.1',
]
DECORATED_FIRST = "python.exe : 2026-01-01T11:59:59  INFO larp: build dev, console series-x"
ERROR_BLOCK = [
    'At line:1 char:118',
    "+ ... LARP_ROOT 'bin\\larp.exe') run $env:LARP_GAME_EXE --console series-x --execute 2>&1 ...",
    '+                 ~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~',
    '    + CategoryInfo          : NotSpecified: (2026-01-01T11:5...onsole series-x:String) [], RemoteException',
    '    + FullyQualifiedErrorId : NativeCommandError',
    ' ',
]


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

    def test_wrapped_report_is_rejoined(self):
        result = summarize(WRAPPED_REPORT, "2026-01-01T00:00:00", "2026-01-02T00:00:00")
        self.assertEqual(result["histogram_frames"], 2)
        self.assertEqual(result["approx_pct_records_from_ms_47"], 75)
        self.assertEqual(result["approx_pct_submits_from_ms_47"], 16.7)

    def test_w1_wrapped_report_at_narrow_widths_and_after_a_resize(self):
        # Tee-Object breaks at the console's width, which need not be 80+: at 40/60/78 columns, and after a resize
        # from 120 to 50 mid-report, no piece reaches 79 characters, yet the pieces are busy numbers, not new lines.
        whole = WRAPPED_REPORT[0].replace("\x1b[2m", "").replace("\x1b[0m", "") + "".join(WRAPPED_REPORT[1:])

        def wrapped(width):
            return [whole[at:at + width] for at in range(0, len(whole), width)]

        resized, at = [], 0
        for width in [120] + [50] * (len(whole) // 50 + 1):
            if at >= len(whole):
                break
            resized.append(whole[at:at + width])
            at += width
        for name, lines in (("26", wrapped(26)), ("40", wrapped(40)), ("60", wrapped(60)), ("78", wrapped(78)),
                            ("resize", resized)):
            with self.subTest(width=name):
                result = summarize(lines, "2026-01-01T00:00:00", "2026-01-02T00:00:00")
                self.assertEqual(result["histogram_frames"], 2)
                self.assertEqual(result["submits_per_frame"], 0.6)
                self.assertEqual(result["approx_pct_records_from_ms_47"], 75)
                self.assertEqual(result["approx_pct_submits_from_ms_47"], 16.7)

    def test_w2_decorated_histogram_alone_is_counted(self):
        for exe in ("larp.exe", "python.exe"):
            with self.subTest(exe=exe):
                lines = [f"{exe} : " + plain_histogram("2026-01-01T12:00:00")]
                self.assertEqual(summarize(lines, "2026-01-01T00:00:00", "2026-01-02T00:00:00")["histogram_frames"], 2)

    def test_w2_decorated_out_of_range_histogram_after_a_long_line_is_excluded(self):
        # Glued to the long line before it, a decorated report was judged by that line's time and counted here.
        lines = [
            plain_histogram("2026-01-01T12:00:00"),
            "2026-01-01T12:00:01  INFO larp: " + "x" * 60,
            "larp.exe : " + plain_histogram("2026-01-01T13:00:00", draws="9", submits="9"),
        ]
        result = summarize(lines, "2026-01-01T12:00:00", "2026-01-01T13:00:00")
        self.assertEqual(result["histogram_frames"], 2)
        self.assertEqual(result["records_per_frame"], 1)

    def test_w2_decorated_durations_are_counted(self):
        lines = [
            plain_histogram("2026-01-01T12:00:00"),
            "python.exe : 2026-01-01T12:00:01  INFO framewaits: per frame over 2 frames: "
            "its calls as ms inside: ExecuteCommandLists 11 (1); the present 3 (1)",
        ]
        result = summarize(lines, "2026", "2027")
        self.assertEqual(result["duration_frames"]["execute_ms"], 2)
        self.assertEqual(result["execute_ms"], 11)

    def test_w7_seven_digit_unzoned_bounds_compare_by_instant(self):
        stamp = plain_histogram("2026-01-01T12:00:00.123456Z")
        second = "2026-01-01T12:00:00"
        # A tick past the stamp's microsecond: excluded as a start, included under the same bound as an end.
        with self.assertRaises(ValueError):
            summarize([stamp], second + ".1234567", "2026-01-01T13:00:00")
        self.assertEqual(
            summarize([stamp], second, second + ".1234567")["histogram_frames"], 2)
        # A seventh digit of zero is the stamp's own microsecond: inclusive there, exclusive under it as an end.
        self.assertEqual(
            summarize([stamp], second + ".1234560", "2026-01-01T13:00:00")["histogram_frames"], 2)
        with self.assertRaises(ValueError):
            summarize([stamp], second, second + ".1234560")
        # Against a stamp with no fraction: a zero fraction is its second, a tick past it is after it.
        plain = plain_histogram(second)
        self.assertEqual(summarize([plain], second + ".0000000", "2026-01-01T13:00:00")["histogram_frames"], 2)
        with self.assertRaises(ValueError):
            summarize([plain], "2026-01-01T11:00:00", second + ".0000000")
        with self.assertRaises(ValueError):
            summarize([plain], second + ".0000001", "2026-01-01T13:00:00")
        self.assertEqual(
            summarize([plain], "2026-01-01T11:00:00", second + ".0000001")["histogram_frames"], 2)

    def test_c1_empty_executes_without_a_trailing_space(self):
        line = ("2026-01-01T12:00:00  INFO framewaits: per frame over 2 frames, "
                "draws and dispatches recorded: 1; ExecuteCommandLists begun:")
        result = summarize([line], "2026", "2027")
        self.assertEqual(result["histogram_frames"], 2)
        self.assertEqual(result["records_per_frame"], 1)
        self.assertEqual(result["submits_per_frame"], 0)
        self.assertIsNone(result["approx_pct_submits_from_ms_47"])

    def test_c2_bins_reject_spellings_the_producer_never_writes(self):
        for word in ("nan", "inf", "-inf", "1e5", "1_0"):
            with self.subTest(word=word):
                with self.assertRaises(ValueError) as raised:
                    queue_timing.bins(f"1 {word}")
                self.assertEqual(str(raised.exception), "Unexpected histogram layout")

    def test_c2_cut_prefix_that_is_not_a_producer_number_is_a_named_layout_error(self):
        # The break fell after "1e" of a word glued on from the next line; float() alone leaked its own message.
        with self.assertRaises(ValueError) as raised:
            queue_timing.bins("1 1ethread", cuts=[4])
        self.assertEqual(str(raised.exception), "Unexpected histogram layout")
        self.assertEqual(queue_timing.bins("0.1thread", cuts=[3]), (0.1, 0))
        # Breaks inside the number ("0" | ".1") and inside the next line's word ("thread" split in two) bracket
        # the break where the number ends: the last prefix that is a producer number is the number.
        self.assertEqual(queue_timing.bins("0.1thread", cuts=[1, 3]), (0.1, 0))
        self.assertEqual(queue_timing.bins("0.1threadx", cuts=[3, 6]), (0.1, 0))

    def test_c3_malformed_duration_number_is_a_named_layout_error(self):
        # Named, not silently skipped: the durations in this line are not the producer's layout.
        lines = [
            plain_histogram("2026-01-01T12:00:00"),
            "2026-01-01T12:00:01 framewaits: per frame over 2 frames: its calls as ms inside: "
            "ExecuteCommandLists 1.2.3 (1)",
        ]
        with self.assertRaises(ValueError) as raised:
            summarize(lines, "2026", "2027")
        self.assertEqual(str(raised.exception), "Unexpected histogram layout")

    def test_cli_reads_a_wrapped_utf16_log(self):
        text = "\r\n".join([DECORATED_FIRST] + ERROR_BLOCK + WRAPPED_REPORT) + "\r\n"
        with tempfile.TemporaryDirectory() as folder:
            log = Path(folder) / "run.log"
            log.write_bytes(b"\xff\xfe" + text.encode("utf-16-le"))
            result = subprocess.run(
                [sys.executable, queue_timing.__file__, log, "2026-01-01T00:00:00", "2026-01-02T00:00:00"],
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            summary = json.loads(result.stdout)
            self.assertEqual(summary["histogram_frames"], 2)
            self.assertEqual(summary["approx_pct_records_from_ms_47"], 75)
            self.assertEqual(summary["approx_pct_submits_from_ms_47"], 16.7)

    def test_short_line_is_not_joined(self):
        lines = [
            "2026-01-01T12:00:00  INFO larp: build",
            "framewaits: per frame over 2 frames, draws and dispatches recorded: 1",
        ]
        self.assertEqual(list(queue_timing.unwrap(lines)), lines)

    def test_complete_report_followed_by_a_backtrace_line(self):
        tail = "1 " + "0 " * 46 + "3"
        lines = [histogram(2, tail, tail), '  File "run.py", line 1, in <module>']
        result = summarize(lines, "2026", "2027")
        self.assertEqual(result["histogram_frames"], 2)
        self.assertEqual(result["approx_pct_submits_from_ms_47"], 75)

    def test_a_line_glued_to_the_last_bin_ends_the_report(self):
        # A panic message follows the report at once: its first word lands on the last bin, with no space.
        result = summarize(WRAPPED_REPORT + ["thread 'main' panicked at src/main.rs:1:1:"], "2026", "2027")
        self.assertEqual(result["submits_per_frame"], 0.6)
        self.assertEqual(result["approx_pct_submits_from_ms_47"], 16.7)

    def test_a_number_split_by_the_break_still_sums(self):
        # The break falls inside the first execute bin: "0." ends one line and "5" starts the next.
        whole = "".join(WRAPPED_REPORT[1:])
        at = whole.index("begun: 0.") + len("begun: 0.")
        pieces = [WRAPPED_REPORT[0], whole[:at], whole[at:]]
        self.assertGreaterEqual(len(pieces[1]), 79)
        result = summarize(pieces, "2026", "2027")
        self.assertEqual(result["submits_per_frame"], 0.6)

    def test_a_word_inside_the_last_physical_line_is_still_an_error(self):
        # The word follows a number in the joined line, not the break itself, so it cannot end the report.
        lines = [*WRAPPED_REPORT[:-1], "0.0 x " + WRAPPED_REPORT[-1]]
        with self.assertRaises(ValueError):
            summarize(lines, "2026", "2027")

    def test_a_word_inside_a_histogram_is_still_an_error(self):
        with self.assertRaises(ValueError):
            summarize([histogram(2, "1 2 x", "0")], "2026", "2027")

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

    def test_an_invalid_prefix_bound_is_refused(self):
        for text in ("2026-13", "2026-02-30"):
            with self.subTest(text=text):
                with self.assertRaises(ValueError) as raised:
                    summarize([histogram(2, "1", "1")], text, "2027")
                self.assertIn("not a UTC time or a prefix of one", str(raised.exception))

    def test_cli_names_a_missing_log_file_without_a_traceback(self):
        with tempfile.TemporaryDirectory() as folder:
            result = subprocess.run(
                [sys.executable, queue_timing.__file__, str(Path(folder) / "missing.log"), "2026", "2027"],
                capture_output=True, text=True,
            )
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("missing.log", result.stderr)
        self.assertNotIn("Traceback", result.stderr)
        self.assertEqual(result.stdout, "")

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



    def test_each_play_launcher_hands_tee_one_plain_line_per_write(self):
        # PowerShell 5.1 turns a native program's redirected stderr into error records, and Tee-Object writes
        # their formatted text: an "At line" block, a prefix, and every line broken at the console's width.
        # A pipeline through ForEach-Object hands Tee strings instead, one whole line per write, which is what
        # a "framewaits:" report needs to be parsed. Read rather than run: the launchers are shell text.
        launchers = Path(__file__).resolve().parents[2] / "docs" / "launchers"
        tee = [line for launcher in launchers.glob("*-Play-*.bat")
               for line in launcher.read_text(encoding="utf-8").splitlines() if "Tee-Object" in line]
        self.assertEqual(len(tee), 8)  # Six regular launches and both Safe Mode attempts.
        for line in tee:
            self.assertIn("2>&1 | ForEach-Object { $_.ToString() } | Tee-Object", line)

if __name__ == "__main__":
    unittest.main()
