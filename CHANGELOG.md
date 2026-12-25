# Changelog

## [Unreleased]

## [0.1.0]

### Added

- DaVinci Resolve Studio Lua panel (`resolve/minecut.lua`) under Workspace > Scripts > Edit > minecut with Before, After (Frames or Seconds), Remove duplicates, Keep every, Threshold (default `0.75`) under More settings, Analyze, status readout, and Create timeline.
- Standalone ~1.8 MB Rust engine binary (`engine/`) with `analyze` and `eval` commands, adaptive loudness-driven block-break detection, peak grouping so each break produces one detection, and centre-of-frame visual change recorded per break.
- Non-destructive timeline builder that creates a new timeline named `minecut - Break - HHMMSS` with linked audio from the original media while leaving the original timeline untouched, with cut verification and source-clip markers for each detected break.
- Separate configuration files for installer `ffmpeg` paths (`~/.minecut/tools.json`), saved panel values (`~/.minecut/minecut-panel.json`), and user overrides (`~/.minecut/minecut.json`), plus diagnostic logging in `~/.minecut/work/build.log`.
- One-line install and uninstall commands for macOS (Apple Silicon and Intel), Linux (x86_64), and Windows (x86_64) using prebuilt release archives.
