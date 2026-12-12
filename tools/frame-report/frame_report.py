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
    "gpu_wait_ms": r"; ([\d.]+) ms on the GPU",
    "gpu_busy_pct": r"the card about ([\d.]+)% busy",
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


_ANSI_RE = re.compile(r"\x1b\[[0-9;]*m")
# A physical line starting a new known log line (after ANSI has been stripped).
_NEW_LINE_RE = re.compile(
    r"(?:\d{4}-\d\d-\d\dT|\S+\.exe[ \t]+:[ \t]+|\+ (?:CategoryInfo|FullyQualifiedErrorId)|At line:"
    r"|\s*(?:INFO|WARN|WARNING|ERROR|DEBUG|TRACE)(?=\s|$))"
)
# Structure a continuation chunk of a marker/fps/card/memory line can carry, whatever its length.
_CONTINUATION_FRAGMENTS = (
    "times between presents over", "; change", "change from one to the next", "median", "95th percentile",
    "99th percentile", "longest", "shortest", "largest", "presents over",
    "ms/frame", "ms preparing", "draws/frame", "dropped per frame:",
    "per frame over", "graphics queue", "compute queue", "a submission not yet sent",
    "a submission sent and not begun", "behind a wait for the copy queue", "ray-tracing structure builds",
    "the card's own in use", "of a budget of", "the PC's shared with the card in use", "MB of",
)
_WORD_ENDINGS = frozenset({
    "about", "begun", "behind", "budget", "builds", "card", "change", "compute", "copy", "dropped", "for", "fps", "frame",
    "frames", "from", "graphics", "in", "largest", "longest", "median", "memory", "ms", "next", "not", "of", "one",
    "over", "per", "percentile", "presents", "queue", "ray-tracing", "sent", "shared", "shortest", "structure",
    "submission", "system", "the", "to", "use", "wait", "with", "yet", "mb",
})


def _starts_new_line(line):
    stripped = line.lstrip()
    if not stripped:
        return True
    if _NEW_LINE_RE.match(line) or _NEW_LINE_RE.match(stripped):
        return True
    if stripped.startswith(("card's time by what ran", "card memory, the system's count:", "gpu            ")):
        return True
    return re.match(r"[\d.]+ fps,", stripped) is not None


def _relevant(line):
    return ("times between presents over " in line or "dropped per frame:" in line
            or "card's time by what ran" in line or "card memory, the system's count:" in line
            or re.search(r"\bfps, [\d.]+ ms/frame\b", line) is not None)


def _incomplete(line):
    """Whether a relevant logical line is still missing a field its readers need, so its next chunk is owed."""
    if "times between presents over " in line:
        timing, sep, changes = line.partition("; change from one to the next:")
        if (not number(timing, r"presents over (\d+)")
                or any(number(timing, key + r" ([\d.]+)") is None for key in ("median", "95th percentile", "longest"))):
            return True
        if sep and number(changes, r"95th percentile ([\d.]+)") is None:
            return True
    if "card's time by what ran" in line:
        if (number(line, r"per frame over (\d+) frames") is None
                or all(number(line, p) is None for p in CARD.values())):
            return True
    if "card memory, the system's count:" in line:
        if any(number(line, p) is None for p in MEMORY.values()):
            return True
    if "dropped per frame:" in line or re.search(r"\bfps, [\d.]+ ms/frame\b", line):
        required = (HOST["ms"], HOST["draws"], HOST["dropped"])
        if any(number(line, p) is None for p in required):
            return True
    return False


def _join_needs_space(previous, physical):
    """Whether a wrapped join lost the space between the chunks (a word wrap), versus a hard break inside a word.

    A Tee-Object break keeps every character, so a space adjacent to the break survives on one side and this
    never fires for it. A word wrap consumes the breaking space: after ",;:" punctuation a space is owed, a
    number followed by a word owed one, and a letter boundary owed one when the previous chunk ends a whole
    word (a known ending, a contraction like "PC's", or a chunk shorter than the 79 floor a full-width break
    cannot produce). A break inside a word or number (letter+lowercase, digit+digit) gets none.
    """
    if not previous or not physical or previous[-1].isspace() or physical[0].isspace():
        return False
    before, after = previous[-1], physical[0]
    if before in ",;:":
        return after.isalnum()
    if before == "%" and after.isalpha():
        return True
    if before.isdigit() and after.isalpha():
        return True
    if previous.endswith("'s") and after.isalnum():
        return True
    if after == "(" and before.isalnum():
        match = re.search(r"[A-Za-z][A-Za-z-]*$", previous)
        return bool(match and (match.group(0).lower() in _WORD_ENDINGS or len(previous) < 79))
    if before.isalpha() and after.isalnum():
        match = re.search(r"[A-Za-z][A-Za-z-]*$", previous)
        if not match:
            return False
        return match.group(0).lower() in _WORD_ENDINGS or len(previous) < 79
    return False


def _joins(logical, previous, physical):
    return bool(physical.strip() and not _starts_new_line(physical) and _relevant(logical)
                and (len(previous) >= 79 or _incomplete(logical)
                     or any(fragment in physical for fragment in _CONTINUATION_FRAGMENTS)))


def _logical_lines(lines):
    """Yield (first physical lineno, logical line), undoing Tee-Object's breaks for the lines windows() reads.

    A chunk joins the previous marker/fps/card-time/card-memory logical line when it does not start a new
    known log line and any of: the previous physical line was 79+ visible characters (queue_timing's floor),
    the chunk carries a fragment of such a line, or the logical line is incomplete yet. This preprocessing
    covers all four line kinds windows() consumes, not only the window marker.
    """
    logical = None
    start = 1
    previous = ""
    for lineno, raw in enumerate(lines, 1):
        line = _ANSI_RE.sub("", raw.rstrip("\r\n"))
        if logical is None:
            logical, start = line, lineno
        elif _joins(logical, previous, line):
            if _join_needs_space(previous, line):
                logical += " "
            logical += line
        else:
            yield start, logical
            logical, start = line, lineno
        previous = line
    if logical is not None:
        yield start, logical


def windows(lines, start=None, end=None, *, start_tick=0, end_tick=0):
    row = None
    for lineno, line in _logical_lines(lines):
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
            timing, _, changes = line.partition("; change from one to the next:")
            count = number(timing, r"presents over (\d+)")
            if not count or any(number(timing, key + r" ([\d.]+)") is None
                                for key in ("median", "95th percentile", "longest")):
                continue
            row = dict(
                utc=instant.isoformat().replace("+00:00", "Z"),
                frames=int(count),
                interval_change_p95_ms=number(changes, r"95th percentile ([\d.]+)"),
                p50=number(timing, r"median ([\d.]+)"),
                p95=number(timing, r"95th percentile ([\d.]+)"),
                worst=number(timing, r"longest ([\d.]+)"),
            )
            total = re.search(r"\btotal interval (\d+) us\b", line)
            if total:
                row["present_us"] = int(total[1])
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

    def window_values(key):
        return [r[key] for r in rows if r.get(key) is not None]

    def window_percentile(key, fraction):
        values = sorted(window_values(key))
        if not values:
            return None
        rank = (len(values) - 1) * fraction
        lower = int(rank)
        upper = min(lower + 1, len(values) - 1)
        return round(
            values[lower] + (values[upper] - values[lower]) * (rank - lower),
            3,
        )

    changes = [r["interval_change_p95_ms"] for r in rows if r.get("interval_change_p95_ms") is not None]
    metrics = {k: average(k) for k in (*HOST, *CARD)}
    measured = [r for r in rows if r.get("present_us", 0) > 0]
    present_us = sum(r["present_us"] for r in measured)
    present_frames = sum(r["frames"] for r in measured)
    gpu_times = window_values("gpu_wait_ms")
    gpu_busy = window_values("gpu_busy_pct")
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
        present_fps=round(1_000_000 * present_frames / present_us, 2) if present_us else None,
        present_frames=present_frames,
        median_window_p95=statistics.median(r["p95"] for r in rows),
        median_window_gpu_wait_ms=statistics.median(gpu_times) if gpu_times else None,
        p95_window_gpu_wait_ms=window_percentile("gpu_wait_ms", 0.95),
        peak_window_gpu_wait_ms=max(gpu_times, default=None),
        median_window_gpu_busy_pct=statistics.median(gpu_busy) if gpu_busy else None,
        p95_window_gpu_busy_pct=window_percentile("gpu_busy_pct", 0.95),
        peak_window_gpu_busy_pct=max(gpu_busy, default=None),
        median_window_interval_change_p95_ms=statistics.median(changes) if changes else None,
        worst=max(r["worst"] for r in rows),
        **metrics,
        **memory,
        coverage={
            k: sum(r.get(k) is not None for r in rows)
            for k in (*metrics, *MEMORY, "interval_change_p95_ms")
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
