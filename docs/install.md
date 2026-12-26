# Install minecut

## Before you start

Install Resolve in its standard location. The installer checks for the panel host that ships with Studio. If it finds one, it installs the panel. Otherwise, it installs the desktop app and a Lua script in Resolve’s Utility menu folder.

The full workflow has been tested on Apple Silicon with free Resolve 21.2.2 and Studio 21, and the panel on Windows 10 with Studio 20. On Windows 11 on Arm, the installer detected free Resolve 21.2 and the desktop app exported a cut from a timeline file. Resolve could not start on the virtual GPU, so the round trip in free Resolve on Windows remains unverified. The Intel Mac app still needs end-to-end testing on Intel hardware. Linux is unsupported.

Both editions use the same local engine, ffmpeg and ffprobe. On macOS, install [Homebrew](https://brew.sh) if you do not already have ffmpeg. On Windows, the installer uses winget if needed.

## Install on macOS

1. Quit DaVinci Resolve if it is open.
2. Open **Terminal**. Press **Cmd+Space**, type `Terminal`, and press **Return**.
3. Paste this command and press **Return**:

   ```sh
   curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash
   ```

4. Wait for the installer to finish. If Studio’s plugin directory requires administrator access, macOS may ask for your password.

## Install on Windows

Tested end to end on DaVinci Resolve Studio 20.0.0 on Windows 10.

1. Quit DaVinci Resolve if it is open.
2. Open **PowerShell**. Press the **Windows** key, type `PowerShell`, and press **Enter**. If Windows blocks writing to Resolve's plugin folder, open PowerShell as administrator instead.
3. Paste this command and press **Enter**:

   ```powershell
   irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
   ```

4. If winget is unavailable, install [ffmpeg](https://www.gyan.dev/ffmpeg/builds/), add it to PATH and run the command again.

## Open minecut

Restart Resolve and put your recording on a timeline on the Edit page.

- **Free Resolve**. Open minecut from `~/Applications` on Mac or Start on Windows. In Resolve, choose **Workspace > Scripts > minecut**. Select blocks in the app and click **Create timeline** to send the cut back.
- **Studio**. Choose **Workspace > Workflow Integrations > minecut**.
- **Without the script**. Choose **Open file…** in the app and analyze the recording. Click **Create timeline**, save the OTIO file, then choose **File > Import > Timeline** in Resolve.

Run the same installer to upgrade. Quit both programs first.

## Files and logs

| File | macOS | Windows | Purpose |
|---|---|---|---|
| Engine binary | `~/.minecut/engine/minecut` | `%USERPROFILE%\.minecut\engine\minecut.exe` | Offline vision engine (about 41 MB). |
| Desktop app | `~/Applications/minecut.app` | `%USERPROFILE%\.minecut\desktop\minecut.exe` | Free edition. |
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

Restart Resolve Studio. In free Resolve, use **Workspace > Scripts > minecut** instead.

### The installer cannot find Resolve

Install Resolve under `/Applications/DaVinci Resolve` on macOS or `%ProgramFiles%\Blackmagic Design\DaVinci Resolve` on Windows and run the installer again.

### Windows blocks writing to the plugin folder

Close PowerShell, open a new PowerShell window as administrator, and run the install command again.

### Windows says the engine does not start

If Windows reports a missing `MSVCP140` or `VCRUNTIME140` DLL, install or repair the [Microsoft Visual C++ Redistributable for x64](https://aka.ms/vs/17/release/vc_redist.x64.exe), then run the minecut installer again. The Windows engine uses the x64 runtime even on Windows on Arm.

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
