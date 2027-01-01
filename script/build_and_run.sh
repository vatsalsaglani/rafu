#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="${RAFU_APP_NAME:-Rafu Lightning}"
APP_EXECUTABLE="${APP_NAME// /}"
GUI_PRODUCT="RafuApp"
CLI_PRODUCT="rafu"
HOOK_HELPER_PRODUCT="rafu-agent-events"
# Meetings speech helper: the only binary that links FluidAudio and
# argmax-oss-swift. The app starts it with an argument array; it never
# runs at launch.
MEETINGS_WORKER_PRODUCT="RafuMeetingsWorker"
# SPIKE: WidgetKit extension executable, wrapped into an .appex below.
WIDGET_PRODUCT="RafuWidgets"
MIN_SYSTEM_VERSION="15.0"
# Overridable so the release workflow can stamp the branch-derived version
# into the bundle without editing this script.
VERSION="${RAFU_VERSION:-0.1.0}"
# CFBundleVersion: a whole number that rises with each release (Sparkle compares
# it with `sparkle:version` in the update feed). CI passes the workflow run
# number; a local build uses 1.
BUILD_NUMBER="${RAFU_BUILD_NUMBER:-1}"
if [[ ! "$BUILD_NUMBER" =~ ^[0-9]+$ ]]; then
  echo "RAFU_BUILD_NUMBER must be a whole number." >&2
  exit 2
fi
# Code-signing identity for the staged bundle.
#   RAFU_SIGN_IDENTITY set    use it (for example "Apple Development: Name
#                             (TEAMID)"); "-" is ad-hoc. A failure is fatal.
#   not set, Rafu Lightning   the one "Developer ID Application" identity of
#                             this Mac, so macOS keeps the permissions of the
#                             app from build to build. None, or more than one:
#                             ad-hoc. A failure falls back to ad-hoc.
#   not set, Rafu             ad-hoc. A release never picks an identity itself.
# List usable identities with `security find-identity -v -p codesigning`.
SIGN_IDENTITY="${RAFU_SIGN_IDENTITY:--}"
SIGN_IDENTITY_DETECTED=false
# Seconds for one codesign call with a detected identity. macOS can ask for the
# private key, and nobody answers that in an agent shell.
DETECTED_SIGN_SECONDS=60
if [[ -z "${RAFU_SIGN_IDENTITY+x}" && "$APP_NAME" == "Rafu Lightning" ]]; then
  detected_identities="$(security find-identity -v -p codesigning 2>/dev/null |
    awk -F'"' '/"Developer ID Application: .* \([A-Z0-9]+\)"/ { print $2 }' || true)"
  if [[ -n "$detected_identities" && "$detected_identities" != *$'\n'* ]]; then
    SIGN_IDENTITY="$detected_identities"
    SIGN_IDENTITY_DETECTED=true
  fi
fi
# Optional: search only this keychain for the identity (a private keychain).
CODESIGN_KEYCHAIN_ARGS=()
if [[ -n "${RAFU_SIGN_KEYCHAIN:-}" ]]; then
  CODESIGN_KEYCHAIN_ARGS=(--keychain "$RAFU_SIGN_KEYCHAIN")
fi
# Hardened Runtime, a secure timestamp and the app entitlements. Notarization
# needs all three on every Mach-O in the bundle. They apply to a Developer ID
# identity only: an ad-hoc or Apple Development build keeps today's flags.
# RAFU_HARDENED_RUNTIME=1 forces them on (to test the signing order with an
# ad-hoc identity); RAFU_HARDENED_RUNTIME=0 forces them off.
set_hardened_runtime() {
  HARDENED_RUNTIME=false
  case "$SIGN_IDENTITY" in
    "Developer ID Application"*) HARDENED_RUNTIME=true ;;
  esac
  # lldb cannot start an app with the Hardened Runtime and no get-task-allow.
  if [[ "$SIGN_IDENTITY_DETECTED" == true && ("$MODE" == --debug || "$MODE" == debug) ]]; then
    HARDENED_RUNTIME=false
  fi
  case "${RAFU_HARDENED_RUNTIME:-}" in
    1) HARDENED_RUNTIME=true ;;
    0) HARDENED_RUNTIME=false ;;
  esac
}
set_hardened_runtime
# Sparkle update feed (release variant only). The public EdDSA key is public:
# CI passes it from a repository variable, never from a secret.
SPARKLE_FEED_URL="https://github.com/vatsalsaglani/rafu/releases/download/updates/appcast.xml"
SPARKLE_PUBLIC_ED_KEY="${SPARKLE_PUBLIC_ED_KEY:-}"
if [[ -n "$SPARKLE_PUBLIC_ED_KEY" && ! "$SPARKLE_PUBLIC_ED_KEY" =~ ^[A-Za-z0-9+/]+=*$ ]]; then
  echo "SPARKLE_PUBLIC_ED_KEY is not a base64 string." >&2
  exit 2
fi

case "$APP_NAME" in
  "Rafu Lightning")
    BUNDLE_ID="dev.vatsalsaglani.rafu.lightning"
    SEAM_COLOR="#C0C6CE"
    # Widget link scheme. Keep in lockstep with `RafuDeepLink` in
    # Sources/RafuWidgetShared/RafuDeepLink.swift.
    URL_SCHEME="rafu-lightning"
    ;;
  "Rafu")
    BUNDLE_ID="dev.vatsalsaglani.rafu"
    SEAM_COLOR="#E3A857"
    URL_SCHEME="rafu"
    ;;
  *)
    echo "RAFU_APP_NAME must be either 'Rafu Lightning' or 'Rafu'." >&2
    exit 2
    ;;
esac

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
STAGE_ONLY=false
STOPS_EXISTING_APP=false

if [[ $# -gt 1 ]]; then
  echo "usage: $0 [run|--stage|--package|--debug|--logs|--telemetry|--verify]" >&2
  exit 2
fi

case "$MODE" in
  --stage|stage)
    STAGE_ONLY=true
    ;;
  --package|package)
    ;;
  run|--debug|debug|--logs|logs|--telemetry|telemetry|--verify|verify)
    STOPS_EXISTING_APP=true
    ;;
  *)
    echo "usage: $0 [run|--stage|--package|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac

# `--package` is what ships, so it builds Release. The local modes stay Debug
# and quick. RAFU_BUILD_CONFIGURATION overrides the mode. The Meetings speech
# helper is always Release, whatever this value is.
case "$MODE" in
  --package|package) BUILD_CONFIGURATION="release" ;;
  *) BUILD_CONFIGURATION="debug" ;;
esac
BUILD_CONFIGURATION="${RAFU_BUILD_CONFIGURATION:-$BUILD_CONFIGURATION}"
case "$BUILD_CONFIGURATION" in
  debug|release) ;;
  *)
    echo "RAFU_BUILD_CONFIGURATION must be 'debug' or 'release'." >&2
    exit 2
    ;;
esac
BUILD_CONFIG_ARGS=(-c "$BUILD_CONFIGURATION")
# A Debug package of the release app must never exist: stop before any build.
if [[ "$APP_NAME" == "Rafu" && "$BUILD_CONFIGURATION" != "release" ]] &&
  [[ "$MODE" == "--package" || "$MODE" == "package" ]]; then
  echo "error: a package of Rafu must be a Release build; unset RAFU_BUILD_CONFIGURATION or set it to 'release'." >&2
  exit 2
fi

if [[ "$STAGE_ONLY" == true ]]; then
  APP_BUNDLE="$DIST_DIR/.$APP_EXECUTABLE-stage.app"
else
  APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
fi

APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_SHARED_BIN="$APP_CONTENTS/SharedSupport/bin"
APP_HELPERS="$APP_CONTENTS/Helpers"
APP_FRAMEWORKS="$APP_CONTENTS/Frameworks"
APP_ENTITLEMENTS="$ROOT_DIR/script/Rafu.entitlements"
APP_BINARY="$APP_MACOS/$APP_EXECUTABLE"
# Debug symbols of a Release build. Outside the bundle: they never ship.
DSYM_DIR="${APP_BUNDLE%.app}.dSYMs"
CLI_BINARY="$APP_SHARED_BIN/$CLI_PRODUCT"
HOOK_HELPER_BINARY="$APP_HELPERS/$HOOK_HELPER_PRODUCT"
MEETINGS_WORKER_BINARY="$APP_HELPERS/$MEETINGS_WORKER_PRODUCT"
MEDIA_FRAMEWORK_CACHE="$ROOT_DIR/.build/rafu-media"
INFO_PLIST="$APP_CONTENTS/Info.plist"
APP_ICON_NAME="Rafu.icns"
APP_ICON="$APP_RESOURCES/$APP_ICON_NAME"

cd "$ROOT_DIR"

# The process ids of the app bundle that THIS checkout builds. Each worktree
# stages its own dist/ copy with the same process name, so a bare
# `pkill -x` would also stop the copy that another checkout (or the user) runs.
own_app_pids() {
  local pid
  for pid in $(pgrep -x "$APP_EXECUTABLE" 2>/dev/null); do
    if [[ "$(ps -o comm= -p "$pid" 2>/dev/null)" == "$APP_BINARY" ]]; then
      echo "$pid"
    fi
  done
}

if [[ "$STOPS_EXISTING_APP" == true ]]; then
  for pid in $(own_app_pids); do
    kill "$pid" >/dev/null 2>&1 || true
  done
fi

# Stamp the selected SDK into every binary (LC_BUILD_VERSION `sdk`). SwiftPM's
# Swift Build backend would otherwise record the deployment target there, and
# the system would treat Rafu as linked against that older SDK. The minimum OS
# stays MIN_SYSTEM_VERSION (keep it equal to `.macOS(.v15)` in Package.swift;
# the stamp check below fails on a mismatch). See script/sdk_link_flags.sh.
read -ra SDK_LINK_FLAGS <<<"$("$ROOT_DIR/script/sdk_link_flags.sh" "$MIN_SYSTEM_VERSION")"

# Live Activity (Dynamic Island). ActivityKit, `LiveActivityIntent` and the
# island views exist only in the macOS 27.3 SDK; an older SDK compiles the
# feature out. With that SDK the script draws the island art and writes the
# App Intents metadata into the app and the widget extension (both below).
# RAFU_REQUIRE_LIVE_ACTIVITY=1 (the local release) turns a silent loss of the
# feature into an error: the SDK must be 27.3 or later, the identity must have
# a Team ID, the metadata step must run, and ActivityKit must be a weak load.
LIVE_ACTIVITY_MIN_SDK="27.3"
SDK_VERSION="${RAFU_SDK_VERSION:-$(xcrun --show-sdk-version)}"
LIVE_ACTIVITY_SDK=false
if python3 -I "$ROOT_DIR/script/release_checks.py" version-at-least "$SDK_VERSION" "$LIVE_ACTIVITY_MIN_SDK"; then
  LIVE_ACTIVITY_SDK=true
fi
REQUIRE_LIVE_ACTIVITY=false
case "${RAFU_REQUIRE_LIVE_ACTIVITY:-0}" in
  1) REQUIRE_LIVE_ACTIVITY=true ;;
  0) ;;
  *)
    echo "RAFU_REQUIRE_LIVE_ACTIVITY must be 0 or 1." >&2
    exit 2
    ;;
esac
if [[ "$REQUIRE_LIVE_ACTIVITY" == true ]]; then
  if [[ "$LIVE_ACTIVITY_SDK" != true ]]; then
    echo "error: RAFU_REQUIRE_LIVE_ACTIVITY=1 needs the macOS $LIVE_ACTIVITY_MIN_SDK SDK or later; the selected SDK is $SDK_VERSION." >&2
    echo "Select Xcode $LIVE_ACTIVITY_MIN_SDK or later with xcode-select." >&2
    exit 1
  fi
  if [[ ! "$SIGN_IDENTITY" =~ \([A-Z0-9]{10}\)$ ]]; then
    echo "error: RAFU_REQUIRE_LIVE_ACTIVITY=1 needs a signing identity with a Team ID (for example \"Developer ID Application: Name (TEAMID)\")." >&2
    echo "The island buttons do not work in an ad-hoc signed app." >&2
    exit 1
  fi
fi

swift build --product "$GUI_PRODUCT" "${SDK_LINK_FLAGS[@]}" "${BUILD_CONFIG_ARGS[@]}"
swift build --product "$CLI_PRODUCT" "${SDK_LINK_FLAGS[@]}" "${BUILD_CONFIG_ARGS[@]}"
swift build --product "$HOOK_HELPER_PRODUCT" "${SDK_LINK_FLAGS[@]}" "${BUILD_CONFIG_ARGS[@]}"
# The Meetings speech helper is always built in release: its engines
# (FluidAudio, WhisperKit, SpeakerKit) do Swift-side audio work per chunk,
# and every measured speed and memory number in
# docs/references/meeting-speech-worker.md comes from a release build.
swift build -c release --product "$MEETINGS_WORKER_PRODUCT" "${SDK_LINK_FLAGS[@]}"
swift build --product "$WIDGET_PRODUCT" "${SDK_LINK_FLAGS[@]}" "${BUILD_CONFIG_ARGS[@]}"

BUILD_BIN_DIR="$(swift build --show-bin-path "${BUILD_CONFIG_ARGS[@]}")"
BUILD_APP_BINARY="$BUILD_BIN_DIR/$GUI_PRODUCT"
BUILD_CLI_BINARY="$BUILD_BIN_DIR/$CLI_PRODUCT"
BUILD_HOOK_HELPER_BINARY="$BUILD_BIN_DIR/$HOOK_HELPER_PRODUCT"
BUILD_MEETINGS_WORKER_BINARY="$(swift build -c release --show-bin-path)/$MEETINGS_WORKER_PRODUCT"
BUILD_WIDGET_BINARY="$BUILD_BIN_DIR/$WIDGET_PRODUCT"

rm -rf "$APP_BUNDLE" "$DSYM_DIR"
mkdir -p "$APP_MACOS" "$APP_RESOURCES" "$APP_SHARED_BIN" "$APP_HELPERS"

cp "$BUILD_APP_BINARY" "$APP_BINARY"
cp "$BUILD_CLI_BINARY" "$CLI_BINARY"
# Agent hook helper (X11). Settings > Agents copies it to Application Support
# on Connect; hooks never run it from inside the bundle.
cp "$BUILD_HOOK_HELPER_BINARY" "$HOOK_HELPER_BINARY"
# Meetings speech helper. Started by the app only for a Meetings job.
cp "$BUILD_MEETINGS_WORKER_BINARY" "$MEETINGS_WORKER_BINARY"
chmod +x "$APP_BINARY" "$CLI_BINARY" "$HOOK_HELPER_BINARY" "$MEETINGS_WORKER_BINARY"

# Proof of the configuration: `ChatFixtures` exists only under `#if DEBUG`.
# Release must not have it. Debug must have it, or the check proves nothing.
# No `grep -q`: with pipefail an early exit fails the pipeline.
nm "$APP_BINARY" >/dev/null
if nm "$APP_BINARY" | grep -F "ChatFixtures" >/dev/null; then
  if [[ "$BUILD_CONFIGURATION" == "release" ]]; then
    echo "error: the app binary has Debug-only code (ChatFixtures) in a Release build." >&2
    exit 1
  fi
elif [[ "$BUILD_CONFIGURATION" == "debug" ]]; then
  echo "error: the Debug marker is gone (ChatFixtures); update the check." >&2
  exit 1
fi

# SPIKE: WidgetKit extension. SwiftPM cannot emit an .appex, so the script
# assembles one around the RafuWidgets executable. Package.swift links it with
# `-application_extension -e _NSExtensionMain`, as Xcode's app-extension
# product type does: the process must start in _NSExtensionMain, which then
# runs the @main WidgetBundle. Without that entry point the extension traps
# (SIGTRAP in `_EXRunningExtension`) at launch and the widgets and the Live
# Activity show nothing. An app extension must be sandboxed. It reads the
# app's snapshot through a read-only home-relative temporary exception,
# scoped to this variant's own Application Support folder. Signed before the
# app bundle.
WIDGET_APPEX="$APP_CONTENTS/PlugIns/$WIDGET_PRODUCT.appex"
WIDGET_BUNDLE_ID="$BUNDLE_ID.widgets"
WIDGET_ENTITLEMENTS="$ROOT_DIR/.build/rafu-widgets.entitlements"
mkdir -p "$WIDGET_APPEX/Contents/MacOS"
cp "$BUILD_WIDGET_BINARY" "$WIDGET_APPEX/Contents/MacOS/$WIDGET_PRODUCT"
chmod +x "$WIDGET_APPEX/Contents/MacOS/$WIDGET_PRODUCT"
cat >"$WIDGET_APPEX/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>$WIDGET_PRODUCT</string>
  <key>CFBundleIdentifier</key>
  <string>$WIDGET_BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>$WIDGET_PRODUCT</string>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundlePackageType</key>
  <string>XPC!</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>CFBundleSupportedPlatforms</key>
  <array>
    <string>MacOSX</string>
  </array>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSSupportsLiveActivities</key>
  <true/>
  <key>NSExtension</key>
  <dict>
    <key>NSExtensionPointIdentifier</key>
    <string>com.apple.widgetkit-extension</string>
  </dict>
</dict>
</plist>
PLIST
cat >"$WIDGET_ENTITLEMENTS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.app-sandbox</key>
  <true/>
  <key>com.apple.security.temporary-exception.files.home-relative-path.read-only</key>
  <array>
    <string>/Library/Application Support/$APP_NAME/Widgets/</string>
  </array>
</dict>
</plist>
PLIST
plutil -lint "$WIDGET_APPEX/Contents/Info.plist" "$WIDGET_ENTITLEMENTS" >/dev/null

# Release only: keep the dSYM of each shipped executable, next to the bundle.
# Each must have the UUID of the staged binary, or it cannot read its crashes.
# usage: keep_dsym <product> <build-binary> <staged-binary>
keep_dsym() {
  local source="$2.dSYM" kept="$DSYM_DIR/$1.dSYM" kept_uuid staged_uuid
  if [[ ! -d "$source" ]]; then
    echo "error: $source is missing." >&2
    exit 1
  fi
  ditto "$source" "$kept"
  kept_uuid="$(xcrun dwarfdump --uuid "$kept" | awk '{ print $2, $3 }')"
  staged_uuid="$(xcrun dwarfdump --uuid "$3" | awk '{ print $2, $3 }')"
  if [[ -z "$staged_uuid" || "$kept_uuid" != "$staged_uuid" ]]; then
    echo "error: the UUID of $kept does not match $3." >&2
    exit 1
  fi
}
if [[ "$BUILD_CONFIGURATION" == "release" ]]; then
  mkdir -p "$DSYM_DIR"
  keep_dsym "$GUI_PRODUCT" "$BUILD_APP_BINARY" "$APP_BINARY"
  keep_dsym "$CLI_PRODUCT" "$BUILD_CLI_BINARY" "$CLI_BINARY"
  keep_dsym "$HOOK_HELPER_PRODUCT" "$BUILD_HOOK_HELPER_BINARY" "$HOOK_HELPER_BINARY"
  keep_dsym "$MEETINGS_WORKER_PRODUCT" "$BUILD_MEETINGS_WORKER_BINARY" "$MEETINGS_WORKER_BINARY"
  keep_dsym "$WIDGET_PRODUCT" "$BUILD_WIDGET_BINARY" "$WIDGET_APPEX/Contents/MacOS/$WIDGET_PRODUCT"
fi

# Live Activity art: PNG files in the extension's Contents/Resources, drawn
# from the vendored SVG files, and the committed pictures of the ball of yarn. WidgetKit shows an SVG drawn through NSImage as
# a grey placeholder. The names match `RafuActivityArt` in
# Sources/RafuWidgetShared/LiveActivity/RafuActivityNames.swift (the mascot
# stills and the app icon seam in colour, the agent marks white). Only with
# the macOS 27.3 SDK: an older SDK has no island views to draw them.
LIVE_ACTIVITY_ART_PIXELS=96
LIVE_ACTIVITY_COLOR_ART=(
  "Mascot/rafu-idle-still"
  "Mascot/rafu-working-still"
  "Mascot/rafu-needs-you-still"
  "Mascot/rafu-reply-ready-still"
  "AppIcon/rafu-icon-seam"
)
LIVE_ACTIVITY_TEMPLATE_ART=(
  "FileIcons/agent-claude-code"
  "FileIcons/agent-codex"
  "FileIcons/agent-grok"
  "FileIcons/agent-antigravity"
)
# The ball of yarn: PNG files that the app's renderer drew (`yarnFiles`). The
# mascot SVG files above stay as its fallback.
LIVE_ACTIVITY_YARN_ART=(
  "Mascot/Stills/rafu-yarn-idle"
  "Mascot/Stills/rafu-yarn-working"
  "Mascot/Stills/rafu-yarn-needs-you"
  "Mascot/Stills/rafu-yarn-reply-ready"
)
LIVE_ACTIVITY_ART_FILES=()
if [[ "$LIVE_ACTIVITY_SDK" == true ]]; then
  WIDGET_RESOURCES="$WIDGET_APPEX/Contents/Resources"
  mkdir -p "$WIDGET_RESOURCES"
  art_arguments=()
  for art in "${LIVE_ACTIVITY_COLOR_ART[@]}"; do
    art_arguments+=(color "$ROOT_DIR/Resources/$art.svg" "$WIDGET_RESOURCES/$(basename "$art").png")
    LIVE_ACTIVITY_ART_FILES+=("$WIDGET_RESOURCES/$(basename "$art").png")
  done
  for art in "${LIVE_ACTIVITY_TEMPLATE_ART[@]}"; do
    art_arguments+=(template "$ROOT_DIR/Resources/$art.svg" "$WIDGET_RESOURCES/$(basename "$art").png")
    LIVE_ACTIVITY_ART_FILES+=("$WIDGET_RESOURCES/$(basename "$art").png")
  done
  xcrun swift "$ROOT_DIR/script/rasterize_widget_art.swift" "$LIVE_ACTIVITY_ART_PIXELS" "${art_arguments[@]}"
  for art in "${LIVE_ACTIVITY_YARN_ART[@]}"; do
    cp "$ROOT_DIR/Resources/$art.png" "$WIDGET_RESOURCES/$(basename "$art").png"
    LIVE_ACTIVITY_ART_FILES+=("$WIDGET_RESOURCES/$(basename "$art").png")
  done
  for art_file in "${LIVE_ACTIVITY_ART_FILES[@]}"; do
    test -s "$art_file"
  done
fi

# Live Activity buttons: App Intents metadata. The system runs an island
# button only when the app and the extension each carry
# Contents/Resources/Metadata.appintents. SwiftPM does not write it, so the
# script compiles each intents file alone (it must be self-contained) to get
# the compiler's constant values, and runs Xcode's
# appintentsmetadataprocessor on them. The app and the extension declare the
# same intent types; a difference is an error. Only with the macOS 27.3 SDK
# and only when both intents files exist. script/app_intents_protocols.json is
# the list of protocols whose conforming types the compiler records (the
# App Intents protocols, LiveActivityIntent among them).
APP_INTENTS_SOURCE="$ROOT_DIR/Sources/RafuApp/LiveActivity/RafuActivityIntents.swift"
WIDGET_INTENTS_SOURCE="$ROOT_DIR/Sources/RafuWidgets/LiveActivity/RafuActivityIntents.swift"
APP_INTENTS_PROTOCOLS="$ROOT_DIR/script/app_intents_protocols.json"
APP_INTENTS_WORK="$ROOT_DIR/.build/rafu-appintents"
APP_INTENTS_METADATA=false
# usage: write_app_intents_metadata <module> <source> [swiftc flags...]
# Writes $APP_INTENTS_WORK/<module>/out/Metadata.appintents.
write_app_intents_metadata() {
  local module="$1" source="$2"
  shift 2
  local work="$APP_INTENTS_WORK/$module"
  rm -rf "$work"
  mkdir -p "$work"
  xcrun swiftc -c -sdk "$APP_INTENTS_SDK_PATH" -target "$APP_INTENTS_TARGET" \
    -swift-version 6 -parse-as-library -module-name "$module" "$@" \
    -I "$BUILD_BIN_DIR/Modules" -I "$BUILD_BIN_DIR" \
    -emit-const-values-path "$work/$module.swiftconstvalues" \
    -Xfrontend -const-gather-protocols-file -Xfrontend "$APP_INTENTS_PROTOCOLS" \
    -o "$work/$module.o" "$source"
  printf '%s\n' "$source" >"$work/sources.txt"
  printf '%s\n' "$work/$module.swiftconstvalues" >"$work/constvalues.txt"
  if ! xcrun appintentsmetadataprocessor \
    --output "$work/out" \
    --toolchain-dir "$APP_INTENTS_TOOLCHAIN" \
    --module-name "$module" \
    --sdk-root "$APP_INTENTS_SDK_PATH" \
    --xcode-version "$APP_INTENTS_XCODE_BUILD" \
    --platform-family macOS \
    --deployment-target "$MIN_SYSTEM_VERSION" \
    --target-triple "$APP_INTENTS_TARGET" \
    --source-file-list "$work/sources.txt" \
    --swift-const-vals-list "$work/constvalues.txt" \
    --force >"$work/processor.log" 2>&1; then
    cat "$work/processor.log" >&2
    echo "error: appintentsmetadataprocessor failed for $module." >&2
    return 1
  fi
  test -s "$work/out/Metadata.appintents/extract.actionsdata"
}
if [[ "$LIVE_ACTIVITY_SDK" != true ]]; then
  echo "Live Activity: the SDK is $SDK_VERSION (below $LIVE_ACTIVITY_MIN_SDK); no island art and no App Intents metadata." >&2
elif [[ ! -f "$APP_INTENTS_SOURCE" || ! -f "$WIDGET_INTENTS_SOURCE" ]]; then
  echo "Live Activity: skipping the App Intents metadata; an intents file is missing:" >&2
  for intents_source in "$APP_INTENTS_SOURCE" "$WIDGET_INTENTS_SOURCE"; do
    [[ -f "$intents_source" ]] || echo "  ${intents_source#"$ROOT_DIR/"}" >&2
  done
elif ! xcrun --find appintentsmetadataprocessor >/dev/null 2>&1; then
  echo "Live Activity: skipping the App Intents metadata; appintentsmetadataprocessor needs Xcode (xcode-select)." >&2
else
  APP_INTENTS_SDK_PATH="$(xcrun --show-sdk-path)"
  APP_INTENTS_TARGET="$(uname -m)-apple-macos$MIN_SYSTEM_VERSION"
  # <toolchain>/usr/bin/swiftc -> <toolchain>
  APP_INTENTS_TOOLCHAIN="$(cd "$(dirname "$(xcrun --find swiftc)")/../.." && pwd)"
  APP_INTENTS_XCODE_BUILD="$(xcodebuild -version | awk '/^Build version/ { print $3 }')"
  if [[ -z "$APP_INTENTS_XCODE_BUILD" ]]; then
    echo "error: cannot read the Xcode build version from 'xcodebuild -version'." >&2
    exit 1
  fi
  # The same language mode and isolation as the targets in Package.swift.
  write_app_intents_metadata "$GUI_PRODUCT" "$APP_INTENTS_SOURCE" -default-isolation MainActor
  write_app_intents_metadata "$WIDGET_PRODUCT" "$WIDGET_INTENTS_SOURCE" -application-extension
  if ! python3 -I "$ROOT_DIR/script/release_checks.py" compare-actions \
    "$APP_INTENTS_WORK/$GUI_PRODUCT/out/Metadata.appintents/extract.actionsdata" \
    "$APP_INTENTS_WORK/$WIDGET_PRODUCT/out/Metadata.appintents/extract.actionsdata" >/dev/null; then
    exit 1
  fi
  mkdir -p "$APP_RESOURCES" "$WIDGET_APPEX/Contents/Resources"
  rm -rf "$APP_RESOURCES/Metadata.appintents" "$WIDGET_APPEX/Contents/Resources/Metadata.appintents"
  cp -R "$APP_INTENTS_WORK/$GUI_PRODUCT/out/Metadata.appintents" "$APP_RESOURCES/"
  cp -R "$APP_INTENTS_WORK/$WIDGET_PRODUCT/out/Metadata.appintents" "$WIDGET_APPEX/Contents/Resources/"
  APP_INTENTS_METADATA=true
  echo "Live Activity: wrote App Intents metadata for the app and the widget extension." >&2
fi
if [[ "$REQUIRE_LIVE_ACTIVITY" == true && "$APP_INTENTS_METADATA" != true ]]; then
  echo "error: RAFU_REQUIRE_LIVE_ACTIVITY=1, but the App Intents metadata step did not run." >&2
  exit 1
fi

# System Now Playing (X11): the BSD-3 MediaRemote adapter, run by
# /usr/bin/perl. Optional: without xcrun clang the build skips it and Now
# Playing falls back to Music and Spotify. Never fails the app build.
if "$ROOT_DIR/script/build_media_helper.sh" "$MEDIA_FRAMEWORK_CACHE"; then
  cp -R "$MEDIA_FRAMEWORK_CACHE/MediaRemoteAdapter.framework" "$APP_HELPERS/"
  cp "$ROOT_DIR/Vendor/MediaRemoteAdapter/bin/mediaremote-adapter.pl" "$APP_RESOURCES/"
  cp "$ROOT_DIR/Vendor/MediaRemoteAdapter/LICENSE" "$APP_RESOURCES/MediaRemoteAdapter-LICENSE"
else
  echo "Now Playing will use the Music and Spotify fallback in this build." >&2
fi

# Sparkle (the updater framework, added through SwiftPM). SwiftPM copies the
# framework next to the built executables; the app finds it through the
# `@executable_path/../Frameworks` rpath. `ditto` keeps the symlinks of the
# versioned layout (`cp -R` would break the framework). Staged for every
# variant, because the app binary links it. A build without Sparkle (the
# dependency not added yet) skips this with a message.
# RAFU_SPARKLE_FRAMEWORK points at another copy (used to test this script).
SPARKLE_FRAMEWORK_SOURCE=""
for candidate in \
  "${RAFU_SPARKLE_FRAMEWORK:-}" \
  "$BUILD_BIN_DIR/Sparkle.framework"; do
  if [[ -n "$candidate" && -d "$candidate" ]]; then
    SPARKLE_FRAMEWORK_SOURCE="$candidate"
    break
  fi
done
# `swift build --show-bin-path` starts SwiftPM, so it runs only when the
# earlier candidates are missing.
if [[ -z "$SPARKLE_FRAMEWORK_SOURCE" ]]; then
  RELEASE_BIN_PATH="$(swift build -c release --show-bin-path || true)"
  if [[ -n "$RELEASE_BIN_PATH" && -d "$RELEASE_BIN_PATH/Sparkle.framework" ]]; then
    SPARKLE_FRAMEWORK_SOURCE="$RELEASE_BIN_PATH/Sparkle.framework"
  fi
fi
if [[ -z "$SPARKLE_FRAMEWORK_SOURCE" ]]; then
  for candidate in "$ROOT_DIR"/.build/artifacts/*/Sparkle/Sparkle.xcframework/macos-*/Sparkle.framework; do
    if [[ -d "$candidate" ]]; then
      SPARKLE_FRAMEWORK_SOURCE="$candidate"
      break
    fi
  done
fi
SPARKLE_FRAMEWORK=""
if [[ -n "$SPARKLE_FRAMEWORK_SOURCE" ]]; then
  SPARKLE_FRAMEWORK="$APP_FRAMEWORKS/Sparkle.framework"
  mkdir -p "$APP_FRAMEWORKS"
  ditto "$SPARKLE_FRAMEWORK_SOURCE" "$SPARKLE_FRAMEWORK"
else
  echo "Sparkle.framework not found; this build has no updater framework." >&2
  # An app that links Sparkle cannot start without it (dyld fails at launch).
  if otool -L "$APP_BINARY" | grep -F "Sparkle.framework" >/dev/null; then
    echo "error: $APP_BINARY links Sparkle.framework but the framework was not found." >&2
    exit 1
  fi
fi
if [[ -n "$SPARKLE_FRAMEWORK" ]] && otool -L "$APP_BINARY" | grep -F "Sparkle.framework" >/dev/null; then
  # The app finds Sparkle through this rpath (set in Package.swift).
  if ! otool -l "$APP_BINARY" | grep -F "@executable_path/../Frameworks" >/dev/null; then
    echo "error: $APP_BINARY lacks the @executable_path/../Frameworks rpath." >&2
    exit 1
  fi
fi

if [[ -d "$ROOT_DIR/Resources" ]]; then
  cp -R "$ROOT_DIR/Resources/." "$APP_RESOURCES/"
fi

# SwiftPM resource bundles always go in Contents/Resources, for every
# toolchain. A loose bundle at the .app root cannot be sealed by codesign
# ("unsealed contents present in the bundle root"), and an unsealed app has an
# invalid signature: macOS cannot keep a Keychain "Always Allow" grant for it
# (docs/references/claude-keychain-usage-credential.md). Older SwiftPM emits a
# flat bundle whose generated accessor looks only at the app root, so Rafu's own
# code finds its bundle through `Bundle.rafuResources`
# (Sources/RafuApp/Support/RafuResourceBundle.swift), which checks
# Contents/Resources first. Swift 6.4's Swift Build backend emits a macOS
# bundle (Contents/Resources inside it) whose accessor already searches
# Contents/Resources. SwiftTerm's bundle holds only its optional Metal shader;
# Rafu never enables that renderer, so nothing evaluates its accessor.
RESOURCE_BUNDLE_NAME="Rafu_${GUI_PRODUCT}.bundle"
for resource_bundle_name in "$RESOURCE_BUNDLE_NAME" "SwiftTerm_SwiftTerm.bundle"; do
  source_bundle="$BUILD_BIN_DIR/$resource_bundle_name"
  if [[ -d "$source_bundle" ]]; then
    cp -R "$source_bundle" "$APP_RESOURCES/"
  fi
done
if [[ -d "$APP_RESOURCES/$RESOURCE_BUNDLE_NAME/Contents/Resources" ]]; then
  GRAMMAR_RESOURCE_ROOT="$APP_RESOURCES/$RESOURCE_BUNDLE_NAME/Contents/Resources"
else
  GRAMMAR_RESOURCE_ROOT="$APP_RESOURCES/$RESOURCE_BUNDLE_NAME"
fi

# The release app of a pre-release version (a hyphen, such as 0.1.31-beta)
# gets the BETA ribbon. Rafu Lightning keeps its plain silver seam.
ICON_STYLE="plain"
if [[ "$APP_NAME" == "Rafu" && "$VERSION" == *-* ]]; then
  ICON_STYLE="beta"
fi
"$ROOT_DIR/script/generate_app_icon.sh" "$APP_ICON" "$SEAM_COLOR" "$ICON_STYLE"

# Sparkle keys. Release variant only: Rafu Lightning never updates itself.
# Sparkle compares the feed item's `sparkle:version` with CFBundleVersion, so
# CFBundleVersion is a number that rises with each release (release.yml passes
# the workflow run number as RAFU_BUILD_NUMBER). The feed item carries the same
# number, and the SemVer string in `sparkle:shortVersionString`.
UPDATE_PLIST_KEYS=""
if [[ "$APP_NAME" == "Rafu" ]]; then
  UPDATE_PLIST_KEYS="  <key>SUFeedURL</key>
  <string>$SPARKLE_FEED_URL</string>
  <key>SUEnableAutomaticChecks</key>
  <true/>
  <key>SUScheduledCheckInterval</key>
  <integer>86400</integer>
  <key>SUAutomaticallyUpdate</key>
  <false/>
  <key>SUAllowsAutomaticUpdates</key>
  <false/>
  <key>SUEnableSystemProfiling</key>
  <false/>"
  if [[ -n "$SPARKLE_PUBLIC_ED_KEY" ]]; then
    UPDATE_PLIST_KEYS="$UPDATE_PLIST_KEYS
  <key>SUPublicEDKey</key>
  <string>$SPARKLE_PUBLIC_ED_KEY</string>"
  fi
fi

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "https://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_EXECUTABLE</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$APP_NAME</string>
  <key>CFBundleIconFile</key>
  <string>$APP_ICON_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_NUMBER</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>Rafu listens to your microphone only while you use Voice or record a meeting that you started.</string>
  <key>NSAudioCaptureUsageDescription</key>
  <string>Rafu records the sound that this Mac plays only while you record a meeting that you started.</string>
  <key>NSAppleEventsUsageDescription</key>
  <string>Rafu sends Apple Events to Music and Spotify when you use Now Playing in the notch, and when a program that runs in a Rafu terminal controls another app.</string>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsArbitraryLoadsInWebContent</key>
    <true/>
  </dict>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSSupportsLiveActivities</key>
  <true/>
$UPDATE_PLIST_KEYS
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>$BUNDLE_ID.usage-link</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>$URL_SCHEME</string>
      </array>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key>
      <string>Folder</string>
      <key>CFBundleTypeRole</key>
      <string>Viewer</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>public.folder</string>
      </array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key>
      <string>Rafu Ensemble</string>
      <key>CFBundleTypeRole</key>
      <string>Editor</string>
      <key>LSHandlerRank</key>
      <string>Owner</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>dev.rafu.ensemble</string>
      </array>
    </dict>
    <dict>
      <key>CFBundleTypeName</key>
      <string>Rafu Workspace</string>
      <key>CFBundleTypeRole</key>
      <string>Editor</string>
      <key>LSHandlerRank</key>
      <string>Owner</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>dev.rafu.workspace</string>
      </array>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>dev.vatsalsaglani.rafu.editor-drag-v2</string>
      <key>UTTypeDescription</key>
      <string>Rafu editor drag item</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>public.item</string>
      </array>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>dev.rafu.ensemble</string>
      <key>UTTypeDescription</key>
      <string>Rafu Ensemble</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>public.json</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>rafuensemble</string>
        </array>
      </dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>dev.rafu.workspace</string>
      <key>UTTypeDescription</key>
      <string>Rafu Workspace</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>public.json</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>rafuworkspace</string>
        </array>
      </dict>
    </dict>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>dev.vatsalsaglani.rafu.ensemble-drag-v2</string>
      <key>UTTypeDescription</key>
      <string>Rafu Ensemble drag item</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>public.item</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
PLIST

# Sign the staged bundle with SIGN_IDENTITY (chosen at the top of this file). Without a bundle identity,
# macOS's `UNUserNotificationCenter.current()` (terminal-manager.md T-E's
# attention notifications) is known to fail or trap
# ("bundleProxyForCurrentProcess is nil") against an unsigned app. `--sign -`
# needs no Developer ID/keychain entry, so this stays CI/local-safe.
#
# The result MUST verify, for every variant. The release app (APP_NAME "Rafu")
# once shipped with an invalid signature because this step ended in `|| true`:
# resource bundles at the .app root made codesign fail and nothing noticed;
# that app then showed "credential access was denied" for Claude usage. Resource bundles
# now sit in Contents/Resources (see above), so signing seals the whole
# bundle, and a failure here stops the script with a clear message.
# Nested code is signed first so the bundle signature can seal it.
#
# With a Developer ID identity (HARDENED_RUNTIME), every Mach-O is signed with
# `--options runtime` and a secure timestamp, from the inside out: the helpers
# and the CLI, the widget extension (keeps its sandbox entitlements), Sparkle's
# nested code and then the framework, MediaRemoteAdapter, and last the app with
# the entitlements in script/Rafu.entitlements. Notarization rejects any
# unsigned or untimestamped Mach-O, so none is skipped. A detected identity
# uses no secure timestamp: that needs Apple's server, and Rafu Lightning is
# never notarized.
set_sign_flags() {
  SIGN_FLAGS=()
  if [[ "$HARDENED_RUNTIME" == true ]]; then
    SIGN_FLAGS+=(--options runtime)
  fi
  if [[ "$HARDENED_RUNTIME" == true && "$SIGN_IDENTITY" != "-" && "$SIGN_IDENTITY_DETECTED" == false ]]; then
    SIGN_FLAGS+=(--timestamp)
  else
    SIGN_FLAGS+=(--timestamp=none)
  fi
}
sign_item() {
  # With a detected identity, `alarm` stays set across `exec` and ends a
  # codesign that waits for an answer (macOS has no `timeout` command).
  local limit=()
  if [[ "$SIGN_IDENTITY_DETECTED" == true ]]; then
    limit=(/usr/bin/perl -e 'alarm shift; exec { $ARGV[0] } @ARGV' "$DETECTED_SIGN_SECONDS")
  fi
  # `${arr[@]+...}` keeps an empty array safe under `set -u` on bash 3.2.
  ${limit[@]+"${limit[@]}"} codesign --force --sign "$SIGN_IDENTITY" \
    ${CODESIGN_KEYCHAIN_ARGS[@]+"${CODESIGN_KEYCHAIN_ARGS[@]}"} "${SIGN_FLAGS[@]}" "$@"
}
# Sparkle's documented order for a non-sandboxed app: the XPC services, the
# Autoupdate tool, Updater.app, then the framework. Each version folder is
# handled (the `Current` link is skipped). `--preserve-metadata=entitlements`
# keeps the sandbox entitlements Sparkle ships on its Downloader service.
#
# `sign_sparkle` and `sign_bundle` run as a condition, where `set -e` is off, so
# each call that can fail returns by itself.
sign_sparkle() {
  local version_dir item
  for version_dir in "$SPARKLE_FRAMEWORK"/Versions/*; do
    [[ -d "$version_dir" && ! -L "$version_dir" ]] || continue
    for item in "$version_dir"/XPCServices/*.xpc; do
      [[ -e "$item" ]] || continue
      sign_item --preserve-metadata=entitlements "$item" || return 1
    done
    for item in "$version_dir/Autoupdate" "$version_dir/Updater.app"; do
      [[ -e "$item" ]] || continue
      sign_item "$item" || return 1
    done
  done
  sign_item "$SPARKLE_FRAMEWORK" || return 1
}
sign_bundle() {
  set_hardened_runtime
  set_sign_flags
  sign_item "$HOOK_HELPER_BINARY" || return 1
  sign_item "$MEETINGS_WORKER_BINARY" || return 1
  # "all" also replaces a signature that a failed first try left on the CLI.
  if [[ "$HARDENED_RUNTIME" == true || "${1:-}" == all ]]; then
    sign_item "$CLI_BINARY" || return 1
  fi
  sign_item --entitlements "$WIDGET_ENTITLEMENTS" "$WIDGET_APPEX" || return 1
  if [[ -n "$SPARKLE_FRAMEWORK" ]]; then
    sign_sparkle || return 1
  fi
  if [[ -d "$APP_HELPERS/MediaRemoteAdapter.framework" ]]; then
    sign_item "$APP_HELPERS/MediaRemoteAdapter.framework" || return 1
  fi
  if [[ "$HARDENED_RUNTIME" == true ]]; then
    sign_item --entitlements "$APP_ENTITLEMENTS" "$APP_BUNDLE" || return 1
  else
    sign_item "$APP_BUNDLE" || return 1
  fi
}
if [[ "$SIGN_IDENTITY_DETECTED" == true ]]; then
  echo "Signing with the detected identity: $SIGN_IDENTITY (RAFU_SIGN_IDENTITY=- signs ad-hoc). If macOS asks for the key, choose Always Allow." >&2
elif [[ "$SIGN_IDENTITY" == "-" ]]; then
  echo "Signing ad-hoc." >&2
else
  echo "Signing with: $SIGN_IDENTITY" >&2
fi
if ! sign_bundle; then
  if [[ "$SIGN_IDENTITY_DETECTED" != true ]]; then
    echo "error: signing failed with: $SIGN_IDENTITY" >&2
    exit 1
  fi
  echo "warning: signing failed with $SIGN_IDENTITY; all items get an ad-hoc signature, so macOS can ask for the permissions of this build again." >&2
  SIGN_IDENTITY="-"
  SIGN_IDENTITY_DETECTED=false
  if ! sign_bundle all; then
    echo "error: ad-hoc signing failed." >&2
    exit 1
  fi
fi
if ! codesign --verify --deep --strict "$APP_BUNDLE"; then
  echo "error: $APP_BUNDLE does not pass 'codesign --verify --deep --strict'." >&2
  echo "Look for loose files at the .app root (resource bundles belong in Contents/Resources)." >&2
  exit 1
fi
if [[ "$SIGN_IDENTITY" != "-" ]]; then
  # A real identity was requested: the widget extension must verify too.
  codesign --verify --strict "$WIDGET_APPEX"
  echo "Signed $APP_BUNDLE and its widget extension with: $SIGN_IDENTITY" >&2
fi
if [[ "$HARDENED_RUNTIME" == true ]]; then
  # Every signed item must carry the runtime flag, and the app its entitlements.
  runtime_items=("$APP_BUNDLE" "$HOOK_HELPER_BINARY" "$MEETINGS_WORKER_BINARY" "$CLI_BINARY" "$WIDGET_APPEX")
  if [[ -n "$SPARKLE_FRAMEWORK" ]]; then
    runtime_items+=("$SPARKLE_FRAMEWORK")
  fi
  if [[ -d "$APP_HELPERS/MediaRemoteAdapter.framework" ]]; then
    runtime_items+=("$APP_HELPERS/MediaRemoteAdapter.framework")
  fi
  for runtime_item in "${runtime_items[@]}"; do
    if ! codesign -d --verbose=2 "$runtime_item" 2>&1 | grep -E "flags=0x[0-9a-f]+\(.*runtime" >/dev/null; then
      echo "error: $runtime_item is not signed with the Hardened Runtime." >&2
      exit 1
    fi
  done
  app_entitlements_xml="$(codesign -d --entitlements - --xml "$APP_BUNDLE" 2>/dev/null)"
  for entitlement in com.apple.security.device.audio-input com.apple.security.automation.apple-events; do
    if ! grep -F "$entitlement" <<<"$app_entitlements_xml" >/dev/null; then
      echo "error: the signed app lacks the $entitlement entitlement." >&2
      exit 1
    fi
  done
fi

# ActivityKit exists only on macOS 27.3 and later. A strong load would stop
# the app (and the extension) from starting on macOS 15 to 27.2, so it must be
# a weak load (every use has an availability guard). Prints LC_LOAD_DYLIB,
# LC_LOAD_WEAK_DYLIB, or nothing when the binary does not load ActivityKit.
activitykit_load_command() {
  otool -l "$1" | awk '$1 == "cmd" { command = $2 } $1 == "name" && $2 ~ /\/ActivityKit\.framework\// { print command; exit }'
}
for live_activity_binary in "$APP_BINARY" "$WIDGET_APPEX/Contents/MacOS/$WIDGET_PRODUCT"; do
  load_command="$(activitykit_load_command "$live_activity_binary")"
  if [[ -n "$load_command" && "$load_command" != LC_LOAD_WEAK_DYLIB ]]; then
    echo "error: $live_activity_binary loads ActivityKit with $load_command; it must be a weak load." >&2
    exit 1
  fi
  if [[ "$REQUIRE_LIVE_ACTIVITY" == true && "$load_command" != LC_LOAD_WEAK_DYLIB ]]; then
    echo "error: RAFU_REQUIRE_LIVE_ACTIVITY=1, but $live_activity_binary does not load ActivityKit weakly; the Live Activity was compiled out." >&2
    exit 1
  fi
done
if [[ "$REQUIRE_LIVE_ACTIVITY" == true ]]; then
  # The island buttons run only in an app and an extension signed with a Team ID.
  for team_item in "$APP_BUNDLE" "$WIDGET_APPEX"; do
    team_id="$(codesign -dv "$team_item" 2>&1 | sed -n 's/^TeamIdentifier=//p')"
    if [[ ! "$team_id" =~ ^[A-Z0-9]{10}$ ]]; then
      echo "error: RAFU_REQUIRE_LIVE_ACTIVITY=1, but $team_item is signed with no Team ID ('${team_id:-none}')." >&2
      exit 1
    fi
  done
fi

plutil -lint "$INFO_PLIST" "$APP_ENTITLEMENTS" >/dev/null
test "$(plutil -extract NSSupportsLiveActivities raw "$INFO_PLIST")" = "true"
test "$(plutil -extract NSSupportsLiveActivities raw "$WIDGET_APPEX/Contents/Info.plist")" = "true"
if [[ "$APP_INTENTS_METADATA" == true ]]; then
  test -s "$APP_RESOURCES/Metadata.appintents/extract.actionsdata"
  test -s "$WIDGET_APPEX/Contents/Resources/Metadata.appintents/extract.actionsdata"
fi
for art_file in ${LIVE_ACTIVITY_ART_FILES[@]+"${LIVE_ACTIVITY_ART_FILES[@]}"}; do
  test -s "$art_file"
done
# The update feed belongs to the release variant only. Rafu Lightning never updates.
if [[ "$APP_NAME" == "Rafu" ]]; then
  test "$(plutil -extract SUFeedURL raw "$INFO_PLIST")" = "$SPARKLE_FEED_URL"
  test "$(plutil -extract CFBundleVersion raw "$INFO_PLIST")" = "$BUILD_NUMBER"
  test "$(plutil -extract SUScheduledCheckInterval raw "$INFO_PLIST")" = "86400"
  test "$(plutil -extract SUAutomaticallyUpdate raw "$INFO_PLIST")" = "false"
  test "$(plutil -extract SUAllowsAutomaticUpdates raw "$INFO_PLIST")" = "false"
  if [[ -n "$SPARKLE_PUBLIC_ED_KEY" ]]; then
    test "$(plutil -extract SUPublicEDKey raw "$INFO_PLIST")" = "$SPARKLE_PUBLIC_ED_KEY"
  fi
elif plutil -extract SUFeedURL raw "$INFO_PLIST" >/dev/null 2>&1; then
  echo "error: $APP_NAME must not carry an update feed." >&2
  exit 1
fi
test -x "$APP_BINARY"
test -x "$CLI_BINARY"
test -x "$HOOK_HELPER_BINARY"
test -x "$MEETINGS_WORKER_BINARY"
test -x "$WIDGET_APPEX/Contents/MacOS/$WIDGET_PRODUCT"
# Every shipped Mach-O must be stamped with the selected SDK and the declared
# minimum OS. Fails when the SDK stamp falls back to the deployment target.
RAFU_EXPECT_MINOS="$MIN_SYSTEM_VERSION" "$ROOT_DIR/script/check_sdk_stamp.sh" \
  "$APP_BINARY" "$CLI_BINARY" "$HOOK_HELPER_BINARY" "$MEETINGS_WORKER_BINARY" \
  "$WIDGET_APPEX/Contents/MacOS/$WIDGET_PRODUCT"
test "$(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$WIDGET_APPEX/Contents/Info.plist")" = "com.apple.widgetkit-extension"
codesign -d --entitlements - --xml "$WIDGET_APPEX" 2>/dev/null | grep -F "com.apple.security.app-sandbox" >/dev/null
test -s "$APP_ICON"
test "$(plutil -extract CFBundleIconFile raw "$INFO_PLIST")" = "$APP_ICON_NAME"
# Meetings: the microphone and system-audio usage texts must be present.
plutil -extract NSMicrophoneUsageDescription raw "$INFO_PLIST" >/dev/null
plutil -extract NSAudioCaptureUsageDescription raw "$INFO_PLIST" >/dev/null
# App Transport Security: the one exception is web content (web cards). The app's
# own connections stay strict, and the widget extension has no exception.
test "$(plutil -extract NSAppTransportSecurity raw "$INFO_PLIST")" = "NSAllowsArbitraryLoadsInWebContent"
test "$(plutil -extract NSAppTransportSecurity.NSAllowsArbitraryLoadsInWebContent raw "$INFO_PLIST")" = "true"
if plutil -extract NSAppTransportSecurity raw "$WIDGET_APPEX/Contents/Info.plist" >/dev/null 2>&1; then
  echo "error: the widget extension must not have an App Transport Security exception." >&2
  exit 1
fi
# The widget link scheme (`RafuDeepLink`): one scheme per variant, so a
# Lightning widget never opens the release app.
test "$(plutil -extract CFBundleURLTypes.0.CFBundleURLSchemes.0 raw "$INFO_PLIST")" = "$URL_SCHEME"
# Keep the Info.plist-declared drag UTI identifier in lockstep with
# `UTType.rafuEditorDrag` in EditorDragAndDrop.swift — a mismatch silently
# breaks the SwiftUI drag pasteboard bridge (see
# docs/references/drag-and-drop-custom-uttype.md). Both private drag types
# conform to public.item, NOT public.data: SwiftUI writes a public.data drag
# type as a file promise.
test "$(plutil -extract UTExportedTypeDeclarations.0.UTTypeIdentifier raw "$INFO_PLIST")" = "dev.vatsalsaglani.rafu.editor-drag-v2"
test "$(plutil -extract UTExportedTypeDeclarations.0.UTTypeConformsTo.0 raw "$INFO_PLIST")" = "public.item"
# Keep the Ensemble file type in lockstep with `UTType.rafuEnsemble` and
# `CanvasEnsembleFile.typeIdentifier` (CanvasEnsembleFileActions.swift).
test "$(plutil -extract UTExportedTypeDeclarations.1.UTTypeIdentifier raw "$INFO_PLIST")" = "dev.rafu.ensemble"
# Keep the saved-workspace file type in lockstep with `UTType.rafuWorkspace`
# and `RafuWorkspaceFile.typeIdentifier` (WorkspaceFileActions.swift).
test "$(plutil -extract UTExportedTypeDeclarations.2.UTTypeIdentifier raw "$INFO_PLIST")" = "dev.rafu.workspace"
# Keep the Ensemble drag type (Agent History row to board) in lockstep with
# `UTType.rafuEnsembleDrag` in CanvasBoardDragPayload.swift. Like the editor
# drag type, it must be declared (or the drag bridge drops it) and conform to
# public.item (not public.data, which SwiftUI turns into a file promise).
test "$(plutil -extract UTExportedTypeDeclarations.3.UTTypeIdentifier raw "$INFO_PLIST")" = "dev.vatsalsaglani.rafu.ensemble-drag-v2"
test "$(plutil -extract UTExportedTypeDeclarations.3.UTTypeConformsTo.0 raw "$INFO_PLIST")" = "public.item"
test -f "$APP_RESOURCES/Themes/indigo.json"
test -f "$APP_RESOURCES/Themes/khadi.json"
test -f "$APP_RESOURCES/Themes/moss.json"
test -f "$APP_RESOURCES/Themes/slate.json"
test -f "$APP_RESOURCES/Themes/chalk.json"
test -f "$APP_RESOURCES/Themes/dracula.json"
test -f "$APP_RESOURCES/Themes/notion-light.json"
test -f "$APP_RESOURCES/Themes/notion-dark.json"
test -f "$APP_RESOURCES/Themes/github-light.json"
test -f "$APP_RESOURCES/Themes/github-dark.json"
# Verify the grammar in the resource layout emitted by the active backend.
test -d "$GRAMMAR_RESOURCE_ROOT"
# No loose resource bundle may sit at the .app root: codesign cannot seal it.
if compgen -G "$APP_BUNDLE/*.bundle" >/dev/null; then
  echo "error: a resource bundle sits at the $APP_BUNDLE root; it belongs in Contents/Resources." >&2
  exit 1
fi
test -f "$GRAMMAR_RESOURCE_ROOT/Grammars/Swift/highlights.scm"
test -f "$APP_RESOURCES/AppIcon/rafu-icon-seam.svg"
test -f "$APP_RESOURCES/FileIcons/claude.svg"
test -f "$APP_RESOURCES/FileIcons/codex.svg"
test -f "$APP_RESOURCES/FileIcons/gemini.svg"
test -f "$APP_RESOURCES/FileIcons/agent-claude-code.svg" && test -f "$APP_RESOURCES/FileIcons/agent-codex.svg"
test -f "$APP_RESOURCES/FileIcons/agent-opencode.svg" && test -f "$APP_RESOURCES/FileIcons/agent-cline.svg"
test -f "$APP_RESOURCES/FileIcons/agent-kimi.svg" && test -f "$APP_RESOURCES/FileIcons/agent-gemini.svg"
test -f "$APP_RESOURCES/FileIcons/agent-grok.svg" && test -f "$APP_RESOURCES/FileIcons/agent-cursor.svg" && test -f "$APP_RESOURCES/FileIcons/agent-antigravity.svg"
# Rafu's own line glyphs for Agents and Ensemble (`RafuGlyphAssets`).
test -f "$APP_RESOURCES/RafuGlyphs/agents-head-thread.svg"
test -f "$APP_RESOURCES/RafuGlyphs/ensemble-darn-diamond.svg"
# First-launch onboarding ("The Unfolding") — stills for both grades.
# Video and the score were both cut from the experience (2026-07-27):
# stills + motion design only.
for grade in indigo khadi; do
  for shot in V0-knot V1-loom V2-bobbins V3-resolve I1-native I2-private I3-quiet; do
    test -f "$APP_RESOURCES/Onboarding/$grade/$shot.jpg"
  done
done
# The recording of each voice in Settings > Voice (`VoiceSampleAssets`). With no
# recording in the checkout, the pattern stays as it is and the check fails.
for sample in "$ROOT_DIR"/Resources/Voices/*.m4a; do
  test -s "$APP_RESOURCES/Voices/$(basename "$sample")"
done
# The sound effects of the natural voice (`VoiceEffectClips`).
for clip in "$ROOT_DIR"/Resources/VoiceEffects/*.wav; do
  test -s "$APP_RESOURCES/VoiceEffects/$(basename "$clip")"
done
test -s "$APP_RESOURCES/VoiceEffects/fills.json"
# The licence of the natural voice (`VoiceNaturalVoiceLicence`): the user reads
# it before the download, with no network.
test -s "$APP_RESOURCES/Licences/BigScience-Open-RAIL-M.txt"
"$CLI_BINARY" --version >/dev/null

# `open` passes this shell's environment to the app. When this script runs
# inside a Rafu Ensemble terminal (an agent session), that environment holds
# the other Rafu's board variables and its launcher wrapper folder first on
# PATH. Rafu Lightning would then hand them to its own terminals, and `claude`
# would run the other app's wrapper ("Rafu did not answer"). Launch with those
# removed.
clean_launch_path() {
  local entry out=""
  local IFS=":"
  for entry in $PATH; do
    [[ -z "$entry" || "$(basename "$entry")" == rafu-canvas-shell-* ]] && continue
    out="${out:+$out:}$entry"
  done
  printf '%s' "$out"
}

LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

# Register this copy and its widget extension before a launch. LaunchServices
# keeps a record for every copy it has seen; a record for a deleted worktree's
# dist/ copy (same bundle id) made chronod ignore the extension ("Ignoring
# restricted or unknown extension"), so the Live Activity and the widgets did
# not draw. Records whose bundle no longer exists are removed first.
register_app() {
  [[ -x "$LSREGISTER" ]] || return 0
  local stale
  while IFS= read -r stale; do
    [[ -n "$stale" && "$stale" != "$APP_BUNDLE" && ! -d "$stale" ]] || continue
    "$LSREGISTER" -u "$stale" >/dev/null 2>&1 || true
  done < <("$LSREGISTER" -dump 2>/dev/null \
    | sed -n "s|^path: *\(.*/$APP_NAME\.app\) (0x[0-9a-f]*)\$|\1|p" | sort -u)
  "$LSREGISTER" -f -R "$APP_BUNDLE" >/dev/null 2>&1 || true
  if [[ -d "$WIDGET_APPEX" ]]; then
    pluginkit -a "$WIDGET_APPEX" >/dev/null 2>&1 || true
  fi
  stop_old_widget_extension
}

# The system keeps a widget extension process alive across app launches, with
# the old binary in memory, so a rebuilt Live Activity still drew the old view
# (seen 2026-12-16). Stop only the processes whose executable is this copy's
# extension (exact path, never a name pattern); the system starts the new one.
stop_old_widget_extension() {
  local executable="$WIDGET_APPEX/Contents/MacOS/$WIDGET_PRODUCT"
  local pid command
  while read -r pid command; do
    [[ "$command" == "$executable" || "$command" == "$executable "* ]] || continue
    kill "$pid" 2>/dev/null || true
  done < <(ps -axo pid=,command=)
}

open_app() {
  register_app
  env -u RAFU_CANVAS_BRIDGE_CLI -u RAFU_CANVAS_WRAPPER_DIR -u RAFU_CANVAS_SOCKET \
    -u RAFU_CANVAS_LAUNCH_PID -u RAFU_CANVAS_TOKEN \
    PATH="$(clean_launch_path)" /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  --stage|stage)
    # RAFU_KEEP_STAGE=1 keeps the staged bundle so script/verify.sh can
    # register it with Launch Services before the tests. verify.sh removes it.
    if [[ "${RAFU_KEEP_STAGE:-}" != 1 ]]; then
      rm -rf "$APP_BUNDLE" "$DSYM_DIR"
    fi
    ;;
  --package|package)
    # Packaging stages and verifies without stopping or launching either app.
    echo "Packaged $APP_BUNDLE (version $VERSION)"
    ;;
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_EXECUTABLE\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate \
      'subsystem BEGINSWITH "dev.vatsalsaglani.rafu"'
    ;;
  --verify|verify)
    open_app
    for _ in {1..30}; do
      if [[ -n "$(own_app_pids)" ]]; then
        exit 0
      fi
      sleep 0.1
    done
    echo "$APP_EXECUTABLE did not remain running after launch." >&2
    exit 1
    ;;
esac
