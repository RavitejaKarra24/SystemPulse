#!/usr/bin/env bash
# One-command source install: build, ad-hoc sign, install to ~/Applications, open.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_NAME="SystemPulse"

if [[ -z "${HOME:-}" || "$HOME" != /* ]]; then
  echo "HOME must be a non-empty absolute path." >&2
  exit 1
fi
DESTINATION_APP="$HOME/Applications/$APP_NAME.app"

if ! xcrun --find swift >/dev/null 2>&1; then
  echo "Swift is unavailable. Install the Xcode Command Line Tools with: xcode-select --install" >&2
  exit 1
fi

"$ROOT_DIR/scripts/build-app.sh"
if [[ "${SKIP_LOCAL_INSTALL:-}" == "1" ]]; then exit 0; fi
codesign --verify --deep --strict "$DESTINATION_APP"
# Only the explicit local install consumes dist; archive builds still need it.
SOURCE_APP="$ROOT_DIR/dist/$APP_NAME.app"
cmp "$SOURCE_APP/Contents/MacOS/$APP_NAME" "$DESTINATION_APP/Contents/MacOS/$APP_NAME"
rm -rf "$SOURCE_APP"
open "$DESTINATION_APP"

echo "Installed and opened $DESTINATION_APP"
