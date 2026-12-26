# Changelog

## [Unreleased]

## [0.4.0]

- Install, update and remove minecut from a Mac or Windows setup window. The installer detects your edition and handles video tools automatically.
- Open minecut directly from Workspace > Scripts in Free with the optional login item.
- Centered the original diamond pickaxe in the app, panel and installer icons.

## [0.3.1]

- New users start in Frames mode with 1 frame before each break and 5 frames starting at the break. This gives about ten cuts per second at 60 fps. Saved settings stay the same.

## [0.3.0]

- Added a desktop app for free Resolve with clip playback and OTIO export.
- The installer now selects the desktop app or Studio panel automatically.
- Improved iron and gold grouping and reduced differences between Windows and Mac cuts.
- Used the original Minecraft diamond pickaxe for the app, panel and README.

## [0.2.1]

### Fixed

- The panel could not connect to Resolve 20 (`InitializePromise is not a function`).

## [0.2.0]

### Added

- DaVinci Resolve Studio Workflow Integration panel (`panel/`) under **Workspace > Workflow Integrations > minecut** for Resolve Studio 19 or newer.
- Built-in CPU vision model (`engine/model.onnx`) trained on OpenAI's public VPT contractor recordings (MIT license, Minecraft 1.16.5) plus rendered scenes drawn with current block textures. Detects broken and placed blocks from the picture alone, offline, without using audio.
- Block stacks for 28 block names, including every ore, copper ore, and ancient debris, with **Ores only**, **Add all**, and **Skip all** controls.
- Block icons drawn like the game's inventory. The installer downloads the textures from Mojang; they are not part of this repository.
- Picture strip under **Breaks**, **Placements**, or **Breaks and placements** to add or skip single moments and jump Resolve's playhead to them.
- **Break**, **Place**, and **Both** modes, a live **Sensitivity** slider with a reference waveform under **Detection**, live clip count and length readouts, and **Use timeline clip** and **Open file…** clip selection.
- Support for variable frame rate video and long recordings with flat memory use, plus cached analysis results in `~/.minecut/work/panel/`.

### Changed

- Replaced the v0.1.0 loudness detector, which reported breaks that were not there on most footage, with the offline vision model inside the ~41 MB engine binary (about 3.5 seconds for 60 seconds of 60 fps video on an M-series Mac).
- Renamed **Remove duplicates** to **Remove overlaps** and new timelines to `minecut - HHMMSS`.
- Moved diagnostic logs to `~/.minecut/work/panel.log` and saved panel settings inside the panel.
- Updated `install.sh` and `install.ps1` to install the Workflow Integration panel, check for DaVinci Resolve Studio 19 or newer, and remove the old v0.1.0 script when upgrading.

### Removed

- Old Lua script window (`resolve/minecut.lua`), audio loudness detector, source-clip markers, `minecut eval` CLI command, and `~/.minecut/minecut.json` / `~/.minecut/minecut-panel.json` config files.
- Linux release build (Resolve has no panels on Linux).

## [0.1.0]

### Added

- DaVinci Resolve Studio Lua panel (`resolve/minecut.lua`) under Workspace > Scripts > Edit > minecut with Before, After (Frames or Seconds), Remove duplicates, Keep every, Threshold (default `0.75`) under More settings, Analyze, status readout, and Create timeline.
- Standalone ~1.8 MB Rust engine binary (`engine/`) with `analyze` and `eval` commands, adaptive loudness-driven block-break detection, peak grouping so each break produces one detection, and centre-of-frame visual change recorded per break.
- Non-destructive timeline builder that creates a new timeline named `minecut - Break - HHMMSS` with linked audio from the original media while leaving the original timeline untouched, with cut verification and source-clip markers for each detected break.
- Separate configuration files for installer `ffmpeg` paths (`~/.minecut/tools.json`), saved panel values (`~/.minecut/minecut-panel.json`), and user overrides (`~/.minecut/minecut.json`), plus diagnostic logging in `~/.minecut/work/build.log`.
- One-line install and uninstall commands for macOS (Apple Silicon and Intel), Linux (x86_64), and Windows (x86_64) using prebuilt release archives.
