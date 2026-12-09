import unittest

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

    def test_changed_layout(self):
        with self.assertRaises(ValueError):
            summarize([histogram(2, "1 " * 49, "0")], "2026", "2027")


if __name__ == "__main__":
    unittest.main()
