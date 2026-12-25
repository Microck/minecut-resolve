# Install minecut

## Before you start

- **DaVinci Resolve Studio 19 or newer is required.** The free version of Resolve has no Workflow Integration panels, so minecut cannot run there. To check your edition, open Resolve and choose **DaVinci Resolve > About DaVinci Resolve**. The window must say "Studio" and version 19 or newer.
- **Platform support and testing status.**
  - **macOS (Apple Silicon, macOS 13.4 or newer).** Tested end to end on DaVinci Resolve Studio 21.0.0.
  - **macOS (Intel).** Tested only through Rosetta on Apple Silicon.
  - **Windows (x86_64).** The installer and the engine are tested on Windows 10. The panel has not been opened inside Resolve yet. If an install or panel step fails on Windows, open an issue with the error text.
  - **Linux.** Not supported, because Resolve has no panels on Linux.
- **What the installer adds.** The ~41 MB engine binary (with the offline vision model built in), the Resolve Workflow Integration panel, and `ffmpeg` (with `ffprobe`) if it is not installed yet.

## Install on macOS

1. Quit DaVinci Resolve if it is open.
2. Open **Terminal**. Press **Cmd+Space**, type `Terminal`, and press **Return**.
3. Paste this command and press **Return**:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash
   ```

4. Watch the terminal output while the installer checks `ffmpeg` (installing it with [Homebrew](https://brew.sh) if missing, which can take a few minutes the first time), downloads the release archive for your Mac and the block icons (from Mojang), puts the engine binary in `~/.minecut/engine/minecut`, writes `ffmpeg` paths to `~/.minecut/tools.json`, copies `WorkflowIntegration.node` from your Resolve install, installs the panel into Resolve's `Workflow Integration Plugins` folder, and removes any old v0.1.0 script. If Resolve's plugin folder is not writable by your user, the installer asks for your Mac password once.
5. Wait until the terminal prints `minecut is installed.`.
6. Open DaVinci Resolve Studio and open your project.
7. Choose **Workspace > Workflow Integrations > minecut**.

## Install on Windows

The installer and the engine are tested on Windows 10, but the panel has not been opened inside Resolve yet.

1. Quit DaVinci Resolve if it is open.
2. Open **PowerShell**. Press the **Windows** key, type `PowerShell`, and press **Enter**. If Windows blocks writing to Resolve's plugin folder, open PowerShell as administrator instead.
3. Paste this command and press **Enter**:

   ```powershell
   irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
   ```

4. If Windows asks to let `winget` install `ffmpeg`, confirm the prompt. If `winget` is not available, install `ffmpeg` from [gyan.dev](https://www.gyan.dev/ffmpeg/builds/), add it to `PATH`, and run the command again. The installer downloads the Windows archive, puts `minecut.exe` in `%USERPROFILE%\.minecut\engine\minecut.exe`, writes `%USERPROFILE%\.minecut\tools.json`, copies `WorkflowIntegration.node` from your Resolve install, installs the panel into Resolve's `Workflow Integration Plugins` folder, and removes any old v0.1.0 script.
5. Wait until PowerShell prints `minecut is installed.` in green.
6. Open DaVinci Resolve Studio and open your project.
7. Choose **Workspace > Workflow Integrations > minecut**.

## Upgrade from v0.1.0

Run the same install command for your operating system. The installer updates the engine, installs the new Workflow Integration panel, and removes the old `minecut.lua` script automatically.

Restart Resolve after upgrading, then open minecut from **Workspace > Workflow Integrations > minecut**.

## Files and logs

| File | macOS | Windows | Purpose |
|---|---|---|---|
| Engine binary | `~/.minecut/engine/minecut` | `%USERPROFILE%\.minecut\engine\minecut.exe` | Offline vision engine (about 41 MB). |
| Panel plugin | `/Library/Application Support/Blackmagic Design/DaVinci Resolve/Workflow Integration Plugins/dev.micr.minecut` | `%PROGRAMDATA%\Blackmagic Design\DaVinci Resolve\Support\Workflow Integration Plugins\dev.micr.minecut` | Resolve Workflow Integration panel. |
| Tool paths | `~/.minecut/tools.json` | `%USERPROFILE%\.minecut\tools.json` | Absolute `ffmpeg` and `ffprobe` paths written by the installer. |
| Analysis cache | `~/.minecut/work/panel/` | `%USERPROFILE%\.minecut\work\panel\` | Cached detection results so re-analyzing the same clip is instant. |
| Diagnostic log | `~/.minecut/work/panel.log` | `%USERPROFILE%\.minecut\work\panel.log` | Log of panel actions and engine errors. |

Your panel settings (**Break**/**Place**/**Both**, **Before**, **After**, **Seconds**/**Frames**, **Remove overlaps**, **Keep every**, and **Sensitivity**) are saved automatically inside the panel.

## Uninstall

On macOS, run this command in Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash -s -- --uninstall
```

On Windows, run this command in PowerShell:

```powershell
$env:MINECUT_UNINSTALL=1; irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
```

When removal finishes, the terminal prints `minecut removed.`.

## Troubleshooting

### `minecut` is missing from Workspace > Workflow Integrations

Quit DaVinci Resolve completely and open it again. Resolve loads Workflow Integration panels only when it starts. Also confirm you are running DaVinci Resolve Studio 19 or newer rather than the free version.

### The installer says `DaVinci Resolve is missing or too old`

Install DaVinci Resolve Studio 19 or newer in its standard location, then run the installer again.

### Windows blocks writing to the plugin folder

Close PowerShell, open a new PowerShell window as administrator, and run the install command again.

### The panel says `ffmpeg is missing` or `ffprobe is missing`

Run the installer again so it writes the full paths to `tools.json`. On Windows, if `ffmpeg` was just installed by `winget`, open a new PowerShell window and run the installer again.

### The panel says `No clip found`

Put your recording on a timeline and click **Use timeline clip**, select a clip in the Media Pool and click **Use timeline clip**, or click **Open file…** to pick a video file directly from your computer.

### minecut misses blocks or finds too many

Move the **Sensitivity** slider under **Detection**. Higher values include more candidates; lower values keep only the surest ones. Changes update the stacks and picture strip right away without analyzing again.

### A block has the wrong name

Shaders, texture packs, and mods can fool block naming. Check the pictures under **Breaks** (or **Placements**, or **Breaks and placements**) and click any single picture to add or skip it.

### Any other error

Open `~/.minecut/work/panel.log` (Windows: `%USERPROFILE%\.minecut\work\panel.log`) and paste the last lines into a [new issue](https://github.com/Microck/minecut-resolve/issues).
