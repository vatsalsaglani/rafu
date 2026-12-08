#!/usr/bin/env python3
"""Tests of the release disk image layout: script/dmg_settings.py,
script/dmg-requirements.txt, script/build_dmg.sh and the Installer/ art.

These tests do not need dmgbuild. They run the settings file the way dmgbuild
does (exec with `defines`) and read the PNG sizes from the file headers.

Run: python3 -I -m unittest discover -s script -p 'test_*.py'
"""

import os
import re
import struct
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SETTINGS = os.path.join(HERE, "dmg_settings.py")
REQUIREMENTS = os.path.join(HERE, "dmg-requirements.txt")
BUILD_SCRIPT = os.path.join(HERE, "build_dmg.sh")
INSTALLER = os.path.join(ROOT, "Installer")
BACKGROUND = os.path.join(INSTALLER, "background.png")
BACKGROUND_2X = os.path.join(INSTALLER, "background@2x.png")


def load_settings(app, background=BACKGROUND):
    namespace = {"defines": {"app": app, "background": background}}
    with open(SETTINGS, encoding="utf-8") as handle:
        exec(compile(handle.read(), SETTINGS, "exec"), namespace)
    return namespace


def png_size(path):
    with open(path, "rb") as handle:
        header = handle.read(24)
    if header[:8] != b"\x89PNG\r\n\x1a\n" or header[12:16] != b"IHDR":
        raise AssertionError(f"{path} is not a PNG")
    return struct.unpack(">II", header[16:24])


class DmgSettingsTests(unittest.TestCase):
    def setUp(self):
        self.app = "/tmp/stage/Rafu.app"
        self.settings = load_settings(self.app)

    def test_format_and_file_system(self):
        self.assertEqual(self.settings["format"], "UDZO")
        self.assertEqual(self.settings["filesystem"], "HFS+")

    def test_contents_are_the_app_and_an_applications_link(self):
        self.assertEqual(self.settings["files"], [self.app])
        self.assertEqual(self.settings["symlinks"], {"Applications": "/Applications"})

    def test_volume_icon_is_the_app_icon(self):
        self.assertEqual(
            self.settings["icon"],
            os.path.join(self.app, "Contents", "Resources", "Rafu.icns"),
        )

    def test_icons_sit_on_the_two_patches(self):
        self.assertEqual(
            self.settings["icon_locations"],
            {"Rafu.app": (176, 186), "Applications": (464, 186)},
        )
        self.assertEqual(self.settings["icon_size"], 128)
        self.assertEqual(self.settings["text_size"], 13)
        self.assertIsNone(self.settings["arrange_by"])

    def test_window_fits_the_background(self):
        (_, _), (width, height) = self.settings["window_rect"]
        art_width, art_height = png_size(BACKGROUND)
        self.assertEqual(width, art_width)
        # The window height includes the title bar; the art is taller than
        # the content area so no plain gap shows below it.
        self.assertLessEqual(height, art_height)
        self.assertGreaterEqual(height, 400)

    def test_finder_chrome_is_off(self):
        for key in ("show_status_bar", "show_tab_view", "show_toolbar", "show_pathbar", "show_sidebar"):
            self.assertIs(self.settings[key], False, key)
        self.assertEqual(self.settings["default_view"], "icon-view")

    def test_background_is_passed_through(self):
        self.assertEqual(self.settings["background"], BACKGROUND)

    def test_no_compression_level(self):
        # dmgbuild 2 ignores it and warns.
        self.assertNotIn("compression_level", self.settings)


class InstallerArtTests(unittest.TestCase):
    def test_background_sizes(self):
        self.assertEqual(png_size(BACKGROUND), (640, 440))
        self.assertEqual(png_size(BACKGROUND_2X), (1280, 880))

    def test_fonts_and_license_are_present(self):
        for name in (
            "InstrumentSerif-Regular.ttf",
            "InstrumentSerif-Italic.ttf",
            "OFL.txt",
            "NotoSerifGujarati[wght].ttf",
            "NotoSerifGujarati-OFL.txt",
        ):
            path = os.path.join(INSTALLER, "fonts", name)
            self.assertTrue(os.path.isfile(path), path)


class RequirementsTests(unittest.TestCase):
    def test_every_requirement_is_pinned_with_a_hash(self):
        with open(REQUIREMENTS, encoding="utf-8") as handle:
            lines = [line.strip() for line in handle if line.strip() and not line.startswith("#")]
        names = set()
        for line in lines:
            match = re.fullmatch(r"([A-Za-z0-9_.-]+)==([0-9][0-9A-Za-z.]*) --hash=sha256:([0-9a-f]{64})", line)
            self.assertIsNotNone(match, line)
            names.add(match.group(1).lower().replace("-", "_"))
        self.assertEqual(names, {"dmgbuild", "ds_store", "mac_alias"})


class BuildScriptTests(unittest.TestCase):
    def run_script(self, *args):
        return subprocess.run(
            ["/bin/bash", BUILD_SCRIPT, *args],
            capture_output=True,
            text=True,
            timeout=60,
        )

    def test_missing_arguments_print_usage(self):
        result = self.run_script()
        self.assertEqual(result.returncode, 2)
        self.assertIn("usage:", result.stderr)

    def test_unknown_argument_prints_usage(self):
        result = self.run_script("--app")
        self.assertEqual(result.returncode, 2)

    def test_rejects_a_folder_that_is_not_an_app_bundle(self):
        with tempfile.TemporaryDirectory() as folder:
            fake = os.path.join(folder, "Rafu.app")
            os.makedirs(os.path.join(fake, "Contents", "Resources"))
            result = self.run_script("--app", fake, "--output", os.path.join(folder, "out.dmg"))
            self.assertEqual(result.returncode, 1)
            self.assertIn("not an app bundle", result.stderr)

    def test_rejects_an_old_python(self):
        with tempfile.TemporaryDirectory() as folder:
            app = os.path.join(folder, "Rafu.app")
            os.makedirs(os.path.join(app, "Contents", "MacOS"))
            os.makedirs(os.path.join(app, "Contents", "Resources"))
            open(os.path.join(app, "Contents", "Resources", "Rafu.icns"), "wb").close()
            old_python = os.path.join(folder, "python")
            with open(old_python, "w", encoding="utf-8") as handle:
                handle.write("#!/bin/sh\nexit 1\n")
            os.chmod(old_python, 0o755)
            result = subprocess.run(
                ["/bin/bash", BUILD_SCRIPT, "--app", app, "--output", os.path.join(folder, "out.dmg")],
                capture_output=True,
                text=True,
                timeout=60,
                env={**os.environ, "PYTHON": old_python},
            )
            self.assertEqual(result.returncode, 1)
            self.assertIn("not Python 3.11 or later", result.stderr)
            self.assertFalse(os.path.exists(os.path.join(folder, "out.dmg")))


if __name__ == "__main__":
    unittest.main()
