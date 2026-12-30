#!/usr/bin/env bash
# Builds a signed and notarized Rafu release on this Mac.
#
# usage: script/release_local.sh <version> [--dry-run | --publish]
#
# The hosted GitHub images have no macOS 27.3 SDK yet, and a build with an
# older SDK has no Live Activity, so .github/workflows/release.yml stops early
# and a release is built here. The steps are the same as in release.yml.
#
#   (no flag)   Checks, then builds: stamp the version, script/verify.sh with
#               serial tests, the Developer ID package with
#               RAFU_REQUIRE_LIVE_ACTIVITY=1, notarize and staple the app,
#               the disk image and its checks, sign, notarize and staple the
#               image, the checksum, the notes and the appcast. Then it STOPS.
#               Everything is in dist/release-local/v<version>/. Nothing is
#               uploaded. The app is a Release build; its debug symbols are in
#               dSYMs/ there. Keep them to read crash reports. They are never
#               uploaded.
#   --dry-run   Only the checks. Builds nothing, sends nothing to Apple,
#               uploads nothing.
#   --publish   Uploads the files of an earlier run (no build): creates the
#               GitHub release v<version> with the disk image, then uploads
#               appcast.xml to the "updates" release. It first checks that the
#               files are complete, that the image is stapled, and that the
#               published appcast did not change since the build.
#
# Secrets stay in files; the script passes their paths to the tools and never
# prints them. The folder is RAFU_SIGNING_DIR (default
# ~/Documents/rafu-signing). Each file stands for one secret of release.yml:
#   AuthKey_<KEYID>.p8        NOTARY_KEY_P8_BASE64 (raw .p8); NOTARY_KEY_ID is
#                             <KEYID>, or RAFU_NOTARY_KEY_ID when there are
#                             several keys
#   notary-issuer-id.txt      NOTARY_ISSUER_ID (or RAFU_NOTARY_ISSUER_ID)
#   sparkle-private-key.txt   SPARKLE_ED_PRIVATE_KEY
#   sparkle-public-key.txt    the repository variable SPARKLE_PUBLIC_ED_KEY
# The Developer ID certificate (MACOS_CERT_P12_BASE64, APPLE_TEAM_ID) must be
# in the login keychain: import rafu-developer-id.p12 once with Keychain
# Access. RAFU_SIGN_IDENTITY selects one identity when there are several.
#
# CFBundleVersion is the highest sparkle:version of the published appcast
# plus 1 (there is no workflow run number here). A later CI release must
# start above it.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

REPOSITORY="vatsalsaglani/rafu"
LIVE_ACTIVITY_MIN_SDK="27.3"
SIGNING_DIR="${RAFU_SIGNING_DIR:-$HOME/Documents/rafu-signing}"
VERSION_FILE="Sources/RafuCore/BuildInformation.swift"
CHECKS=(python3 -I "$ROOT_DIR/script/release_checks.py")

usage() {
  echo "usage: $0 <version> [--dry-run | --publish]" >&2
  exit 2
}

VERSION=""
MODE="build"
for argument in "$@"; do
  case "$argument" in
    --dry-run) [[ "$MODE" == build ]] || usage; MODE="dry-run" ;;
    --publish) [[ "$MODE" == build ]] || usage; MODE="publish" ;;
    -*) usage ;;
    *) [[ -z "$VERSION" ]] || usage; VERSION="$argument" ;;
  esac
done
[[ -n "$VERSION" ]] || usage
if [[ ! "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[A-Za-z0-9.]+)?$ ]]; then
  echo "'$VERSION' is not a version (expected <major>.<minor>.<patch>[-suffix])." >&2
  exit 2
fi
PRERELEASE=false
if [[ "$VERSION" == *-* ]]; then
  PRERELEASE=true
fi
TAG="v$VERSION"
DMG_NAME="Rafu-v${VERSION}-macos-arm64.dmg"
OUT="$ROOT_DIR/dist/release-local/$TAG"

TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/rafu-release.XXXXXX")"
VERSION_BACKUP=""
MOUNT=""
cleanup() {
  if [[ -n "$MOUNT" ]]; then
    hdiutil detach "$MOUNT" >/dev/null 2>&1 || true
  fi
  # Put the version file back as it was before the stamp.
  if [[ -n "$VERSION_BACKUP" && -f "$VERSION_BACKUP" ]]; then
    cp "$VERSION_BACKUP" "$ROOT_DIR/$VERSION_FILE"
  fi
  rm -rf "$TEMP_DIR"
}
trap cleanup EXIT

FAILURES=0
step() { printf '\n==> %s\n' "$*"; }
problem() {
  echo "  FAIL: $*" >&2
  FAILURES=$((FAILURES + 1))
}
ok() { echo "  ok: $*"; }
die() {
  echo "error: $*" >&2
  exit 1
}

# --- Checks ---------------------------------------------------------------

check_tools() {
  local tool
  for tool in git gh jq xmllint python3 hdiutil codesign xcrun shasum ditto plutil spctl; do
    command -v "$tool" >/dev/null 2>&1 || problem "the tool '$tool' is missing"
  done
  if gh auth status --hostname github.com >/dev/null 2>&1; then
    ok "gh is signed in"
  else
    problem "gh is not signed in (run 'gh auth login')"
  fi
}

check_tree() {
  if [[ -n "$(git status --porcelain --untracked-files=no)" ]]; then
    problem "the working tree has changes; commit or remove them"
  elif [[ -n "$(git status --porcelain --untracked-files=all -- Sources Tests Resources Vendor Installer script Package.swift Package.resolved CHANGELOG.md)" ]]; then
    problem "there are untracked files in a build input folder"
  else
    ok "the working tree is clean"
  fi
  COMMIT="$(git rev-parse HEAD)"
  if ! git fetch --quiet origin main; then
    problem "cannot fetch origin/main"
  elif git merge-base --is-ancestor "$COMMIT" origin/main; then
    ok "commit ${COMMIT:0:12} is on origin/main"
  else
    problem "commit ${COMMIT:0:12} is not on origin/main; push it to main first"
  fi
}

check_ci() {
  local run conclusion head_sha
  run="$(gh run list --repo "$REPOSITORY" --workflow ci.yml --branch main --status completed \
    --limit 1 --json conclusion,headSha --jq '.[0] // {}' 2>/dev/null || true)"
  [[ -n "$run" ]] || run='{}'
  conclusion="$(jq -r '.conclusion // empty' <<<"$run" 2>/dev/null || true)"
  head_sha="$(jq -r '.headSha // empty' <<<"$run" 2>/dev/null || true)"
  if [[ "$conclusion" != success ]]; then
    problem "the latest completed CI run on main is '${conclusion:-none}'; releases need green CI on main"
    return
  fi
  ok "CI on main is green (${head_sha:0:12})"
  if [[ -n "${COMMIT:-}" && "$head_sha" != "$COMMIT" ]]; then
    echo "  note: that CI run tested ${head_sha:0:12}, not ${COMMIT:0:12}."
  fi
}

check_sdk() {
  local sdk
  sdk="$(xcrun --show-sdk-version 2>/dev/null || true)"
  if "${CHECKS[@]}" version-at-least "${sdk:-0}" "$LIVE_ACTIVITY_MIN_SDK"; then
    ok "SDK $sdk ($(xcodebuild -version 2>/dev/null | tr '\n' ' '))"
  else
    problem "the selected SDK is '${sdk:-none}'; the Live Activity needs $LIVE_ACTIVITY_MIN_SDK or later (xcode-select)"
  fi
  if ! xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
    problem "appintentsmetadataprocessor is missing; select Xcode, not the Command Line Tools"
  fi
}

check_identity() {
  local identities
  identities="$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/"Developer ID Application: .* \([A-Z0-9]{10}\)"/ { print $2 }')"
  if [[ -n "${RAFU_SIGN_IDENTITY:-}" ]]; then
    SIGN_IDENTITY="$RAFU_SIGN_IDENTITY"
    if ! grep -Fx -- "$SIGN_IDENTITY" <<<"$identities" >/dev/null; then
      problem "RAFU_SIGN_IDENTITY is not a valid Developer ID Application identity in the keychain"
      return
    fi
  else
    local count
    count="$(grep -c . <<<"$identities" || true)"
    if [[ "$count" -ne 1 ]]; then
      problem "need exactly one Developer ID Application identity in the keychain (found $count); set RAFU_SIGN_IDENTITY or import $SIGNING_DIR/rafu-developer-id.p12"
      return
    fi
    SIGN_IDENTITY="$identities"
  fi
  TEAM_ID="$(sed -E 's/.*\(([A-Z0-9]{10})\)$/\1/' <<<"$SIGN_IDENTITY")"
  ok "signing identity: $SIGN_IDENTITY"
}

check_secrets() {
  local keys key_count
  if [[ ! -d "$SIGNING_DIR" ]]; then
    problem "the signing folder $SIGNING_DIR does not exist (set RAFU_SIGNING_DIR)"
    return
  fi
  shopt -s nullglob
  keys=("$SIGNING_DIR"/AuthKey_*.p8)
  shopt -u nullglob
  key_count=${#keys[@]}
  NOTARY_KEY_ID="${RAFU_NOTARY_KEY_ID:-}"
  if [[ -z "$NOTARY_KEY_ID" && "$key_count" -eq 1 ]]; then
    NOTARY_KEY_ID="$(basename "${keys[0]}" .p8)"
    NOTARY_KEY_ID="${NOTARY_KEY_ID#AuthKey_}"
  fi
  NOTARY_KEY_FILE="$SIGNING_DIR/AuthKey_${NOTARY_KEY_ID}.p8"
  if [[ -z "$NOTARY_KEY_ID" ]]; then
    problem "found $key_count notary keys (AuthKey_*.p8) in $SIGNING_DIR; set RAFU_NOTARY_KEY_ID"
  elif [[ ! "$NOTARY_KEY_ID" =~ ^[A-Z0-9]{10}$ ]]; then
    problem "the notary key id is not a ten character id"
  elif [[ ! -s "$NOTARY_KEY_FILE" ]]; then
    problem "the notary key file AuthKey_<id>.p8 is missing or empty"
  else
    ok "notary key file present (key id $NOTARY_KEY_ID)"
  fi

  NOTARY_ISSUER_ID="${RAFU_NOTARY_ISSUER_ID:-}"
  if [[ -z "$NOTARY_ISSUER_ID" && -s "$SIGNING_DIR/notary-issuer-id.txt" ]]; then
    NOTARY_ISSUER_ID="$(tr -d '[:space:]' <"$SIGNING_DIR/notary-issuer-id.txt")"
  fi
  if [[ ! "$NOTARY_ISSUER_ID" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
    problem "no notary issuer id: put it in $SIGNING_DIR/notary-issuer-id.txt or set RAFU_NOTARY_ISSUER_ID"
  else
    ok "notary issuer id present"
  fi

  SPARKLE_KEY_FILE="$SIGNING_DIR/sparkle-private-key.txt"
  if [[ -s "$SPARKLE_KEY_FILE" ]]; then
    ok "Sparkle private key file present"
  else
    problem "the Sparkle private key file sparkle-private-key.txt is missing or empty"
  fi
  SPARKLE_PUBLIC_KEY=""
  if [[ -s "$SIGNING_DIR/sparkle-public-key.txt" ]]; then
    SPARKLE_PUBLIC_KEY="$(tr -d '[:space:]' <"$SIGNING_DIR/sparkle-public-key.txt")"
  fi
  if [[ "$SPARKLE_PUBLIC_KEY" =~ ^[A-Za-z0-9+/]+=*$ ]]; then
    ok "Sparkle public key present"
  else
    problem "sparkle-public-key.txt is missing or not a base64 key"
  fi
}

check_changelog() {
  if ! python3 -I script/changelog.py --check --file CHANGELOG.md >/dev/null; then
    problem "CHANGELOG.md breaks a rule of script/changelog.py --check"
    return
  fi
  if ! python3 -I script/changelog.py --file CHANGELOG.md --version "$VERSION" --output "$TEMP_DIR/changes.md"; then
    problem "CHANGELOG.md has no usable section for $VERSION"
    return
  fi
  # The build requires the Live Activity (RAFU_REQUIRE_LIVE_ACTIVITY=1), so
  # the notes must say which macOS it needs.
  if "${CHECKS[@]}" check-notes --file "$TEMP_DIR/changes.md"; then
    ok "the CHANGELOG.md section of $VERSION has the Live Activity line"
  else
    problem "the CHANGELOG.md section of $VERSION lacks the Live Activity line"
  fi
  if "${CHECKS[@]}" check-whats-new --folder Resources/WhatsNew --version "$VERSION"; then
    ok "the What's New window has valid pages, or a reason to have none"
  else
    problem "Resources/WhatsNew is broken or has no choice for $VERSION (see the line above)"
  fi
}

# Downloads the published appcast to $1. Fails when there is none: this
# script continues the existing feed.
download_appcast() {
  local folder="$1"
  mkdir -p "$folder"
  gh release download updates --repo "$REPOSITORY" --pattern appcast.xml --dir "$folder" --clobber >/dev/null 2>&1 \
    && [[ -s "$folder/appcast.xml" ]]
}

check_release_and_feed() {
  if gh release view "$TAG" --repo "$REPOSITORY" >/dev/null 2>&1; then
    problem "the GitHub release $TAG exists; choose a new version"
  else
    ok "no GitHub release $TAG yet"
  fi
  if ! download_appcast "$TEMP_DIR/appcast-base"; then
    problem "cannot download the published appcast (release 'updates', appcast.xml)"
    return
  fi
  if ! BUILD_NUMBER="$("${CHECKS[@]}" next-build-number --appcast "$TEMP_DIR/appcast-base/appcast.xml")"; then
    problem "cannot read the build numbers of the published appcast"
    return
  fi
  if "${CHECKS[@]}" check-feed-order --appcast "$TEMP_DIR/appcast-base/appcast.xml" \
    --version "$VERSION" --build-number "$BUILD_NUMBER"; then
    ok "build number $BUILD_NUMBER (published highest plus 1)"
  else
    problem "$VERSION with build number $BUILD_NUMBER cannot go into the published appcast"
  fi
}

preflight() {
  step "Checks for Rafu $VERSION ($MODE)"
  check_tools
  check_tree
  check_ci
  check_sdk
  check_identity
  check_secrets
  check_changelog
  check_release_and_feed
  if [[ "$FAILURES" -ne 0 ]]; then
    die "$FAILURES check(s) failed. Nothing was built or uploaded."
  fi
  ok "all checks passed"
}

# --- Build ----------------------------------------------------------------

# usage: notarize <file> <timeout> <json-output>
notarize() {
  local file="$1" timeout="$2" json="$3" status submit_status submission
  set +e
  xcrun notarytool submit "$file" --key "$NOTARY_KEY_FILE" --key-id "$NOTARY_KEY_ID" \
    --issuer "$NOTARY_ISSUER_ID" --wait --timeout "$timeout" --output-format json >"$json"
  submit_status=$?
  set -e
  status="$(jq -r '.status // empty' "$json" 2>/dev/null || true)"
  submission="$(jq -r '.id // empty' "$json" 2>/dev/null || true)"
  if [[ "$status" != Accepted ]]; then
    echo "Notarization of $(basename "$file") failed: status '${status:-none}', notarytool exit code $submit_status." >&2
    if [[ -n "$submission" ]]; then
      xcrun notarytool log "$submission" --key "$NOTARY_KEY_FILE" --key-id "$NOTARY_KEY_ID" \
        --issuer "$NOTARY_ISSUER_ID" >&2 || true
    fi
    exit 1
  fi
  echo "Notarization of $(basename "$file") accepted (submission $submission)."
}

# usage: require_spctl <spctl arguments...>
require_spctl() {
  local output spctl_status=0
  output="$(spctl "$@" 2>&1)" || spctl_status=$?
  echo "$output"
  if [[ "$spctl_status" -ne 0 ]] || ! grep -F "Notarized Developer ID" <<<"$output" >/dev/null; then
    die "spctl did not accept ${*: -1} as notarized (exit code $spctl_status)."
  fi
}

build_release() {
  local app="$ROOT_DIR/dist/Rafu.app" dmg checksum sign_update sign_output candidate
  rm -rf "$OUT"
  mkdir -p "$OUT"
  cp "$TEMP_DIR/changes.md" "$OUT/changes.md"
  cp "$TEMP_DIR/appcast-base/appcast.xml" "$OUT/appcast-base.xml"
  dmg="$OUT/$DMG_NAME"

  step "Stamp version $VERSION (put back when the script ends)"
  VERSION_BACKUP="$TEMP_DIR/BuildInformation.swift"
  cp "$VERSION_FILE" "$VERSION_BACKUP"
  sed -E -i '' "s/(public static let version = \")[^\"]+(\")/\\1${VERSION}\\2/" "$VERSION_FILE"
  grep -F "version = \"${VERSION}\"" "$VERSION_FILE" >/dev/null

  step "Verify (format, build, serial tests, staged bundle)"
  RAFU_TEST_FLAGS=--no-parallel ./script/verify.sh

  step "Package Rafu.app (build $BUILD_NUMBER, Live Activity required)"
  RAFU_APP_NAME=Rafu RAFU_VERSION="$VERSION" RAFU_BUILD_NUMBER="$BUILD_NUMBER" \
    RAFU_SIGN_IDENTITY="$SIGN_IDENTITY" SPARKLE_PUBLIC_ED_KEY="$SPARKLE_PUBLIC_KEY" \
    RAFU_REQUIRE_LIVE_ACTIVITY=1 ./script/build_and_run.sh --package
  test "$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")" = "$VERSION"
  test "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" = "$BUILD_NUMBER"
  codesign --verify --deep --strict --verbose=2 "$app"
  codesign -dvv "$app" 2>&1 | grep -E '^(Identifier|Authority|TeamIdentifier|Timestamp|CodeDirectory)'
  test "$(codesign -dv "$app" 2>&1 | sed -n 's/^TeamIdentifier=//p')" = "$TEAM_ID"
  # The debug symbols stay with this release on this Mac (--publish ignores them).
  ditto "$ROOT_DIR/dist/Rafu.dSYMs" "$OUT/dSYMs"

  step "Notarize and staple the app"
  ditto -c -k --keepParent "$app" "$TEMP_DIR/Rafu-notarize.zip"
  notarize "$TEMP_DIR/Rafu-notarize.zip" 30m "$OUT/notary-submit.json"
  rm -f "$TEMP_DIR/Rafu-notarize.zip"
  xcrun stapler staple "$app"
  xcrun stapler validate "$app"
  require_spctl -a -vv -t exec "$app"

  step "Build the disk image"
  rm -rf "$TEMP_DIR/dmg-stage"
  mkdir -p "$TEMP_DIR/dmg-stage"
  ditto "$app" "$TEMP_DIR/dmg-stage/Rafu.app"
  ./script/build_dmg.sh --app "$TEMP_DIR/dmg-stage/Rafu.app" --output "$dmg" --volume-name "Rafu"
  hdiutil imageinfo "$dmg" | grep -E '^Format: UDZO$'
  MOUNT="$TEMP_DIR/dmg-mount"
  mkdir -p "$MOUNT"
  hdiutil attach "$dmg" -nobrowse -readonly -noautoopen -mountpoint "$MOUNT"
  test -d "$MOUNT/Rafu.app"
  test "$(readlink "$MOUNT/Applications")" = "/Applications"
  test -s "$MOUNT/.DS_Store"
  test -s "$MOUNT/.background.tiff"
  test -s "$MOUNT/.VolumeIcon.icns"
  # Only the app and the link are visible.
  # shellcheck disable=SC2012
  test "$(ls "$MOUNT" | tr '\n' ' ')" = "Applications Rafu.app "
  codesign --verify --deep --strict "$MOUNT/Rafu.app"
  hdiutil detach "$MOUNT" || hdiutil detach -force "$MOUNT"
  MOUNT=""
  rm -rf "$TEMP_DIR/dmg-stage"

  step "Sign the disk image"
  codesign --force --sign "$SIGN_IDENTITY" --timestamp "$dmg"
  codesign --verify --verbose=2 "$dmg"
  codesign -dvv "$dmg" 2>&1 | grep -E '^(Identifier|Authority|TeamIdentifier|Timestamp)'

  step "Notarize and staple the disk image"
  notarize "$dmg" 20m "$OUT/notary-submit-dmg.json"
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  require_spctl -a -t open --context context:primary-signature -vv "$dmg"
  MOUNT="$TEMP_DIR/dmg-mount"
  hdiutil attach "$dmg" -nobrowse -readonly -noautoopen -mountpoint "$MOUNT"
  xcrun stapler validate "$MOUNT/Rafu.app"
  hdiutil detach "$MOUNT" || hdiutil detach -force "$MOUNT"
  MOUNT=""

  step "Checksum"
  (cd "$OUT" && shasum -a 256 "$DMG_NAME" | tee checksum.txt)
  checksum="$(cut -d' ' -f1 "$OUT/checksum.txt")"

  step "Release notes"
  {
    printf '## Rafu v%s\n\n' "$VERSION"
    cat "$OUT/changes.md"
    printf '\n'
    cat <<NOTES
Native macOS repository companion. Apple Silicon build.

### Install

1. Download and open \`${DMG_NAME}\`.
2. Drag \`Rafu.app\` to the Applications folder.
3. Eject the disk image. Open Rafu from Applications. It is signed with a Developer ID and notarized by Apple.

If your Downloads folder syncs with Google Drive, Dropbox, iCloud or OneDrive, drag Rafu from the disk image straight to Applications. Do not copy \`Rafu.app\` into the synced folder: macOS can then say that the app is damaged.

SHA-256: \`${checksum}\`

Built from \`${TAG}\` @ ${COMMIT}.
NOTES
  } >"$OUT/release-notes.md"

  step "Sparkle appcast"
  sign_update=""
  for candidate in "$ROOT_DIR"/.build/artifacts/*/Sparkle/bin/sign_update; do
    if [[ -x "$candidate" ]]; then
      sign_update="$candidate"
      break
    fi
  done
  [[ -n "$sign_update" ]] || die "sign_update is missing from .build/artifacts (the Sparkle package)."
  sign_output="$("$sign_update" --ed-key-file "$SPARKLE_KEY_FILE" "$dmg")"
  python3 -I script/update_appcast.py \
    --output "$OUT/appcast.xml" \
    --existing "$OUT/appcast-base.xml" \
    --version "$VERSION" \
    --build-number "$BUILD_NUMBER" \
    --archive "$dmg" \
    --url "https://github.com/${REPOSITORY}/releases/download/${TAG}/${DMG_NAME}" \
    --notes-url "https://github.com/${REPOSITORY}/releases/tag/${TAG}" \
    --notes-file "$OUT/changes.md" \
    --minimum-system-version 15.0 \
    --sign-output "$sign_output"
  xmllint --noout "$OUT/appcast.xml"

  cat >"$OUT/release.txt" <<MANIFEST
version=$VERSION
build_number=$BUILD_NUMBER
commit=$COMMIT
prerelease=$PRERELEASE
dmg=$DMG_NAME
sha256=$checksum
MANIFEST

  step "Done. Nothing was uploaded."
  echo "Files: $OUT"
  echo "Check them, then publish with:"
  echo "  script/release_local.sh $VERSION --publish"
}

# --- Publish --------------------------------------------------------------

manifest_value() {
  sed -n "s/^$1=//p" "$OUT/release.txt"
}

publish_release() {
  local dmg="$OUT/$DMG_NAME" build_number commit
  step "Checks before upload of Rafu $VERSION"
  check_tools
  [[ "$FAILURES" -eq 0 ]] || die "$FAILURES check(s) failed. Nothing was uploaded."
  [[ -s "$OUT/release.txt" ]] || die "no earlier build in $OUT; run 'script/release_local.sh $VERSION' first."
  for file in "$DMG_NAME" checksum.txt release-notes.md appcast.xml appcast-base.xml; do
    [[ -s "$OUT/$file" ]] || die "$OUT/$file is missing."
  done
  test "$(manifest_value version)" = "$VERSION" || die "release.txt is for another version."
  build_number="$(manifest_value build_number)"
  commit="$(manifest_value commit)"
  [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || die "release.txt has no commit."
  (cd "$OUT" && shasum -a 256 -c checksum.txt) || die "the disk image does not match checksum.txt."
  test "$(cut -d' ' -f1 "$OUT/checksum.txt")" = "$(manifest_value sha256)" || die "checksum.txt does not match release.txt."
  xcrun stapler validate "$dmg"
  require_spctl -a -t open --context context:primary-signature -vv "$dmg"
  xmllint --noout "$OUT/appcast.xml"
  git fetch --quiet origin main
  git merge-base --is-ancestor "$commit" origin/main || die "commit ${commit:0:12} is not on origin/main."
  if gh release view "$TAG" --repo "$REPOSITORY" >/dev/null 2>&1; then
    die "the GitHub release $TAG exists already."
  fi
  # The new appcast was made from the feed published at build time. If the
  # feed changed since then, uploading would drop the newer item.
  download_appcast "$TEMP_DIR/appcast-now" || die "cannot download the published appcast."
  if ! cmp -s "$TEMP_DIR/appcast-now/appcast.xml" "$OUT/appcast-base.xml"; then
    die "the published appcast changed since the build; build again."
  fi
  ok "build $build_number of commit ${commit:0:12} is ready"

  step "Create the GitHub release $TAG"
  local flags=(--repo "$REPOSITORY" --target "$commit" --title "Rafu v${VERSION}" --notes-file "$OUT/release-notes.md")
  if [[ "$PRERELEASE" == true ]]; then
    flags+=(--prerelease)
  fi
  gh release create "$TAG" "$dmg" "${flags[@]}"

  step "Publish the Sparkle appcast"
  if ! gh release view updates --repo "$REPOSITORY" >/dev/null 2>&1; then
    gh release create updates --repo "$REPOSITORY" --prerelease --title "Update feed" \
      --notes "Update feed for the Rafu app. This release holds only appcast.xml. Do not download it by hand." \
      --target "$commit"
  fi
  gh release upload updates "$OUT/appcast.xml" --repo "$REPOSITORY" --clobber
  echo "Published Rafu $VERSION (build $build_number)."
}

case "$MODE" in
  dry-run)
    preflight
    echo
    echo "Dry run: the checks passed. Nothing was built, sent to Apple or uploaded."
    ;;
  build)
    preflight
    build_release
    ;;
  publish)
    publish_release
    ;;
esac
