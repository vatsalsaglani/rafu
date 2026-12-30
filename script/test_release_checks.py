#!/usr/bin/env python3
"""Tests of script/release_checks.py: the SDK gate, the build number of a
local release, the Live Activity note and the App Intents comparison.

Run: python3 -I -m unittest discover -s script -p 'test_*.py'
"""

import json
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import release_checks as checks  # noqa: E402

SCRIPT = os.path.join(HERE, "release_checks.py")

FEED = """<?xml version="1.0" encoding="utf-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
  <channel>
    <title>Rafu</title>
    <item>
      <title>0.1.34-beta</title>
      <sparkle:version>43</sparkle:version>
      <sparkle:shortVersionString>0.1.34-beta</sparkle:shortVersionString>
    </item>
    <item>
      <title>0.1.40</title>
      <sparkle:version>%s</sparkle:version>
      <sparkle:shortVersionString>0.1.40</sparkle:shortVersionString>
    </item>
    <item>
      <title>0.1.33-beta</title>
      <sparkle:version>42</sparkle:version>
      <sparkle:shortVersionString>0.1.33-beta</sparkle:shortVersionString>
    </item>
  </channel>
</rss>
"""

EMPTY_FEED = """<?xml version="1.0" encoding="utf-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
  <channel><title>Rafu</title></channel>
</rss>
"""


def run(*arguments):
    return subprocess.run(
        [sys.executable, "-I", SCRIPT] + list(arguments),
        capture_output=True,
        text=True,
    )


class VersionTests(unittest.TestCase):
    def test_the_same_version_is_enough(self):
        self.assertTrue(checks.version_at_least("27.3", "27.3"))

    def test_a_later_minor_patch_or_major_is_enough(self):
        self.assertTrue(checks.version_at_least("27.3.1", "27.3"))
        self.assertTrue(checks.version_at_least("27.4", "27.3"))
        self.assertTrue(checks.version_at_least("28", "27.3"))
        self.assertTrue(checks.version_at_least("28.0", "27.3"))

    def test_an_earlier_version_is_not_enough(self):
        self.assertFalse(checks.version_at_least("27.2", "27.3"))
        self.assertFalse(checks.version_at_least("26.4", "27.3"))
        self.assertFalse(checks.version_at_least("27", "27.3"))

    def test_minor_parts_compare_as_numbers(self):
        self.assertTrue(checks.version_at_least("27.10", "27.3"))

    def test_a_value_that_is_not_a_version_is_refused(self):
        for text in ["", "27.x", "27.3-beta", "macOS 27.3", "27.3.1.2"]:
            with self.assertRaises(checks.CheckError):
                checks.parse_version(text)

    def test_the_command_exit_codes(self):
        self.assertEqual(run("version-at-least", "27.3", "27.3").returncode, 0)
        self.assertEqual(run("version-at-least", "27.2", "27.3").returncode, 1)
        self.assertEqual(run("version-at-least", "nope", "27.3").returncode, 2)


class BuildNumberTests(unittest.TestCase):
    def test_the_next_number_is_the_highest_plus_one_in_any_order(self):
        self.assertEqual(checks.next_build_number(FEED % "50"), 51)
        self.assertEqual(checks.next_build_number(FEED % "1"), 44)

    def test_a_feed_with_no_item_starts_at_one(self):
        self.assertEqual(checks.next_build_number(EMPTY_FEED), 1)

    def test_an_item_with_no_whole_build_number_is_refused(self):
        for value in ["", "4x", "-3", "1.2"]:
            with self.assertRaises(checks.CheckError) as context:
                checks.next_build_number(FEED % value)
            self.assertIn("0.1.40", str(context.exception))

    def test_a_feed_that_is_not_xml_is_refused(self):
        with self.assertRaises(checks.CheckError):
            checks.next_build_number("<rss><channel>")

    def test_the_command_prints_the_number(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "appcast.xml")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(FEED % "50")
            result = run("next-build-number", "--appcast", path)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.strip(), "51")
            missing = run("next-build-number", "--appcast", os.path.join(folder, "none.xml"))
            self.assertEqual(missing.returncode, 1)
            self.assertEqual(missing.stdout, "")


class FeedOrderTests(unittest.TestCase):
    def test_a_higher_version_and_build_number_pass(self):
        checks.check_new_item(FEED % "44", "0.1.41", 45)

    def test_a_build_number_that_is_not_higher_fails(self):
        with self.assertRaises(checks.CheckError) as context:
            checks.check_new_item(FEED % "44", "0.1.41", 44)
        self.assertIn("44", str(context.exception))

    def test_a_lower_version_fails(self):
        with self.assertRaises(checks.CheckError):
            checks.check_new_item(FEED % "44", "0.1.35-beta", 45)

    def test_the_next_build_number_always_passes_for_a_higher_version(self):
        feed = FEED % "44"
        checks.check_new_item(feed, "0.2.0", checks.next_build_number(feed))

    def test_the_command_exit_codes(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "appcast.xml")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write(FEED % "44")
            ok = run("check-feed-order", "--appcast", path, "--version", "0.1.41", "--build-number", "45")
            self.assertEqual(ok.returncode, 0, ok.stderr)
            bad = run("check-feed-order", "--appcast", path, "--version", "0.1.41", "--build-number", "x")
            self.assertEqual(bad.returncode, 1)


class NoteTests(unittest.TestCase):
    NOTE = checks.LIVE_ACTIVITY_NOTE

    def test_the_note_is_found_as_a_line_or_a_list_line(self):
        for line in [self.NOTE, "- " + self.NOTE, "* " + self.NOTE, "  - " + self.NOTE + "  "]:
            notes = "### Added\n\n- Rafu shows a Live Activity.\n%s\n" % line
            self.assertTrue(checks.has_live_activity_note(notes), line)

    def test_windows_line_ends_are_accepted(self):
        self.assertTrue(checks.has_live_activity_note("- A change.\r\n- %s\r\n" % self.NOTE))

    def test_a_missing_or_changed_note_is_refused(self):
        for notes in [
            "### Added\n\n- A change.\n",
            "- The Dynamic Island feature needs macOS 27.3 or later.\n",
            "- %s Also more.\n" % self.NOTE,
            "- Note: %s\n" % self.NOTE,
        ]:
            self.assertFalse(checks.has_live_activity_note(notes), notes)

    def test_the_command_exit_codes(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "changes.md")
            with open(path, "w", encoding="utf-8") as handle:
                handle.write("- A change.\n")
            missing = run("check-notes", "--file", path)
            self.assertEqual(missing.returncode, 1)
            self.assertIn(self.NOTE, missing.stderr)
            with open(path, "a", encoding="utf-8") as handle:
                handle.write("- %s\n" % self.NOTE)
            self.assertEqual(run("check-notes", "--file", path).returncode, 0)


class ActionTests(unittest.TestCase):
    @staticmethod
    def actions(*names):
        return json.dumps({"actions": {name: {"identifier": name} for name in names}, "version": 1})

    def test_the_names_are_sorted(self):
        names = checks.action_names(self.actions("RafuShowPage1Intent", "RafuAllow0Intent"))
        self.assertEqual(names, ["RafuAllow0Intent", "RafuShowPage1Intent"])

    def test_equal_lists_pass(self):
        checks.compare_action_names(["A", "B"], ["B", "A"])

    def test_a_difference_names_each_side(self):
        with self.assertRaises(checks.CheckError) as context:
            checks.compare_action_names(["A", "B"], ["A", "C"])
        message = str(context.exception)
        self.assertIn("only in the app: B", message)
        self.assertIn("only in the widget extension: C", message)

    def test_two_empty_lists_fail(self):
        with self.assertRaises(checks.CheckError):
            checks.compare_action_names([], [])

    def test_a_file_without_actions_is_refused(self):
        for text in ["[]", "{}", '{"actions": []}', "not json"]:
            with self.assertRaises(checks.CheckError):
                checks.action_names(text)

    def test_the_command(self):
        with tempfile.TemporaryDirectory() as folder:
            app = os.path.join(folder, "app.json")
            extension = os.path.join(folder, "extension.json")
            with open(app, "w", encoding="utf-8") as handle:
                handle.write(self.actions("RafuAllow0Intent", "RafuDeny0Intent"))
            with open(extension, "w", encoding="utf-8") as handle:
                handle.write(self.actions("RafuDeny0Intent", "RafuAllow0Intent"))
            result = run("compare-actions", app, extension)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.split(), ["RafuAllow0Intent", "RafuDeny0Intent"])
            with open(extension, "w", encoding="utf-8") as handle:
                handle.write(self.actions("RafuAllow0Intent"))
            result = run("compare-actions", app, extension)
            self.assertEqual(result.returncode, 1)
            self.assertIn("RafuDeny0Intent", result.stderr)


class WhatsNewContent(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.version = os.path.join(self.folder.name, "0.1.39-beta")
        for grade in ("indigo", "khadi"):
            os.makedirs(os.path.join(self.version, grade))
            self.still(grade, b"jpeg")

    def still(self, grade, data):
        with open(os.path.join(self.version, grade, "chat.jpg"), "wb") as handle:
            handle.write(data)

    def write(self, **changes):
        feature = dict.fromkeys(checks.WHATS_NEW_TEXTS, "text")
        feature["stills"] = ["chat"]
        feature["buttons"] = [{"title": "Go", "action": "openChat"}]
        feature.update(changes)
        self.write_pages([feature])
        return feature

    def write_pages(self, features, folder=None):
        with open(os.path.join(folder or self.version, "whats-new.json"), "w", encoding="utf-8") as handle:
            json.dump({"features": features}, handle)

    def write_no_pages(self, value):
        with open(os.path.join(self.folder.name, "no-pages.json"), "w", encoding="utf-8") as handle:
            json.dump(value, handle)

    def refuses(self, words="", version="0.1.39-beta"):
        with self.assertRaises(checks.CheckError) as context:
            checks.check_whats_new(self.folder.name, version)
        self.assertIn(words, str(context.exception))

    def command(self, version):
        return run("check-whats-new", "--folder", self.folder.name, "--version", version)

    def test_a_good_folder(self):
        self.write()
        self.assertEqual(checks.check_whats_new(self.folder.name, "0.1.39-beta"), [])

    def test_broken_folders(self):
        self.refuses()
        self.write(title="")
        self.refuses()
        self.write(buttons=[{"title": "Go", "action": "runShell"}])
        self.refuses()
        self.write(stills=[], scene="video")
        self.refuses()
        self.write(stills=["../chat"])
        self.refuses()
        self.write()
        self.still("khadi", b"0" * checks.WHATS_NEW_MAX_PICTURES)
        self.refuses()
        os.remove(os.path.join(self.version, "khadi", "chat.jpg"))
        self.refuses()

    def test_a_version_with_no_pages_needs_a_reason(self):
        self.write()
        missing = self.command("0.1.40-beta")
        self.assertEqual(missing.returncode, 1)
        self.assertIn("Add the folder", missing.stderr)
        self.assertIn("no-pages.json", missing.stderr)
        self.write_no_pages({"0.1.40-beta": "Only fixes."})
        result = self.command("0.1.40-beta")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            result.stdout.strip(), "note: 0.1.40-beta has no pages on purpose: Only fixes.")
        # The next version makes its own choice.
        self.assertEqual(self.command("0.1.41-beta").returncode, 1)

    def test_a_folder_and_a_reason_together_fail(self):
        self.write()
        self.write_no_pages({"0.1.39-beta": "Only fixes."})
        self.refuses("Remove one of them")
        self.assertEqual(self.command("0.1.39-beta").returncode, 1)

    def test_a_broken_reason_file_fails(self):
        self.write()
        for value in [[], {"0.1.40-beta": ""}, {"next": "Only fixes."}]:
            self.write_no_pages(value)
            self.refuses("no-pages.json")

    def test_no_folder_at_all_fails(self):
        result = run(
            "check-whats-new", "--folder", os.path.join(self.folder.name, "none"), "--version", "0.1.39-beta")
        self.assertEqual(result.returncode, 1)

    def test_a_folder_newer_than_the_release_fails(self):
        self.write()
        self.refuses("newer than", version="0.1.38-beta")

    def test_the_name_of_a_folder_is_a_version(self):
        self.write()
        for name in ["v0.1.38-beta", "0.1.38+7", "drafts"]:
            path = os.path.join(self.folder.name, name)
            os.mkdir(path)
            self.refuses("is not a version")
            os.rmdir(path)

    def test_the_limits_of_a_version(self):
        feature = self.write()
        pages = [dict(feature, id="page-%d" % index) for index in range(9)]
        self.write_pages(pages[:8])
        checks.check_whats_new(self.folder.name, "0.1.39-beta")
        self.write_pages(pages)
        self.refuses("9 features")
        self.write_pages([pages[0], pages[0]])
        self.refuses("earlier feature")
        self.write(id="Page One")
        self.refuses("bad id")
        main = {"title": "Go", "action": "openChat", "main": True}
        self.write(buttons=[main, main])
        self.refuses("main button")

    def test_an_id_in_two_versions_is_only_a_note(self):
        feature = self.write(stills=[], scene="note")
        newer = os.path.join(self.folder.name, "0.1.41-beta")
        os.mkdir(newer)
        self.write_pages([feature], folder=newer)
        notes = checks.check_whats_new(self.folder.name, "0.1.41-beta")
        self.assertEqual(len(notes), 1)
        self.assertIn("0.1.39-beta and 0.1.41-beta", notes[0])


if __name__ == "__main__":
    unittest.main()
