import json
import subprocess
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from io import StringIO
from unittest import mock

import pr_groups


def pr(number, files=(), commits=(), body="", base="main", labels=(), title=None, draft=False):
    return {
        "number": number,
        "title": title or f"PR {number}",
        "body": body,
        "author": f"author{number}",
        "draft": draft,
        "base": base,
        "additions": 10,
        "deletions": 2,
        "labels": list(labels),
        "files": list(files),
        "commits": list(commits) or [f"own-{number}"],
    }


class LinkTests(unittest.TestCase):
    def test_template_mention_without_keyword_does_not_link(self):
        prs = [pr(1, body="Preserves blob scoping (PR #376)"), pr(2, body="Keeps PR #376 intact")]
        self.assertEqual(pr_groups.find_links(prs), {})

    def test_template_example_inside_html_comment_does_not_link(self):
        body = "<!-- link any related issue(s), e.g. Fixes #123 -->\nSmall fix"
        self.assertEqual(pr_groups.find_links([pr(1, body=body), pr(2, body=body)]), {})

    def test_closing_keyword_to_the_same_issue_links(self):
        prs = [pr(1, body="Fixes #12"), pr(2, body="closes: #12")]
        self.assertEqual(pr_groups.find_links(prs)[(1, 2)]["refs"], {12})

    def test_repo_reference_and_url_link_like_a_number(self):
        prs = [
            pr(1, body="Fixes larpcity/larp#12"),
            pr(2, body="Closes https://github.com/larpcity/larp/issues/12"),
            pr(3, body="Supersedes https://github.com/larpcity/larp/pull/1"),
        ]
        links = pr_groups.find_links(prs)
        self.assertEqual(links[(1, 2)]["refs"], {12})
        self.assertTrue(links[(1, 3)]["supersedes"])
        # Another repository's number is not this one's.
        other = [pr(1, body="Fixes other/repo#12"), pr(2, body="Fixes https://github.com/other/repo/issues/12")]
        self.assertEqual(pr_groups.find_links(other), {})
        # The repository the workflow passes with --repo.
        fork = [pr(1, body="Fixes me/fork#12"), pr(2, body="Fixes #12")]
        self.assertEqual(pr_groups.find_links(fork, repo="me/fork")[(1, 2)]["refs"], {12})

    def test_number_written_as_code_or_a_markdown_link_links(self):
        # Wordings of open PRs: "Depends on: `#1663`", "Based on [#2421](...)", "close `#3582` as superseded".
        prs = [
            pr(1663),
            pr(771, body="- [x] Depends on: `#1663` (and sequential coordination)"),
            pr(2421),
            pr(4235, body="Based on [#2421](https://github.com/larpcity/larp/pull/2421)."),
            pr(3582),
            pr(4079, body="merge `#4079` first and close `#3582` as superseded"),
            pr(2776),
            pr(4212, body="can cleanly complement or supersede `#2776`."),
        ]
        links = pr_groups.find_links(prs)
        self.assertEqual(links[(771, 1663)]["refs"], {1663})
        self.assertEqual(links[(2421, 4235)]["refs"], {2421})
        self.assertEqual(links[(3582, 4079)]["refs"], {3582})
        self.assertTrue(links[(2776, 4212)]["supersedes"])
        # Without a keyword a number in code is still only a mention.
        plain = [pr(1, body="Preserves blob scoping (`#376`)"), pr(2, body="Keeps [#376](https://example.com) intact")]
        self.assertEqual(pr_groups.find_links(plain), {})

    def test_issue_referenced_by_too_many_prs_is_ignored(self):
        prs = [pr(n, body="Fixes #7") for n in range(10, 10 + pr_groups.REF_LIMIT + 1)]
        self.assertEqual(pr_groups.find_links(prs), {})

    def test_supersedes_links_to_the_older_open_pr(self):
        prs = [pr(5), pr(9, body="Supersedes #5")]
        info = pr_groups.find_links(prs)[(5, 9)]
        self.assertTrue(info["supersedes"])

    def test_shared_commit_marks_a_stack_even_for_big_prs(self):
        big = [f"src/f{i}.rs" for i in range(pr_groups.BIG_PR_FILES + 1)]
        prs = [pr(1, files=big, commits=["a", "b"]), pr(2, files=big, commits=["a", "b", "c"])]
        info = pr_groups.find_links(prs)[(1, 2)]
        self.assertTrue(info["stack"])
        self.assertEqual(info["files"], set())

    def test_hub_noise_and_other_bases_do_not_link(self):
        hub = "crates/larp-gpu/src/host.rs"
        prs = [pr(n, files=[hub, "docs/x.md", "Cargo.toml"]) for n in range(1, pr_groups.HUB_LIMIT + 2)]
        prs += [pr(100, files=["src/only.rs"], base="amd-test"), pr(101, files=["src/only.rs"])]
        self.assertEqual(pr_groups.find_links(prs), {})


class GroupTests(unittest.TestCase):
    def setUp(self):
        self.prs = [
            pr(1, files=["a.rs", "b.rs"]),
            pr(2, files=["a.rs", "b.rs"]),
            pr(3, files=["b.rs", "c.rs"]),
            pr(4, files=["z.rs"]),
        ]
        self.links = pr_groups.find_links(self.prs)

    def test_groups_need_two_shared_files_by_default(self):
        self.assertEqual(pr_groups.find_groups(self.prs, self.links), [[1, 2]])

    def test_neighbours_include_single_file_overlap(self):
        found = [n for n, _ in pr_groups.neighbours(3, self.links)]
        self.assertEqual(sorted(found), [1, 2])

    def test_no_neighbours_renders_nothing(self):
        self.assertIsNone(pr_groups.render_neighbours(self.prs[3], self.prs, self.links))


class RedirectedOutputTests(unittest.TestCase):
    def test_report_redirected_to_a_file_is_utf8_whatever_the_code_page(self):
        import os
        import subprocess
        import sys

        # cell() itself puts U+200B after "@"; neither it nor the title is in cp1252.
        title = "修复 @team"
        prs = [pr(1, files=["a.rs", "b.rs"], title=title), pr(2, files=["a.rs", "b.rs"])]
        # What Windows gives a redirected stdout by default, here on every platform.
        env = {**os.environ, "PYTHONIOENCODING": "cp1252"}
        env.pop("PYTHONUTF8", None)
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "prs.json")
            with open(path, "w", encoding="utf-8") as f:
                json.dump(prs, f)
            out = subprocess.run([sys.executable, pr_groups.__file__, "--from-json", path], capture_output=True, env=env)
        self.assertEqual(out.returncode, 0, out.stderr.decode(errors="replace"))
        self.assertIn(pr_groups.cell(title), out.stdout.decode("utf-8"))


class RenderTests(unittest.TestCase):
    def test_cells_cannot_mention_or_break_the_table(self):
        self.assertEqual(pr_groups.cell("a|b @team <x>"), "a\\|b @​team &lt;x>")

    def test_comment_lists_neighbour_with_reason(self):
        prs = [pr(1, files=["x.rs"], labels=["goal:stability-crashes"]), pr(2, files=["x.rs"], draft=True)]
        body = pr_groups.render_neighbours(prs[1], prs, pr_groups.find_links(prs))
        self.assertTrue(body.startswith(pr_groups.MARKER))
        self.assertIn("| #1 |", body)
        self.assertIn("goal:stability-crashes", body)
        self.assertIn("files `x.rs`", body)

    def test_report_from_json_file(self):
        prs = [pr(1, files=["a.rs", "b.rs"]), pr(2, files=["a.rs", "b.rs"])]
        with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False) as f:
            json.dump(prs, f)
        out = StringIO()
        with redirect_stdout(out):
            pr_groups.main(["--from-json", f.name])
        self.assertIn("## Group 1: 2 PRs", out.getvalue())
        self.assertIn("## Hub files", out.getvalue())


class GhTests(unittest.TestCase):
    def test_gh_text_is_utf8_whatever_the_code_page(self):
        # UTF-8 bytes that cp1252, the usual Windows code page, cannot decode (0x8D).
        title = "修复: façade → ok"
        echo = "import sys; sys.stdout.buffer.write(sys.stdin.buffer.read())"
        real_run, seen = subprocess.run, {}

        def run(argv, **kwargs):
            seen.update(kwargs)
            return real_run([sys.executable, "-c", echo], **kwargs)

        with mock.patch.object(pr_groups.subprocess, "run", run):
            self.assertEqual(pr_groups.gh("api", "x", stdin=title), title)
        self.assertEqual(seen.get("encoding"), "utf-8")


if __name__ == "__main__":
    unittest.main()
