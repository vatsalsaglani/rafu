#!/usr/bin/env python3
"""Tests of script/update_appcast.py: the order of the feed and the notes.

Run: python3 -I -m unittest discover -s script -p 'test_*.py'
"""

import os
import subprocess
import sys
import tempfile
import unittest
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import update_appcast as appcast  # noqa: E402

SCRIPT = os.path.join(HERE, "update_appcast.py")
SIGN = 'sparkle:edSignature="c2lnbmF0dXJl" length="%d"'


class Fixture:
    def __init__(self, test):
        self.dir = tempfile.TemporaryDirectory()
        test.addCleanup(self.dir.cleanup)
        self.archive = os.path.join(self.dir.name, "Rafu.dmg")
        with open(self.archive, "wb") as handle:
            handle.write(b"archive")
        self.feed = os.path.join(self.dir.name, "appcast.xml")
        self.output = os.path.join(self.dir.name, "out.xml")
        self.notes = os.path.join(self.dir.name, "changes.md")
        self.write_notes("### Added\n\n- A change.\n")

    def write_notes(self, text):
        with open(self.notes, "w", encoding="utf-8", newline="") as handle:
            handle.write(text)

    def run(self, version, build, existing=True, url="https://example.com/Rafu.dmg"):
        command = [
            sys.executable, "-I", SCRIPT, "--output", self.output,
            "--version", version, "--build-number", str(build),
            "--archive", self.archive, "--url", url,
            "--notes-url", "https://example.com/notes",
            "--notes-file", self.notes,
            "--sign-output", SIGN % os.path.getsize(self.archive),
        ]
        if existing:
            command += ["--existing", self.feed]
        return subprocess.run(command, capture_output=True, text=True)

    def versions(self, path=None):
        root = ET.parse(path or self.output).getroot()
        return [
            (
                item.findtext("{%s}shortVersionString" % appcast.SPARKLE_NS),
                item.findtext("{%s}version" % appcast.SPARKLE_NS),
            )
            for item in root.find("channel").findall("item")
        ]

    def publish(self, version, build):
        """Adds a release and keeps the result as the current feed."""
        result = self.run(version, build, existing=os.path.exists(self.feed))
        assert result.returncode == 0, result.stderr
        os.replace(self.output, self.feed)


class SemVerOrderTests(unittest.TestCase):
    def test_order_follows_semver_two_point_zero(self):
        ordered = [
            "0.1.30-alpha",
            "0.1.30-alpha.1",
            "0.1.30-alpha.beta",
            "0.1.30-beta",
            "0.1.30-beta.2",
            "0.1.30-beta.11",
            "0.1.30-rc.1",
            "0.1.30",
            "0.1.31-beta",
            "0.1.31",
            "0.2.0",
            "0.10.0",
            "1.0.0",
        ]
        for lower, higher in zip(ordered, ordered[1:]):
            self.assertEqual(appcast.compare_semver(lower, higher), -1, (lower, higher))
            self.assertEqual(appcast.compare_semver(higher, lower), 1, (higher, lower))
        self.assertEqual(appcast.compare_semver("0.1.31", "0.1.31"), 0)

    def test_a_version_that_does_not_parse_is_refused(self):
        with self.assertRaises(appcast.FeedOrderError):
            appcast.parse_semver("0.1")


class FeedOrderTests(unittest.TestCase):
    def test_a_new_feed_takes_the_first_release(self):
        fixture = Fixture(self)
        result = fixture.run("0.1.30", 10, existing=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(fixture.versions(), [("0.1.30", "10")])

    def test_a_higher_version_and_build_goes_first(self):
        fixture = Fixture(self)
        fixture.publish("0.1.30", 10)
        fixture.publish("0.1.31-beta", 11)
        fixture.publish("0.1.31", 12)
        self.assertEqual(
            fixture.versions(fixture.feed),
            [("0.1.31", "12"), ("0.1.31-beta", "11"), ("0.1.30", "10")],
        )

    def test_a_url_with_another_file_name_is_refused_and_nothing_is_written(self):
        fixture = Fixture(self)
        result = fixture.run(
            "0.1.31", 12, existing=False, url="https://example.com/Rafu.zip"
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Rafu.zip", result.stderr)
        self.assertFalse(os.path.exists(fixture.output))

    def test_a_lower_version_is_refused_and_nothing_is_written(self):
        fixture = Fixture(self)
        fixture.publish("0.1.31", 12)
        result = fixture.run("0.1.30", 13)
        self.assertEqual(result.returncode, 1)
        self.assertIn("0.1.31", result.stderr)
        self.assertIn("higher", result.stderr)
        self.assertFalse(os.path.exists(fixture.output))

    def test_a_pre_release_of_an_older_core_is_refused(self):
        fixture = Fixture(self)
        fixture.publish("0.1.31", 12)
        result = fixture.run("0.1.31-beta", 13)
        self.assertEqual(result.returncode, 1)
        self.assertFalse(os.path.exists(fixture.output))

    def test_a_build_number_that_does_not_rise_is_refused(self):
        fixture = Fixture(self)
        fixture.publish("0.1.30", 20)
        for build in (20, 19):
            result = fixture.run("0.1.31", build)
            self.assertEqual(result.returncode, 1, build)
            self.assertIn("build number", result.stderr)
            self.assertFalse(os.path.exists(fixture.output))

    def test_the_same_version_again_replaces_its_item(self):
        fixture = Fixture(self)
        fixture.publish("0.1.30", 10)
        fixture.publish("0.1.31", 11)
        result = fixture.run("0.1.31", 12)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(fixture.versions(), [("0.1.31", "12"), ("0.1.30", "10")])

    def test_an_old_version_built_again_is_refused(self):
        fixture = Fixture(self)
        fixture.publish("0.1.30", 10)
        fixture.publish("0.1.31", 11)
        result = fixture.run("0.1.30", 12)
        self.assertEqual(result.returncode, 1)
        self.assertFalse(os.path.exists(fixture.output))

    def test_an_item_without_a_build_number_stops_the_run(self):
        fixture = Fixture(self)
        with open(fixture.feed, "w", encoding="utf-8") as handle:
            handle.write(
                '<rss version="2.0" xmlns:sparkle="%s"><channel>'
                "<item><sparkle:shortVersionString>0.1.29</sparkle:shortVersionString></item>"
                "</channel></rss>" % appcast.SPARKLE_NS
            )
        result = fixture.run("0.1.30", 10)
        self.assertEqual(result.returncode, 1)
        self.assertIn("build number", result.stderr)


class ReleaseNotesTests(unittest.TestCase):
    NOTES = (
        "### Added\n\n"
        "- A <script>alert(1)</script> line & &amp; an entity.\n"
        "- A ]]> end marker, \"double\" and 'single' quotes.\n"
        "- \u0ab0\u0aab\u0ac2 \u2014 non-ASCII text.\n\n"
        "### Fixed\n\n"
        "- `code` and **bold**."
    )

    def item(self, path, version):
        root = ET.parse(path).getroot()
        for item in root.find("channel").findall("item"):
            if item.findtext("{%s}shortVersionString" % appcast.SPARKLE_NS) == version:
                return item
        self.fail("no item %s" % version)

    def test_the_item_has_the_notes_as_markdown(self):
        fixture = Fixture(self)
        fixture.write_notes(self.NOTES + "\n")
        result = fixture.run("0.1.31-beta", 11, existing=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        item = self.item(fixture.output, "0.1.31-beta")
        description = item.find("description")
        self.assertIsNotNone(description)
        self.assertEqual(description.get("{%s}format" % appcast.SPARKLE_NS), "markdown")
        self.assertEqual(description.text, self.NOTES)
        with open(fixture.output, encoding="utf-8") as handle:
            text = handle.read()
        self.assertIn('sparkle:format="markdown"', text)
        self.assertNotIn("<script>", text)

    def test_the_item_has_a_full_notes_link_and_no_notes_link(self):
        fixture = Fixture(self)
        result = fixture.run("0.1.31", 11, existing=False)
        self.assertEqual(result.returncode, 0, result.stderr)
        item = self.item(fixture.output, "0.1.31")
        self.assertIsNone(item.find("{%s}releaseNotesLink" % appcast.SPARKLE_NS))
        self.assertEqual(
            item.findtext("{%s}fullReleaseNotesLink" % appcast.SPARKLE_NS),
            "https://example.com/notes",
        )

    def test_the_notes_of_an_older_item_survive_a_second_publish(self):
        fixture = Fixture(self)
        fixture.write_notes(self.NOTES)
        fixture.publish("0.1.31", 11)
        fixture.write_notes("- The next change.\n")
        fixture.publish("0.1.32", 12)
        self.assertEqual(self.item(fixture.feed, "0.1.31").findtext("description"), self.NOTES)
        self.assertEqual(
            self.item(fixture.feed, "0.1.32").findtext("description"), "- The next change."
        )

    def test_notes_with_a_control_character_are_refused(self):
        fixture = Fixture(self)
        fixture.write_notes("- A bell \x07 here.\n")
        result = fixture.run("0.1.31", 11, existing=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("control character", result.stderr)
        self.assertFalse(os.path.exists(fixture.output))

    def test_empty_notes_are_refused(self):
        fixture = Fixture(self)
        fixture.write_notes(" \n\n")
        result = fixture.run("0.1.31", 11, existing=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(os.path.exists(fixture.output))


if __name__ == "__main__":
    unittest.main()
