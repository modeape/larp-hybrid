import unittest

import patch_duplicates


PATCH_A = """diff --git a/src/value.rs b/src/value.rs
index 1111111..2222222 100644
--- a/src/value.rs
+++ b/src/value.rs
@@ -10,2 +10,2 @@
-old_value()
+new_value()
 keep()
"""

PATCH_A_MOVED = """diff --git a/src/value.rs b/src/value.rs
index aaaaaaa..bbbbbbb 100644
--- a/src/value.rs
+++ b/src/value.rs
@@ -90,2 +90,2 @@
-old_value()
+new_value()
 keep()
"""

PATCH_OTHER = """diff --git a/src/other.rs b/src/other.rs
index 1111111..2222222 100644
--- a/src/other.rs
+++ b/src/other.rs
@@ -10,2 +10,2 @@
-old_value()
+different_value()
 keep()
"""


class PatchIdTests(unittest.TestCase):
    def test_empty_diff_has_no_patch_id(self):
        self.assertIsNone(patch_duplicates.verbatim_patch_id(""))

    def test_verbatim_patch_id_ignores_hunk_line_offsets(self):
        self.assertEqual(
            patch_duplicates.verbatim_patch_id(PATCH_A),
            patch_duplicates.verbatim_patch_id(PATCH_A_MOVED),
        )

    def test_whitespace_changes_are_not_collapsed(self):
        whitespace = PATCH_A.replace("-old_value()", "- old_value()").replace("+new_value()", "+ new_value()")
        self.assertNotEqual(patch_duplicates.verbatim_patch_id(PATCH_A), patch_duplicates.verbatim_patch_id(whitespace))

    def test_different_file_or_change_has_a_different_patch_id(self):
        self.assertNotEqual(
            patch_duplicates.verbatim_patch_id(PATCH_A),
            patch_duplicates.verbatim_patch_id(PATCH_OTHER),
        )


class CompareTests(unittest.TestCase):
    def test_groups_matching_patch_id_candidates(self):
        result = patch_duplicates.compare_diffs({
            10: PATCH_A,
            11: PATCH_A_MOVED,
            12: PATCH_OTHER,
            13: "",
        })
        self.assertEqual(result["matches"], [[10, 11]])
        self.assertEqual(
            result["pull_requests"],
            [
                {"number": 10, "patch_id": patch_duplicates.verbatim_patch_id(PATCH_A)},
                {"number": 11, "patch_id": patch_duplicates.verbatim_patch_id(PATCH_A_MOVED)},
                {"number": 12, "patch_id": patch_duplicates.verbatim_patch_id(PATCH_OTHER)},
                {"number": 13, "patch_id": None},
            ],
        )

    def test_report_warns_that_patch_ids_are_not_semantic_proof(self):
        report = patch_duplicates.render_report(patch_duplicates.compare_diffs({10: PATCH_A, 11: PATCH_A_MOVED}))
        self.assertIn("do not compare all context", report)
        self.assertIn("#10, #11", report)


if __name__ == "__main__":
    unittest.main()