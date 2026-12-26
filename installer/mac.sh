#!/bin/bash
set -euo pipefail
export PATH=/usr/bin:/bin:/usr/sbin:/sbin
support="${MINECUT_RESOLVE:-/Library/Application Support/Blackmagic Design/DaVinci Resolve}"
contents="/Applications/DaVinci Resolve/DaVinci Resolve.app/Contents"
plugins="$support/Workflow Integration Plugins"
plugin="$plugins/dev.micr.minecut"
node="$support/Developer/Workflow Integrations/Examples/SamplePlugin/WorkflowIntegration.node"
scripts="$HOME/Library/Application Support/Blackmagic Design/DaVinci Resolve/Fusion/Scripts"
root="$HOME/.minecut"
app="$HOME/Applications/minecut.app"
label=dev.micr.minecut.timeline
agent="$HOME/Library/LaunchAgents/$label.plist"
domain="gui/$(id -u)"
fail() { echo "error:$1"; exit 1; }
stop_agent() {
  [[ -f "$agent" ]] || return 0
  launchctl bootout "$domain/$label" 2>/dev/null || true
  rm -f "$agent"
}
panel() {
  if [[ -w "$plugins" || ( ! -d "$plugins" && -w "$support" ) ]]; then
    mkdir -p "$plugins"
    rm -rf "$plugin"
    if [[ -n ${1:-} ]]; then ditto "$1" "$plugin"; fi
  else
    osascript - "$plugin" "${1:-}" <<'APPLESCRIPT'
on run argv
    set dest to quoted form of item 1 of argv
    set cmd to "/bin/rm -rf " & dest
    if item 2 of argv is not "" then set cmd to cmd & " && /usr/bin/ditto " & quoted form of item 2 of argv & " " & dest
    do shell script cmd with administrator privileges
end run
APPLESCRIPT
  fi
}
check_closed() {
  if pgrep -x minecut >/dev/null || pgrep -x Resolve >/dev/null; then fail "Quit DaVinci Resolve and minecut, then try again."; fi
}
remove_scripts() {
  rm -f "$scripts/Utility/minecut.lua" "$scripts/Edit/minecut.lua" "$scripts/Edit/minecut.py"
}
check_closed
if [[ $1 == remove ]]; then
  if [[ -d "$plugin" ]]; then panel; fi
  stop_agent
  rm -rf "$app" "$root"
  remove_scripts
  exit 0
fi
[[ -x "$contents/MacOS/Resolve" ]] || fail "Install DaVinci Resolve in Applications first."
edition=desktop
if [[ -x "$contents/Applications/.hidden/Electron.app/Contents/MacOS/Electron" ]]; then
  edition=resolve
  [[ -f "$node" ]] || fail "Resolve Studio is missing its integration files. Reinstall Studio first."
fi
[[ $edition == "$1" ]] || fail "Resolve changed. Reopen this installer."
bundle=$(dirname "$0")
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
fetch() {
  curl -fsSL --proto '=https' --retry 2 --connect-timeout 20 --max-time 600 "$1" -o "$2" || fail "Download failed. Check your internet connection and try again."
  [[ "$(shasum -a 256 "$2" | cut -d' ' -f1)" == "$3" ]] || fail "The download could not be verified. Download the latest installer."
}
if [[ $(sysctl -n hw.optional.arm64) == 1 ]]; then
  target=aarch64-apple-darwin
  arch=arm64
  ffmpeg=8923876afa8db5585022d7860ec7e589af192f441c56793971276d450ed3bbfa
  ffprobe=d986a8ec7b030899fe66a8a288ed809a3543338705a3ce178cfb85869c5d80be
else
  target=x86_64-apple-darwin
  arch=x64
  ffmpeg=929b375c1182d956c51f7ac25e0b2b0411fb01f6f407aa15c9758efeb4242106
  ffprobe=d4da574d6e2e197bd259b47d69cf262df9e312af24ad960444f6d806d3d4c186
fi
echo "Preparing minecut…"
resources=.
if [[ $edition == desktop ]]; then
  ditto -x -k "$bundle/$target.zip" .
  codesign --verify --deep --strict minecut.app
  spctl --assess --type execute minecut.app
  resources=minecut.app/Contents/Resources/app
else
  ditto "$bundle/panel" panel
  cp "$node" panel/
fi
mkdir engine icons
cp "$bundle/../Helpers/minecut-$target" engine/minecut
if [[ $arch == x64 ]]; then
  cp "$bundle/../Helpers/libonnxruntime.dylib" engine/
  ditto "$bundle/onnxruntime" engine/onnxruntime
fi
engine/minecut --version >/dev/null
echo "Setting up video tools…"
for tool in ffmpeg ffprobe; do
  hash=$ffmpeg; if [[ $tool == ffprobe ]]; then hash=$ffprobe; fi
  fetch "https://github.com/eugeneware/ffmpeg-static/releases/download/b6.1.1/$tool-darwin-$arch.gz" "$tool.gz" "$hash"
  gzip -dc "$tool.gz" >"engine/$tool"
  chmod +x "engine/$tool"
  "engine/$tool" -version >/dev/null
done
plutil -create xml1 tools.json
for tool in ffmpeg ffprobe; do plutil -insert "$tool" -string "$root/engine/$tool" tools.json; done
plutil -convert json tools.json
echo "Getting block icons…"
fetch https://piston-data.mojang.com/v1/objects/a7e5a6024bfd3cd614625aa05629adf760020304/client.jar client.jar c17c450c6e72cc51297daa57ce38f800aa01cf022b743daa21a0512d326d894e
icons=()
while read -r name; do icons+=("assets/minecraft/textures/block/$name.png"); done < "$resources/panel/icons.txt"
unzip -qj client.jar "${icons[@]}" -d icons
check_closed
echo "Connecting to Resolve…"
mkdir -p "$root/link"
if [[ $edition == resolve ]]; then
  panel "$tmp/panel"
elif [[ -d "$plugin" ]]; then
  panel
fi
stop_agent
rm -rf "$root/engine" "$root/icons"
mv engine icons tools.json "$root/"
remove_scripts
rm -rf "$app"
if [[ $edition == desktop ]]; then
  mkdir -p "$HOME/Applications" "$scripts/Utility"
  cp "$resources/app/minecut.lua" "$scripts/Utility/"
  mv minecut.app "$app"
  if [[ $2 == auto ]]; then
    mkdir -p "$(dirname "$agent")"
    plutil -create xml1 "$agent"
    plutil -insert Label -string "$label" "$agent"
    plutil -insert WatchPaths -array "$agent"
    plutil -insert WatchPaths.0 -string "$root/link" "$agent"
    plutil -insert ThrottleInterval -integer 1 "$agent"
    plutil -insert ProgramArguments -array "$agent"
    cp "$bundle/../Helpers/minecut link" "$root/engine/minecut link"
    plutil -insert ProgramArguments.0 -string "$root/engine/minecut link" "$agent"
    launchctl bootstrap "$domain" "$agent" || fail "macOS could not enable automatic opening. Retry with automatic opening turned off."
  fi
fi
