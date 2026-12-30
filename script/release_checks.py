#!/usr/bin/env python3
"""Small checks for the build and the local release of the Live Activity.

usage: script/release_checks.py version-at-least HAVE NEED
       script/release_checks.py next-build-number --appcast FILE
       script/release_checks.py check-feed-order --appcast FILE --version V --build-number N
       script/release_checks.py check-notes --file FILE
       script/release_checks.py check-whats-new --folder Resources/WhatsNew --version V
       script/release_checks.py compare-actions APP.actionsdata EXTENSION.actionsdata

version-at-least exits 0 when the version HAVE (for example the SDK version
27.3) is NEED or later, 1 when it is lower, and 2 when a value is not a
version. script/build_and_run.sh, script/release_local.sh and the release
workflow use it for the macOS 27.3 SDK gate.

next-build-number prints the highest <sparkle:version> of the appcast plus 1
(1 for a feed with no item). The local release uses it for CFBundleVersion,
because it has no workflow run number. A later CI release must start above
this number.

check-feed-order exits 1 when a new item with version V and build number N
cannot go into the appcast (the rule of script/update_appcast.py): the local
release checks this before the long build.

check-notes exits 1 when the file (the CHANGELOG.md section of a version)
has no line with the text of LIVE_ACTIVITY_NOTE. The line can be a list
line ("- ...").

check-whats-new exits 1 when a content folder of the What's New window is
broken: the file is not valid, an action or a scene is unknown, a picture is
missing in one of the two grades, the pictures are too large, an id is there
two times, a page has two main buttons, there are more than 8 pages, or the
name of the folder is not a version or is newer than V. Each release makes a
choice: V has a folder, or V has a line in <folder>/no-pages.json (an object of
version to reason). With no choice, or with the two, it exits 1. An id in two
versions is only a note: in a tour over the two, the newer page wins.

compare-actions reads the "actions" object of two `extract.actionsdata`
files (written by Xcode's appintentsmetadataprocessor) and prints the action
names. It exits 1 when the two lists differ or when they are empty: the app
and the widget extension must declare the same App Intents.

It reads and writes no secret.
"""

import argparse
import json
import os
import re
import sys
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from update_appcast import FeedOrderError, check_feed_order, compare_semver, parse_semver  # noqa: E402

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
LIVE_ACTIVITY_NOTE = "The Dynamic Island / Live Activity feature needs macOS 27.3 or later."
VERSION_PATTERN = re.compile(r"^[0-9]+(\.[0-9]+){0,2}$")
LIST_MARKER_PATTERN = re.compile(r"^[-*]\s+")


class CheckError(Exception):
    """A check failed. The message says what to do."""


def parse_version(text):
    """(major, minor, patch) of "27", "27.3" or "27.3.1"."""
    text = text.strip()
    if not VERSION_PATTERN.match(text):
        raise CheckError("'%s' is not a version such as 27.3." % text)
    parts = [int(part) for part in text.split(".")]
    return tuple(parts + [0] * (3 - len(parts)))


def version_at_least(have, need):
    return parse_version(have) >= parse_version(need)


def highest_build_number(appcast_text):
    """The highest whole <sparkle:version> of the feed, or 0 when the feed has
    no item. Raises CheckError for a feed that is not XML or an item whose
    build number is not a whole number."""
    try:
        root = ET.fromstring(appcast_text)
    except ET.ParseError as error:
        raise CheckError("The appcast is not valid XML: %s" % error)
    highest = 0
    for item in root.iter("item"):
        text = (item.findtext("{%s}version" % SPARKLE_NS) or "").strip()
        if not text.isdigit():
            raise CheckError(
                "The appcast item '%s' has no whole build number (sparkle:version)."
                % (item.findtext("{%s}shortVersionString" % SPARKLE_NS) or "?")
            )
        highest = max(highest, int(text))
    return highest


def next_build_number(appcast_text):
    return highest_build_number(appcast_text) + 1


def check_new_item(appcast_text, version, build_number):
    """Raises CheckError when an item with this version and build number
    would break the order of the feed."""
    try:
        root = ET.fromstring(appcast_text)
    except ET.ParseError as error:
        raise CheckError("The appcast is not valid XML: %s" % error)
    if not str(build_number).isdigit():
        raise CheckError("The build number '%s' is not a whole number." % build_number)
    try:
        check_feed_order(list(root.iter("item")), version, str(build_number))
    except FeedOrderError as error:
        raise CheckError(str(error))


def has_live_activity_note(notes_text):
    """True when one line of the notes, without a list marker, is the note."""
    for line in notes_text.replace("\r\n", "\n").split("\n"):
        line = LIST_MARKER_PATTERN.sub("", line.strip(), count=1).strip()
        if line == LIVE_ACTIVITY_NOTE:
            return True
    return False


def action_names(actionsdata_text):
    """The sorted action names of an `extract.actionsdata` file."""
    try:
        data = json.loads(actionsdata_text)
    except ValueError as error:
        raise CheckError("The actions file is not JSON: %s" % error)
    actions = data.get("actions") if isinstance(data, dict) else None
    if not isinstance(actions, dict):
        raise CheckError("The actions file has no 'actions' object.")
    return sorted(actions.keys())


def compare_action_names(app_names, extension_names):
    """Raises CheckError when the lists differ or are empty."""
    if not app_names and not extension_names:
        raise CheckError("Neither metadata file declares an App Intent.")
    only_app = sorted(set(app_names) - set(extension_names))
    only_extension = sorted(set(extension_names) - set(app_names))
    if only_app or only_extension:
        parts = []
        if only_app:
            parts.append("only in the app: " + ", ".join(only_app))
        if only_extension:
            parts.append("only in the widget extension: " + ", ".join(only_extension))
        raise CheckError(
            "The app and the widget extension declare different App Intents (%s). "
            "Declare each intent type in both RafuActivityIntents.swift files." % "; ".join(parts)
        )


# Keep in step with Sources/RafuCore/AppUpdate/WhatsNewContent.swift.
WHATS_NEW_ACTIONS = {
    "openChat", "focusMessageField", "newNote", "appearanceSettings", "voiceSettings", "rafuLook",
}
WHATS_NEW_SCENES = {"messageField", "note", "glass", "effort", "mascot", "themes", "replyViews"}
WHATS_NEW_TEXTS = ("id", "symbol", "name", "title", "text", "picture")
WHATS_NEW_GRADES = ("indigo", "khadi")
WHATS_NEW_MAX_JSON = 64 * 1024
WHATS_NEW_MAX_PICTURES = 1_500_000
# WhatsNewTour.maximumPagesOfVersion
WHATS_NEW_MAX_FEATURES = 8
WHATS_NEW_NO_PAGES = "no-pages.json"
STILL_NAME_PATTERN = re.compile(r"^[a-z0-9-]+$")


def check_whats_new_folder(folder):
    """The ids of the pages. Raises CheckError when the content of one version
    is broken."""
    path = os.path.join(folder, "whats-new.json")
    text = _read(path)
    if len(text.encode("utf-8")) > WHATS_NEW_MAX_JSON:
        raise CheckError("%s is larger than %d bytes." % (path, WHATS_NEW_MAX_JSON))
    try:
        data = json.loads(text)
    except ValueError as error:
        raise CheckError("%s is not JSON: %s" % (path, error))
    features = data.get("features") if isinstance(data, dict) else None
    if not isinstance(features, list) or not features:
        raise CheckError("%s has no features." % path)
    if len(features) > WHATS_NEW_MAX_FEATURES:
        raise CheckError(
            "%s has %d features; the limit is %d." % (path, len(features), WHATS_NEW_MAX_FEATURES)
        )
    ids = []
    size = 0
    for place, feature in enumerate(features, 1):
        where = "%s, feature %d" % (path, place)
        if not isinstance(feature, dict):
            raise CheckError("%s is not an object." % where)
        for key in WHATS_NEW_TEXTS:
            if not isinstance(feature.get(key), str) or not feature[key].strip():
                raise CheckError("%s has no '%s'." % (where, key))
        if not STILL_NAME_PATTERN.match(feature["id"]):
            raise CheckError("%s has a bad id. Use a-z, 0-9 and '-'." % where)
        if feature["id"] in ids:
            raise CheckError("%s has the id '%s' of an earlier feature." % (where, feature["id"]))
        ids.append(feature["id"])
        if sum(1 for button in feature.get("buttons", []) if button.get("main")) > 1:
            raise CheckError("%s has more than one main button." % where)
        for button in feature.get("buttons", []):
            if button.get("action") not in WHATS_NEW_ACTIONS or not button.get("title"):
                raise CheckError("%s has a button with no title or an unknown action." % where)
        stills = feature.get("stills", [])
        if not stills and feature.get("scene") not in WHATS_NEW_SCENES:
            raise CheckError("%s has no pictures and no known scene." % where)
        for name in stills:
            if not isinstance(name, str) or not STILL_NAME_PATTERN.match(name):
                raise CheckError("%s has a bad picture name." % where)
            for grade in WHATS_NEW_GRADES:
                still = os.path.join(folder, grade, name + ".jpg")
                if not os.path.isfile(still):
                    raise CheckError("%s: %s is missing." % (where, still))
                size += os.path.getsize(still)
    if size > WHATS_NEW_MAX_PICTURES:
        raise CheckError(
            "The pictures in %s have %d bytes; the limit is %d." % (folder, size, WHATS_NEW_MAX_PICTURES)
        )
    return ids


def _whats_new_compare(left, right):
    try:
        return compare_semver(left, right)
    except FeedOrderError as error:
        raise CheckError(str(error))


def whats_new_no_pages(folder):
    """The versions that have no pages on purpose, each with its reason."""
    path = os.path.join(folder, WHATS_NEW_NO_PAGES)
    if not os.path.exists(path):
        return {}
    try:
        data = json.loads(_read(path))
    except ValueError as error:
        raise CheckError("%s is not JSON: %s" % (path, error))
    if not isinstance(data, dict):
        raise CheckError("%s is not an object of version to reason." % path)
    for name, reason in data.items():
        try:
            parse_semver(name)
        except FeedOrderError as error:
            raise CheckError("%s: %s" % (path, error))
        if not isinstance(reason, str) or not reason.strip():
            raise CheckError("%s has no reason for %s." % (path, name))
    return data


def check_whats_new(folder, version):
    """Checks each content folder, and that `version` has pages or a reason to
    have none. Returns the notes to print."""
    names = sorted(os.listdir(folder)) if os.path.isdir(folder) else []
    versions = [name for name in names if os.path.isdir(os.path.join(folder, name))]
    notes = []
    checked = []
    owners = {}
    for name in versions:
        try:
            parse_semver(name)
        except FeedOrderError:
            raise CheckError(
                "The folder %s/%s is not a version such as 0.1.41-beta (no 'v', no '+')." % (folder, name)
            )
        for other in checked:
            if _whats_new_compare(name, other) == 0:
                raise CheckError("The folders %s and %s are the same version." % (other, name))
        if _whats_new_compare(name, version) > 0:
            raise CheckError("The folder %s/%s is newer than %s." % (folder, name, version))
        checked.append(name)
        for page in check_whats_new_folder(os.path.join(folder, name)):
            owners.setdefault(page, []).append(name)
    for page, pages in sorted(owners.items()):
        if len(pages) > 1:
            notes.append(
                "note: the id '%s' is in %s. In a tour over them, only the newest page shows."
                % (page, " and ".join(pages))
            )
    reasons = whats_new_no_pages(folder)
    for name in reasons:
        if any(_whats_new_compare(name, other) == 0 for other in versions):
            raise CheckError(
                "%s has a folder in %s and a line in %s. Remove one of them."
                % (name, folder, WHATS_NEW_NO_PAGES)
            )
    if version in versions:
        return notes
    if version not in reasons:
        raise CheckError(
            "%s has no pages for the What's New window. Add the folder %s/%s, or a line "
            '"%s": "<reason>" in %s/%s.'
            % (version, folder, version, version, folder, WHATS_NEW_NO_PAGES)
        )
    notes.append("note: %s has no pages on purpose: %s" % (version, reasons[version]))
    return notes


def _read(path):
    try:
        with open(path, encoding="utf-8") as handle:
            return handle.read()
    except (OSError, UnicodeDecodeError) as error:
        raise CheckError("Cannot read %s: %s" % (path, error))


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    at_least = commands.add_parser("version-at-least")
    at_least.add_argument("have")
    at_least.add_argument("need")
    build = commands.add_parser("next-build-number")
    build.add_argument("--appcast", required=True)
    order = commands.add_parser("check-feed-order")
    order.add_argument("--appcast", required=True)
    order.add_argument("--version", required=True)
    order.add_argument("--build-number", required=True)
    notes = commands.add_parser("check-notes")
    notes.add_argument("--file", required=True)
    whats_new = commands.add_parser("check-whats-new")
    whats_new.add_argument("--folder", required=True)
    whats_new.add_argument("--version", required=True)
    compare = commands.add_parser("compare-actions")
    compare.add_argument("app")
    compare.add_argument("extension")
    args = parser.parse_args(argv)

    try:
        if args.command == "version-at-least":
            return 0 if version_at_least(args.have, args.need) else 1
        if args.command == "next-build-number":
            print(next_build_number(_read(args.appcast)))
            return 0
        if args.command == "check-feed-order":
            check_new_item(_read(args.appcast), args.version, args.build_number)
            return 0
        if args.command == "check-notes":
            if not has_live_activity_note(_read(args.file)):
                print(
                    "The release notes have no line '%s'. Add it to the CHANGELOG.md "
                    "section of this version." % LIVE_ACTIVITY_NOTE,
                    file=sys.stderr,
                )
                return 1
            return 0
        if args.command == "check-whats-new":
            for note in check_whats_new(args.folder, args.version):
                print(note)
            return 0
        if args.command == "compare-actions":
            app_names = action_names(_read(args.app))
            extension_names = action_names(_read(args.extension))
            compare_action_names(app_names, extension_names)
            print("\n".join(app_names))
            return 0
    except CheckError as error:
        print(str(error), file=sys.stderr)
        return 2 if args.command == "version-at-least" else 1
    return 2


if __name__ == "__main__":
    sys.exit(main())
