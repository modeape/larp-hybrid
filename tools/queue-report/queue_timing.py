"""Summarize LARP_CARD_TIMES submission histograms over a UTC interval."""
import argparse
import json
import re
from pathlib import Path


def bins(text):
    # framewaits.rs omits trailing zero bins. The final bin includes all later work.
    values = [float(x) for x in text.split()]
    if len(values) > 48 or any(x < 0 for x in values):
        raise ValueError("Unexpected histogram layout")
    return sum(values), values[47] if len(values) == 48 else 0


def summarize(lines, start, end):
    counts = {"records": 0, "submits": 0}
    late = dict.fromkeys(counts, 0)
    frames = 0
    labels = {
        "execute_ms": "ExecuteCommandLists",
        "present_ms": "the present",
        "event_wait_ms": "blocking waits for a frame event",
    }
    sums = dict.fromkeys(labels, 0)
    covered = dict.fromkeys(labels, 0)
    for raw in lines:
        line = re.sub(r"\x1b\[[0-9;]*m", "", raw)
        if not start <= line[:19] < end or "framewaits:" not in line:
            continue
        match = re.search(r"per frame over (\d+) frames", line)
        if not match:
            continue
        n = int(match[1])
        if "draws and dispatches recorded: " in line:
            pair = line.split("draws and dispatches recorded: ", 1)[1]
            draws, submits = pair.split("; ExecuteCommandLists begun: ", 1)
            frames += n
            for key, text in (("records", draws), ("submits", submits)):
                total, tail = bins(text)
                counts[key] += n * total
                late[key] += n * tail
        elif "its calls as ms inside" in line:
            for key, label in labels.items():
                match = re.search(re.escape(label) + r" ([\d.]+) \(", line)
                if match:
                    covered[key] += n
                    sums[key] += n * float(match[1])
    if not frames:
        raise ValueError("No submission histograms in this UTC range")
    result = {"histogram_frames": frames, "duration_frames": covered}
    for key, total in counts.items():
        result[key + "_per_frame"] = round(total / frames, 3)
        result["approx_pct_" + key + "_from_ms_47"] = round(100 * late[key] / total, 1) if total else None
    for key, total in sums.items():
        result[key] = round(total / covered[key], 3) if covered[key] else None
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("start", help="UTC, inclusive")
    parser.add_argument("end", help="UTC, exclusive")
    args = parser.parse_args()
    with args.log.open(encoding="utf-8", errors="replace") as src:
        print(json.dumps(summarize(src, args.start, args.end), indent=2))
