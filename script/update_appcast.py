#!/usr/bin/env python3
"""Adds one release to the Sparkle appcast and keeps the older items.

usage: script/update_appcast.py --output FILE [--existing FILE] --version V
         --build-number N --archive DMG --url URL --notes-url URL
         --notes-file FILE --sign-output TEXT
         [--minimum-system-version 15.0] [--pub-date RFC2822]

--build-number is CFBundleVersion of that build (the workflow run number).
Sparkle compares it with the app's CFBundleVersion, so it must rise with each
release. It becomes <sparkle:version>; the SemVer string becomes
<sparkle:shortVersionString>.
--notes-file is the CHANGELOG.md section of the version (script/changelog.py
writes it). It goes into the item as <description sparkle:format="markdown">,
so Sparkle's update window shows only the changes (Sparkle 2.10 renders
Markdown in a text view, no web view). The item has no
<sparkle:releaseNotesLink>: Sparkle would show that link instead of the
description. --notes-url (the GitHub release page) becomes
<sparkle:fullReleaseNotesLink>. ElementTree escapes the text, and Sparkle
reads it back unchanged with its newlines, so no CDATA is needed.
--sign-output is the line that Sparkle's `sign_update` prints:
    sparkle:edSignature="..." length="..."
The script checks that `length` matches the archive. A version with a
pre-release part (0.1.31-beta) gets <sparkle:channel>beta</sparkle:channel>,
so only builds that opted into the beta channel see it. An item with the same
SemVer version is replaced, so a release built again does not make a duplicate.
The newest item goes first. It reads and writes no secret.

The new item must have both the highest SemVer version (SemVer 2.0 order,
with the pre-release rules) and the highest build number of the whole feed.
Otherwise the script writes no feed, prints the reason, and exits with 1:
Sparkle would offer an older release as an update, or never offer the new one.
The release workflow runs this script before it publishes the release, so
such a run stops the release and fails visibly in the appcast step.
"""

import argparse
import email.utils
import os
import re
import sys
import urllib.parse
import xml.etree.ElementTree as ET

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
DC_NS = "http://purl.org/dc/elements/1.1/"
ET.register_namespace("sparkle", SPARKLE_NS)
ET.register_namespace("dc", DC_NS)

VERSION_PATTERN = re.compile(r"^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?$")
# Control characters other than tab and newline make the feed invalid XML.
NOTES_CONTROL_PATTERN = re.compile(r"[\x00-\x08\x0b-\x1f\x7f]")


class FeedOrderError(Exception):
    """The new item would break the order of the feed."""


def parse_semver(text):
    """(major, minor, patch, prerelease identifiers) of a version string."""
    match = re.match(r"^([0-9]+)\.([0-9]+)\.([0-9]+)(?:-([A-Za-z0-9.]+))?$", text or "")
    if not match:
        raise FeedOrderError("'%s' is not a semantic version." % text)
    core = tuple(int(match.group(i)) for i in (1, 2, 3))
    prerelease = tuple(match.group(4).split(".")) if match.group(4) else ()
    return core, prerelease


def _compare_identifiers(left, right):
    left_numeric, right_numeric = left.isdigit(), right.isdigit()
    if left_numeric and right_numeric:
        return (int(left) > int(right)) - (int(left) < int(right))
    if left_numeric != right_numeric:
        return -1 if left_numeric else 1  # a number is lower than text
    return (left > right) - (left < right)


def compare_semver(left, right):
    """-1, 0 or 1 in SemVer 2.0 order. A release is higher than its
    pre-releases (0.1.31 > 0.1.31-beta)."""
    (left_core, left_pre), (right_core, right_pre) = parse_semver(left), parse_semver(right)
    if left_core != right_core:
        return -1 if left_core < right_core else 1
    if not left_pre or not right_pre:
        return (not left_pre) - (not right_pre)
    for a, b in zip(left_pre, right_pre):
        result = _compare_identifiers(a, b)
        if result:
            return result
    return (len(left_pre) > len(right_pre)) - (len(left_pre) < len(right_pre))


def check_feed_order(items, version, build_number):
    """Raises FeedOrderError when an item of the feed (other than the one
    with the same version, which the new item replaces) has a higher SemVer
    version than `version`, or has a build number that is not lower than
    `build_number`."""
    for item in items:
        old_version = item.findtext(sparkle("shortVersionString"))
        if old_version == version:
            continue
        old_build_text = item.findtext(sparkle("version"))
        if not old_build_text or not old_build_text.strip().isdigit():
            raise FeedOrderError(
                "The feed item '%s' has no whole build number (sparkle:version)." % old_version
            )
        if compare_semver(old_version, version) > 0:
            raise FeedOrderError(
                "The feed already has version %s, which is higher than %s. "
                "Sparkle would offer the older release as an update." % (old_version, version)
            )
        if int(old_build_text) >= int(build_number):
            raise FeedOrderError(
                "The feed item %s has build number %s, which is not lower than %s. "
                "Sparkle would not offer the new release." % (old_version, old_build_text, build_number)
            )


def sparkle(tag):
    return "{%s}%s" % (SPARKLE_NS, tag)


def read_notes(path):
    """The release notes text. Refuses empty text and control characters."""
    try:
        with open(path, encoding="utf-8") as handle:
            notes = handle.read()
    except (OSError, UnicodeDecodeError) as error:
        raise SystemExit("Cannot read the notes file: %s" % error)
    notes = notes.replace("\r\n", "\n").strip()
    if not notes:
        raise SystemExit("The notes file is empty.")
    if NOTES_CONTROL_PATTERN.search(notes):
        raise SystemExit("The notes file has a control character.")
    return notes


def parse_sign_output(text):
    signature = re.search(r'sparkle:edSignature="([A-Za-z0-9+/]+=*)"', text)
    length = re.search(r'length="([0-9]+)"', text)
    if not signature or not length:
        raise SystemExit("sign_update output has no edSignature and length.")
    return signature.group(1), int(length.group(1))


def new_feed():
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = "Rafu"
    ET.SubElement(channel, "description").text = "Rafu update feed"
    ET.SubElement(channel, "language").text = "en"
    return ET.ElementTree(rss)


def load_feed(path):
    if path and os.path.isfile(path) and os.path.getsize(path) > 0:
        tree = ET.parse(path)
        root = tree.getroot()
        if root.tag != "rss" or root.find("channel") is None:
            raise SystemExit("The existing appcast is not an RSS feed with a channel.")
        return tree
    return new_feed()


def build_item(args, signature, length, notes):
    item = ET.Element("item")
    ET.SubElement(item, "title").text = "Rafu %s" % args.version
    ET.SubElement(item, "pubDate").text = args.pub_date or email.utils.formatdate(usegmt=True)
    ET.SubElement(item, sparkle("version")).text = args.build_number
    ET.SubElement(item, sparkle("shortVersionString")).text = args.version
    ET.SubElement(item, sparkle("minimumSystemVersion")).text = args.minimum_system_version
    if "-" in args.version:
        ET.SubElement(item, sparkle("channel")).text = "beta"
    description = ET.SubElement(item, "description", {sparkle("format"): "markdown"})
    description.text = notes
    ET.SubElement(item, sparkle("fullReleaseNotesLink")).text = args.notes_url
    ET.SubElement(
        item,
        "enclosure",
        {
            "url": args.url,
            "length": str(length),
            "type": "application/octet-stream",
            sparkle("edSignature"): signature,
        },
    )
    return item


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True)
    parser.add_argument("--existing")
    parser.add_argument("--version", required=True)
    parser.add_argument("--build-number", required=True)
    parser.add_argument("--archive", required=True)
    parser.add_argument("--url", required=True)
    parser.add_argument("--notes-url", required=True)
    parser.add_argument("--notes-file", required=True)
    parser.add_argument("--sign-output", required=True)
    parser.add_argument("--minimum-system-version", default="15.0")
    parser.add_argument("--pub-date")
    args = parser.parse_args()

    if not VERSION_PATTERN.match(args.version):
        raise SystemExit("Version '%s' is not a semantic version." % args.version)
    if not re.match(r"^[0-9]+$", args.build_number):
        raise SystemExit("The build number must be a whole number.")
    if not args.url.startswith("https://"):
        raise SystemExit("The archive URL must use https.")
    url_name = urllib.parse.urlsplit(args.url).path.rsplit("/", 1)[-1]
    if url_name != os.path.basename(args.archive):
        raise SystemExit(
            "The archive URL ends in '%s' but the archive file is '%s'."
            % (url_name, os.path.basename(args.archive))
        )
    notes = read_notes(args.notes_file)
    signature, length = parse_sign_output(args.sign_output)
    archive_size = os.path.getsize(args.archive)
    if length != archive_size:
        raise SystemExit(
            "sign_update length %d differs from the archive size %d." % (length, archive_size)
        )

    tree = load_feed(args.existing)
    channel = tree.getroot().find("channel")
    try:
        check_feed_order(channel.findall("item"), args.version, args.build_number)
    except FeedOrderError as error:
        print("The appcast is not changed: %s" % error, file=sys.stderr)
        return 1
    for old in list(channel.findall("item")):
        if old.findtext(sparkle("shortVersionString")) == args.version:
            channel.remove(old)
    items = channel.findall("item")
    position = list(channel).index(items[0]) if items else len(list(channel))
    channel.insert(position, build_item(args, signature, length, notes))

    ET.indent(tree, space="  ")
    tree.write(args.output, encoding="utf-8", xml_declaration=True)
    with open(args.output, "a", encoding="utf-8") as handle:
        handle.write("\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
