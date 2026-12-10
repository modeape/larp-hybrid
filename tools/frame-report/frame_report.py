"""Summarize Larp windows. A median of window P95s is not a global percentile."""
import argparse
import csv
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import statistics

HOST = {
    "ms": r"fps, ([\d.]+) ms/frame",
    "prep": r"\(([\d.]+) ms preparing",
    "draws": r"(\d+) draws/frame",
    "dropped": r"dropped per frame: ([\d.]+)",
}
CARD = {
    "gpu": r"graphics queue ([\d.]+) ms",
    "unsent": r"a submission not yet sent ([\d.]+)",
    "queued": r"a submission sent and not begun ([\d.]+)",
    "copy_wait": r"behind a wait for the copy queue ([\d.]+)",
    "bvh": r"ray-tracing structure builds ([\d.]+)",
}
MEMORY = {
    "vram_used_mb": r"the card's own in use ([\d.]+) MB",
    "vram_budget_mb": r"the card's own in use [\d.]+ MB of a budget of ([\d.]+) MB",
    "shared_used_mb": r"the PC's shared with the card in use ([\d.]+) MB",
    "shared_budget_mb": r"the PC's shared with the card in use [\d.]+ MB of ([\d.]+) MB",
}


def number(line, pattern):
    match = re.search(pattern, line)
    return float(match[1]) if match else None


def timestamp(text):
    """Parse an explicitly zoned log or CLI timestamp at microsecond precision."""
    match = re.fullmatch(
        r"(\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d)(?:\.(\d{1,6}))?(Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)",
        text,
    )
    if not match:
        raise ValueError(f"expected ISO timestamp with Z or ±HH:MM, got {text!r}")
    clock, fraction, zone = match.groups()
    # Python 3.9 needs a numeric offset and a three- or six-digit fraction.
    if fraction:
        clock += "." + fraction.ljust(6, "0")
    try:
        return datetime.fromisoformat(clock + zone.replace("Z", "+00:00")).astimezone(timezone.utc)
    except (ValueError, OverflowError) as exc:
        raise ValueError(f"invalid timestamp {text!r}") from exc


def time_bound(text):
    """Keep the seventh fractional digit emitted by .NET's round-trip format."""
    match = re.fullmatch(r"(.+\.\d{6})(\d)(Z|[+-]\d\d:\d\d)", text)
    if match:
        return timestamp(match[1] + match[3]), int(match[2])
    return timestamp(text), 0


def log_encoding(path):
    """UTF-16 for a log that starts with its byte order mark, as Windows PowerShell writes it; else UTF-8."""
    with path.open("rb") as src:
        mark = src.read(2)
    # Both codecs drop the mark, which would otherwise precede the first timestamp.
    return "utf-16" if mark in (b"\xff\xfe", b"\xfe\xff") else "utf-8-sig"


def windows(lines, start=None, end=None, *, start_tick=0, end_tick=0):
    row = None
    for lineno, raw in enumerate(lines, 1):
        line = re.sub(r"\x1b\[[0-9;]*m", "", raw)
        if "times between presents over " in line:
            if row and row.get("ms"):
                yield row
            row = None
            try:
                instant = timestamp(line.split(maxsplit=1)[0])
            except ValueError as exc:
                raise ValueError(f"line {lineno}: {exc}") from exc
            # Log instants are whole microseconds. Truncating a bound can move a window across it.
            if ((start is not None and (instant, 0) < (start, start_tick)) or
                    (end is not None and (instant, 0) >= (end, end_tick))):
                continue
            count = number(line, r"presents over (\d+)")
            if not count or any(number(line, key + r" ([\d.]+)") is None
                                for key in ("median", "95th percentile", "longest")):
                continue
            row = dict(
                utc=instant.isoformat().replace("+00:00", "Z"),
                frames=int(count),
                p50=number(line, r"median ([\d.]+)"),
                p95=number(line, r"95th percentile ([\d.]+)"),
                worst=number(line, r"longest ([\d.]+)"),
            )
        elif row and "dropped per frame:" in line:
            if "ms" in row:
                # Another FPS report without a presents marker starts an untracked window.
                if row.get("ms"):
                    yield row
                row = None
                continue
            row.update({k: number(line, p) for k, p in HOST.items()})
        elif row and "card's time by what ran" in line:
            count = number(line, r"per frame over (\d+) frames")
            if count == row["frames"]:
                row.update({k: number(line, p) for k, p in CARD.items()})
        elif row and "card memory, the system's count:" in line:
            row.update({k: number(line, p) for k, p in MEMORY.items()})
    if row and row.get("ms"):
        yield row


def summarize(rows):
    if not rows:
        raise ValueError("No matching complete windows")

    def average(key):
        # Only the heaviest zones are printed. Missing is different from zero.
        pairs = [(r[key], r["frames"]) for r in rows if r.get(key) is not None]
        if not pairs:
            return None
        return round(sum(x * w for x, w in pairs) / sum(w for _, w in pairs), 3)

    def peak(key):
        values = [r[key] for r in rows if r.get(key) is not None]
        return round(max(values), 3) if values else None

    def peak_percent(used_key, budget_key):
        ratios = [
            100 * r[used_key] / r[budget_key]
            for r in rows
            if r.get(used_key) is not None and r.get(budget_key) not in (None, 0)
        ]
        return round(max(ratios), 2) if ratios else None

    metrics = {k: average(k) for k in (*HOST, *CARD)}
    memory = dict(
        peak_vram_used_mb=peak("vram_used_mb"),
        peak_vram_budget_percent=peak_percent("vram_used_mb", "vram_budget_mb"),
        peak_shared_used_mb=peak("shared_used_mb"),
        peak_shared_budget_percent=peak_percent("shared_used_mb", "shared_budget_mb"),
    )
    return dict(
        start=rows[0]["utc"],
        end=rows[-1]["utc"],
        windows=len(rows),
        frames=sum(r["frames"] for r in rows),
        fps=round(1000 / metrics["ms"], 2),
        median_window_p95=statistics.median(r["p95"] for r in rows),
        worst=max(r["worst"] for r in rows),
        **metrics,
        **memory,
        coverage={
            k: sum(r.get(k) is not None for r in rows)
            for k in (*metrics, *MEMORY)
        },
    )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("start", help="inclusive ISO timestamp with Z or a numeric offset")
    parser.add_argument("end", help="exclusive ISO timestamp with Z or a numeric offset")
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        start, end = time_bound(args.start), time_bound(args.end)
        if start >= end:
            parser.error("start must be earlier than end")
        with args.log.open(encoding=log_encoding(args.log), errors="replace") as src:
            rows = list(windows(src, start[0], end[0], start_tick=start[1], end_tick=end[1]))
    except (ValueError, OSError) as exc:
        parser.error(str(exc))
    if not rows:
        parser.error("No complete windows in this UTC range")
    result = summarize(rows)
    csv_path = args.output.parent / (args.output.name + ".csv")
    json_path = args.output.parent / (args.output.name + ".json")
    if csv_path.exists() or json_path.exists():
        parser.error("Choose a new output name")
    with csv_path.open("x", newline="", encoding="utf-8") as dest:
        writer = csv.DictWriter(dest, fieldnames=list(dict.fromkeys(k for r in rows for k in r)))
        writer.writeheader()
        writer.writerows(rows)
    out = json.dumps(result, indent=2)
    with json_path.open("x", encoding="utf-8") as dest:
        dest.write(out + "\n")
    print(out)
