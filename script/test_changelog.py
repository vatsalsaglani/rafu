#!/usr/bin/env python3
"""Tests of script/changelog.py, and of the real CHANGELOG.md.

Run: python3 -I -m unittest discover -s script -p 'test_*.py'
"""

import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import changelog  # noqa: E402

SCRIPT = os.path.join(HERE, "changelog.py")
REAL_CHANGELOG = os.path.join(HERE, "..", "CHANGELOG.md")

SAMPLE = """# Changelog

Intro text.

## [Unreleased]

### Added

- Not released yet.

## [0.1.31-beta] - 2026-12-08

### Added

- A new thing.

```text
## [9.9.9] - this is not a heading
```

### Fixed

- A fix.

## [0.1.30-beta] - 2026-12-05

- An older change.
"""


class SectionTests(unittest.TestCase):
    def test_a_section_is_found_and_ends_at_the_next_heading(self):
        body = changelog.section(SAMPLE, "0.1.31-beta")
        self.assertTrue(body.startswith("### Added"))
        self.assertIn("- A fix.", body)
        self.assertNotIn("An older change", body)
        self.assertNotIn("Not released yet", body)

    def test_a_heading_in_a_code_fence_is_not_a_heading(self):
        body = changelog.section(SAMPLE, "0.1.31-beta")
        self.assertIn("## [9.9.9] - this is not a heading", body)
        versions = [version for version, _date, _body in changelog.parse(SAMPLE)]
        self.assertEqual(versions, ["Unreleased", "0.1.31-beta", "0.1.30-beta"])

    def test_the_last_section_ends_at_the_end_of_the_file(self):
        self.assertEqual(changelog.section(SAMPLE, "0.1.30-beta"), "- An older change.")

    def test_a_missing_version_names_the_version(self):
        with self.assertRaises(changelog.ChangelogError) as context:
            changelog.section(SAMPLE, "0.1.32-beta")
        self.assertIn("0.1.32-beta", str(context.exception))
        self.assertIn("Unreleased", str(context.exception))

    def test_unreleased_is_not_returned_for_a_version(self):
        with self.assertRaises(changelog.ChangelogError):
            changelog.section(SAMPLE, "Unreleased")

    def test_a_section_with_no_date_is_refused(self):
        text = "## [0.1.31] \n\n- A change.\n"
        with self.assertRaises(changelog.ChangelogError) as context:
            changelog.section(text, "0.1.31")
        self.assertIn("no date", str(context.exception))

    def test_a_section_with_no_list_line_is_refused(self):
        text = "## [0.1.31] - 2026-12-08\n\nOnly a paragraph.\n"
        with self.assertRaises(changelog.ChangelogError) as context:
            changelog.section(text, "0.1.31")
        self.assertIn("list line", str(context.exception))

    def test_a_control_character_is_refused(self):
        text = "## [0.1.31] - 2026-12-08\n\n- A bell \x07 here.\n"
        with self.assertRaises(changelog.ChangelogError) as context:
            changelog.section(text, "0.1.31")
        self.assertIn("control character", str(context.exception))

    def test_a_tab_is_allowed(self):
        text = "## [0.1.31] - 2026-12-08\n\n- A\ttab.\n"
        self.assertEqual(changelog.section(text, "0.1.31"), "- A\ttab.")

    def test_a_section_over_16_kib_is_refused(self):
        text = "## [0.1.31] - 2026-12-08\n\n" + "- line\n" * 3000
        with self.assertRaises(changelog.ChangelogError) as context:
            changelog.section(text, "0.1.31")
        self.assertIn("16 KiB", str(context.exception))


class CheckTests(unittest.TestCase):
    def test_the_sample_is_valid(self):
        changelog.check(SAMPLE)

    def test_a_bad_heading_is_refused(self):
        with self.assertRaises(changelog.ChangelogError) as context:
            changelog.check("## Version 0.1.31\n\n- A change.\n")
        self.assertIn("line 1", str(context.exception))

    def test_a_duplicate_version_is_refused(self):
        text = "## [0.1.31] - 2026-12-08\n\n- A.\n\n## [0.1.31] - 2026-12-07\n\n- B.\n"
        with self.assertRaises(changelog.ChangelogError) as context:
            changelog.check(text)
        self.assertIn("two times", str(context.exception))

    def test_a_wrong_order_is_refused(self):
        text = "## [0.1.30] - 2026-12-05\n\n- A.\n\n## [0.1.31-beta] - 2026-12-08\n\n- B.\n"
        with self.assertRaises(changelog.ChangelogError) as context:
            changelog.check(text)
        self.assertIn("newest version first", str(context.exception))

    def test_a_release_is_above_its_pre_release(self):
        changelog.check("## [0.1.31] - 2026-12-09\n\n- A.\n\n## [0.1.31-beta] - 2026-12-08\n\n- B.\n")

    def test_unreleased_must_be_first(self):
        text = "## [0.1.31] - 2026-12-08\n\n- A.\n\n## [Unreleased]\n\n- B.\n"
        with self.assertRaises(changelog.ChangelogError) as context:
            changelog.check(text)
        self.assertIn("first section", str(context.exception))

    def test_the_real_changelog_passes_the_check(self):
        with open(REAL_CHANGELOG, encoding="utf-8") as handle:
            changelog.check(handle.read())


class CommandLineTests(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.file = os.path.join(self.dir.name, "CHANGELOG.md")
        with open(self.file, "w", encoding="utf-8") as handle:
            handle.write(SAMPLE)
        self.output = os.path.join(self.dir.name, "changes.md")

    def run_script(self, *arguments):
        return subprocess.run(
            [sys.executable, "-I", SCRIPT, "--file", self.file, *arguments],
            capture_output=True, text=True,
        )

    def test_the_section_is_written_with_one_final_newline(self):
        result = self.run_script("--version", "0.1.30-beta", "--output", self.output)
        self.assertEqual(result.returncode, 0, result.stderr)
        with open(self.output, encoding="utf-8") as handle:
            self.assertEqual(handle.read(), "- An older change.\n")

    def test_an_error_writes_no_file_and_exits_with_1(self):
        result = self.run_script("--version", "0.1.32-beta", "--output", self.output)
        self.assertEqual(result.returncode, 1)
        self.assertIn("0.1.32-beta", result.stderr)
        self.assertFalse(os.path.exists(self.output))

    def test_check_accepts_the_sample(self):
        result = self.run_script("--check")
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()
