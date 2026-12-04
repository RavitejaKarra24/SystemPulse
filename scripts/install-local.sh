#!/usr/bin/env bash
# Replaces ~/Applications/SystemPulse.app with the bundle in dist/.
# Every local build uses this so ordinary launches pick up the new binary.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="SystemPulse"
SOURCE_APP="$ROOT_DIR/dist/$APP_NAME.app"

if [[ -z "${HOME:-}" || "$HOME" != /* ]]; then
  echo "HOME must be a non-empty absolute path. The installed app was not changed." >&2
  exit 1
fi
DESTINATION_DIR="$HOME/Applications"
DESTINATION_APP="$DESTINATION_DIR/$APP_NAME.app"

if [[ ! -d "$SOURCE_APP" ]]; then
  echo "Missing $SOURCE_APP. Build it first with scripts/build-app.sh" >&2
  exit 1
fi

# A termination signal bypasses the application's normal-Quit cleanup drain.
# Never interrupt a Trash call or replace the executable of a live process.
set +e
pgrep -u "$EUID" -x "$APP_NAME" >/dev/null
process_status=$?
set -e
case "$process_status" in
  0)
    echo "Quit SystemPulse normally, wait for any cleanup to finish, then run the installation again. The installed app was not changed." >&2
    exit 1 ;;
  1) ;;
  *)
    echo "Could not verify that SystemPulse is stopped. The installed app was not changed." >&2
    exit 1 ;;
esac

# Reject an incomplete or invalid source before removing a working installation.
if [[ ! -x "$SOURCE_APP/Contents/MacOS/$APP_NAME" || ! -f "$SOURCE_APP/Contents/Resources/AppIcon.icns" ]]; then
  echo "Source bundle is incomplete. The installed app was not changed." >&2
  exit 1
fi
plutil -lint "$SOURCE_APP/Contents/Info.plist"
codesign --verify --deep --strict --verbose=2 "$SOURCE_APP"

mkdir -p "$DESTINATION_DIR"
STAGE_DIR="$(mktemp -d "$DESTINATION_DIR/.${APP_NAME}.stage.XXXXXX")"
STAGED_APP="$STAGE_DIR/$APP_NAME.app"
BACKUP_DIR=''
cleanup() {
  [[ -n "$STAGE_DIR" && -d "$STAGE_DIR" ]] && rm -rf "$STAGE_DIR"
  [[ -n "$BACKUP_DIR" && -d "$BACKUP_DIR" ]] && rm -rf "$BACKUP_DIR"
}
trap cleanup EXIT

ditto "$SOURCE_APP" "$STAGED_APP"

# Preserve quarantine attributes; installation must not bypass Gatekeeper.
# Verify the staged copy before touching the existing installation.
plutil -lint "$STAGED_APP/Contents/Info.plist"
codesign --verify --deep --strict --verbose=2 "$STAGED_APP"

if [[ -e "$DESTINATION_APP" || -L "$DESTINATION_APP" ]]; then
  BACKUP_DIR="$(mktemp -d "$DESTINATION_DIR/.${APP_NAME}.backup.XXXXXX")"
  mv "$DESTINATION_APP" "$BACKUP_DIR/$APP_NAME.app"
fi

if ! mv "$STAGED_APP" "$DESTINATION_APP"; then
  if [[ -n "$BACKUP_DIR" && ( -e "$BACKUP_DIR/$APP_NAME.app" || -L "$BACKUP_DIR/$APP_NAME.app" ) ]]; then
    mv "$BACKUP_DIR/$APP_NAME.app" "$DESTINATION_APP" || true
  fi
  echo "Failed to swap staged bundle into $DESTINATION_APP. Previous installation restored." >&2
  exit 1
fi

echo "Installed $DESTINATION_APP"
