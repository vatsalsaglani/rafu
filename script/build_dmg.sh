#!/usr/bin/env bash
# Builds the release disk image: Rafu.app and a link to /Applications on the
# Rafu background (Installer/background.png and background@2x.png), with the
# icon positions and window size of script/dmg_settings.py.
#
# Usage:
#   script/build_dmg.sh --app <path/Rafu.app> --output <path.dmg> [--volume-name <name>]
#
# The default volume name is "Rafu" (the release). For a local preview, pass
# another name, for example --volume-name "Rafu Preview", so the preview does
# not collide with a mounted release image.
#
# dmgbuild (MIT) writes the Finder layout (.DS_Store) directly; it does not
# script Finder. It and its two dependencies are installed into a temporary
# virtual environment from script/dmg-requirements.txt, with hashes and
# wheels only. Python 3.11 or later is required: set PYTHON, or put
# python3.13, python3.12, python3.11 or a new enough python3 in PATH.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SETTINGS="$ROOT_DIR/script/dmg_settings.py"
REQUIREMENTS="$ROOT_DIR/script/dmg-requirements.txt"
BACKGROUND="$ROOT_DIR/Installer/background.png"
BACKGROUND_2X="$ROOT_DIR/Installer/background@2x.png"

usage() {
  echo "usage: $0 --app <path/Rafu.app> --output <path.dmg> [--volume-name <name>]" >&2
  exit 2
}

APP=""
OUTPUT=""
VOLUME_NAME="Rafu"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --app)
      [[ $# -ge 2 ]] || usage
      APP="$2"
      shift 2
      ;;
    --output)
      [[ $# -ge 2 ]] || usage
      OUTPUT="$2"
      shift 2
      ;;
    --volume-name)
      [[ $# -ge 2 ]] || usage
      VOLUME_NAME="$2"
      shift 2
      ;;
    *)
      usage
      ;;
  esac
done
[[ -n "$APP" && -n "$OUTPUT" && -n "$VOLUME_NAME" ]] || usage

APP="${APP%/}"
if [[ "$APP" != *.app || ! -d "$APP/Contents/MacOS" ]]; then
  echo "error: $APP is not an app bundle (no Contents/MacOS)." >&2
  exit 1
fi
if [[ ! -f "$APP/Contents/Resources/Rafu.icns" ]]; then
  echo "error: $APP has no Contents/Resources/Rafu.icns (the volume icon)." >&2
  exit 1
fi
for FILE in "$SETTINGS" "$REQUIREMENTS" "$BACKGROUND" "$BACKGROUND_2X"; do
  if [[ ! -f "$FILE" ]]; then
    echo "error: $FILE is missing." >&2
    exit 1
  fi
done
OUTPUT_DIR="$(dirname "$OUTPUT")"
if [[ ! -d "$OUTPUT_DIR" ]]; then
  echo "error: the output folder $OUTPUT_DIR does not exist." >&2
  exit 1
fi

# Find Python 3.11 or later.
python_is_new_enough() {
  "$1" -I -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' >/dev/null 2>&1
}
PYTHON_BIN=""
if [[ -n "${PYTHON:-}" ]]; then
  if ! python_is_new_enough "$PYTHON"; then
    echo "error: PYTHON=$PYTHON is not Python 3.11 or later." >&2
    exit 1
  fi
  PYTHON_BIN="$PYTHON"
else
  for CANDIDATE in python3.13 python3.12 python3.11 python3; do
    if command -v "$CANDIDATE" >/dev/null 2>&1 && python_is_new_enough "$CANDIDATE"; then
      PYTHON_BIN="$(command -v "$CANDIDATE")"
      break
    fi
  done
fi
if [[ -z "$PYTHON_BIN" ]]; then
  echo "error: dmgbuild needs Python 3.11 or later. Set PYTHON or add python3.11+ to PATH." >&2
  exit 1
fi
echo "Python: $PYTHON_BIN ($("$PYTHON_BIN" -I -c 'import sys; print(sys.version.split()[0])'))"

WORK_DIR="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/rafu-dmgbuild.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
VENV="$WORK_DIR/venv"
"$PYTHON_BIN" -I -m venv "$VENV"
"$VENV/bin/python" -I -m pip install \
  --disable-pip-version-check --no-input --quiet \
  --require-hashes --only-binary :all: --no-deps \
  -r "$REQUIREMENTS"

# Image creation can fail on a busy runner. Three attempts, then fail.
CREATED=false
for ATTEMPT in 1 2 3; do
  rm -f "$OUTPUT"
  if "$VENV/bin/python" -I -m dmgbuild \
    -s "$SETTINGS" \
    -D "app=$APP" \
    -D "background=$BACKGROUND" \
    "$VOLUME_NAME" "$OUTPUT"; then
    CREATED=true
    break
  fi
  echo "dmgbuild failed (attempt ${ATTEMPT} of 3)." >&2
  sleep 5
done
if [[ "$CREATED" != true ]]; then
  rm -f "$OUTPUT"
  echo "error: could not create the disk image." >&2
  exit 1
fi
echo "Built $OUTPUT (volume name \"$VOLUME_NAME\")."
