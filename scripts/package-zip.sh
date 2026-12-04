#!/usr/bin/env bash
# Builds the app bundle and produces the downloadable zip committed at the repo root.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="SystemPulse"
APP_BUNDLE="$ROOT_DIR/dist/$APP_NAME.app"
# The zip lives outside dist/ because dist/ is ignored by git.
ZIP_PATH="$ROOT_DIR/$APP_NAME.zip"

"$ROOT_DIR/scripts/build-app.sh"

codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

# ditto in PKZip archive mode (-k) preserves symlinks and extended attributes,
# which `zip` drops; a bundle archived with `zip` fails to launch on Apple
# silicon because the code signature no longer validates.
STAGE_DIR="$(mktemp -d "$ROOT_DIR/.${APP_NAME}.zip-stage.XXXXXX")"
VERIFY_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$STAGE_DIR" "$VERIFY_DIR"
}
trap cleanup EXIT

STAGED_ZIP="$STAGE_DIR/$APP_NAME.zip"
ditto -c -k --keepParent "$APP_BUNDLE" "$STAGED_ZIP"

# Verify the staged artifact users actually download before replacing SystemPulse.zip.
ditto -x -k "$STAGED_ZIP" "$VERIFY_DIR"

UNPACKED_APP="$VERIFY_DIR/$APP_NAME.app"
test -x "$UNPACKED_APP/Contents/MacOS/$APP_NAME"
test -f "$UNPACKED_APP/Contents/Resources/AppIcon.icns"
plutil -lint "$UNPACKED_APP/Contents/Info.plist"
codesign --verify --deep --strict --verbose=2 "$UNPACKED_APP"

mv -f "$STAGED_ZIP" "$ZIP_PATH"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$UNPACKED_APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$UNPACKED_APP/Contents/Info.plist")"
SIZE="$(du -h "$ZIP_PATH" | cut -f1 | tr -d ' ')"

echo "Packaged $APP_NAME $VERSION (build $BUILD)"
echo "  $ZIP_PATH ($SIZE)"
echo "  signature verified after unpacking"
