"""Summarize LARP_CARD_TIMES submission histograms over a UTC interval."""
import argparse
import json
import re
from datetime import datetime, timezone
from pathlib import Path


def log_encoding(path):
    """UTF-16 for a log that starts with its byte order mark, as Windows PowerShell writes it; else UTF-8."""
    with path.open("rb") as src:
        mark = src.read(2)
    # Both codecs drop the mark, which would otherwise precede the first timestamp.
    return "utf-16" if mark in (b"\xff\xfe", b"\xfe\xff") else "utf-8-sig"


def bins(text):
    # framewaits.rs omits trailing zero bins. The final bin includes all later work.
    values = [float(x) for x in text.split()]
    if len(values) > 48 or any(x < 0 for x in values):
        raise ValueError("Unexpected histogram layout")
    return sum(values), values[47] if len(values) == 48 else 0


def utc_bound(text):
    """A bound as the log's UTC text. One with Z or ±HH:MM, as frame_report takes, is moved to UTC; any other
    (a bare UTC time, or a prefix such as "2026") is compared as it is written."""
    match = re.fullmatch(r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(\.\d{1,6})?(Z|[+-]\d\d:\d\d)", text)
    if not match:
        return text
    clock, fraction, zone = match.groups()
    # Python 3.9 takes a numeric offset only.
    instant = datetime.fromisoformat(clock + zone.replace("Z", "+00:00")).astimezone(timezone.utc)
    return instant.strftime("%Y-%m-%dT%H:%M:%S") + (fraction or "")


def summarize(lines, start, end):
    start, end = utc_bound(start), utc_bound(end)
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
        # Each bound against as much of the line as it writes, so a bound's fraction of a second counts.
        if not (start <= line[:len(start)] and line[:len(end)] < end) or "framewaits:" not in line:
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
    parser.add_argument("start", help="inclusive: UTC, or ISO with Z or a numeric offset")
    parser.add_argument("end", help="exclusive: UTC, or ISO with Z or a numeric offset")
    args = parser.parse_args()
    with args.log.open(encoding=log_encoding(args.log), errors="replace") as src:
        print(json.dumps(summarize(src, args.start, args.end), indent=2))
