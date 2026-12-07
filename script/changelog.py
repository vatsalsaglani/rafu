#!/usr/bin/env python3
"""Reads and checks CHANGELOG.md, and writes the section of one version.

usage: script/changelog.py --file CHANGELOG.md --check
       script/changelog.py --file CHANGELOG.md --version V --output FILE

A section starts at a heading `## [<version>] - YYYY-MM-DD` (or
`## [Unreleased]`) and ends at the next `## ` heading or at the end of the
file. A `## ` line inside a fenced code block is not a heading.

--check checks the whole file: each `## ` heading has the form above, each
version is there one time, the versions are in descending SemVer order, and
`[Unreleased]`, when present, is first.

--version writes the body of that version's section to --output (stripped,
one final newline). The release workflow uses it for the GitHub release
notes and the update feed item, so the release fails when the version has
no section, no date, no list line, a control character, or more than 16 KiB.
On an error it prints the reason, writes no file, and exits with 1.
"""

import argparse
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from update_appcast import FeedOrderError, compare_semver  # noqa: E402

SEMVER = r"[0-9]+\.[0-9]+\.[0-9]+(?:-[A-Za-z0-9.]+)?"
HEADING_PATTERN = re.compile(
    r"^## \[(Unreleased|%s)\]( - ([0-9]{4}-[0-9]{2}-[0-9]{2}))?\s*$" % SEMVER
)
FENCE_PATTERN = re.compile(r"^\s*(```|~~~)")
CONTROL_PATTERN = re.compile(r"[\x00-\x08\x0b-\x1f\x7f]")
MAXIMUM_SECTION_BYTES = 16 * 1024
UNRELEASED = "Unreleased"


class ChangelogError(Exception):
    """The changelog cannot give the notes of a release."""


def _headings(text):
    """(line index, line) of each `## ` line outside a fenced code block."""
    found = []
    fence = None
    for index, line in enumerate(text.split("\n")):
        match = FENCE_PATTERN.match(line)
        if match:
            marker = match.group(1)
            if fence is None:
                fence = marker
            elif fence == marker:
                fence = None
            continue
        if fence is None and line.startswith("## "):
            found.append((index, line))
    return found


def parse(text):
    """A list of (version, date or None, body) in file order. Raises
    ChangelogError for a `## ` heading that does not match the rule."""
    lines = text.split("\n")
    headings = _headings(text)
    sections = []
    for position, (index, line) in enumerate(headings):
        match = HEADING_PATTERN.match(line)
        if not match:
            raise ChangelogError(
                "CHANGELOG.md line %d: '%s' is not '## [<version>] - YYYY-MM-DD' "
                "or '## [Unreleased]'." % (index + 1, line.strip())
            )
        end = headings[position + 1][0] if position + 1 < len(headings) else len(lines)
        body = "\n".join(lines[index + 1:end])
        sections.append((match.group(1), match.group(3), body))
    return sections


def section(text, version):
    """The stripped body of the section of `version`. Raises ChangelogError
    with a message that says what to do."""
    for found, date, body in parse(text):
        if found != version:
            continue
        if not date:
            raise ChangelogError(
                "The CHANGELOG.md section of %s has no date. "
                "Write '## [%s] - YYYY-MM-DD'." % (version, version)
            )
        body = body.strip()
        if not any(line.startswith("- ") for line in body.split("\n")):
            raise ChangelogError(
                "The CHANGELOG.md section of %s has no list line ('- ...'). "
                "Add the changes of this version." % version
            )
        if CONTROL_PATTERN.search(body):
            raise ChangelogError(
                "The CHANGELOG.md section of %s has a control character. "
                "Remove it; the update feed cannot hold it." % version
            )
        if len(body.encode("utf-8")) > MAXIMUM_SECTION_BYTES:
            raise ChangelogError(
                "The CHANGELOG.md section of %s is larger than 16 KiB. "
                "Make it shorter." % version
            )
        return body
    raise ChangelogError(
        "CHANGELOG.md has no section '## [%s] - YYYY-MM-DD'. "
        "Rename '## [Unreleased]' and push again." % version
    )


def check(text):
    """Raises ChangelogError when the file breaks a rule of --check."""
    sections = parse(text)
    seen = set()
    previous = None
    for position, (version, _date, _body) in enumerate(sections):
        if version in seen:
            raise ChangelogError("CHANGELOG.md has the section '%s' two times." % version)
        seen.add(version)
        if version == UNRELEASED:
            if position != 0:
                raise ChangelogError("'## [Unreleased]' must be the first section of CHANGELOG.md.")
            continue
        if previous is not None:
            try:
                order = compare_semver(previous, version)
            except FeedOrderError as error:
                raise ChangelogError(str(error))
            if order <= 0:
                raise ChangelogError(
                    "CHANGELOG.md has %s before %s. Put the newest version first."
                    % (previous, version)
                )
        previous = version


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--file", required=True)
    parser.add_argument("--check", action="store_true")
    parser.add_argument("--version")
    parser.add_argument("--output")
    args = parser.parse_args(argv)
    if not args.check and not (args.version and args.output):
        parser.error("give --check, or --version and --output")

    try:
        with open(args.file, encoding="utf-8") as handle:
            text = handle.read()
    except (OSError, UnicodeDecodeError) as error:
        print("Cannot read %s: %s" % (args.file, error), file=sys.stderr)
        return 1
    try:
        if args.check:
            check(text)
            print("%s is valid." % args.file)
            return 0
        body = section(text, args.version)
    except ChangelogError as error:
        print(str(error), file=sys.stderr)
        return 1
    with open(args.output, "w", encoding="utf-8") as handle:
        handle.write(body + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
