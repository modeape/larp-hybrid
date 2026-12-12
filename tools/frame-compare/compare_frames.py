#!/usr/bin/env python3
"""Compare pairs of PNG captures and write labeled image strips and JSON metrics."""

import argparse
import json
from pathlib import Path
import sys


def json_file(path, value):
    # Keep reports from previous runs unless the caller explicitly removes one.
    with path.open("x", encoding="utf-8", newline="\n") as stream:
        json.dump(value, stream, indent=2)
        stream.write("\n")


def external_path(path):
    path = path.resolve()
    if any((parent / ".larp-root").is_file() for parent in (path, *path.parents)):
        raise ValueError("runtime inputs and outputs must be outside the source tree")
    return path


def frames_in(directory):
    directory = external_path(directory)
    if not directory.is_dir():
        raise ValueError(f"capture directory not found: {directory}")
    return {
        path.relative_to(directory): external_path(path)
        for path in directory.rglob("*")
        if path.is_file() and path.suffix.lower() == ".png"
    }


def validate_depth(path):
    # PNG's first chunk is a 13-byte IHDR. Read its sample depth before
    # Pillow can silently down-convert 16-bit RGB to 8-bit RGB.
    with path.open("rb") as stream:
        header = stream.read(33)
    if len(header) != 33 or header[:16] != b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR":
        raise ValueError(f"invalid PNG header: {path}")
    if header[24] not in (1, 2, 4, 8):
        raise ValueError(f"unsupported PNG bit depth {header[24]}: {path} (use 8 bits or fewer)")


def compare_pair(before_path, after_path, strip_path, tolerance, budget):
    from PIL import Image, ImageChops, ImageDraw

    with Image.open(before_path) as source:
        before = source.convert("RGBA")
    with Image.open(after_path) as source:
        after = source.convert("RGBA")
    result = {"baseline_size": before.size, "candidate_size": after.size}
    if before.size != after.size:
        return {**result, "status": "size-mismatch"}

    delta = ImageChops.difference(before, after)
    bands = delta.split()
    maximum = bands[0]
    for band in bands[1:]:
        maximum = ImageChops.lighter(maximum, band)
    histogram = maximum.histogram()
    pixels = before.width * before.height
    changed = sum(histogram[tolerance + 1:])
    mean_error = sum(
        value * count for band in bands for value, count in enumerate(band.histogram())
    ) / (4 * pixels)
    peak_error = maximum.getextrema()[1]
    fraction = changed / pixels

    # The difference column highlights even small changes while the JSON
    # contains the unscaled values. Compositing the originals shows alpha.
    width, height = before.size
    strip = Image.new("RGB", (3 * width, height + 22), (28, 28, 28))
    strip.paste(before, (0, 22), before)
    strip.paste(after, (width, 22), after)
    strip.paste(maximum.point(lambda value: min(255, value * 4)).convert("RGB"), (2 * width, 22))
    draw = ImageDraw.Draw(strip)
    for index, label in enumerate(("Baseline", "Candidate", "Max RGBA difference ×4")):
        draw.text((index * width + 4, 4), label, fill="white")
    strip_path.parent.mkdir(parents=True, exist_ok=True)
    strip.save(strip_path)
    return {
        **result, "status": "pass" if fraction <= budget else "changed",
        "changed_pixels": changed, "changed_fraction": fraction,
        "mean_absolute_channel_error": mean_error, "max_channel_error": peak_error,
    }


def compare(args):
    before = frames_in(args.baseline)
    after = frames_in(args.candidate)
    names = sorted(before.keys() | after.keys())
    if not names:
        raise ValueError("no PNG frames found in either capture directory")
    output = external_path(args.output)
    if any(output.is_relative_to(path.resolve()) for path in (args.baseline, args.candidate)):
        raise ValueError("the output must be outside both capture directories")
    for image in sorted(set(before.values()) | set(after.values())):
        validate_depth(image)
    output.mkdir(parents=True, exist_ok=False)
    rows = []
    for name in names:
        row = {"frame": name.as_posix()}
        if name not in before:
            row["status"] = "missing-baseline"
        elif name not in after:
            row["status"] = "missing-candidate"
        else:
            strip = Path("strips") / name
            row.update(compare_pair(
                before[name], after[name], output / strip,
                args.channel_tolerance, args.max_changed_fraction,
            ))
            if row["status"] != "size-mismatch":
                row["strip"] = strip.as_posix()
        rows.append(row)

    failures = sum(row["status"] != "pass" for row in rows)
    report = output / "frames.json"
    json_file(report, {
        "schema": 1,
        "channel_tolerance": args.channel_tolerance,
        "max_changed_fraction": args.max_changed_fraction,
        "failed_frames": failures,
        "frames": rows,
    })
    print(f"{len(rows)} frames, {failures} failed. Report: {report}")
    return bool(failures)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("baseline", "candidate", "output"):
        parser.add_argument(name, type=Path)
    parser.add_argument("--channel-tolerance", type=int, default=0)
    parser.add_argument("--max-changed-fraction", type=float, default=0)
    options = parser.parse_args()
    if not 0 <= options.channel_tolerance <= 255 or not 0 <= options.max_changed_fraction <= 1:
        parser.error("channel tolerance must be 0–255 and changed fraction must be 0–1")
    try:
        import PIL  # Check the dependency before creating the output directory.
        sys.exit(compare(options))
    except ImportError:
        parser.exit(2, "error: install Pillow to compare PNG captures\n")
    except (OSError, ValueError) as error:
        parser.exit(2, f"error: {error}\n")
