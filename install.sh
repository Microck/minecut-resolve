#!/usr/bin/env bash
# minecut installer for macOS.
#
#   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash -s -- --uninstall
#
# What it does, in order: finds ffmpeg (installs it with Homebrew if needed),
# puts the engine in ~/.minecut/engine and the panel in Resolve's Workflow
# Integration Plugins folder, and writes ~/.minecut/tools.json with the absolute
# ffmpeg paths, because Resolve started from the Dock does not see your shell PATH.
set -euo pipefail

REPO="Microck/minecut-resolve"
MINECUT_HOME="${MINECUT_HOME:-$HOME/.minecut}"
RESOLVE="${MINECUT_RESOLVE:-/Library/Application Support/Blackmagic Design/DaVinci Resolve}"
PLUGIN="$RESOLVE/Workflow Integration Plugins/dev.micr.minecut"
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

if [ "${1:-}" = "--uninstall" ]; then
  as_needed rm -rf "$PLUGIN"
  rm -rf "$MINECUT_HOME" "$OLD_SCRIPTS/minecut.lua" "$OLD_SCRIPTS/minecut.py"
  say "minecut removed."
  exit 0
fi

NODE="$RESOLVE/Developer/Workflow Integrations/Examples/SamplePlugin/WorkflowIntegration.node"
[ -f "$NODE" ] || fail "DaVinci Resolve is missing or too old. Install DaVinci Resolve Studio 19 or newer, then run this installer again."

say "Installing minecut..."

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

# 2. Engine and panel: built from a source checkout, or downloaded.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
if [ -n "$SELF_DIR" ] && [ -f "$SELF_DIR/engine/Cargo.toml" ] && command -v cargo >/dev/null 2>&1; then
  say "Building the engine from source..."
  cargo build --quiet --release --locked --manifest-path "$SELF_DIR/engine/Cargo.toml" || fail "The engine did not build."
  cp "$SELF_DIR/engine/target/release/minecut" "$TMP/minecut"
  cp -R "$SELF_DIR/panel" "$TMP/panel"
else
  say "Downloading minecut..."
  curl -fsSL "https://github.com/$REPO/releases/latest/download/minecut-resolve-$TARGET.tar.gz" | tar -xz -C "$TMP" \
    || fail "Download failed. Check your internet connection and try again."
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
rm -rf "$TMP/panel/icons"
mkdir "$TMP/panel/icons"
while read -r NAME; do set -- "$@" "assets/minecraft/textures/block/$NAME.png"; done < "$TMP/panel/icons.txt"
unzip -qj "$TMP/client.jar" "$@" -d "$TMP/panel/icons"

rm -rf "$MINECUT_HOME/engine"
mkdir -p "$MINECUT_HOME/engine"
cp "$TMP/minecut" "$MINECUT_HOME/engine/minecut"
[ ! -f "$TMP/libonnxruntime.dylib" ] || cp "$TMP/libonnxruntime.dylib" "$MINECUT_HOME/engine/"
chmod +x "$MINECUT_HOME/engine/minecut"
# Downloads are not notarized; clear the quarantine flag so macOS lets Resolve run it.
xattr -d com.apple.quarantine "$MINECUT_HOME/engine/minecut" 2>/dev/null || true
"$MINECUT_HOME/engine/minecut" --version >/dev/null 2>&1 \
  || fail "The engine does not start on this computer. Open an issue at https://github.com/$REPO/issues"

printf '{\n  "ffmpeg": "%s",\n  "ffprobe": "%s"\n}\n' "$FFMPEG" "$FFPROBE" > "$MINECUT_HOME/tools.json"

# 3. Panel, with the connector module from this computer's own copy of Resolve
cp "$NODE" "$TMP/panel/"
as_needed mkdir -p "$(dirname "$PLUGIN")"
as_needed rm -rf "$PLUGIN"
as_needed cp -R "$TMP/panel" "$PLUGIN"
rm -f "$OLD_SCRIPTS/minecut.lua" "$OLD_SCRIPTS/minecut.py"

say ""
say "minecut is installed."
say ""
say "In DaVinci Resolve Studio:"
say "  1. Restart Resolve if it is open."
say "  2. Put your Minecraft recording on a timeline."
say "  3. Choose Workspace > Workflow Integrations > minecut."
