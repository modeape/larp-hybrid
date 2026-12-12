from __future__ import annotations

import os
import stat
import tempfile
import unittest
import zipfile
from pathlib import Path

from fix_linux_zip_permissions import check_archive, fix_archive


class LinuxZipPermissionsTests(unittest.TestCase):
    def make_archive(self, path: Path, *, include_scripts: bool = True) -> None:
        with zipfile.ZipFile(path, "w") as archive:
            archive.comment = b"release archive comment"
            entries = []
            if include_scripts:
                entries.extend(
                    [
                        ("Larp/linux/setup.sh", b"#!/usr/bin/env bash\n"),
                        ("Larp/linux/tests/check.sh", b"#!/usr/bin/env bash\n"),
                    ]
                )
            entries.extend(
                [
                    ("Larp/README.txt", b"release package\n"),
                    ("Larp/tools/release.sh", b"#!/usr/bin/env bash\n"),
                ]
            )
            for name, data in entries:
                info = zipfile.ZipInfo(name)
                # Match a Windows-created ZIP: mode bits may be present in
                # external_attr, but create_system still identifies FAT.
                info.create_system = 0
                info.external_attr = (stat.S_IFREG | 0o755) << 16
                archive.writestr(info, data)

    def test_check_rejects_fat_created_shell_entries_even_with_mode_bits(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.zip"
            self.make_archive(path)

            problems = check_archive(path)

            self.assertEqual(len(problems), 2)
            self.assertTrue(all("creator system" in problem for problem in problems))

    def test_fix_marks_linux_shell_scripts_as_unix_executable(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.zip"
            self.make_archive(path)

            changed = fix_archive(path)

            self.assertEqual(changed, 2)
            self.assertEqual(check_archive(path), [])
            with zipfile.ZipFile(path) as archive:
                for name in ("Larp/linux/setup.sh", "Larp/linux/tests/check.sh"):
                    info = archive.getinfo(name)
                    mode = info.external_attr >> 16
                    self.assertEqual(info.create_system, 3)
                    self.assertEqual(stat.S_IFMT(mode), stat.S_IFREG)
                    self.assertEqual(stat.S_IMODE(mode), 0o755)
                readme = archive.getinfo("Larp/README.txt")
                self.assertEqual(readme.create_system, 0)
                self.assertEqual(readme.external_attr, (stat.S_IFREG | 0o755) << 16)
                self.assertEqual(archive.read("Larp/README.txt"), b"release package\n")
                unrelated_script = archive.getinfo("Larp/tools/release.sh")
                self.assertEqual(unrelated_script.create_system, 0)
                self.assertEqual(archive.read("Larp/tools/release.sh"), b"#!/usr/bin/env bash\n")
                self.assertEqual(archive.comment, b"release archive comment")

    def test_fix_ignores_directory_with_sh_suffix(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.zip"
            self.make_archive(path)
            with zipfile.ZipFile(path, "a") as archive:
                folder = zipfile.ZipInfo("Larp/linux/folder.sh/")
                folder.create_system = 3
                folder.external_attr = (stat.S_IFDIR | 0o755) << 16 | 0x10
                archive.writestr(folder, b"")

            self.assertEqual(fix_archive(path), 2)
            self.assertEqual(check_archive(path), [])
            with zipfile.ZipFile(path) as archive:
                folder = archive.getinfo("Larp/linux/folder.sh/")
                self.assertTrue(folder.is_dir())
                self.assertEqual(folder.create_system, 3)
                self.assertEqual(stat.S_IFMT(folder.external_attr >> 16), stat.S_IFDIR)

    def test_fix_supports_update_archive_with_only_linux_scripts(self) -> None:
        # UPDATE archives can contain only the launcher/setup scripts, not the
        # complete FULL package. The same metadata repair must cover that subset.
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "linux-UPDATE.zip"
            names = (
                "Larp/linux/build.sh",
                "Larp/linux/common.sh",
                "Larp/linux/run.sh",
                "Larp/linux/setup.sh",
            )
            with zipfile.ZipFile(path, "w") as archive:
                for name in names:
                    info = zipfile.ZipInfo(name)
                    info.create_system = 0
                    info.external_attr = (stat.S_IFREG | 0o600) << 16
                    archive.writestr(info, b"#!/usr/bin/env bash\n")

            self.assertTrue(check_archive(path))
            self.assertEqual(fix_archive(path), len(names))
            self.assertEqual(check_archive(path), [])
            with zipfile.ZipFile(path) as archive:
                self.assertEqual(set(archive.namelist()), set(names))
                for name in names:
                    info = archive.getinfo(name)
                    mode = info.external_attr >> 16
                    self.assertEqual(info.create_system, 3)
                    self.assertEqual(stat.S_IFMT(mode), stat.S_IFREG)
                    self.assertEqual(stat.S_IMODE(mode), 0o755)

    def test_check_reports_unsafe_member_paths(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.zip"
            self.make_archive(path)
            unsafe_names = (
                "Larp/linux/../../outside.sh",
                "/Larp/linux/absolute.sh",
                "C:/Larp/linux/drive-absolute.sh",
                "C:Larp/linux/drive-relative.sh",
                "//server/share/Larp/linux/unc.sh",
            )
            with zipfile.ZipFile(path, "a") as archive:
                for name in unsafe_names:
                    info = zipfile.ZipInfo(name)
                    info.create_system = 0
                    info.external_attr = (stat.S_IFREG | 0o644) << 16
                    archive.writestr(info, b"#!/usr/bin/env bash\n")

            problems = check_archive(path)

            self.assertEqual(len(problems), len(unsafe_names))
            for name in unsafe_names:
                self.assertTrue(
                    any(name in problem and "unsafe ZIP member path" in problem for problem in problems),
                    name,
                )

    def test_fix_rejects_unsafe_member_paths_without_modifying_archive(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.zip"
            self.make_archive(path)
            with zipfile.ZipFile(path, "a") as archive:
                traversal = zipfile.ZipInfo("Larp/linux/../../outside.sh")
                traversal.create_system = 0
                traversal.external_attr = (stat.S_IFREG | 0o644) << 16
                archive.writestr(traversal, b"#!/usr/bin/env bash\n")

            original = path.read_bytes()

            with self.assertRaisesRegex(ValueError, "unsafe ZIP member paths"):
                fix_archive(path)

            self.assertEqual(path.read_bytes(), original)

    def test_fix_is_idempotent(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.zip"
            self.make_archive(path)

            self.assertEqual(fix_archive(path), 2)
            self.assertEqual(fix_archive(path), 0)
            self.assertEqual(check_archive(path), [])

    def test_check_rejects_archives_without_linux_shell_scripts(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.zip"
            self.make_archive(path, include_scripts=False)

            problems = check_archive(path)

            self.assertEqual(len(problems), 1)
            self.assertIn("no linux/*.sh entries", problems[0])

    def test_fix_rejects_unix_symlink_without_modifying_archive(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.zip"
            with zipfile.ZipFile(path, "w") as archive:
                link = zipfile.ZipInfo("Larp/linux/setup.sh")
                link.create_system = 3
                link.external_attr = (stat.S_IFLNK | 0o777) << 16
                archive.writestr(link, b"real.sh")
                target = zipfile.ZipInfo("Larp/linux/real.sh")
                target.create_system = 3
                target.external_attr = (stat.S_IFREG | 0o755) << 16
                archive.writestr(target, b"#!/usr/bin/env bash\n")

            original = path.read_bytes()

            with self.assertRaisesRegex(ValueError, "non-regular Unix"):
                fix_archive(path)

            self.assertEqual(path.read_bytes(), original)
            self.assertTrue(any("expected regular-file mode" in issue for issue in check_archive(path)))

    @unittest.skipUnless(os.name == "posix", "POSIX file modes are not portable on Windows")
    def test_fix_preserves_archive_file_mode(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "release.zip"
            self.make_archive(path)
            path.chmod(0o644)

            fix_archive(path)

            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o644)


if __name__ == "__main__":
    unittest.main()
