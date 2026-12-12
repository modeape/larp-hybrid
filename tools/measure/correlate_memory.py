#!/usr/bin/env python3
"""Correlate timestamped LARP log events with Windows memory-counter samples.

Accepts the UTC CSV emitted by sample_memory.py or an English/German-counter PerfMon CSV.
PDH timestamps use the header's timezone bias; other naive timestamps require an explicit offset.
Only timestamped diagnostic log lines are included by default.
"""

from __future__ import annotations

import argparse
import bisect
import csv
import io
import json
import math
import re
import sys
import unicodedata
from datetime import datetime, timedelta, timezone
from pathlib import Path

from analyze import read_text, redact

SCHEMA = "larp-memory-correlation@1"
ANSI_RE = re.compile(r"\x1b\[[0-?]*[ -/]*[@-~]")
LOG_TIMESTAMP_RE = re.compile(
    r"^\s*(?P<timestamp>\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}"
    r"(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2}))\s+(?P<message>.*)$"
)
DIAGNOSTIC_RE = re.compile(
    r"\b(?:WARN(?:ING)?|ERROR)\b|device.removed|device.hung|"
    r"command list|pagefile|paging|memory|streamed memory|"
    r"host copies|page fault|submissions started|objects waiting",
    re.IGNORECASE,
)

METRIC_ALIASES = {
    "process_private_bytes": ("process_private_bytes", "privatebytes", "privateusage"),
    "process_working_set_bytes": ("process_working_set_bytes", "workingset"),
    "process_private_working_set_bytes": ("process_private_working_set_bytes", "workingsetprivate"),
    "process_page_faults": ("process_page_faults", "pagefaultcount"),
    "disk_read_bytes_per_sec": ("disk_read_bytes_per_sec", "diskreadbytespersec"),
    "disk_read_latency_ms": ("disk_read_latency_ms", "diskreadlatencyms"),
    "commit_used_bytes": (
        "commit_used_bytes",
        "committedbytes",
        "committotal",
        "zugesichertebytes",
    ),
    "commit_limit_bytes": (
        "commit_limit_bytes",
        "commitlimit",
        "zusagegrenze",
    ),
    "physical_available_bytes": (
        "physical_available_bytes",
        "physicalavailablebytes",
        "availablembytes",
        "verfugbaremb",
    ),
    "pages_input_per_sec": (
        "pages_input_per_sec",
        "pagesinputpersec",
        "pagesinputsec",
        "seiteneingabes",
    ),
    "page_reads_per_sec": (
        "page_reads_per_sec",
        "pagereadspersec",
        "pagereadssec",
        "seitenlesevorganges",
    ),
    "pagefile_usage_percent": (
        "pagefile_usage_percent",
        "pagingfiletotalusage",
        "pagingfileusagepercent",
    ),
}


def _normalize_column(value: str) -> str:
    decomposed = unicodedata.normalize("NFKD", value.casefold())
    ascii_value = decomposed.encode("ascii", "ignore").decode("ascii")
    return re.sub(r"[^a-z0-9]", "", ascii_value)


def _counter_leaf(value: str) -> str:
    """Normalize the terminal counter name, ignoring machine and instance path."""
    return _normalize_column(value.rsplit("\\", 1)[-1])



def parse_timezone_offset(value: str | None) -> timezone | None:
    """Parse an explicit ±HH:MM offset for CSV timestamps without a zone."""
    if value is None:
        return None
    match = re.fullmatch(r"([+-])(\d{2}):(\d{2})", value.strip())
    if not match:
        raise ValueError("timezone offset must use ±HH:MM, for example +03:00")
    hours, minutes = int(match.group(2)), int(match.group(3))
    if hours > 23 or minutes > 59:
        raise ValueError("timezone offset is outside the valid range")
    delta = timedelta(hours=hours, minutes=minutes)
    if match.group(1) == "-":
        delta = -delta
    return timezone(delta)


def parse_timestamp(value: str, assume_timezone: timezone | None = None) -> datetime:
    """Parse ISO-8601 or Windows PerfMon local time and return aware UTC."""
    raw = value.strip()
    parsed = None
    try:
        parsed = datetime.fromisoformat(raw.replace("Z", "+00:00"))
    except ValueError:
        for pattern in (
            "%m/%d/%Y %H:%M:%S.%f",
            "%m/%d/%Y %H:%M:%S",
            "%m/%d/%Y %I:%M:%S.%f %p",
            "%m/%d/%Y %I:%M:%S %p",
        ):
            try:
                parsed = datetime.strptime(raw, pattern)
                break
            except ValueError:
                continue
    if parsed is None:
        raise ValueError(f"invalid timestamp: {value!r}")
    if parsed.tzinfo is None:
        if assume_timezone is None:
            raise ValueError(
                f"timestamp has no timezone: {value!r}; pass --timezone-offset for local CSV time"
            )
        parsed = parsed.replace(tzinfo=assume_timezone)
    return parsed.astimezone(timezone.utc)

def _metric_columns(fieldnames: list[str]) -> dict[str, str]:
    normalized = {name: _normalize_column(name) for name in fieldnames}
    counter_names = {name: _counter_leaf(name) for name in fieldnames}
    found: dict[str, str] = {}
    for metric, aliases in METRIC_ALIASES.items():
        normalized_aliases = {_normalize_column(alias) for alias in aliases}
        matches = [
            name
            for name in fieldnames
            if normalized[name] in normalized_aliases
            or counter_names[name] in normalized_aliases
            or (
                metric == "pagefile_usage_percent"
                and counter_names[name] == "usage"
                and "pagingfile" in normalized[name]
            )
        ]
        if len(matches) > 1:
            raise ValueError(
                f"multiple CSV columns match {metric}: {', '.join(matches)}; "
                "include only one process instance per counter"
            )
        if matches:
            found[metric] = matches[0]
    return found


def load_memory_samples(
    path: Path, assume_timezone: timezone | None = None
) -> list[dict]:
    """Read sample_memory.py, ordinary timestamped, or standard PDH CSV data."""
    text = read_text(path)
    pdh = text.lstrip("\ufeff").startswith('"(PDH-CSV')
    records: list[tuple[str, dict, timezone | None]] = []
    if pdh:
        rows = list(csv.reader(io.StringIO(text)))
        if not rows or len(rows[0]) < 2:
            raise ValueError("PDH CSV has no counter header")
        header = rows[0]
        fieldnames = ["timestamp", *header[1:]]
        zone = assume_timezone
        if zone is None:
            # PDH stores Windows TIME_ZONE_INFORMATION.Bias (UTC minus local).
            match = re.search(r"\((-?\d{1,4})\)\s*$", header[0])
            if match:
                zone = timezone(timedelta(minutes=-int(match.group(1))))
        for line_number, values in enumerate(rows[1:], start=2):
            if not values or not any(value.strip() for value in values):
                continue
            if len(values) != len(fieldnames):
                raise ValueError(
                    f"PDH CSV row {line_number} has {len(values)} fields; expected {len(fieldnames)}"
                )
            records.append((values[0], dict(zip(fieldnames[1:], values[1:])), zone))
    else:
        reader = csv.DictReader(io.StringIO(text))
        if not reader.fieldnames:
            raise ValueError("memory CSV has no header")
        fieldnames = reader.fieldnames
        names = {name: _normalize_column(name) for name in fieldnames}
        timestamp_column = next(
            (
                name
                for wanted in ("timestamputc", "timestamp", "datetime", "time")
                for name, normalized in names.items()
                if normalized == wanted
            ),
            None,
        )
        if timestamp_column is None:
            raise ValueError("memory CSV needs timestamp_utc, timestamp, datetime, or time")
        records = [
            (row.get(timestamp_column, ""), row, assume_timezone)
            for row in reader
        ]

    metric_columns = _metric_columns(fieldnames)
    if not metric_columns:
        if pdh:
            raise ValueError(
                "PDH CSV has no recognized English/German memory counters; "
                "use sample_memory.py for language-independent capture"
            )
        raise ValueError("memory CSV has no recognized memory counters")
    counter_names = {name: _counter_leaf(name) for name in fieldnames}
    samples: list[dict] = []
    for line_number, (raw_timestamp, row, zone) in enumerate(records, start=2):
        if not raw_timestamp:
            continue
        timestamp = parse_timestamp(raw_timestamp, zone)
        sample: dict = {"timestamp_utc": timestamp}
        for metric, column in metric_columns.items():
            raw = (row.get(column) or "").strip()
            try:
                value = float(raw) if raw else None
            except ValueError as exc:
                raise ValueError(
                    f"invalid {metric} value on CSV row {line_number}: {raw!r}"
                ) from exc
            if value is not None and not math.isfinite(value):
                value = None
            if metric == "physical_available_bytes" and value is not None:
                if counter_names[column] in {"availablembytes", "verfugbaremb"}:
                    value *= 1024 * 1024
            sample[metric] = value
        used, limit = sample.get("commit_used_bytes"), sample.get("commit_limit_bytes")
        sample["commit_headroom_bytes"] = (
            max(0.0, limit - used) if used is not None and limit is not None else None
        )
        samples.append(sample)
    if not samples:
        raise ValueError("memory CSV contains no timestamped samples")
    samples.sort(key=lambda sample: sample["timestamp_utc"])
    return samples

def load_log_events(path: Path, all_events: bool = False) -> list[dict]:
    """Extract timestamped diagnostic lines and redact personal paths."""
    events: list[dict] = []
    for line_number, raw_line in enumerate(read_text(path).splitlines(), start=1):
        line = ANSI_RE.sub("", raw_line)
        match = LOG_TIMESTAMP_RE.match(line)
        if match is None:
            continue
        message = match.group("message")
        if not all_events and not DIAGNOSTIC_RE.search(message):
            continue
        lowered = message.casefold()
        if "error" in lowered or "device removed" in lowered or "device hung" in lowered:
            kind = "error"
        elif "warn" in lowered or "warning" in lowered:
            kind = "warning"
        elif "memory" in lowered or "pagefile" in lowered or "paging" in lowered:
            kind = "memory"
        else:
            kind = "diagnostic"
        events.append(
            {
                "timestamp_utc": parse_timestamp(match.group("timestamp")),
                "line": line_number,
                "kind": kind,
                "message": redact(message),
            }
        )
    return events


def _iso(timestamp: datetime) -> str:
    return timestamp.isoformat(timespec="milliseconds").replace("+00:00", "Z")


def correlate(
    events: list[dict], samples: list[dict], window_seconds: float = 2.0
) -> dict:
    """Attach the nearest sample only when it falls inside the stated window."""
    if not samples:
        raise ValueError("at least one memory sample is required")
    if window_seconds < 0 or not math.isfinite(window_seconds):
        raise ValueError("window_seconds must be a finite non-negative number")
    ordered = sorted(samples, key=lambda sample: sample["timestamp_utc"])
    times = [sample["timestamp_utc"] for sample in ordered]
    window = window_seconds * 1000
    correlated: list[dict] = []
    for event in events:
        at = event["timestamp_utc"]
        index = bisect.bisect_left(times, at)
        candidates = ordered[max(0, index - 1) : min(len(ordered), index + 1)]
        nearest = min(candidates, key=lambda sample: abs((sample["timestamp_utc"] - at).total_seconds()))
        delta_ms = abs((nearest["timestamp_utc"] - at).total_seconds()) * 1000
        sample_data = None
        if delta_ms <= window:
            sample_data = {
                key: value
                for key, value in nearest.items()
                if key != "timestamp_utc"
            }
            sample_data["timestamp_utc"] = _iso(nearest["timestamp_utc"])
        correlated.append(
            {
                "timestamp_utc": _iso(at),
                "line": event["line"],
                "kind": event["kind"],
                "message": event["message"],
                "sample_delta_ms": round(delta_ms, 1) if sample_data is not None else None,
                "nearest_memory_sample": sample_data,
            }
        )
    return {
        "schema": SCHEMA,
        "window_seconds": window_seconds,
        "sample_count": len(ordered),
        "event_count": len(correlated),
        "summary": summarize(ordered),
        "events": correlated,
    }


def _mib(value: float | None) -> float | None:
    return round(value / (1024 * 1024), 2) if value is not None else None


def summarize(samples: list[dict]) -> dict:
    """Summarize only counters that were actually available."""
    def values(key: str) -> list[float]:
        return [
            float(sample[key])
            for sample in samples
            if isinstance(sample.get(key), (int, float)) and math.isfinite(sample[key])
        ]

    def peak_mib(key: str) -> float | None:
        found = values(key)
        return _mib(max(found)) if found else None

    def floor_mib(key: str) -> float | None:
        found = values(key)
        return _mib(min(found)) if found else None

    faults = values("process_page_faults")
    return {
        "peak_process_private_mib": peak_mib("process_private_bytes"),
        "peak_process_working_set_mib": peak_mib("process_working_set_bytes"),
        "peak_process_private_working_set_mib": peak_mib("process_private_working_set_bytes"),
        "peak_system_commit_mib": peak_mib("commit_used_bytes"),
        "min_commit_headroom_mib": floor_mib("commit_headroom_bytes"),
        "min_physical_available_mib": floor_mib("physical_available_bytes"),
        "peak_pages_input_per_sec": max(values("pages_input_per_sec"), default=None),
        "peak_page_reads_per_sec": max(values("page_reads_per_sec"), default=None),
        "peak_pagefile_usage_percent": max(values("pagefile_usage_percent"), default=None),
        "peak_disk_read_mib_per_sec": _mib(max(values("disk_read_bytes_per_sec"), default=None)),
        "peak_disk_read_latency_ms": max(values("disk_read_latency_ms"), default=None),
        "process_page_faults_delta": int(faults[-1] - faults[0]) if len(faults) >= 2 else None,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Correlate LARP memory/pagefile samples with timestamped play.log diagnostics."
    )
    parser.add_argument("play_log", type=Path, help="LARP play.log (UTF-8 or UTF-16)")
    parser.add_argument("memory_csv", type=Path, help="memory CSV with ISO-8601 timestamps")
    parser.add_argument(
        "--timezone-offset",
        help="explicit offset for naive local CSV timestamps, e.g. +03:00 (never guessed)",
    )
    parser.add_argument(
        "--window-seconds",
        type=float,
        default=2.0,
        help="maximum distance from a log event to a memory sample (default: 2)",
    )
    parser.add_argument("--all-events", action="store_true", help="include every timestamped log line")
    parser.add_argument("--output", type=Path, help="write JSON here instead of stdout")
    args = parser.parse_args(argv)
    try:
        assume_timezone = parse_timezone_offset(args.timezone_offset)
        samples = load_memory_samples(args.memory_csv, assume_timezone)
        events = load_log_events(args.play_log, args.all_events)
        report = correlate(events, samples, args.window_seconds)
        encoded = json.dumps(report, indent=2, ensure_ascii=False, allow_nan=False) + "\n"
        if args.output:
            args.output.write_text(encoded, encoding="utf-8", newline="\n")
        else:
            sys.stdout.write(encoded)
    except (OSError, ValueError, csv.Error) as exc:
        parser.error(str(exc))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
