#!/usr/bin/env bash
# minecut installer for macOS.
#
#   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash -s -- --uninstall
#
set -euo pipefail

REPO="Microck/minecut-resolve"
MINECUT_HOME="${MINECUT_HOME:-$HOME/.minecut}"
RESOLVE="${MINECUT_RESOLVE:-/Library/Application Support/Blackmagic Design/DaVinci Resolve}"
PLUGIN="$RESOLVE/Workflow Integration Plugins/dev.micr.minecut"
APP="$HOME/Applications/minecut.app"
UTILITY="$HOME/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts/Utility"
OLD_SCRIPTS="$HOME/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts/Edit"

say() { printf '%s\n' "$*"; }
fail() { printf '\nminecut: %s\n' "$*" >&2; exit 1; }

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) TARGET=aarch64-apple-darwin ;;
  Darwin-x86_64) TARGET=x86_64-apple-darwin ;;
  Linux-*) fail "DaVinci Resolve has no panels on Linux, so minecut works on macOS and Windows only." ;;
  *) fail "This computer ($(uname -s) $(uname -m)) is not supported." ;;
esac

# The plugin folder belongs to all users. Resolve leaves it writable; if yours is
# not, this asks for your Mac password once.
as_needed() { if [ -w "$RESOLVE" ]; then "$@"; else sudo "$@"; fi; }

if pgrep -x minecut >/dev/null; then fail "Quit minecut and let any analysis finish, then try again."; fi

if [ "${1:-}" = "--uninstall" ]; then
  if [ -d "$PLUGIN" ]; then as_needed rm -rf "$PLUGIN"; fi
  rm -rf "$APP" "$UTILITY/minecut.lua"
  rm -rf "$MINECUT_HOME" "$OLD_SCRIPTS/minecut.lua" "$OLD_SCRIPTS/minecut.py"
  say "minecut removed."
  exit 0
fi

NODE="$RESOLVE/Developer/Workflow Integrations/Examples/SamplePlugin/WorkflowIntegration.node"
CONTENTS="/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents"
[ -x "$CONTENTS/MacOS/Resolve" ] || fail "Install DaVinci Resolve in Applications first."
# Both editions ship the developer examples. Only Studio embeds the panel host.
EDITION=desktop
if [ -x "$CONTENTS/Applications/.hidden/Electron.app/Contents/MacOS/Electron" ]; then
  EDITION=resolve
  [ -f "$NODE" ] || fail "Resolve Studio is missing WorkflowIntegration.node. Reinstall Resolve Studio."
fi
say "Installing minecut ($EDITION)..."

# 1. ffmpeg and ffprobe
find_tool() {
  local dir
  if command -v "$1" >/dev/null 2>&1; then command -v "$1"; return 0; fi
  for dir in /opt/homebrew/bin /usr/local/bin; do
    if [ -x "$dir/$1" ]; then printf '%s\n' "$dir/$1"; return 0; fi
  done
  return 1
}
if ! find_tool ffmpeg >/dev/null || ! find_tool ffprobe >/dev/null; then
  BREW="$(find_tool brew)" || fail "ffmpeg is missing. Install Homebrew from https://brew.sh, then run this installer again."
  say "Installing ffmpeg with Homebrew (a few minutes the first time)..."
  "$BREW" install ffmpeg
fi
FFMPEG="$(find_tool ffmpeg)" || fail "ffmpeg still not found after installing it."
FFPROBE="$(find_tool ffprobe)" || fail "ffprobe still not found after installing ffmpeg."

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
ARCHIVE="minecut-$EDITION-$TARGET.tar.gz"
if [ -n "${MINECUT_DIST:-}" ]; then
  tar -xzf "$MINECUT_DIST/$ARCHIVE" -C "$TMP"
else
  curl -fsSL "https://github.com/$REPO/releases/download/v0.3.1/$ARCHIVE" | tar -xz -C "$TMP" \
    || fail "Download failed. Check your internet connection and try again."
fi
RESOURCES="$TMP"
if [ "$EDITION" = desktop ]; then
  RESOURCES="$TMP/minecut.app/Contents/Resources/app"
  codesign --verify --deep --strict "$TMP/minecut.app"
  spctl --assess --type execute "$TMP/minecut.app"
fi

# Intel Macs: ONNX Runtime, which runs the model, is a separate file from Microsoft.
if [ "$TARGET" = x86_64-apple-darwin ]; then
  ORT=onnxruntime-osx-x86_64-1.23.2
  curl -fsSL "https://github.com/microsoft/onnxruntime/releases/download/v1.23.2/$ORT.tgz" | tar -xz -C "$TMP" || fail "Download failed. Check your internet connection and try again."
  cp "$TMP/$ORT/lib/libonnxruntime.1.23.2.dylib" "$TMP/libonnxruntime.dylib"
fi

# Block icons are Mojang's, so they come from Mojang: the textures inside the game.
say "Downloading block icons from Mojang..."
JAR=a7e5a6024bfd3cd614625aa05629adf760020304 # Minecraft 1.21.4
curl -fsSL "https://piston-data.mojang.com/v1/objects/$JAR/client.jar" -o "$TMP/client.jar" || fail "Download failed. Check your internet connection and try again."
[ "$(shasum "$TMP/client.jar" | cut -d' ' -f1)" = "$JAR" ] || fail "The icon download is damaged. Run this installer again."
mkdir "$TMP/icons"
while read -r NAME; do set -- "$@" "assets/minecraft/textures/block/$NAME.png"; done < "$RESOURCES/panel/icons.txt"
unzip -qj "$TMP/client.jar" "$@" -d "$TMP/icons"

rm -rf "$MINECUT_HOME/engine"
mkdir -p "$MINECUT_HOME/engine"
rm -rf "$MINECUT_HOME/icons"
mv "$TMP/icons" "$MINECUT_HOME/icons"
cp "$TMP/minecut" "$MINECUT_HOME/engine/minecut"
[ ! -f "$TMP/libonnxruntime.dylib" ] || cp "$TMP/libonnxruntime.dylib" "$MINECUT_HOME/engine/"
chmod +x "$MINECUT_HOME/engine/minecut"
"$MINECUT_HOME/engine/minecut" --version >/dev/null 2>&1 \
  || fail "The engine does not start on this computer. Open an issue at https://github.com/$REPO/issues"

printf '{\n  "ffmpeg": "%s",\n  "ffprobe": "%s"\n}\n' "$FFMPEG" "$FFPROBE" > "$MINECUT_HOME/tools.json"

rm -f "$OLD_SCRIPTS/minecut.lua" "$OLD_SCRIPTS/minecut.py"
if [ "$EDITION" = desktop ]; then
  mkdir -p "$HOME/Applications" "$UTILITY"
  cp "$RESOURCES/app/minecut.lua" "$UTILITY/"
  rm -rf "$APP"
  mv "$TMP/minecut.app" "$APP"
  say "minecut is installed. Open minecut in ~/Applications, restart Resolve and choose Workspace > Scripts > minecut."
else
  cp "$NODE" "$TMP/panel/"
  as_needed mkdir -p "$(dirname "$PLUGIN")"
  as_needed rm -rf "$PLUGIN"
  as_needed cp -R "$TMP/panel" "$PLUGIN"
  rm -f "$UTILITY/minecut.lua"
  rm -rf "$APP"
  say "minecut is installed. Restart Resolve Studio and choose Workspace > Workflow Integrations > minecut."
fi
