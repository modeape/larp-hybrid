#!/usr/bin/env python3
"""Verify that a pending locale matches the English keys and placeholders."""

import argparse
import json
from pathlib import Path
import re
import sys


PLACEHOLDER = re.compile(r"\{[0-9]+\}")


def unique_object(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ValueError(f"duplicate key {key!r}")
        result[key] = value
    return result


def read_messages(path: Path) -> dict[str, str]:
    try:
        catalog = json.loads(
            path.read_text(encoding="utf-8-sig"), object_pairs_hook=unique_object
        )
    except (OSError, ValueError) as error:
        raise ValueError(f"{path}: {error}") from error

    if not isinstance(catalog, dict) or not isinstance(catalog.get("messages"), dict):
        raise ValueError(f"{path}: expected a messages object")

    messages = catalog["messages"]
    for key, message in messages.items():
        if not isinstance(message, str):
            raise ValueError(f"{path}: message {key!r} must be a string")
    return messages


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("translation", type=Path, help="path to the pending locale")
    parser.add_argument(
        "--reference",
        type=Path,
        default=Path(__file__).resolve().with_name("en.json"),
        help="path to the English catalog (defaults to locales/en.json)",
    )
    args = parser.parse_args()

    try:
        reference = read_messages(args.reference)
        translation = read_messages(args.translation)
    except ValueError as error:
        parser.error(str(error))

    problems = [
        f"Missing message {key}" for key in sorted(reference.keys() - translation.keys())
    ]
    problems.extend(
        f"Extra message {key}" for key in sorted(translation.keys() - reference.keys())
    )
    for key in sorted(reference.keys() & translation.keys()):
        expected = sorted(PLACEHOLDER.findall(reference[key]))
        actual = sorted(PLACEHOLDER.findall(translation[key]))
        if expected != actual:
            problems.append(f"Placeholder mismatch in {key}: expected {expected}, found {actual}")

    if problems:
        print(f"{args.translation} differs from {args.reference}", file=sys.stderr)
        print("\n".join(problems), file=sys.stderr)
        return 1

    print(f"{args.translation}: {len(translation)} message keys and placeholders match")
    return 0


if __name__ == "__main__":
    sys.exit(main())
