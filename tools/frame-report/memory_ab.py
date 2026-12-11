"""Compare two timestamped host-memory CSV captures.

The input needs `utc`, process private commit, a resident-memory field,
available physical memory, and system commit headroom. Optional host-allocation
and paging counters are compared when present. Private commit is not pagefile
I/O; this tool never infers paging from commit or working-set values.
"""
from __future__ import annotations

import argparse
import csv
import json
import math
import statistics
from pathlib import Path

from frame_report import timestamp

REQUIRED = (
    "private_commit_mb",
    "working_set_mb",
    "available_physical_mb",
    "commit_headroom_mb",
)
OPTIONAL = (
    "host_copies_mb",
    "snapshot_buffers_mb",
    "host_textures_mb",
    "upload_buffers_mb",
    "shared_buffers_mb",
    "card_buffers_mb",
    "page_reads_per_sec",
    "pages_input_per_sec",
    "page_writes_per_sec",
    "pages_output_per_sec",
    "pagefile_usage_percent",
    "swap_in_kib_per_sec",
    "swap_out_kib_per_sec",
    "memory_psi_some_avg10_percent",
    "memory_psi_full_avg10_percent",
)
LABELS = {
    "private_commit_mb": "Private commit (MB)",
    "working_set_mb": "Resident field (MB)",
    "available_physical_mb": "Available RAM (MB)",
    "commit_headroom_mb": "Commit headroom (MB)",
    "host_copies_mb": "Host copies (MB)",
    "snapshot_buffers_mb": "Snapshot buffers (MB)",
    "host_textures_mb": "Host textures (MB)",
    "upload_buffers_mb": "Upload buffers (MB)",
    "shared_buffers_mb": "Shared buffers (MB)",
    "card_buffers_mb": "Card buffers (MB)",
    "page_reads_per_sec": "Page reads (/s)",
    "pages_input_per_sec": "Pages input (/s)",
    "page_writes_per_sec": "Page writes (/s)",
    "pages_output_per_sec": "Pages output (/s)",
    "pagefile_usage_percent": "Pagefile use (%)",
    "swap_in_kib_per_sec": "Swap-in (KiB/s)",
    "swap_out_kib_per_sec": "Swap-out (KiB/s)",
    "memory_psi_some_avg10_percent": "PSI some avg10 (%)",
    "memory_psi_full_avg10_percent": "PSI full avg10 (%)",
}


def load_samples(path: Path) -> list[dict]:
    """Load a memory CSV, preserving missing optional counters as unknown."""
    with path.open(newline="", encoding="utf-8-sig") as source:
        reader = csv.DictReader(source)
        fieldnames = reader.fieldnames or ()
        seen = set()
        duplicates = set()
        for name in fieldnames:
            if name in seen:
                duplicates.add(name)
            seen.add(name)
        if duplicates:
            names = ", ".join(repr(name) for name in sorted(duplicates))
            raise ValueError(f"{path}: duplicate CSV columns: {names}")

        missing = {"utc", *REQUIRED} - seen
        if missing:
            raise ValueError(f"{path}: missing required columns: {', '.join(sorted(missing))}")

        samples = []
        previous = None
        for line, row in enumerate(reader, 2):
            if None in row:
                raise ValueError(f"{path}: line {line}: too many CSV columns")
            if not any(value and value.strip() for value in row.values()):
                continue
            try:
                instant = timestamp(row["utc"])
            except (TypeError, ValueError) as exc:
                raise ValueError(f"{path}: line {line}: {exc}") from exc
            if previous is not None and instant <= previous:
                raise ValueError(f"{path}: line {line}: timestamps must be strictly increasing")
            previous = instant

            sample = {"utc": instant}
            for field in (*REQUIRED, *OPTIONAL):
                raw = row.get(field)
                if raw is None or not raw.strip():
                    sample[field] = None
                    continue
                try:
                    value = float(raw)
                except ValueError as exc:
                    raise ValueError(f"{path}: line {line}: {field} is not a number") from exc
                if not math.isfinite(value) or value < 0:
                    raise ValueError(f"{path}: line {line}: {field} must be finite and non-negative")
                sample[field] = value
            samples.append(sample)

    if not samples:
        raise ValueError(f"{path}: no memory samples")
    return samples


def percentile(values: list[float], fraction: float) -> float:
    """Linearly interpolate a percentile without adding a dependency."""
    ordered = sorted(values)
    position = (len(ordered) - 1) * fraction
    lower = int(position)
    upper = min(lower + 1, len(ordered) - 1)
    weight = position - lower
    return ordered[lower] * (1 - weight) + ordered[upper] * weight


def summarize(samples: list[dict]) -> dict:
    """Summarize one capture; missing optional fields stay null."""
    first, last = samples[0]["utc"], samples[-1]["utc"]
    metrics = {}
    coverage = {}
    for field in (*REQUIRED, *OPTIONAL):
        values = [sample[field] for sample in samples if sample[field] is not None]
        coverage[field] = len(values)
        if not values:
            metrics[field] = None
        elif field in ("available_physical_mb", "commit_headroom_mb"):
            metrics[field] = {
                "median": round(statistics.median(values), 2),
                "p05": round(percentile(values, 0.05), 2),
                "min": round(min(values), 2),
            }
        else:
            metrics[field] = {
                "median": round(statistics.median(values), 2),
                "p95": round(percentile(values, 0.95), 2),
                "max": round(max(values), 2),
            }
    return {
        "start": first.isoformat().replace("+00:00", "Z"),
        "end": last.isoformat().replace("+00:00", "Z"),
        "duration_seconds": round((last - first).total_seconds(), 3),
        "samples": len(samples),
        "coverage": coverage,
        "metrics": metrics,
    }


def compare(before: list[dict], after: list[dict]) -> dict:
    """Compare independent captures; do not assume their timestamps align."""
    left, right = summarize(before), summarize(after)
    deltas = {}
    for field in (*REQUIRED, *OPTIONAL):
        old, new = left["metrics"][field], right["metrics"][field]
        if old is None or new is None:
            deltas[field] = None
            continue
        deltas[field] = {key: round(new[key] - old[key], 2) for key in old}
    return {"before": left, "after": right, "delta_after_minus_before": deltas}


def render(result: dict) -> str:
    """Render a compact table; positive/negative deltas are not labeled good/bad."""
    lines = [
        "Metric                          Before median   After median       Delta   "
        "Before bound   After bound",
        "-" * 91,
    ]
    left = result["before"]["metrics"]
    right = result["after"]["metrics"]
    deltas = result["delta_after_minus_before"]
    for field in (*REQUIRED, *OPTIONAL):
        old, new, delta = left[field], right[field], deltas[field]
        if old is None or new is None:
            continue
        bound = "min" if field in ("available_physical_mb", "commit_headroom_mb") else "max"
        lines.append(
            f"{LABELS[field]:28} {old['median']:>13.2f} {new['median']:>14.2f} "
            f"{delta['median']:>10.2f} {old[bound]:>14.2f} {new[bound]:>12.2f}"
        )
    lines.extend([
        "",
        f"Before: {result['before']['samples']} samples / {result['before']['duration_seconds']:.1f} s",
        f"After:  {result['after']['samples']} samples / {result['after']['duration_seconds']:.1f} s",
        "Delta = after - before. Commit is not pagefile I/O; paging conclusions require explicit paging counters.",
    ])
    return "\n".join(lines)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("before", type=Path, help="memory CSV from the baseline run")
    parser.add_argument("after", type=Path, help="memory CSV from the changed run")
    parser.add_argument("--json", type=Path, help="write the full comparison to a new JSON file")
    args = parser.parse_args(argv)
    try:
        result = compare(load_samples(args.before), load_samples(args.after))
        if args.json:
            with args.json.open("x", encoding="utf-8") as destination:
                json.dump(result, destination, indent=2)
                destination.write("\n")
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    print(render(result))


if __name__ == "__main__":
    main()
