# Install minecut

## Before you start

- **DaVinci Resolve Studio is required.** The free version of Resolve blocks script windows and external scripting, so minecut cannot run there. To check your edition, open Resolve and choose **DaVinci Resolve > About DaVinci Resolve**. The window must say "Studio".
- **Platform testing status.** minecut is tested end to end on DaVinci Resolve Studio 21.0.0 on macOS (Apple Silicon), including the menu entry, panel, Analyze, Create timeline, and frame-exact cut verification. The Windows and Linux installers are written, but they have not been tested on real Windows or Linux machines yet. If an install step fails on Windows or Linux, report the terminal output in an issue.
- **Supported platforms and requirements.** Prebuilt release archives are provided for macOS (Apple Silicon and Intel), Linux (x86_64), and Windows (x86_64). Each archive contains a single ~1.8 MB Rust engine binary and `minecut.lua`, which runs on Resolve's built-in Lua. The only external tool required is `ffmpeg` (with `ffprobe`).
- **Homebrew on macOS.** If `ffmpeg` is not installed yet, the macOS installer installs `ffmpeg` with [Homebrew](https://brew.sh).

## Install on macOS

1. Quit DaVinci Resolve if it is open.
2. Open **Terminal**. Press **Cmd+Space**, type `Terminal`, and press **Return**.
3. Paste this command and press **Return**:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash
   ```

4. Watch the terminal output while the installer checks `ffmpeg`, downloads the release archive for your Mac (Apple Silicon or Intel), installs the engine binary to `~/.minecut/engine/minecut`, writes `ffmpeg` paths to `~/.minecut/tools.json`, and copies `minecut.lua` into Resolve's `Scripts/Edit` folder. The first run can take a few minutes if Homebrew downloads `ffmpeg`.
5. Wait until the terminal prints `minecut is installed.` followed by usage steps for Resolve.
6. Open DaVinci Resolve Studio (or restart it if it was still open) and open your project on the **Edit** page.
7. Choose **Workspace > Scripts > Edit > minecut**. The minecut panel opens with **Before**, **After**, **Frames** and **Seconds**, **Remove duplicates**, **Keep every**, **More settings** (**Threshold**), **Analyze**, and **Create timeline**.

## Install on Windows (untested)

The Windows installer targets Windows x86_64 and has not been tested on a real Windows machine yet.

1. Quit DaVinci Resolve if it is open.
2. Open **PowerShell**. Press the **Windows** key, type `PowerShell`, and press **Enter**.
3. Paste this command and press **Enter**:

   ```powershell
   irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
   ```

4. If Windows asks to let `winget` install `ffmpeg`, confirm the prompt. If `winget` is not available, install `ffmpeg` from [gyan.dev](https://www.gyan.dev/ffmpeg/builds/), add it to `PATH`, and run the command again. The installer downloads the Windows archive, puts `minecut.exe` in `%USERPROFILE%\.minecut\engine\minecut.exe`, writes `%USERPROFILE%\.minecut\tools.json`, and copies `minecut.lua` into Resolve's `Scripts\Edit` folder.
5. Wait until PowerShell prints `minecut is installed.` in green.
6. Open DaVinci Resolve Studio (or restart it if it was still open) and open your project on the **Edit** page.
7. Choose **Workspace > Scripts > Edit > minecut**. The minecut panel opens.

## Install on Linux (untested)

Linux uses the same shell installer as macOS and targets Linux x86_64. It has not been tested on a real Linux machine yet.

1. Quit DaVinci Resolve if it is open.
2. Install `ffmpeg` with your package manager if it is not installed yet, for example `sudo apt install ffmpeg`.
3. Open a terminal, paste this command, and press **Enter**:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash
   ```

4. Wait until the terminal prints `minecut is installed.`.
5. Open DaVinci Resolve Studio (or restart it if it was still open) and open your project on the **Edit** page.
6. Choose **Workspace > Scripts > Edit > minecut**. The minecut panel opens.

## Settings files and logs

On Windows, replace `~/.minecut` with `%USERPROFILE%\.minecut`.

| File | Purpose |
|---|---|
| `~/.minecut/engine/minecut` | Engine binary (`minecut.exe` on Windows). |
| `~/.minecut/tools.json` | Absolute `ffmpeg` and `ffprobe` paths written by the installer. |
| `~/.minecut/minecut.json` | Your own configuration overrides. The installer never touches this file. |
| `~/.minecut/minecut-panel.json` | Last panel values saved automatically when you run **Analyze**. |
| `~/.minecut/work/build.log` | Diagnostic log for analysis and timeline builds. |

## Update

Run the same install command for your operating system again. The installer updates the engine binary, `tools.json`, and `minecut.lua` while keeping your saved settings in `~/.minecut/minecut.json` and `~/.minecut/minecut-panel.json` (on Windows, inside `%USERPROFILE%\.minecut`).

## Uninstall

On macOS or Linux, run this command in a terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash -s -- --uninstall
```

On Windows, run this command in PowerShell:

```powershell
$env:MINECUT_UNINSTALL=1; irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
```

When removal finishes, the terminal prints `minecut removed.`.

## Troubleshooting

### `minecut` is missing from Workspace > Scripts > Edit

Quit DaVinci Resolve completely and open it again. Resolve only reads its `Scripts/Edit` folder when it starts.

### You choose `minecut` and no window opens

Open **Workspace > Console** to see the message from Resolve, then confirm you are running DaVinci Resolve Studio rather than the free version.

### The panel says `ffmpeg not found` or `ffprobe not found`

Run the installer again so it writes the full tool paths to `~/.minecut/tools.json`. If you installed `ffmpeg` in a custom folder, edit `~/.minecut/minecut.json` (Windows: `%USERPROFILE%\.minecut\minecut.json`) and set the `"ffmpeg"` and `"ffprobe"` keys to their full executable paths.

### The panel says `Variable frame rate detected`

Your recording changes frame rate during playback. Re-export the clip at a constant frame rate before choosing **Analyze**. For future OBS recordings, open **Settings > Video** and pick a constant rate under **Common FPS Values**.

### The panel says `No clip found`

Switch to the **Edit** page and put your recording as the only clip on track **V1**. You can also place the playhead over the clip on **V1** or select the clip in the **Media Pool**, then choose **Analyze** again.

### minecut misses breaks or finds breaks that are not there

Open **More settings** in the panel and adjust **Threshold** (default `0.75`). Higher values find fewer breaks; lower values find more. Voice chat or music recorded on the same track as the game sound can add false detections. Recording game audio on its own track gives cleaner results.

### Any other error

Open `~/.minecut/work/build.log` (Windows: `%USERPROFILE%\.minecut\work\build.log`) and paste the last lines into a [new issue](https://github.com/Microck/minecut-resolve/issues).
