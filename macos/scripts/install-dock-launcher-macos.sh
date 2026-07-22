#!/bin/bash

# Create a Dock/Finder launcher named Codex.app that starts the official Codex
# Desktop through Codex Dream Skin instead of opening the unthemed app.

set -euo pipefail
. "$(cd "$(dirname "$0")" && pwd -P)/common-macos.sh"

APP_NAME="Codex"
TARGET_APP="$HOME/Applications/Codex.app"
ENGINE_ROOT=""
REFRESH_DESKTOP="true"
PORT=9341

while [ "$#" -gt 0 ]; do
  case "$1" in
    --name) APP_NAME="${2:-}"; shift 2 ;;
    --target) TARGET_APP="${2:-}"; shift 2 ;;
    --engine-root) ENGINE_ROOT="${2:-}"; shift 2 ;;
    --port) PORT="${2:-}"; shift 2 ;;
    --no-refresh) REFRESH_DESKTOP="false"; shift ;;
    *) fail "Unknown dock launcher argument: $1" ;;
  esac
done

case "$APP_NAME" in ''|*:*|*$'\n'*|*$'\r'*) fail "Invalid launcher name: $APP_NAME" ;; esac
case "$TARGET_APP" in *.app) ;; *) fail "Launcher target must end in .app: $TARGET_APP" ;; esac
case "$PORT" in ''|*[!0-9]*) fail "Invalid port: $PORT" ;; esac
[ "$PORT" -ge 1024 ] && [ "$PORT" -le 65535 ] || fail "Port must be between 1024 and 65535."

discover_codex_app
require_signed_node_runtime

if [ -z "$ENGINE_ROOT" ]; then
  if [ -x "$INSTALL_ROOT/scripts/start-dream-skin-macos.sh" ]; then
    ENGINE_ROOT="$INSTALL_ROOT"
  else
    ENGINE_ROOT="$PROJECT_ROOT"
  fi
fi
ENGINE_ROOT="$(cd "$ENGINE_ROOT" && pwd -P)" || fail "Engine root not found: $ENGINE_ROOT"
START_SCRIPT="$ENGINE_ROOT/scripts/start-dream-skin-macos.sh"
[ -x "$START_SCRIPT" ] || fail "Start script not executable: $START_SCRIPT"

ICON_SRC="$CODEX_BUNDLE/Contents/Resources/electron.icns"
[ -f "$ICON_SRC" ] || fail "Official Codex icon not found: $ICON_SRC"

if ! command -v clang >/dev/null 2>&1 && ! command -v xcrun >/dev/null 2>&1; then
  fail "clang was not found. Install Apple Command Line Tools with: xcode-select --install"
fi

TMP="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/codex-dock-launcher.XXXXXX")"
cleanup_launcher_tmp() { /bin/rm -rf "$TMP"; }
trap cleanup_launcher_tmp EXIT

mkdir_parent="$(/usr/bin/dirname "$TARGET_APP")"
/bin/mkdir -p "$mkdir_parent"

if [ -e "$TARGET_APP" ] && [ ! -f "$TARGET_APP/Contents/Info.plist" ]; then
  fail "Refusing to overwrite a non-app path: $TARGET_APP"
fi
if [ -e "$TARGET_APP" ]; then
  existing_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$TARGET_APP/Contents/Info.plist" 2>/dev/null || true)"
  if [ "$existing_id" != "com.local.codex-dream-skin.launcher" ]; then
    fail "Refusing to overwrite an unrelated app: $TARGET_APP"
  fi
fi

/bin/rm -rf "$TARGET_APP"
/bin/mkdir -p "$TARGET_APP/Contents/MacOS" "$TARGET_APP/Contents/Resources"
/bin/cp "$ICON_SRC" "$TARGET_APP/Contents/Resources/Codex.icns"

/usr/bin/plutil -create xml1 "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleDevelopmentRegion -string en "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleDisplayName -string "$APP_NAME" "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleExecutable -string CodexLauncher "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleIconFile -string Codex.icns "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleIdentifier -string com.local.codex-dream-skin.launcher "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleInfoDictionaryVersion -string 6.0 "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleName -string "$APP_NAME" "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundlePackageType -string APPL "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleShortVersionString -string "$SKIN_VERSION" "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert CFBundleVersion -string 1 "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert LSMinimumSystemVersion -string 10.13 "$TARGET_APP/Contents/Info.plist"
/usr/bin/plutil -insert NSHighResolutionCapable -bool true "$TARGET_APP/Contents/Info.plist"

cat > "$TMP/CodexLauncher.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#ifndef DREAM_SKIN_START_SCRIPT
#error "DREAM_SKIN_START_SCRIPT is required"
#endif

#ifndef DREAM_SKIN_PORT
#error "DREAM_SKIN_PORT is required"
#endif

#define STRINGIFY_VALUE(value) #value
#define STRINGIFY(value) STRINGIFY_VALUE(value)

int main(void) {
  execl(DREAM_SKIN_START_SCRIPT,
        DREAM_SKIN_START_SCRIPT,
        "--port",
        STRINGIFY(DREAM_SKIN_PORT),
        "--restart-existing",
        (char *)NULL);
  return 1;
}
C

cc=(clang)
if ! command -v clang >/dev/null 2>&1; then cc=(xcrun clang); fi
"${cc[@]}" \
  -DDREAM_SKIN_START_SCRIPT="\"$START_SCRIPT\"" \
  -DDREAM_SKIN_PORT="$PORT" \
  "$TMP/CodexLauncher.c" \
  -o "$TARGET_APP/Contents/MacOS/CodexLauncher"

/usr/bin/printf 'APPL????' > "$TARGET_APP/Contents/PkgInfo"
/bin/chmod 755 "$TARGET_APP/Contents/MacOS/CodexLauncher"
/bin/chmod -R u+rwX,go+rX "$TARGET_APP"
/usr/bin/touch "$TARGET_APP"

if [ "$REFRESH_DESKTOP" = "true" ]; then
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -f "$TARGET_APP" >/dev/null 2>&1 || true
  /usr/bin/qlmanage -r cache >/dev/null 2>&1 || true
  /usr/bin/killall Finder Dock >/dev/null 2>&1 || true
fi

printf 'Dock launcher installed: %s\n' "$TARGET_APP"
printf 'Remove any old Dock item, then drag this app into Dock.\n'
