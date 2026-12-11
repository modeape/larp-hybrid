import csv
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import memory_ab


FIELDS = (
    "utc",
    "private_commit_mb",
    "working_set_mb",
    "available_physical_mb",
    "commit_headroom_mb",
    "host_copies_mb",
    "page_reads_per_sec",
    "pages_input_per_sec",
    "pagefile_usage_percent",
)


def write_capture(path, rows):
    with path.open("w", newline="", encoding="utf-8") as destination:
        writer = csv.DictWriter(destination, fieldnames=FIELDS)
        writer.writeheader()
        writer.writerows(rows)


class MemoryABTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.root = Path(self.folder.name)
        self.before = self.root / "before.csv"
        self.after = self.root / "after.csv"
        before_values = [
            (100, 80, 1000, 2000, 30, 20, 40, 75),
            (200, 150, 800, 1800, 40, 30, 60, 80),
            (300, 240, 600, 1500, 50, 40, 80, 90),
        ]
        after_values = [
            (90, 70, 1200, 2200, 25, 10, 20, 60),
            (160, 130, 1000, 2000, 35, 15, 30, 65),
            (240, 200, 900, 1800, 45, 20, 40, 70),
        ]
        for path, values, day in ((self.before, before_values, "01"),
                                  (self.after, after_values, "02")):
            write_capture(path, [
                {"utc": f"2026-01-{day}T00:00:0{i}Z", **dict(zip(FIELDS[1:], row))}
                for i, row in enumerate(values)
            ])

    def tearDown(self):
        self.folder.cleanup()

    def test_comparison_reports_medians_bounds_and_paging_deltas(self):
        result = memory_ab.compare(
            memory_ab.load_samples(self.before), memory_ab.load_samples(self.after)
        )
        old = result["before"]["metrics"]
        new = result["after"]["metrics"]
        delta = result["delta_after_minus_before"]
        self.assertEqual(old["private_commit_mb"]["median"], 200)
        self.assertEqual(new["private_commit_mb"]["median"], 160)
        self.assertEqual(delta["private_commit_mb"]["median"], -40)
        self.assertEqual(old["private_commit_mb"]["max"], 300)
        self.assertEqual(new["private_commit_mb"]["max"], 240)
        self.assertEqual(old["available_physical_mb"]["min"], 600)
        self.assertEqual(new["available_physical_mb"]["min"], 900)
        self.assertEqual(delta["available_physical_mb"]["min"], 300)
        self.assertEqual(delta["page_reads_per_sec"]["max"], -20)
        self.assertEqual(delta["pagefile_usage_percent"]["max"], -20)
        self.assertEqual(result["before"]["duration_seconds"], 2)
        self.assertEqual(result["after"]["samples"], 3)
        self.assertEqual(result["before"]["coverage"]["page_reads_per_sec"], 3)

    def test_missing_optional_counters_stay_unknown(self):
        path = self.root / "minimal.csv"
        with path.open("w", newline="", encoding="utf-8") as destination:
            writer = csv.DictWriter(destination, fieldnames=("utc", *memory_ab.REQUIRED))
            writer.writeheader()
            writer.writerow({"utc": "2026-01-01T00:00:00Z", **dict.fromkeys(memory_ab.REQUIRED, "1")})
        result = memory_ab.summarize(memory_ab.load_samples(path))
        self.assertIsNone(result["metrics"]["host_copies_mb"])
        self.assertIsNone(result["metrics"]["page_reads_per_sec"])
        self.assertEqual(result["coverage"]["page_reads_per_sec"], 0)

    def test_rejects_non_monotonic_timestamps_and_negative_metrics(self):
        duplicate = self.root / "duplicate.csv"
        write_capture(duplicate, [
            {"utc": "2026-01-01T00:00:00Z", "private_commit_mb": 1,
             "working_set_mb": 1, "available_physical_mb": 1,
             "commit_headroom_mb": 1},
            {"utc": "2026-01-01T00:00:00Z", "private_commit_mb": 1,
             "working_set_mb": 1, "available_physical_mb": 1,
             "commit_headroom_mb": 1},
        ])
        with self.assertRaisesRegex(ValueError, "strictly increasing"):
            memory_ab.load_samples(duplicate)

        negative = self.root / "negative.csv"
        write_capture(negative, [{
            "utc": "2026-01-01T00:00:00Z", "private_commit_mb": -1,
            "working_set_mb": 1, "available_physical_mb": 1,
            "commit_headroom_mb": 1,
        }])
        with self.assertRaisesRegex(ValueError, "non-negative"):
            memory_ab.load_samples(negative)

    def test_missing_required_column_is_rejected(self):
        path = self.root / "bad-schema.csv"
        path.write_text("utc,private_commit_mb\n2026-01-01T00:00:00Z,10\n", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "missing required columns"):
            memory_ab.load_samples(path)

    def test_rejects_duplicate_headers_before_dict_reader_overwrites_values(self):
        cases = (
            (
                "duplicate-required-header.csv",
                ("utc", "private_commit_mb", "private_commit_mb", "working_set_mb",
                 "available_physical_mb", "commit_headroom_mb"),
                ("2026-01-01T00:00:00Z", "200", "20", "1", "1", "1"),
                "private_commit_mb",
            ),
            (
                "duplicate-optional-header.csv",
                ("utc", *memory_ab.REQUIRED, "host_copies_mb", "host_copies_mb"),
                ("2026-01-01T00:00:00Z", "1", "1", "1", "1", "200", "20"),
                "host_copies_mb",
            ),
        )
        for filename, headers, values, duplicate in cases:
            with self.subTest(header=duplicate):
                path = self.root / filename
                with path.open("w", newline="", encoding="utf-8") as destination:
                    writer = csv.writer(destination)
                    writer.writerow(headers)
                    writer.writerow(values)
                with self.assertRaisesRegex(
                    ValueError, f"duplicate CSV columns.*{duplicate}"
                ):
                    memory_ab.load_samples(path)

    def test_rejects_extra_csv_columns_and_non_finite_values(self):
        extra = self.root / "extra.csv"
        extra.write_text(
            "utc,private_commit_mb,working_set_mb,available_physical_mb,commit_headroom_mb\n"
            "2026-01-01T00:00:00Z,1,1,1,1,unexpected\n",
            encoding="utf-8",
        )
        with self.assertRaisesRegex(ValueError, "too many CSV columns"):
            memory_ab.load_samples(extra)

        non_finite = self.root / "non-finite.csv"
        write_capture(non_finite, [{
            "utc": "2026-01-01T00:00:00Z", "private_commit_mb": "nan",
            "working_set_mb": 1, "available_physical_mb": 1,
            "commit_headroom_mb": 1,
        }])
        with self.assertRaisesRegex(ValueError, "finite and non-negative"):
            memory_ab.load_samples(non_finite)

    def test_cli_writes_json_and_refuses_overwrite(self):
        output = self.root / "comparison.json"
        command = [sys.executable, str(Path(memory_ab.__file__)),
                   str(self.before), str(self.after), "--json", str(output)]
        first = subprocess.run(command, check=True, capture_output=True, text=True)
        self.assertIn("Delta = after - before", first.stdout)
        self.assertEqual(json.loads(output.read_text(encoding="utf-8"))["before"]["samples"], 3)
        second = subprocess.run(command, capture_output=True, text=True)
        self.assertEqual(second.returncode, 2)
        self.assertIn("File exists", second.stderr)


if __name__ == "__main__":
    unittest.main()
