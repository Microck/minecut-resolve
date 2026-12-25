#!/usr/bin/env bash
# minecut installer for macOS and Linux.
#
#   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash -s -- --uninstall
#
# What it does, in order: finds ffmpeg (installs it with Homebrew if needed),
# puts the minecut engine binary in ~/.minecut/engine, copies minecut.lua into
# Resolve's Scripts/Edit folder, and writes ~/.minecut/tools.json with the
# absolute ffmpeg paths, because Resolve started from the Dock does not see
# your shell PATH.
set -euo pipefail

REPO="Microck/minecut-resolve"
MINECUT_HOME="${MINECUT_HOME:-$HOME/.minecut}"

say() { printf '%s\n' "$*"; }
fail() { printf '\nminecut: %s\n' "$*" >&2; exit 1; }

case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) TARGET=aarch64-apple-darwin ;;
  Darwin-x86_64) TARGET=x86_64-apple-darwin ;;
  Linux-x86_64) TARGET=x86_64-unknown-linux-gnu ;;
  *) fail "This computer ($(uname -s) $(uname -m)) is not supported yet. Open an issue at https://github.com/$REPO/issues" ;;
esac
case "$TARGET" in
  *darwin) SCRIPTS_DIR="$HOME/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts/Edit" ;;
  *) SCRIPTS_DIR="$HOME/.local/share/DaVinciResolve/Fusion/Scripts/Edit" ;;
esac

if [ "${1:-}" = "--uninstall" ]; then
  rm -f "$SCRIPTS_DIR/minecut.lua" "$SCRIPTS_DIR/minecut.py"
  rm -rf "$MINECUT_HOME"
  say "minecut removed."
  exit 0
fi

say "Installing minecut..."

# 1. ffmpeg and ffprobe
find_tool() {
  local name="$1" dir
  if command -v "$name" >/dev/null 2>&1; then command -v "$name"; return 0; fi
  for dir in /opt/homebrew/bin /usr/local/bin /usr/bin; do
    if [ -x "$dir/$name" ]; then printf '%s\n' "$dir/$name"; return 0; fi
  done
  return 1
}
if ! find_tool ffmpeg >/dev/null || ! find_tool ffprobe >/dev/null; then
  BREW="$(command -v brew || true)"
  [ -z "$BREW" ] && [ -x /opt/homebrew/bin/brew ] && BREW=/opt/homebrew/bin/brew
  [ -z "$BREW" ] && [ -x /usr/local/bin/brew ] && BREW=/usr/local/bin/brew
  if [ -n "$BREW" ]; then
    say "Installing ffmpeg with Homebrew (a few minutes the first time)..."
    "$BREW" install ffmpeg
  elif [ "$(uname -s)" = "Darwin" ]; then
    fail "ffmpeg is missing. Install Homebrew from https://brew.sh, then run this installer again."
  else
    fail "ffmpeg is missing. Install it with your package manager (for example: sudo apt install ffmpeg), then run this installer again."
  fi
fi
FFMPEG="$(find_tool ffmpeg)" || fail "ffmpeg still not found after installing it."
FFPROBE="$(find_tool ffprobe)" || fail "ffprobe still not found after installing ffmpeg."

# 2. Engine binary and Resolve script. From a source checkout with cargo,
# build them; otherwise download the release for this computer.
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
if [ -n "$SELF_DIR" ] && [ -f "$SELF_DIR/engine/Cargo.toml" ] && command -v cargo >/dev/null 2>&1; then
  say "Building the engine from source..."
  cargo build --quiet --release --locked --manifest-path "$SELF_DIR/engine/Cargo.toml" \
    || fail "The engine did not build. Run: cargo build --release --manifest-path engine/Cargo.toml"
  cp "$SELF_DIR/engine/target/release/minecut" "$TMP/minecut"
  cp "$SELF_DIR/resolve/minecut.lua" "$TMP/minecut.lua"
else
  say "Downloading minecut..."
  curl -fsSL "https://github.com/$REPO/releases/latest/download/minecut-resolve-$TARGET.tar.gz" | tar -xz -C "$TMP" \
    || fail "Download failed. Check your internet connection and try again."
fi

mkdir -p "$MINECUT_HOME/engine"
cp "$TMP/minecut" "$MINECUT_HOME/engine/minecut"
chmod +x "$MINECUT_HOME/engine/minecut"
# Downloaded binaries are not notarized; clear the quarantine flag so macOS
# lets Resolve run the engine.
command -v xattr >/dev/null 2>&1 && xattr -d com.apple.quarantine "$MINECUT_HOME/engine/minecut" 2>/dev/null || true
"$MINECUT_HOME/engine/minecut" --help >/dev/null 2>&1 \
  || fail "The engine does not start on this computer. Open an issue at https://github.com/$REPO/issues"

# 3. Tool paths. tools.json belongs to the installer; your own settings go in
# minecut.json, which is never touched.
printf '{\n  "ffmpeg": "%s",\n  "ffprobe": "%s"\n}\n' "$FFMPEG" "$FFPROBE" > "$MINECUT_HOME/tools.json"

# 4. Resolve script
mkdir -p "$SCRIPTS_DIR"
cp "$TMP/minecut.lua" "$SCRIPTS_DIR/minecut.lua"
rm -f "$SCRIPTS_DIR/minecut.py"

say ""
say "minecut is installed."
say ""
say "In DaVinci Resolve:"
say "  1. Restart Resolve if it is open."
say "  2. Put your Minecraft clip on a timeline (Edit page)."
say "  3. Choose Workspace > Scripts > Edit > minecut, then Analyze, then Create timeline."
