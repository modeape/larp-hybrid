#!/usr/bin/env python3
"""Check or repair Unix executable metadata in a Linux release ZIP.

Windows-created ZIPs can carry Unix-looking mode bits while marking each
entry as FAT. Many Linux unzip tools ignore those bits unless the entry's
creator system is Unix. This tool marks every linux/**/*.sh entry as a
Unix regular executable and verifies the rewritten archive before replacing
it. Only ZIP metadata for those shell scripts is changed. Unsafe absolute,
drive-qualified, backslash, and parent-traversal member paths are rejected.
"""

from __future__ import annotations

import argparse
import copy
import os
import shutil
import stat
import tempfile
import zipfile
from pathlib import Path, PurePosixPath, PureWindowsPath


def _is_safe_member_name(name: str) -> bool:
    """Return whether a ZIP member name is a safe relative archive path."""
    if not name or "\x00" in name or "\\" in name:
        return False

    posix_path = PurePosixPath(name)
    windows_path = PureWindowsPath(name)
    return (
        not posix_path.is_absolute()
        and not windows_path.is_absolute()
        and not windows_path.drive
        and ".." not in posix_path.parts
    )


def _unsafe_member_names(items: list[zipfile.ZipInfo]) -> list[str]:
    return [item.filename for item in items if not _is_safe_member_name(item.filename)]


def _is_linux_shell_script(name: str) -> bool:
    if not _is_safe_member_name(name):
        return False
    path = PurePosixPath(name)
    return not name.endswith("/") and path.suffix == ".sh" and "linux" in path.parts


def check_archive(archive: Path) -> list[str]:
    """Return metadata or unsafe-path problems for Linux release ZIPs."""
    problems: list[str] = []
    with zipfile.ZipFile(archive) as source:
        entries = source.infolist()
        unsafe = _unsafe_member_names(entries)
        if unsafe:
            return [
                f"{name}: unsafe ZIP member path; refusing to process"
                for name in unsafe
            ]

        scripts = [item for item in entries if _is_linux_shell_script(item.filename)]
        if not scripts:
            return ["no linux/*.sh entries found; is this a Linux release ZIP?"]

        for item in scripts:
            mode = item.external_attr >> 16
            if item.create_system != 3:
                problems.append(
                    f"{item.filename}: ZIP creator system is {item.create_system}, not Unix (3)"
                )
            if stat.S_IFMT(mode) != stat.S_IFREG or stat.S_IMODE(mode) != 0o755:
                problems.append(
                    f"{item.filename}: expected regular-file mode 100755, got {mode:#06o}"
                )
    return problems


def fix_archive(archive: Path) -> int:
    """Atomically repair Linux shell-script metadata; return entries changed."""
    archive = Path(archive)
    descriptor = -1
    temporary: Path | None = None
    try:
        with zipfile.ZipFile(archive) as source:
            entries = source.infolist()
            unsafe = _unsafe_member_names(entries)
            if unsafe:
                raise ValueError(
                    "refusing to rewrite archive with unsafe ZIP member paths: "
                    + ", ".join(unsafe)
                )

            scripts = [item for item in entries if _is_linux_shell_script(item.filename)]
            if not scripts:
                raise ValueError("no linux/*.sh entries found; refusing to rewrite the archive")

            # A Unix symlink or special file ending in .sh is not a script file
            # whose executable bit should be repaired. Reject it rather than
            # silently converting its file type into a regular file.
            non_regular = [
                item.filename
                for item in scripts
                if item.create_system == 3
                and stat.S_IFMT(item.external_attr >> 16) not in (0, stat.S_IFREG)
            ]
            if non_regular:
                raise ValueError(
                    "refusing to rewrite non-regular Unix Linux shell-script entries: "
                    + ", ".join(non_regular)
                )

            changed = sum(
                item.create_system != 3
                or stat.S_IFMT(item.external_attr >> 16) != stat.S_IFREG
                or stat.S_IMODE(item.external_attr >> 16) != 0o755
                for item in scripts
            )
            if changed == 0:
                return 0

            descriptor, temporary_name = tempfile.mkstemp(
                prefix=f".{archive.name}.", suffix=".tmp", dir=archive.parent
            )
            os.close(descriptor)
            descriptor = -1
            temporary = Path(temporary_name)

            with zipfile.ZipFile(temporary, "w") as destination:
                destination.comment = source.comment
                for item in entries:
                    updated = copy.copy(item)
                    if _is_linux_shell_script(item.filename):
                        updated.create_system = 3
                        dos_attributes = item.external_attr & 0xFFFF
                        updated.external_attr = (stat.S_IFREG | 0o755) << 16 | dos_attributes
                    with source.open(item, "r") as reader, destination.open(updated, "w") as writer:
                        shutil.copyfileobj(reader, writer)

        # The source archive must be closed before replacement on Windows.
        problems = check_archive(temporary)
        if problems:
            raise RuntimeError("rewritten ZIP failed validation: " + "; ".join(problems))
        # mkstemp creates mode 0600 on POSIX; preserve the caller's archive
        # permissions so this metadata repair does not change file access.
        if os.name == "posix":
            os.chmod(temporary, stat.S_IMODE(archive.stat().st_mode))
        os.replace(temporary, archive)
        temporary = None
        return changed
    finally:
        if descriptor >= 0:
            os.close(descriptor)
        if temporary is not None and temporary.exists():
            temporary.unlink()


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="Linux release ZIP to inspect or repair")
    operation = parser.add_mutually_exclusive_group(required=True)
    operation.add_argument("--check", action="store_true", help="fail if Linux shell scripts lack Unix 100755 metadata")
    operation.add_argument("--fix", action="store_true", help="repair metadata atomically in place")
    args = parser.parse_args(argv)

    try:
        if args.check:
            problems = check_archive(args.archive)
            if problems:
                for problem in problems:
                    print(f"ERROR: {problem}")
                return 1
            print("OK: Linux shell scripts are Unix executables (100755).")
            return 0

        changed = fix_archive(args.archive)
        print(f"Updated executable metadata for {changed} Linux shell script(s).")
        return 0
    except (OSError, ValueError, RuntimeError, zipfile.BadZipFile) as error:
        parser.exit(1, f"error: {error}\n")


if __name__ == "__main__":
    raise SystemExit(main())
