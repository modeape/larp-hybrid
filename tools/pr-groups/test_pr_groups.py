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

    def test_unterminated_html_comment_does_not_link(self):
        # An HTML comment with no closing `-->` runs to the end of the body on GitHub,
        # so the "Fixes #12" inside it is hidden template text, not a reference.
        body = "<!-- Fixes #12\nreal text"
        self.assertEqual(pr_groups.refs(pr(1, body=body)), set())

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

    def test_duplicate_pr_numbers_are_one_pr(self):
        # The same number twice (e.g. a PR seen on two overlapping fetch pages)
        # must not appear twice in a group or inflate the reported counts.
        prs = [pr(1, files=["a.rs", "b.rs"]), pr(1, files=["a.rs", "b.rs"]), pr(2, files=["a.rs", "b.rs"])]
        links = pr_groups.find_links(prs)
        groups = pr_groups.find_groups(prs, links)
        self.assertEqual(groups, [[1, 2]])
        self.assertIn("2 open PRs, 1 groups covering 2 PRs", pr_groups.render_report(prs, links, groups))
        # Conflicting duplicates: the later entry wins everywhere (as by_number already did),
        # so PR 1's stale first copy cannot drag PR 3 into PR 2's group.
        conflict = [
            pr(1, files=["a.rs", "b.rs"]),
            pr(1, files=["z.rs", "y.rs"]),
            pr(2, files=["a.rs", "b.rs"]),
            pr(3, files=["z.rs", "y.rs"]),
        ]
        self.assertEqual(pr_groups.find_groups(conflict, pr_groups.find_links(conflict)), [[1, 3]])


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

    def test_cell_backslash_pipe_and_cr_cannot_break_the_table(self):
        # A backslash already before the pipe would escape the escaping backslash
        # cell() adds (`a\\|b` parses as a literal backslash, then a cell break).
        self.assertEqual(pr_groups.cell(r"a\|b"), r"a\\\|b")
        self.assertEqual(pr_groups.cell(r"a\b"), r"a\\b")
        # \r is a line ending too, alone or in \r\n; it must not survive into a row.
        self.assertEqual(pr_groups.cell("a\rb"), "a b")
        self.assertEqual(pr_groups.cell("a\r\nb"), "a b")
        self.assertNotIn("\r", pr_groups.cell("a\r\nb"))

    def test_row_escapes_goal_and_state_labels(self):
        # Goal/state come from labels, which are no more trusted than titles/authors
        # (both already cell()-escaped): a pipe, newline, @ or < in one must not
        # break the table row or mention somebody.
        row = pr_groups.row(pr(1, labels=["goal:a|b", "pr:x@y<z>\nnext"]))
        self.assertIn(r"goal:a\|b", row)
        self.assertIn("pr:x@​y&lt;z> next", row)
        self.assertNotIn("\n", row)
        # The same label must not survive raw in the group heading either.
        pair = [pr(1, files=["a.rs", "b.rs"], labels=["goal:a|b"]), pr(2, files=["a.rs", "b.rs"], labels=["goal:a|b"])]
        report = pr_groups.render_report(pair, pr_groups.find_links(pair), pr_groups.find_groups(pair, pr_groups.find_links(pair)))
        self.assertNotIn("goal:a|b", report)

    def test_goal_and_state_labels_are_case_insensitive(self):
        # GitHub label names are case-insensitive identities, so a `Goal:Foo`
        # label is the goal taxonomy's `goal:*`, not "no goal".
        p = pr(1, labels=["Goal:Foo", "PR:Bar", "Parked"])
        self.assertEqual(pr_groups.goal(p), "Goal:Foo")
        self.assertEqual(pr_groups.state(p), "PR:Bar, Parked")
        # A stray non-string label entry in a hand-made snapshot is skipped, not a crash.
        self.assertEqual(pr_groups.goal(pr(1, labels=[None, "goal:x"])), "goal:x")

    def test_code_span_paths_cannot_break_out(self):
        # Paths are shown wrapped in backticks by the tool itself; a backtick or
        # newline in a filename must not break that span (or the report line).
        files = ["a\nb.rs", "a`b.rs", "a|b.rs"]
        pair = [pr(1, files=files), pr(2, files=files)]
        links = pr_groups.find_links(pair)
        body = pr_groups.render_neighbours(pair[0], pair, links)
        self.assertIn("`a'b.rs`", body)
        report = pr_groups.render_report(pair, links, pr_groups.find_groups(pair, links))
        self.assertIn("`a b.rs`", report)
        self.assertIn("`a'b.rs`", report)
        self.assertNotIn("a\nb.rs", report)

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


class NormalizeTests(unittest.TestCase):
    def test_normalize_tolerates_null_and_missing_nullable_fields(self):
        # GraphQL connections (labels/files) are nullable and `nodes` lists may
        # contain nulls; one such PR must not crash the whole report. Fields the
        # schema marks non-null (number, isDraft, ...) are left as-is.
        def node(**overrides):
            base = {
                "number": 7,
                "title": "T",
                "body": "B",
                "author": {"login": "alice"},
                "isDraft": False,
                "baseRefName": "main",
                "additions": 1,
                "deletions": 2,
                "labels": {"nodes": [{"name": "goal:x"}]},
                "files": {"nodes": [{"path": "a.rs"}]},
                "commits": {"nodes": [{"commit": {"oid": "abc"}}]},
            }
            base.update(overrides)
            return base

        def without(key):
            n = node()
            del n[key]
            return n

        cases = [
            ("author login null is ghost", node(author={"login": None}), "author", "ghost"),
            ("title missing", without("title"), "title", ""),
            ("body missing", without("body"), "body", ""),
            ("labels null", node(labels=None), "labels", []),
            ("labels missing", without("labels"), "labels", []),
            ("labels nodes null", node(labels={"nodes": None}), "labels", []),
            ("files null", node(files=None), "files", []),
            ("files missing", without("files"), "files", []),
            ("commits nodes missing", node(commits={}), "commits", []),
            (
                "null entries and null names dropped",
                node(
                    labels={"nodes": [None, {"name": None}, {"name": "goal:x"}]},
                    files={"nodes": [None, {"path": None}, {"path": "a.rs"}]},
                    commits={"nodes": [None, {"commit": None}, {"commit": {"oid": None}}, {"commit": {"oid": "abc"}}]},
                ),
                "labels",
                ["goal:x"],
            ),
        ]
        for label, n, key, expected in cases:
            with self.subTest(label):
                self.assertEqual(pr_groups.normalize(n)[key], expected)
        # The last case's files/commits are dropped down to the real entries too.
        n = node(
            files={"nodes": [None, {"path": None}, {"path": "a.rs"}]},
            commits={"nodes": [None, {"commit": {"oid": None}}, {"commit": {"oid": "abc"}}]},
        )
        normalized = pr_groups.normalize(n)
        self.assertEqual(normalized["files"], ["a.rs"])
        self.assertEqual(normalized["commits"], ["abc"])
        # And a normalized PR like this renders instead of crashing in cell().
        self.assertIn("ghost", pr_groups.row(pr_groups.normalize(node(author={"login": None}))))


class FetchTests(unittest.TestCase):
    def test_pagination_that_does_not_advance_stops_instead_of_looping(self):
        # hasNextPage with a missing or unchanged endCursor would refetch the
        # same page forever, growing `prs` without bound. The fake gh gives up
        # after a few calls so a regression fails fast instead of hanging.
        for label, end_cursor in [("missing cursor", None), ("unchanged cursor", "abc")]:
            with self.subTest(label):
                calls = []

                def fake_gh(*args, **kwargs):
                    calls.append(args)
                    if len(calls) > 3:
                        raise AssertionError("pagination looped")
                    return json.dumps(
                        {"data": {"repository": {"pullRequests": {"nodes": [], "pageInfo": {"hasNextPage": True, "endCursor": end_cursor}}}}}
                    )

                with mock.patch.object(pr_groups, "gh", fake_gh):
                    with self.assertRaises(SystemExit) as cm:
                        pr_groups.fetch_open_prs("larpcity/larp")
                self.assertIn("pagination", str(cm.exception))
                self.assertLessEqual(len(calls), 2)


class FromJsonTests(unittest.TestCase):
    def test_malformed_from_json_is_a_clean_error_not_a_traceback(self):
        import os

        with tempfile.TemporaryDirectory() as tmp:
            bad = os.path.join(tmp, "bad.json")
            with open(bad, "w", encoding="utf-8") as f:
                f.write("{not json")
            for label, argv in [
                ("malformed json", ["--from-json", bad]),
                ("missing file", ["--from-json", os.path.join(tmp, "nope.json")]),
            ]:
                with self.subTest(label):
                    with self.assertRaises(SystemExit) as cm:
                        pr_groups.main(argv)
                    self.assertIn("failed to read", str(cm.exception))
            for label, content in [
                ("top-level object", '{"number": 1}'),
                ("top-level null", "null"),
                ("top-level list of non-objects", "[1]"),
                ("entry missing fetched-PR keys", '[{"number": 1}]'),
            ]:
                with self.subTest(label):
                    with open(bad, "w", encoding="utf-8") as f:
                        f.write(content)
                    with self.assertRaises(SystemExit) as cm:
                        pr_groups.main(["--from-json", bad])
                    self.assertIn("expected a JSON list of PR objects", str(cm.exception))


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
