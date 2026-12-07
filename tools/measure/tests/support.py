"""Shared helpers for the tools/measure analyzer tests.

Everything here is synthetic: temp dirs, fake summaries, fake PresentMon CSVs
and fake logs.  No GPU, no PresentMon binary, no game.  ``host_info`` and the
hostname used for redaction are patched so results do not depend on the
machine running the tests.

``validate`` is a small JSON-Schema checker covering exactly the keywords used
by ``report.schema.json`` (type, required, properties, additionalProperties,
items, enum, const, pattern, minLength, minimum, maximum, anyOf, local $ref),
so the tests stay stdlib-only.
"""

from __future__ import annotations

import hashlib
import json
import platform
import re
import sys
from pathlib import Path
from unittest import mock

MEASURE_DIR = Path(__file__).resolve().parent.parent
if str(MEASURE_DIR) not in sys.path:
    sys.path.insert(0, str(MEASURE_DIR))

import analyze  # noqa: E402

SCHEMA_PATH = MEASURE_DIR / "report.schema.json"

FAKE_HOST = {
    "gpu": "Test GPU",
    "driver": "551.86",
    "cpu": "Test CPU",
    "ram_bytes": 34359738368,
    "os": "Windows-10-10.0.19041-SP0",
    "windows_build": "10.0.19041",
    "python": platform.python_version(),
}
FAKE_HOSTNAME = "TESTHOST"

GOOD_LOG = (
    "2026-12-06T12:00:00Z INFO larp 0.1.0 build abc123 console series-s\n"
    "2026-12-06T12:00:05Z INFO larp_gpu::host: 60 fps, 16.7 ms/frame 1500 draws/frame\n"
    "2026-12-06T12:00:10Z INFO pipelines: every queued one is made, the title gets its input\n"
    "2026-12-06T12:05:00Z INFO title exited with 0\n"
)

CSV_HEADER_LEGACY = "Application,ProcessID,SwapChainAddress,PresentMode,MsBetweenPresents,TimeInMs"
CSV_HEADER_V2 = "Application,ProcessID,SwapChainAddress,PresentMode,MsBetweenPresents,CPUStartTime"
CSV_HEADER_V2_MS = "Application,ProcessID,SwapChainAddress,PresentMode,MsBetweenPresents,CPUStartTimeInMs"
CSV_HEADER_V1 = "Application,ProcessID,SwapChainAddress,PresentMode,MsBetweenPresents,TimeInSeconds"
CSV_HEADER_NO_TIME = "Application,ProcessID,SwapChainAddress,PresentMode,MsBetweenPresents"
# Current PresentMon 2.x default: the tests should not model the legacy shape
# as the common case.
CSV_HEADER = CSV_HEADER_V2


# ---------------------------------------------------------------------------
# Minimal JSON-Schema validation (the subset report.schema.json uses).
# ---------------------------------------------------------------------------

def _type_matches(instance, name: str) -> bool:
    if name == "object":
        return isinstance(instance, dict)
    if name == "array":
        return isinstance(instance, list)
    if name == "string":
        return isinstance(instance, str)
    if name == "boolean":
        return isinstance(instance, bool)
    if name == "null":
        return instance is None
    if name == "integer":
        return (isinstance(instance, int) and not isinstance(instance, bool)) or (
            isinstance(instance, float) and instance.is_integer()
        )
    if name == "number":
        return isinstance(instance, (int, float)) and not isinstance(instance, bool)
    raise AssertionError(f"unsupported schema type: {name}")


def _same_value(a, b) -> bool:
    # JSON-strict equality: True must not match 1.
    if isinstance(a, bool) != isinstance(b, bool):
        return False
    return a == b


def validate(instance, schema, root=None, path="$"):
    """Raise AssertionError when ``instance`` does not satisfy ``schema``."""
    if root is None:
        root = schema
    if "$ref" in schema:
        ref = schema["$ref"]
        assert ref.startswith("#/"), f"only local refs are supported: {ref}"
        target = root
        for part in ref[2:].split("/"):
            target = target[part.replace("~1", "/").replace("~0", "~")]
        return validate(instance, target, root, path)
    if "anyOf" in schema:
        failures = []
        for branch in schema["anyOf"]:
            try:
                validate(instance, branch, root, path)
                return
            except AssertionError as exc:
                failures.append(str(exc))
        raise AssertionError(f"{path}: matches no anyOf branch ({'; '.join(failures)})")
    if "const" in schema:
        assert _same_value(instance, schema["const"]), f"{path}: expected const {schema['const']!r}, got {instance!r}"
    if "enum" in schema:
        assert any(_same_value(instance, option) for option in schema["enum"]), (
            f"{path}: {instance!r} not in enum {schema['enum']!r}"
        )
    if "type" in schema:
        names = schema["type"] if isinstance(schema["type"], list) else [schema["type"]]
        assert any(_type_matches(instance, name) for name in names), (
            f"{path}: {instance!r} is not of type {schema['type']!r}"
        )
    if isinstance(instance, dict):
        for key in schema.get("required", []):
            assert key in instance, f"{path}: missing required property {key!r}"
        properties = schema.get("properties", {})
        for key, value in instance.items():
            if key in properties:
                validate(value, properties[key], root, f"{path}.{key}")
            elif schema.get("additionalProperties") is False:
                raise AssertionError(f"{path}: additional property {key!r} is not allowed")
            elif isinstance(schema.get("additionalProperties"), dict):
                validate(value, schema["additionalProperties"], root, f"{path}.{key}")
    if isinstance(instance, list):
        if "minItems" in schema:
            assert len(instance) >= schema["minItems"], f"{path}: fewer than {schema['minItems']} items"
        if "items" in schema:
            for index, item in enumerate(instance):
                validate(item, schema["items"], root, f"{path}[{index}]")
    if isinstance(instance, str):
        if "pattern" in schema:
            assert re.search(schema["pattern"], instance), f"{path}: {instance!r} does not match {schema['pattern']!r}"
        if "minLength" in schema:
            assert len(instance) >= schema["minLength"], f"{path}: shorter than {schema['minLength']}"
    if isinstance(instance, (int, float)) and not isinstance(instance, bool):
        if "minimum" in schema:
            assert instance >= schema["minimum"], f"{path}: {instance} < minimum {schema['minimum']}"
        if "maximum" in schema:
            assert instance <= schema["maximum"], f"{path}: {instance} > maximum {schema['maximum']}"


def load_schema() -> dict:
    return json.loads(SCHEMA_PATH.read_text(encoding="utf-8"))


def assert_valid_report(test, report) -> None:
    """Validate a report against report.schema.json (used by many tests)."""
    validate(report, load_schema())
    test.assertEqual(report["exit_code"], analyze.EXIT_FOR_STATUS[report["status"]])


# ---------------------------------------------------------------------------
# Synthetic runs.
# ---------------------------------------------------------------------------

def make_summary(tag: str = "run", **overrides) -> dict:
    summary = {
        "tag": tag,
        "larp": r"C:\Users\Alice\builds\larp.exe",
        "console": "series-s",
        "env": {"LARP_DATA_DIR": r"D:\larp-measure\data", "LARP_UPSCALER": "dlss"},
        "extra_args": "",
        "measure_sec": 300,
        "presentmon_version": None,
        "valid": True,
        "reason": "",
        "load_s": 42,
        "seconds": 300.0,
        "presents": 601,
        "fps": 2.0,
        "median_ms": 500.0,
        "p95_ms": 500.0,
        "p99_ms": 500.0,
        "max_ms": 500.0,
        "frames_over_250ms": 600,
        "frames_over_500ms": 0,
        "frames_over_1000ms": 0,
        "samples": 20,
        "samples_with_picture": 19,
        "card_vram_mb": {"min": 4000.0, "median": 4200.0, "max": 4500.0},
        "process_vram_mb": {"min": 3000.0, "median": 3100.0, "max": 3200.0},
        "working_set_mb": {"min": 2000.0, "median": 2100.0, "max": 2200.0},
        "busy_threads": {"min": 1.5, "median": 2.0, "max": 2.5},
    }
    summary.update(overrides)
    return summary


def make_csv(intervals, start_ms: float = 0.0, first_na: bool = True, header: str = CSV_HEADER,
             time_unit: str = "ms", with_time: bool = True) -> str:
    """A PresentMon-style CSV: an NA first row, then one row per gap.

    Times accumulate, so the span of the capture equals ``sum(intervals)``.
    ``time_unit`` is "ms" (TimeInMs / CPUStartTime) or "s" (TimeInSeconds);
    ``with_time=False`` drops the time cell entirely.
    """
    lines = [header]
    stamp = start_ms

    def row(cell: str, at_ms: float) -> str:
        base = f"larp.exe,1234,0x12345678,Hardware,{cell}"
        if not with_time:
            return base
        shown = at_ms / 1000.0 if time_unit == "s" else at_ms
        return f"{base},{shown:.6f}" if time_unit == "s" else f"{base},{shown:.3f}"

    if first_na:
        lines.append(row("NA", stamp))
    for gap in intervals:
        stamp += float(gap)
        lines.append(row(str(gap), stamp))
    return "\n".join(lines) + "\n"


def write_run(directory: Path, tag: str = "run", summary=None, csv_text=None,
              log_text: str = GOOD_LOG, omit=()) -> dict:
    """Write summary/csv/log into ``directory``; ``omit`` skips named files."""
    paths = {
        "summary": directory / f"{tag}.summary.json",
        "csv": directory / f"{tag}.presentmon.csv",
        "log": directory / f"{tag}.log",
        "report": directory / f"{tag}.report.json",
        "md": directory / f"{tag}.summary.md",
    }
    if "summary" not in omit:
        data = make_summary(tag) if summary is None else summary
        paths["summary"].write_text(json.dumps(data, indent=2), encoding="utf-8", newline="\n")
    if "csv" not in omit:
        text = make_csv([500.0] * 600) if csv_text is None else csv_text
        paths["csv"].write_text(text, encoding="utf-8", newline="\n")
    if "log" not in omit:
        paths["log"].write_text(log_text, encoding="utf-8", newline="\n")
    return paths


def run_analyze(paths: dict, args=()) -> tuple[int, dict | None, str]:
    """Run analyze.main with a fake host and hostname; return (exit, report, md)."""
    argv = ["--summary", str(paths["summary"]), *args]
    with mock.patch.object(analyze, "host_info", lambda: dict(FAKE_HOST)), \
            mock.patch.object(analyze, "_hostname", lambda: FAKE_HOSTNAME):
        code = analyze.main(argv)
    report = None
    if paths["report"].is_file():
        report = json.loads(paths["report"].read_text(encoding="utf-8"))
    md = paths["md"].read_text(encoding="utf-8") if paths["md"].is_file() else ""
    return code, report, md


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()
