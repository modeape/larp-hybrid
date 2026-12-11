"""Tests for tools/measure/analyze.py — synthetic runs only.

No GPU, no PresentMon binary, no game: summaries, CSVs and logs are fabricated
in temp dirs, and the host lookup is patched (see support.py).
"""

from __future__ import annotations

import hashlib
import json
import os
import tempfile
import time
import unittest
from unittest import mock
from pathlib import Path

import support
from support import analyze


def text_of(path: Path, encoding: str) -> str:
    """The text of a file written with a two-byte byte order mark, without the mark."""
    return path.read_bytes()[2:].decode(encoding)


class AnalyzeTests(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory(prefix="larp-analyze-test-")
        self.addCleanup(self._tmp.cleanup)
        self.dir = Path(self._tmp.name)

    def run_case(self, args=(), **write_kwargs):
        paths = support.write_run(self.dir, **write_kwargs)
        code, report, md = support.run_analyze(paths, args)
        self.assertIsNotNone(report, "analyze.py did not write a report.json")
        support.assert_valid_report(self, report)
        return code, report, md, paths

    # -- pass ---------------------------------------------------------------

    def test_pass_full_run(self):
        code, report, md, paths = self.run_case(
            args=["--scene-id", "town", "--measure-sec", "300", "--presentmon-exit", "0"],
        )
        self.assertEqual(code, 0)
        self.assertEqual(report["status"], "pass")
        self.assertEqual(report["scene_id"], "town")
        self.assertEqual(report["console"], "series-s")
        self.assertEqual(report["capture"]["seconds"], 300.0)
        self.assertTrue(report["capture"]["valid"])
        self.assertEqual(report["flags"], [])
        self.assertIn("**pass**", md)
        for key, path in (("summary_sha256", paths["summary"]), ("csv_sha256", paths["csv"]), ("log_sha256", paths["log"])):
            self.assertEqual(report["source"][key], hashlib.sha256(path.read_bytes()).hexdigest())
        self.assertNotIn(b"\r\n", paths["report"].read_bytes())

    def test_utf16_files_with_a_byte_order_mark_are_read(self):
        # Windows PowerShell's `>` and Out-File write UTF-16 with a byte order mark.
        for encoding, mark in (("utf-16-le", b"\xff\xfe"), ("utf-16-be", b"\xfe\xff")):
            with self.subTest(encoding=encoding):
                paths = support.write_run(self.dir, tag=encoding)
                for key in ("summary", "csv", "log"):
                    text = paths[key].read_text(encoding="utf-8")
                    paths[key].write_bytes(mark + text.encode(encoding))
                self.assertEqual(analyze.read_text(paths["summary"]), text_of(paths["summary"], encoding))
                code, report, _ = support.run_analyze(paths)
                self.assertEqual(code, 0)
                self.assertEqual(report["status"], "pass")
                self.assertEqual(report["flags"], [])

    def test_na_first_row_is_not_an_error(self):
        # PresentMon writes NA for the first MsBetweenPresents; a real capture
        # must still pass.
        error, intervals, times = analyze.parse_csv_text(support.make_csv([16.7] * 10))
        self.assertIsNone(error)
        self.assertEqual(len(intervals), 10)
        self.assertEqual(len(times), 11)

    def test_metrics_computed_from_csv_when_summary_lacks_them(self):
        summary = support.make_summary(measure_sec=2, seconds=2.2533)
        for key in ("fps", "median_ms", "p95_ms", "p99_ms", "max_ms",
                    "frames_over_250ms", "frames_over_500ms", "frames_over_1000ms"):
            del summary[key]
        csv_text = support.make_csv([16.7] * 99 + [600.0])
        code, report, _, _ = self.run_case(summary=summary, csv_text=csv_text)
        self.assertEqual(code, 0)
        metrics = report["metrics"]
        self.assertEqual(metrics["median_ms"], 16.7)
        self.assertEqual(metrics["max_ms"], 600.0)
        self.assertEqual(metrics["frames_over_250ms"], 1)
        self.assertEqual(metrics["frames_over_500ms"], 1)
        self.assertEqual(metrics["frames_over_1000ms"], 0)
        # 100 intervals span 2.2533 seconds, including the 600 ms hitch.
        self.assertEqual(metrics["fps"], 44.38)
        self.assertIsNotNone(metrics["p95_ms"])
        self.assertIsNotNone(metrics["p99_ms"])

    def test_seconds_fall_back_to_csv_span(self):
        summary = support.make_summary()
        del summary["seconds"]
        code, report, _, _ = self.run_case(summary=summary, args=["--measure-sec", "300"])
        self.assertEqual(code, 0)
        self.assertAlmostEqual(report["capture"]["seconds"], 300.0, places=3)

    def test_zero_summary_duration_uses_csv_span(self):
        # The old Measure-Scene.ps1 can write seconds=0 on PresentMon 2.x even
        # when the capture is complete. The CSV is the authoritative evidence.
        summary = support.make_summary(seconds=0)
        code, report, _, _ = self.run_case(summary=summary, args=["--measure-sec", "300"])
        self.assertEqual(code, 0)
        self.assertAlmostEqual(report["capture"]["seconds"], 300.0, places=3)
        self.assertIn("summary_duration_replaced", report["flags"])

    def test_summary_measure_sec_used_when_flag_absent(self):
        summary = support.make_summary(measure_sec=300)
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 0)
        self.assertEqual(report["measure_sec"], 300)

    def test_summary_measure_sec_gates_when_flag_absent(self):
        summary = support.make_summary(measure_sec=600)
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 2)
        self.assertIn("incomplete_timing", report["flags"])

    def test_summary_presentmon_version_used(self):
        summary = support.make_summary(presentmon_version="2.6.1")
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 0)
        self.assertEqual(report["identity"]["presentmon_version"], "2.6.1")

    def test_summary_presentmon_exit_used(self):
        summary = support.make_summary(presentmon_exit=0)
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 0)
        self.assertEqual(report["capture"]["presentmon_exit"], 0)

    def test_v2_cpustarttime_axis(self):
        # PresentMon 2.x default CSV: CPUStartTime in ms, no TimeInMs.
        csv_text = support.make_csv([500.0] * 600, header=support.CSV_HEADER_V2)
        error, intervals, times = analyze.parse_csv_text(csv_text)
        self.assertIsNone(error)
        self.assertEqual(len(intervals), 600)
        self.assertAlmostEqual(times[-1] - times[0], 300.0, places=6)
        summary = support.make_summary()
        del summary["seconds"]
        code, report, _, _ = self.run_case(summary=summary, csv_text=csv_text, args=["--measure-sec", "300"])
        self.assertEqual(code, 0)
        self.assertAlmostEqual(report["capture"]["seconds"], 300.0, places=3)

    def test_v2_cpustarttimeinms_axis(self):
        # The real PresentMon 2.6.1 header uses CPUStartTimeInMs (and TimeInMs).
        csv_text = support.make_csv([500.0] * 600, header=support.CSV_HEADER_V2_MS)
        error, intervals, times = analyze.parse_csv_text(csv_text)
        self.assertIsNone(error)
        self.assertAlmostEqual(times[-1] - times[0], 300.0, places=6)

    def test_v1_timeinseconds_axis(self):
        # --v1_metrics CSV: TimeInSeconds.
        csv_text = support.make_csv([500.0] * 600, header=support.CSV_HEADER_V1, time_unit="s")
        error, intervals, times = analyze.parse_csv_text(csv_text)
        self.assertIsNone(error)
        self.assertAlmostEqual(times[-1] - times[0], 300.0, places=6)
        summary = support.make_summary()
        del summary["seconds"]
        code, report, _, _ = self.run_case(summary=summary, csv_text=csv_text, args=["--measure-sec", "300"])
        self.assertEqual(code, 0)
        self.assertAlmostEqual(report["capture"]["seconds"], 300.0, places=3)

    def test_legacy_timeinms_axis(self):
        csv_text = support.make_csv([500.0] * 600, header=support.CSV_HEADER_LEGACY)
        error, _, times = analyze.parse_csv_text(csv_text)
        self.assertIsNone(error)
        self.assertAlmostEqual(times[-1] - times[0], 300.0, places=6)
        summary = support.make_summary()
        del summary["seconds"]
        code, report, _, _ = self.run_case(summary=summary, csv_text=csv_text, args=["--measure-sec", "300"])
        self.assertEqual(code, 0)
        self.assertAlmostEqual(report["capture"]["seconds"], 300.0, places=3)

    def test_no_time_column_duration_from_gaps(self):
        # No time axis at all: duration is the sum of MsBetweenPresents, and
        # percentiles/hitches still come from MsBetweenPresents.
        csv_text = support.make_csv([16.7] * 99 + [600.0], header=support.CSV_HEADER_NO_TIME, with_time=False)
        error, intervals, times = analyze.parse_csv_text(csv_text)
        self.assertIsNone(error)
        self.assertEqual(times, [])
        self.assertEqual(len(intervals), 100)
        summary = support.make_summary(measure_sec=2)
        for key in ("seconds", "fps", "median_ms", "p95_ms", "p99_ms", "max_ms",
                    "frames_over_250ms", "frames_over_500ms", "frames_over_1000ms"):
            del summary[key]
        code, report, _, _ = self.run_case(summary=summary, csv_text=csv_text)
        self.assertEqual(code, 0)
        self.assertAlmostEqual(report["capture"]["seconds"], (99 * 16.7 + 600.0) / 1000.0, places=6)
        self.assertEqual(report["metrics"]["median_ms"], 16.7)
        self.assertEqual(report["metrics"]["max_ms"], 600.0)
        self.assertEqual(report["metrics"]["frames_over_500ms"], 1)

    def test_no_time_column_full_window_passes_measure_sec(self):
        csv_text = support.make_csv([500.0] * 600, header=support.CSV_HEADER_NO_TIME, with_time=False)
        summary = support.make_summary()
        del summary["seconds"]
        code, report, _, _ = self.run_case(summary=summary, csv_text=csv_text, args=["--measure-sec", "300"])
        self.assertEqual(code, 0)
        self.assertAlmostEqual(report["capture"]["seconds"], 300.0, places=6)

    def test_unusable_time_column_falls_back_to_gaps(self):
        lines = [support.CSV_HEADER, "larp.exe,1234,0x12345678,Hardware,NA,not-a-time"]
        lines += ["larp.exe,1234,0x12345678,Hardware,500.0,not-a-time"] * 600
        summary = support.make_summary()
        del summary["seconds"]
        code, report, _, _ = self.run_case(summary=summary, csv_text="\n".join(lines) + "\n",
                                           args=["--measure-sec", "300"])
        self.assertEqual(code, 0)
        self.assertAlmostEqual(report["capture"]["seconds"], 300.0, places=6)

    def test_custom_output_paths(self):
        report_path = self.dir / "nested" / "custom-report.json"
        md_path = self.dir / "custom.md"
        paths = support.write_run(self.dir)
        code, _, _ = support.run_analyze(paths, args=["--report", str(report_path), "--summary-md", str(md_path)])
        self.assertEqual(code, 0)
        self.assertTrue(report_path.is_file())
        self.assertTrue(md_path.is_file())
        support.assert_valid_report(self, json.loads(report_path.read_text(encoding="utf-8")))

    def test_unreadable_csv_still_writes_a_report(self):
        # PresentMon can still hold the CSV open (a sharing violation on Windows).
        real = analyze.read_text

        def read_text(path):
            if path.name.endswith(".presentmon.csv"):
                raise PermissionError(13, "The process cannot access the file", str(path))
            return real(path)

        with mock.patch.object(analyze, "read_text", read_text):
            code, report, _, _ = self.run_case()
        self.assertEqual(code, 2)
        self.assertIsNotNone(report)
        self.assertIn("csv_unreadable", report["flags"])

    def test_cut_off_csv_still_writes_a_report(self):
        # A writer killed mid-field can leave a quoted field beyond csv's size limit.
        csv_text = support.make_csv([16.7] * 10) + '"' + ("x" * 200_000)
        code, report, _, _ = self.run_case(csv_text=csv_text)
        self.assertEqual(code, 2)
        self.assertEqual(report["status"], "inconclusive")
        self.assertIn("csv_malformed", report["flags"])

    def test_gpu_is_the_adapter_larp_ran_on(self):
        line = ("2026-12-06T12:00:01.000000Z \x1b[32m INFO\x1b[0m \x1b[2mlarp_gpu::host\x1b[0m\x1b[2m:\x1b[0m host device: "
                "selected high-performance adapter \x1b[3madapter\x1b[0m\x1b[2m=\x1b[0mAMD Radeon RX 7600 "
                "\x1b[3mvendor\x1b[0m\x1b[2m=\x1b[0m0x1002 \x1b[3mvram_mb\x1b[0m\x1b[2m=\x1b[0m8176\n")
        _, report, _, _ = self.run_case(log_text=line + support.GOOD_LOG)
        # nvidia-smi's GPU (the fake host's) is not the one larp used, so its driver is not this GPU's either.
        self.assertEqual(report["host"]["gpu"], "AMD Radeon RX 7600")
        self.assertIsNone(report["host"]["driver"])
        same = line.replace("AMD Radeon RX 7600", "Test GPU")
        _, report, _, _ = self.run_case(log_text=same + support.GOOD_LOG)
        self.assertEqual(report["host"]["driver"], support.FAKE_HOST["driver"])
        _, report, _, _ = self.run_case()
        self.assertEqual(report["host"]["gpu"], "Test GPU")

    def test_gpu_and_driver_come_from_larps_gpu_line(self):
        # host.rs card_line's own test strings; larp prints this line for the device's card on every path,
        # the default-adapter fallback (no adapter trace) included.
        nvidia = ("gpu            NVIDIA GeForce RTX 5060 Laptop GPU (vendor 0x10de, device 0x2d19), driver 32.0.15.9144 "
                  "(NVIDIA 591.44), 7899 MB of its own memory, the system's budget for this process 7131 MB\n")
        amd = ("gpu            AMD Radeon RX 7800 XT (vendor 0x1002, device 0x747e), driver 31.0.24033.1003, "
               "16368 MB of its own memory, budget not given by the system\n")
        unknown = ("gpu            Test GPU (vendor 0x10de, device 0x2d19), driver version not given by the system, "
                   "7899 MB of its own memory, budget not given by the system\n")
        trace = ("2026-12-06T12:00:01Z INFO larp_gpu::host: host device: selected high-performance adapter "
                 "adapter=AMD Radeon RX 7600 vendor=0x1002 vram_mb=8176\n")
        for log, gpu, driver in (
            (nvidia, "NVIDIA GeForce RTX 5060 Laptop GPU", "591.44"),
            (amd, "AMD Radeon RX 7800 XT", "31.0.24033.1003"),
            # The line wins over the adapter trace, and an unknown driver stays unknown even when nvidia-smi
            # on the analysis PC names the same model.
            (trace + amd, "AMD Radeon RX 7800 XT", "31.0.24033.1003"),
            (unknown, "Test GPU", None),
            ("\x1b[0m" + nvidia, "NVIDIA GeForce RTX 5060 Laptop GPU", "591.44"),
        ):
            with self.subTest(log=log[:40]):
                _, report, _, _ = self.run_case(log_text=log + support.GOOD_LOG)
                self.assertEqual(report["host"]["gpu"], gpu)
                self.assertEqual(report["host"]["driver"], driver)

    def test_w3_adapter_not_named_fallback_is_unknown(self):
        # host.rs say_card's None path: larp says it does not know its card, so nvidia-smi's GPU must not
        # be substituted for the (unknown) one larp ran on.
        fallback = "gpu            the adapter of the host device is not named by the system\n"
        nvidia = ("gpu            NVIDIA GeForce RTX 5060 Laptop GPU (vendor 0x10de, device 0x2d19), driver 32.0.15.9144 "
                  "(NVIDIA 591.44), 7899 MB of its own memory\n")
        code, report, _, _ = self.run_case(log_text=fallback + support.GOOD_LOG)
        self.assertEqual(code, 0)
        self.assertIsNone(report["host"]["gpu"])
        self.assertIsNone(report["host"]["driver"])
        self.assertEqual(analyze.parse_log_text(fallback)["card"], (None, None))
        # Last gpu line wins, in either order.
        _, report, _, _ = self.run_case(log_text=fallback + nvidia + support.GOOD_LOG)
        self.assertEqual(report["host"]["gpu"], "NVIDIA GeForce RTX 5060 Laptop GPU")
        _, report, _, _ = self.run_case(log_text=nvidia + fallback + support.GOOD_LOG)
        self.assertIsNone(report["host"]["gpu"])
        self.assertIsNone(report["host"]["driver"])

    def test_w5_cp1251_russian_advisor_is_not_device_removed(self):
        # Russian Windows writes the console code page (cp1251), not UTF-8 or cp1252: decoding it as cp1252
        # mojibakes the [советник] tag, so the advisor's quoted 0x887A0005 reads as a real device removal.
        ru = ("[советник] Shader heap NVIDIA стоит на 512 МиБ по умолчанию "
              "(может вызвать вылет 0x887A0005 Device Lost).\n")
        paths = support.write_run(self.dir, tag="cp1251")
        paths["log"].write_bytes(ru.encode("cp1251") + support.GOOD_LOG.encode("ascii"))
        self.assertIn("[советник]", analyze.read_text(paths["log"]))
        code, report, _ = support.run_analyze(paths)
        self.assertEqual(code, 0)
        self.assertNotIn("device_removed", report["flags"])
        # A Western cp1252 log still decodes as cp1252 (utf-8 first, cp1252 last), accents intact.
        fr = "[advisor] Le tas de shaders NVIDIA est à 512 Mio par défaut (risque de plantage Device Lost 0x887A0005).\n"
        paths = support.write_run(self.dir, tag="cp1252")
        paths["log"].write_bytes(fr.encode("cp1252") + support.GOOD_LOG.encode("ascii"))
        self.assertIn("à", analyze.read_text(paths["log"]))
        code, report, _ = support.run_analyze(paths)
        self.assertEqual(code, 0)
        self.assertNotIn("device_removed", report["flags"])

    def test_w4_wrapped_card_and_adapter_lines_are_rejoined(self):
        import textwrap

        card = ("gpu            NVIDIA GeForce RTX 5060 Laptop GPU (vendor 0x10de, device 0x2d19), driver 32.0.15.9144 "
                "(NVIDIA 591.44), 7899 MB of its own memory, the system's budget for this process 7131 MB")
        amd = ("gpu            AMD Radeon RX 7800 XT (vendor 0x1002, device 0x747e), driver 31.0.24033.1003, "
               "16368 MB of its own memory, budget not given by the system")
        adapter_line = ("2026-12-06T12:00:01Z INFO larp_gpu::host: host device: selected high-performance adapter "
                        "adapter=AMD Radeon RX 7600 vendor=0x1002 vram_mb=8176")

        def hard(line, width):
            return [line[i:i + width] for i in range(0, len(line), width)]

        def words(line, width):
            return textwrap.wrap(line, width=width, break_long_words=True, break_on_hyphens=False)

        for width in (120, 80):
            for wrap in (hard, words):
                with self.subTest(width=width, wrap=wrap.__name__):
                    card_text = "\n".join(wrap(card, width)) + "\n"
                    self.assertEqual(
                        analyze.parse_log_text(card_text + support.GOOD_LOG)["card"],
                        ("NVIDIA GeForce RTX 5060 Laptop GPU", "591.44"),
                    )
                    adapter_text = "\n".join(wrap(adapter_line, width)) + "\n"
                    self.assertEqual(
                        analyze.parse_log_text(adapter_text + support.GOOD_LOG)["adapter"],
                        "AMD Radeon RX 7600",
                    )
        # Joining happens before last-wins selection, per logical line: the wrapped second card line wins.
        wrapped_second = "\n".join(hard(card, 80)) + "\n"
        self.assertEqual(
            analyze.parse_log_text(amd + "\n" + wrapped_second + support.GOOD_LOG)["card"],
            ("NVIDIA GeForce RTX 5060 Laptop GPU", "591.44"),
        )
        # Uppercase hex ids (the producer writes lowercase) and CR-only line endings, in the same hunk.
        upper = card.replace("0x10de", "0x10DE").replace("0x2d19", "0x2D19")
        cr_text = upper + "\r" + support.GOOD_LOG.replace("\n", "\r")
        self.assertEqual(
            analyze.parse_log_text(cr_text)["card"],
            ("NVIDIA GeForce RTX 5060 Laptop GPU", "591.44"),
        )

    # -- fail: crash / device removal ---------------------------------------

    def test_crash_in_log(self):
        log = support.GOOD_LOG + "fatal exception: access violation reading 0x00000000\n"
        code, report, _, _ = self.run_case(log_text=log)
        self.assertEqual(code, 1)
        self.assertEqual(report["status"], "fail")
        self.assertIn("crash", report["flags"])

    def test_crash_exit_code_in_log(self):
        log = support.GOOD_LOG.replace("title exited with 0", "title exited with -1073741819")
        code, report, _, _ = self.run_case(log_text=log)
        self.assertEqual(code, 1)
        self.assertIn("crash", report["flags"])
        self.assertEqual(report["capture"]["title_exit_code"], -1073741819)

    def test_crash_exit_code_as_larp_logs_it(self):
        # The lines larp writes (larp-hle's kernel module), coloured as a redirected log keeps them.
        for line, expected in (
            "2026-12-06T12:00:30.000000Z \x1b[32m INFO\x1b[0m \x1b[2mlarp_hle::modules::kernel\x1b[0m\x1b[2m:\x1b[0m "
            "title: exits \x1b[3mcode\x1b[0m\x1b[2m=\x1b[0m-1073741819 \x1b[3mfrom\x1b[0m\x1b[2m=\x1b[0mtitle+0x1234\n",
            -1073741819,
        ), (
            "2026-12-06T12:00:30.000000Z  INFO larp_hle::modules::kernel: title: terminates the process "
            "code=3221226505 from=title+0x1234\n",
            -1073740791,
        ):
            with self.subTest(expected=expected):
                code, report, _, _ = self.run_case(log_text=support.GOOD_LOG.replace("title exited with 0\n", "") + line)
                self.assertEqual(code, 1)
                self.assertIn("crash", report["flags"])
                self.assertEqual(report["capture"]["title_exit_code"], expected)

    def test_device_removal_in_log(self):
        log = support.GOOD_LOG + "host GPU device removed after a submission of 3 lists; device removed: DXGI_ERROR_DEVICE_REMOVED (0x887A0005)\n"
        code, report, _, _ = self.run_case(log_text=log)
        self.assertEqual(code, 1)
        self.assertEqual(report["status"], "fail")
        self.assertIn("device_removed", report["flags"])

    def test_shader_heap_advice_is_not_a_device_removal(self):
        locales = Path(__file__).resolve().parents[3] / "locales"
        for path in locales.glob("*.json"):
            warning = json.loads(path.read_text(encoding="utf-8"))["messages"].get("advisor.nv_heap_warn")
            if warning is None:  # Untranslated messages use the English catalog.
                continue
            for prefix in ("", "larp.exe : ", ".\\larp.exe : "):
                with self.subTest(locale=path.stem, prefix=prefix):
                    code, report, _, _ = self.run_case(log_text=prefix + warning + "\n" + support.GOOD_LOG)
                    self.assertEqual(code, 0)
                    self.assertNotIn("device_removed", report["flags"])

    def test_real_removal_after_shader_heap_advice(self):
        log = "larp.exe : [advisor] NVIDIA shader heap is at default 512 MiB (can cause 0x887A0005 Device Lost crashes).\n"
        code, report, _, _ = self.run_case(log_text=log + support.GOOD_LOG + "ERROR Present failed: 0x887A0005\n")
        self.assertEqual(code, 1)
        self.assertIn("device_removed", report["flags"])

    def test_powershell_wrapped_advice_with_repeated_hresult(self):
        lines = [r".\larp.exe : [advisor] Le tas de shaders NVIDIA est à 512 Mio par défaut",
                 "(risque de plantage Device Lost 0x887A0005).", "At launch.ps1:3 char:1",
                 r"+ .\larp.exe 2>&1 | Tee-Object", "+ ~~~~~~~~~",
                 "    + CategoryInfo          : NotSpecified: ([advisor] Le ta...st 0x887A0005).:String) [], RemoteException",
                 "    + FullyQualifiedErrorId : NativeCommandError", ""]
        for sep in ("\n", "\r\n"):
            log = sep.join(lines)
            self.assertFalse(analyze.parse_log_text(log)["device_removed"])
            self.assertTrue(analyze.parse_log_text(log + "Present failed: 0x887A0005")["device_removed"])

    def test_device_removal_in_larp_gpu_wording(self):
        for line in (
            "2026-12-06T12:00:30.000000Z ERROR larp_gpu::draw: host device: removed while buffer views of the heap "
            "were made; one of: [] why=\"The GPU device instance has been reset (0x887A0007)\" slot=12\n",
            "2026-12-06T12:00:30.000000Z ERROR larp_gpu::host: device removal: 3 flights sent ahead\n",
        ):
            with self.subTest(line=line):
                code, report, _, _ = self.run_case(log_text=support.GOOD_LOG + line)
                self.assertEqual(code, 1)
                self.assertIn("device_removed", report["flags"])

    def test_device_removal_exit_code_in_log(self):
        log = support.GOOD_LOG.replace("title exited with 0", "title exited with -2005270523")
        code, report, _, _ = self.run_case(log_text=log)
        self.assertEqual(code, 1)
        self.assertIn("device_removed", report["flags"])
        self.assertEqual(report["capture"]["title_exit_code"], -2005270523)

    def test_title_abort_or_terminate_is_crash(self):
        for line in (
            "2026-12-06T12:00:30.000000Z ERROR larp_hle::modules::kernel: title: aborts from=title+0x1234\n",
            "2026-12-06T12:00:30.000000Z ERROR larp_hle::modules::kernel: title: calls terminate from=title+0x1234\n",
            (
                "2026-12-06T12:00:30.000000Z ERROR larp_hle::modules::kernel: title: passed an invalid parameter "
                "from=title+0x1234\n"
            ),
            # An abort inside a host DLL is logged only by the SIGABRT handler, as plain stderr text.
            "host abort (the process exits with code 3) on thread ThreadId(7) (unnamed): ucrtbase.dll+0x7a3e\n",
            (
                "host abort (the process ends with exit code 3, or 0xC0000409 if the C runtime reports the fault) "
                "on thread ThreadId(7) (unnamed): ucrtbase.dll+0x7a3e\n"
            ),
        ):
            with self.subTest(line=line):
                log = support.GOOD_LOG.replace("title exited with 0", "title exited with 3") + line
                code, report, _, _ = self.run_case(log_text=log)
                self.assertEqual(code, 1)
                self.assertIn("crash", report["flags"])

    def test_larp_ending_the_process_itself_is_crash(self):
        # The process ends with no title exit line: a host GPU failure's TerminateProcess, and the `abort` of a
        # trapped unimplemented import or a lost hook return address. Their stderr lines are all the log keeps.
        for line in (
            "larp: host GPU failure: no thread to land submissions sent ahead: Access is denied. (os error 5)\n",
            "larp: unimplemented import xapi.dll!XFoo called\n",
            (
                "larp: the map mouse hook returned on thread title-7 with no call of it pending "
                "(its return address is lost); ending\n"
            ),
        ):
            with self.subTest(line=line):
                log = support.GOOD_LOG.replace("2026-12-06T12:05:00Z INFO title exited with 0\n", line)
                code, report, _, _ = self.run_case(log_text=log)
                self.assertEqual(code, 1)
                self.assertIn("crash", report["flags"])

    def test_unhandled_exception_is_crash(self):
        log = support.GOOD_LOG + "2026-12-06T12:00:30.000000Z ERROR larp: unhandled exception 0xe06d7363\n"
        code, report, _, _ = self.run_case(log_text=log)
        self.assertEqual(code, 1)
        self.assertIn("crash", report["flags"])

    def test_first_chance_exception_alone_is_not_fail(self):
        log = support.GOOD_LOG + "2026-12-06T12:00:30.000000Z INFO larp: first-chance exception 0xc0000005\n"
        code, report, _, _ = self.run_case(log_text=log)
        self.assertEqual(code, 0)
        self.assertNotIn("crash", report["flags"])

    def test_panicked_is_crash(self):
        log = support.GOOD_LOG + "2026-12-06T12:00:30.000000Z ERROR larp: title main thread panicked\n"
        code, report, _, _ = self.run_case(log_text=log)
        self.assertEqual(code, 1)
        self.assertIn("crash", report["flags"])

    def test_title_exit_code_in_summary_is_crash(self):
        summary = support.make_summary(title_exit_code=-1073741819)
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 1)
        self.assertIn("crash", report["flags"])
        self.assertEqual(report["capture"]["title_exit_code"], -1073741819)

    def test_every_fatal_exception_exit_code_is_crash(self):
        # The exceptions larp-loader's crash handler treats as fatal (crash.rs `FATAL`) end the process with
        # their NTSTATUS. A stack overflow often leaves no "unhandled exception" line (the handler has no stack
        # left to run on), so the exit code is the only sign of the crash.
        for status in (0xC0000005, 0xC000001D, 0xC0000096, 0xC0000094, 0xC00000FD, 0x80000003):
            signed = status - 2**32
            with self.subTest(status=hex(status)):
                code, report, _, _ = self.run_case(summary=support.make_summary(title_exit_code=signed))
                self.assertEqual(code, 1)
                self.assertIn("crash", report["flags"])
                line = f"2026-12-06T12:00:30.000000Z  INFO larp_hle::modules::kernel: title: terminates the process code={status} from=title+0x1234\n"
                code, report, _, _ = self.run_case(log_text=support.GOOD_LOG.replace("title exited with 0\n", "") + line)
                self.assertEqual(code, 1)
                self.assertIn("crash", report["flags"])
                self.assertEqual(report["capture"]["title_exit_code"], signed)

    def test_device_hung_exit_code_is_device_removal(self):
        # 0x887A0006 DXGI_ERROR_DEVICE_HUNG, the code docs/troubleshooting-and-crashes.md lists for a hang.
        summary = support.make_summary(title_exit_code=-2005270522)
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 1)
        self.assertIn("device_removed", report["flags"])
        log = support.GOOD_LOG.replace("title exited with 0", "title exited with -2005270522")
        code, report, _, _ = self.run_case(log_text=log)
        self.assertIn("device_removed", report["flags"])

    def test_unsupported_is_no_device_removal(self):
        # 0x887A0004 DXGI_ERROR_UNSUPPORTED was listed in place of DEVICE_HUNG.
        summary = support.make_summary(title_exit_code=-2005270524)
        _, report, _, _ = self.run_case(summary=summary)
        self.assertNotIn("device_removed", report["flags"])

    def test_title_exit_code_in_summary_is_device_removal(self):
        summary = support.make_summary(title_exit_code=-2005270523)
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 1)
        self.assertIn("device_removed", report["flags"])

    # -- inconclusive: summary ------------------------------------------------

    def test_summary_invalid_black_screen(self):
        summary = support.make_summary(
            valid=False,
            reason="a picture in 0 of 20 samples (black, flat, menu or loading)",
            samples_with_picture=0,
        )
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 2)
        self.assertEqual(report["status"], "inconclusive")
        self.assertIn("summary_invalid", report["flags"])
        self.assertIn("black, flat, menu or loading", " ".join(report["evidence"]))

    def test_picture_count_mismatch(self):
        summary = support.make_summary(samples=20, samples_with_picture=5)
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 2)
        self.assertIn("summary_invalid_picture_count", report["flags"])

    def test_malformed_summary(self):
        paths = support.write_run(self.dir, omit=("summary",))
        paths["summary"].write_text("{this is not json", encoding="utf-8")
        code, report, _ = support.run_analyze(paths)
        self.assertEqual(code, 2)
        support.assert_valid_report(self, report)
        self.assertIn("summary_unreadable", report["flags"])

    def test_missing_summary(self):
        paths = support.write_run(self.dir, omit=("summary",))
        code, report, _ = support.run_analyze(paths)
        self.assertEqual(code, 2)
        support.assert_valid_report(self, report)
        self.assertIn("summary_missing", report["flags"])

    # -- inconclusive: CSV ------------------------------------------------------

    def test_missing_csv(self):
        code, report, _, _ = self.run_case(omit=("csv",))
        self.assertEqual(code, 2)
        self.assertIn("csv_missing", report["flags"])
        self.assertIsNone(report["source"]["csv_sha256"])

    def test_empty_csv(self):
        code, report, _, _ = self.run_case(csv_text="")
        self.assertEqual(code, 2)
        self.assertIn("empty", report["flags"])

    def test_missing_frame_time_column(self):
        csv_text = "Application,ProcessID,TimeInMs\nlarp.exe,1234,0.0\nlarp.exe,1234,16.7\n"
        code, report, _, _ = self.run_case(csv_text=csv_text)
        self.assertEqual(code, 2)
        self.assertIn("missing_msbetweenpresents", report["flags"])

    def test_header_only_csv_has_no_frames(self):
        code, report, _, _ = self.run_case(csv_text=support.CSV_HEADER + "\n")
        self.assertEqual(code, 2)
        self.assertIn("no_positive_frames", report["flags"])

    def test_non_numeric_interval(self):
        csv_text = support.make_csv([16.7, 16.7]).replace(",16.7,", ",oops,", 1)
        code, report, _, _ = self.run_case(csv_text=csv_text)
        self.assertEqual(code, 2)
        self.assertIn("non_numeric", report["flags"])

    # -- inconclusive: log ------------------------------------------------------

    def test_missing_log(self):
        code, report, _, _ = self.run_case(omit=("log",))
        self.assertEqual(code, 2)
        self.assertIn("log_missing", report["flags"])
        self.assertIsNone(report["source"]["log_sha256"])

    def test_unknown_log_format(self):
        code, report, _, _ = self.run_case(log_text="just some unrelated text\nnothing recognizable here\n")
        self.assertEqual(code, 2)
        self.assertIn("unknown_log_format", report["flags"])

    def test_stale_log(self):
        paths = support.write_run(self.dir)
        old = time.time() - 2 * 24 * 60 * 60
        os.utime(paths["log"], (old, old))
        code, report, _ = support.run_analyze(paths)
        self.assertEqual(code, 2)
        self.assertIn("stale_log", report["flags"])

    # -- inconclusive: timing / PresentMon ---------------------------------------

    def test_incomplete_timing_vs_measure_sec(self):
        summary = support.make_summary(seconds=10.0)
        code, report, _, _ = self.run_case(summary=summary, args=["--measure-sec", "300"])
        self.assertEqual(code, 2)
        self.assertIn("incomplete_timing", report["flags"])

    def test_short_csv_cannot_validate_full_length_summary(self):
        for csv_text in (
            support.make_csv([500.0] * 20),
            support.make_csv([500.0] * 20, header=support.CSV_HEADER_NO_TIME, with_time=False),
        ):
            with self.subTest(header=csv_text.splitlines()[0]):
                code, report, _, _ = self.run_case(summary=support.make_summary(seconds=300), csv_text=csv_text)
                self.assertEqual(code, 2)
                self.assertIn("incomplete_timing", report["flags"])
                self.assertEqual(report["capture"]["seconds"], 10.0)

    def test_csv_endpoint_within_timing_tolerance(self):
        code, report, _, _ = self.run_case(csv_text=support.make_csv([500.0] * 596))
        self.assertEqual(code, 0)
        self.assertEqual(report["capture"]["seconds"], 298.0)

    def test_missing_measure_sec_is_inconclusive(self):
        summary = support.make_summary()
        del summary["measure_sec"]
        code, report, _, _ = self.run_case(summary=summary)
        self.assertEqual(code, 2)
        self.assertIn("measure_sec_unknown", report["flags"])

    def test_presentmon_nonzero_exit(self):
        code, report, _, _ = self.run_case(args=["--presentmon-exit", "3"])
        self.assertEqual(code, 2)
        self.assertIn("presentmon_nonzero_exit", report["flags"])
        self.assertEqual(report["capture"]["presentmon_exit"], 3)

    # -- redaction and identity ---------------------------------------------------

    def test_redaction_of_paths_emails_usernames_hosts_ips(self):
        summary = support.make_summary(
            larp=r"C:\Users\Alice\builds\larp.exe",
            env={
                "LARP_DATA_DIR": r"D:\larp-measure\data",
                "LARP_CONTACT": "alice@example.com",
                "LARP_SHARE": r"\\fileserver\share\data",
                "LARP_UPSCALER": "dlss",
            },
            extra_args=r"--note 192.168.1.50 TESTHOST C:\Users\Alice\secret",
        )
        code, report, md, paths = self.run_case(summary=summary)
        self.assertEqual(code, 0)
        text = paths["report"].read_text(encoding="utf-8")
        for leak in ("Alice", "example.com", "192.168.1.50", "TESTHOST", "fileserver"):
            self.assertNotIn(leak, text)
            self.assertNotIn(leak, md)
        # The env path is gone (JSON-escaped form); "larp-measure" alone also
        # occurs in the schema id, so check the full path fragment.
        self.assertNotIn("larp-measure\\\\data", text)
        self.assertNotIn("C:\\\\", text)  # no absolute drive paths, even JSON-escaped
        self.assertNotIn("\\\\\\\\", text)  # no UNC paths
        self.assertEqual(report["env"]["LARP_DATA_DIR"], "<PATH>")
        self.assertEqual(report["env"]["LARP_CONTACT"], "<EMAIL>")
        self.assertEqual(report["env"]["LARP_SHARE"], "<UNC>")
        self.assertEqual(report["env"]["LARP_UPSCALER"], "dlss")
        self.assertEqual(report["identity"]["larp_name"], "larp.exe")
        self.assertIn("<IP>", report["extra_args"])
        self.assertIn("<HOST>", report["extra_args"])
        self.assertIn("<USER>", report["extra_args"])

    def test_hostname_redaction_keeps_hashes_intact(self):
        # A hex-looking hostname must not eat parts of sha256 digests.
        from unittest import mock
        digest = "abcdef0123456789" * 4
        with mock.patch.object(analyze, "_hostname", lambda: "abcdef"):
            self.assertEqual(analyze.redact(digest), digest)
            self.assertEqual(analyze.redact("host abcdef here"), "host <HOST> here")

    def test_posix_paths_are_redacted(self):
        cases = {
            "/home/alice/larp/data": "<USER>",
            "/Users/alice/Library/larp": "<USER>",
            "/mnt/c/Users/alice/larp": "<USER>",
            "/var/home/alice": "<USER>",
            "/root/.cache/larp": "<USER>",
            "/opt/larp/bin/larp": "<PATH>",
            "file:///home/alice/run.log": "<PATH>",
            "--cache /home/alice/cache --x": "--cache <USER> --x",
            "LARP_DATA_DIR=/srv/larp/data": "LARP_DATA_DIR=<PATH>",
            "/home/alice/a -b/c --flag": "<USER> --flag",
            "--out=/home/alice/x --log /tmp/y": "--out=<USER> --log <PATH>",
        }
        for text, want in cases.items():
            self.assertEqual(analyze.redact(text), want, text)

    def test_profile_folders_with_separators_in_the_name_are_redacted_whole(self):
        for text in (r"C:\Users\Smith,Jane\builds\larp.exe", r"C:\Users\a;b\x", r"C:\Users\Jane (work)\x",
                     r"C:\Users\[jane]\x", "C:/Users/Smith,Jane/builds/larp.exe", r"C:\Users\Smith,Jane"):
            out = analyze.redact(text)
            self.assertEqual(out, "<USER>", text)

    def test_an_apostrophe_in_a_name_does_not_end_the_path(self):
        cases = {
            r"C:\Users\O'Brien\Larp\logs\play.log": "<USER>",
            "C:/Users/O'Brien/Larp": "<USER>",
            r"D:\Bob's Games\larp\cache": "<PATH>",
            "/home/o'brien/larp/cache": "<USER>",
            # A quote that closes a quoted path still ends it.
            r"'C:\Users\alice\x' --next": "'<USER>' --next",
            r"log at 'D:\private\x'.": "log at '<PATH>'.",
        }
        for text, want in cases.items():
            out = analyze.redact(text)
            self.assertEqual(out, want, text)
            for part in ("Brien", "brien", "Bob", "Games", "alice", "private"):
                self.assertNotIn(part, out, text)

    def test_absolute_paths_are_redacted_whole(self):
        cases = {
            r"C:\Users\alice\Work\larp\capture.csv": "<USER>",
            r"--out C:\Users\alice\Work\larp\capture.csv --next": "--out <USER> --next",
            "C:/Users/alice/Work/larp/capture.csv": "<USER>",
            r"D:\private\project\capture.csv": "<PATH>",
            r"\\fileserver\share\project\capture.csv": "<UNC>",
        }
        for text, want in cases.items():
            out = analyze.redact(text)
            self.assertEqual(out, want, text)
            for part in ("alice", "Work", "private", "project", "capture.csv", "fileserver"):
                self.assertNotIn(part, out, text)

    def test_no_suffix_of_a_path_survives_punctuation_or_spaces(self):
        summary = support.make_summary(
            env={
                "LARP_DATA_DIR": r"D:\private\project,secret\capture.csv",
                "LARP_CACHE_DIR": r"C:\Users\alice\Work;confidential\capture.csv",
                "LARP_SHADER_REPLACE": "/home/alice/My Documents/larp/cache",
                "LARP_DLSS_PATH": r"E:\tools (x86)\dlss [old]\nvngx",
            },
            extra_args=r"--out D:\private\project,secret\capture.csv --log /home/alice/My Documents/run.log",
        )
        code, report, md, paths = self.run_case(summary=summary)
        text = paths["report"].read_text(encoding="utf-8") + "\n" + (md or "")
        for leak in ("alice", "private", "secret", "confidential", "capture.csv", "Documents", "cache", "tools (x86)",
                     "dlss [old]", "run.log"):
            self.assertNotIn(leak, text)
        self.assertEqual(report["env"]["LARP_DATA_DIR"], "<PATH>")
        self.assertEqual(report["env"]["LARP_CACHE_DIR"], "<USER>")
        self.assertEqual(report["env"]["LARP_SHADER_REPLACE"], "<USER>")
        self.assertEqual(report["env"]["LARP_DLSS_PATH"], "<PATH>")

    def test_relative_paths_urls_and_ratios_are_kept(self):
        for text in ("tools/measure/out", "https://github.com/gamingwithhomie/larp/issues/663",
                     "1/2 rate", "dlss", "./measure-out/main-1", "~/larp"):
            self.assertEqual(analyze.redact(text), text)

    def test_posix_paths_in_env_and_args_are_redacted_in_the_report(self):
        summary = support.make_summary(
            larp="/home/alice/larp/target/release/larp",
            env={
                "LARP_DATA_DIR": "/home/alice/.local/share/larp",
                "LARP_CACHE_DIR": "/Users/alice/Library/Caches/larp",
                "LARP_SHADER_REPLACE": "/mnt/c/Users/alice/larp/shader-replace",
                "LARP_UPSCALER": "dlss",
            },
            extra_args="--save /home/alice/saves/slot1 --see https://github.com/gamingwithhomie/larp",
        )
        code, report, md, paths = self.run_case(summary=summary)
        text = paths["report"].read_text(encoding="utf-8") + "\n" + (md or "")
        for leak in ("alice", "/home/", "/Users/", "/mnt/c"):
            self.assertNotIn(leak, text)
        self.assertEqual(report["env"]["LARP_UPSCALER"], "dlss")
        self.assertIn("https://github.com/gamingwithhomie/larp", text)

    def test_forward_slash_paths_are_redacted(self):
        summary = support.make_summary(
            larp="C:/Users/bob/builds/larp.exe",
            env={"LARP_DATA_DIR": "C:/Users/bob/data", "LARP_GAME_DIR": "D:/game"},
            extra_args="--cache C:/Users/bob/cache",
        )
        code, report, md, paths = self.run_case(summary=summary)
        self.assertEqual(code, 0)
        text = paths["report"].read_text(encoding="utf-8") + "\n" + (md or "")
        for leak in ("bob", "C:/Users", "D:/game", "C:/Users/bob/cache"):
            self.assertNotIn(leak, text)
        self.assertEqual(report["env"]["LARP_DATA_DIR"], "<USER>")
        self.assertEqual(report["env"]["LARP_GAME_DIR"], "<PATH>")

    def test_identity_hashes(self):
        files = {}
        for name, data in (("larp.exe", b"larp binary"), ("game.exe", b"game binary"),
                           ("save.bin", b"save data"), ("settings.ini", b"[settings]\n"),
                           ("options.ini", b"[options]\n"), ("PresentMon.exe", b"presentmon binary")):
            path = self.dir / name
            path.write_bytes(data)
            files[name] = path
        summary = support.make_summary(larp=str(files["larp.exe"]))
        paths = support.write_run(self.dir, summary=summary)
        code, report, _ = support.run_analyze(paths, args=[
            "--game", str(files["game.exe"]),
            "--save", str(files["save.bin"]),
            "--settings", str(files["settings.ini"]),
            "--options", str(files["options.ini"]),
            "--presentmon", str(files["PresentMon.exe"]),
            "--presentmon-version", "1.2.3.4",
        ])
        self.assertEqual(code, 0)
        identity = report["identity"]
        expected = {
            "larp_sha256": files["larp.exe"], "game_sha256": files["game.exe"],
            "save_sha256": files["save.bin"], "settings_sha256": files["settings.ini"],
            "options_sha256": files["options.ini"], "presentmon_sha256": files["PresentMon.exe"],
        }
        for key, path in expected.items():
            self.assertEqual(identity[key], hashlib.sha256(path.read_bytes()).hexdigest(), key)
        # A version that looks like an IP is a version field, not an address.
        self.assertEqual(identity["presentmon_version"], "1.2.3.4")
        self.assertEqual(report["host"]["windows_build"], "10.0.19041")
        # No raw absolute paths (the temp dir lives under a user profile).
        text = paths["report"].read_text(encoding="utf-8")
        self.assertNotIn(str(self.dir), text)
        self.assertNotIn(self.dir.name, text)

    def test_missing_identity_files_hash_to_null(self):
        code, report, _, _ = self.run_case(args=["--game", str(self.dir / "absent.exe")])
        self.assertEqual(code, 0)
        self.assertIsNone(report["identity"]["game_sha256"])
        self.assertIsNone(report["identity"]["larp_sha256"])  # fake path in the default summary

    # -- serialization guard -------------------------------------------------------

    def test_non_finite_summary_falls_back_to_minimal_report(self):
        summary = support.make_summary()
        summary["card_vram_mb"] = {"min": float("nan"), "median": 4200.0, "max": 4500.0}
        paths = support.write_run(self.dir, summary=summary)  # json.dumps writes NaN
        code, report, _ = support.run_analyze(paths)
        self.assertEqual(code, 2)
        support.assert_valid_report(self, report)
        self.assertEqual(report["status"], "inconclusive")
        self.assertIn("report_serialization_failed", report["flags"])
        self.assertIn("title_exit_code", report["capture"])
        self.assertIsNone(report["metrics"]["card_vram_mb"])

    def test_non_finite_metric_with_crash_stays_fail(self):
        summary = support.make_summary()
        summary["card_vram_mb"] = {"min": float("nan"), "median": 4200.0, "max": 4500.0}
        log = support.GOOD_LOG + "2026-12-06T12:00:30.000000Z ERROR larp: unhandled exception 0xe06d7363\n"
        paths = support.write_run(self.dir, summary=summary, log_text=log)
        code, report, _ = support.run_analyze(paths)
        self.assertEqual(code, 1)
        support.assert_valid_report(self, report)
        self.assertEqual(report["status"], "fail")
        self.assertIn("crash", report["flags"])
        self.assertIn("report_serialization_failed", report["flags"])

    def test_unexpected_exception_is_inconclusive(self):
        from unittest import mock
        with mock.patch.object(analyze, "_run", side_effect=RuntimeError("boom")):
            self.assertEqual(analyze.main(["--summary", "missing.summary.json"]), 2)

    def test_real_jsonschema_if_available(self):
        try:
            import jsonschema
        except ImportError:
            self.skipTest("jsonschema is not installed")
        cases = [
            ("pass", {}),
            ("fail", {"log_text": support.GOOD_LOG + "2026-12-06T12:00:30.000000Z ERROR larp: unhandled exception 0xe06d7363\n"}),
            ("inconclusive", {"omit": ("csv",)}),
        ]
        schema = support.load_schema()
        validator = jsonschema.Draft202012Validator(schema)
        for name, kwargs in cases:
            with self.subTest(case=name):
                code, report, _, paths = self.run_case(**kwargs)
                validator.validate(json.loads(paths["report"].read_text(encoding="utf-8")))

    def test_windows_gpu_without_nvidia_smi(self):
        from unittest import mock
        gpu = {"Name": "AMD Radeon RX 7800 XT", "DriverVersion": "32.0.32029.2010"}
        result = mock.Mock(returncode=0, stdout="CPU\n" + json.dumps([gpu]))
        with mock.patch.object(analyze.sys, "platform", "win32"), \
                mock.patch.object(analyze.subprocess, "run", side_effect=[OSError(), result]) as run:
            _, detected_gpu, detected_driver = analyze._host_hardware()
        self.assertEqual((detected_gpu, detected_driver), (gpu["Name"], gpu["DriverVersion"]))
        self.assertEqual(run.call_count, 2)
        self.assertIn("Win32_VideoController", run.call_args.args[0][-1])

    def test_windows_gpu_ambiguous_or_malformed(self):
        from unittest import mock
        cards = [{"Name": "Integrated"}, {"Name": "Discrete"}]
        for data in (json.dumps(cards), "[]", "invalid"):
            result = mock.Mock(returncode=0, stdout="CPU\n" + data)
            with self.subTest(data=data), mock.patch.object(analyze.sys, "platform", "win32"), \
                    mock.patch.object(analyze.subprocess, "run", side_effect=[OSError(), result]):
                self.assertEqual(analyze._host_hardware(), ("CPU", None, None))
        invalid = [{"Name": "GPU", "DriverVersion": "bad"}]
        self.assertEqual(analyze._single_cim_gpu(invalid), ("GPU", None))

    def test_nvidia_smi_skips_video_controller_query(self):
        from unittest import mock
        smi = mock.Mock(returncode=0, stdout="NVIDIA GPU, 555.12\n")
        cpu = mock.Mock(returncode=0, stdout="CPU\n")
        with mock.patch.object(analyze.sys, "platform", "win32"), \
                mock.patch.object(analyze.subprocess, "run", side_effect=[smi, cpu]) as run:
            self.assertEqual(analyze._host_hardware(), ("CPU", "NVIDIA GPU", "555.12"))
        self.assertNotIn("Win32_VideoController", run.call_args.args[0][-1])

    def test_cpu_name_reads_cim(self):
        from unittest import mock
        result = mock.Mock(returncode=0, stdout="AMD Ryzen 7 5800X 8-Core Processor\n")
        with mock.patch.object(analyze.subprocess, "run", return_value=result):
            self.assertEqual(analyze._host_hardware()[0], "AMD Ryzen 7 5800X 8-Core Processor")

    def test_cpu_name_falls_back_on_error(self):
        from unittest import mock
        with mock.patch.object(analyze.subprocess, "run", side_effect=OSError("no powershell")):
            self.assertEqual(analyze._host_hardware()[0], analyze.platform.processor() or None)

    # -- schema ---------------------------------------------------------------------

    def test_schema_validation_for_all_statuses(self):
        schema = support.load_schema()
        cases = [
            ({}, 0, "pass"),
            ({"log_text": support.GOOD_LOG + "fatal exception: access violation\n"}, 1, "fail"),
            ({"omit": ("csv",)}, 2, "inconclusive"),
        ]
        for write_kwargs, expected_code, expected_status in cases:
            with self.subTest(status=expected_status):
                sub = tempfile.TemporaryDirectory(prefix="larp-analyze-schema-")
                self.addCleanup(sub.cleanup)
                paths = support.write_run(Path(sub.name), **write_kwargs)
                code, report, _ = support.run_analyze(paths)
                self.assertEqual(code, expected_code)
                self.assertEqual(report["status"], expected_status)
                support.validate(report, schema)


    def test_complete_summary_does_not_iterate_frame_intervals(self):
        class NoIterList(list):
            def __iter__(self):
                raise AssertionError("complete summary must not scan frame intervals")

        summary = {
            "fps": 60.0,
            "median_ms": 16.7,
            "p95_ms": 18.0,
            "p99_ms": 20.0,
            "max_ms": 35.0,
            "frames_over_250ms": 0,
            "frames_over_500ms": 0,
            "frames_over_1000ms": 0,
        }
        metrics = analyze.compute_metrics(summary, NoIterList([16.7]))
        self.assertEqual(metrics["fps"], 60.0)
        self.assertEqual(metrics["p95_ms"], 18.0)
        self.assertEqual(metrics["max_ms"], 35.0)

    def test_missing_hitch_counts_do_not_require_sorting(self):
        from unittest import mock

        summary = {
            "fps": 60.0,
            "median_ms": 16.7,
            "p95_ms": 18.0,
            "p99_ms": 20.0,
            "max_ms": 600.0,
            "frames_over_250ms": None,
            "frames_over_500ms": None,
            "frames_over_1000ms": None,
        }
        with mock.patch("builtins.sorted", side_effect=AssertionError("unexpected sort")):
            metrics = analyze.compute_metrics(summary, [16.7, 250.1, 600.0])
        self.assertEqual(metrics["frames_over_250ms"], 2)
        self.assertEqual(metrics["frames_over_500ms"], 1)
        self.assertEqual(metrics["frames_over_1000ms"], 0)

    def test_missing_max_does_not_require_sorting_when_percentiles_exist(self):
        from unittest import mock

        summary = {
            "fps": 60.0,
            "median_ms": 16.7,
            "p95_ms": 18.0,
            "p99_ms": 20.0,
            "max_ms": None,
            "frames_over_250ms": 0,
            "frames_over_500ms": 0,
            "frames_over_1000ms": 0,
        }
        with mock.patch("builtins.sorted", side_effect=AssertionError("unexpected sort")):
            metrics = analyze.compute_metrics(summary, [33.0, 16.0, 50.0])
        self.assertEqual(metrics["max_ms"], 50.0)


if __name__ == "__main__":
    unittest.main()
