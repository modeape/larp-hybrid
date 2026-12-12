"""Exercise the image comparison CLI with tiny generated PNGs."""

import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import unittest
import zlib

from PIL import Image

SCRIPT = Path(__file__).with_name("compare_frames.py")


class FrameComparisonTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.before = self.root / "before"
        self.after = self.root / "after"
        self.before.mkdir()
        self.after.mkdir()

    def compare(self, output, *args):
        return subprocess.run(
            [sys.executable, str(SCRIPT), str(self.before), str(self.after), str(output), *args],
            capture_output=True, text=True,
        )

    def test_pixel_tolerance_and_image_strip(self):
        frame = Image.new("RGBA", (2, 2), (30, 60, 90, 255))
        (self.before / "scene").mkdir()
        (self.after / "scene").mkdir()
        frame.save(self.before / "scene/frame.png")
        frame.putpixel((0, 0), (31, 60, 90, 255))
        frame.save(self.after / "scene/frame.png")

        strict = self.root / "strict"
        result = self.compare(strict)
        self.assertEqual(result.returncode, 1, result.stderr)
        report = json.loads((strict / "frames.json").read_text())
        self.assertEqual(report["failed_frames"], 1)
        changed = report["frames"][0]
        self.assertEqual(changed["changed_fraction"], 0.25)
        self.assertEqual(changed["mean_absolute_channel_error"], 0.0625)
        with Image.open(strict / changed["strip"]) as strip:
            self.assertEqual(strip.size, (6, 24))
            self.assertEqual(strip.getpixel((4, 22)), (4, 4, 4))

        result = self.compare(self.root / "tolerant", "--channel-tolerance", "1")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_missing_and_resized_frames(self):
        Image.new("RGB", (2, 2)).save(self.before / "missing.png")
        Image.new("RGB", (2, 2)).save(self.before / "resized.png")
        Image.new("RGB", (3, 2)).save(self.after / "resized.png")
        output = self.root / "report"
        result = self.compare(output)
        self.assertEqual(result.returncode, 1, result.stderr)
        rows = json.loads((output / "frames.json").read_text())["frames"]
        self.assertEqual([row["status"] for row in rows], ["missing-candidate", "size-mismatch"])

    def test_refuses_output_below_source_marker(self):
        for folder in (self.before, self.after):
            Image.new("RGB", (2, 2)).save(folder / "frame.png")
        protected = self.root / "checkout"
        protected.mkdir()
        (protected / ".larp-root").touch()
        result = self.compare(protected / "report")
        self.assertEqual(result.returncode, 2)
        self.assertIn("outside the source tree", result.stderr)
        self.assertFalse((protected / "report").exists())

    def assert_unsupported_depth(self):
        output = self.root / "report"
        result = self.compare(output)
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("unsupported PNG bit depth 16", result.stderr)
        self.assertFalse(output.exists())

    def test_rejects_16_bit_grayscale(self):
        for directory, value in ((self.before, 256), (self.after, 257)):
            Image.new("I;16", (8, 8), value).save(directory / "frame.png")
        self.assert_unsupported_depth()

    def test_rejects_16_bit_rgb(self):
        def chunk(kind, data):
            return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

        for directory, red in ((self.before, 256), (self.after, 257)):
            header = struct.pack(">IIBBBBB", 1, 1, 16, 2, 0, 0, 0)
            scanline = b"\0" + struct.pack(">HHH", red, 0, 0)
            png = b"\x89PNG\r\n\x1a\n"
            png += chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(scanline)) + chunk(b"IEND", b"")
            (directory / "frame.png").write_bytes(png)
        self.assert_unsupported_depth()
