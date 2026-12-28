# Install minecut

[**download for mac**](https://github.com/Microck/minecut-resolve/releases/download/v0.4.0/minecut-v0.4.0-mac.zip) · [**download for windows**](https://github.com/Microck/minecut-resolve/releases/download/v0.4.0/minecut-v0.4.0-setup.exe)

1. Quit Resolve and minecut.
2. On Mac, unzip the download and open **Install minecut**. On Windows, open **minecut-v0.4.0-setup.exe**.
3. Click **Install**. When minecut is ready, click **Done** and reopen Resolve.

The installer detects Free or Studio. It needs internet access to get video tools and block icons. The Mac app is signed and notarized. Windows may show an unknown publisher warning because the Windows installer is unsigned.

Install DaVinci Resolve in its standard location first. The Mac installer requires macOS 13 or later and supports Apple Silicon and Intel. Windows uses the x64 build. Linux is unsupported.

Setup downloads FFmpeg and ffprobe for minecut only, plus the block icons from Mojang. On Intel Macs it also gets ONNX Runtime. On Windows, follow the Microsoft Visual C++ installer if it appears. Studio may need permission to write to the system plugin folder.

## Open minecut

Open a timeline on the Edit page.

- **Free**. Choose **Workspace > Scripts > minecut**. A separate window opens with the longest clip on your first video track.
- **Studio**. Choose **Workspace > Workflow Integrations > minecut**. The panel looks under the playhead first.

Click **Analyze**, check the blocks and click **Create timeline**. Resolve adds a new timeline and leaves the original alone.

Free uses an optional login item called **minecut link**. It watches the local minecut link folder for timeline exports. To disable it, rerun setup, clear **Open minecut automatically from Scripts** and click **Install**. If you disable it, open minecut from your home Applications folder or Windows Start before choosing the Scripts menu item.

If the menu script is unavailable, choose **Open file…** in the app and analyze your recording. Click **Create timeline**, save the OTIO file, then choose **File > Import > Timeline** in Resolve.

To upgrade, run the latest installer. Free Resolve on Windows and native Intel Mac hardware still need end-to-end testing.

## Files and logs

| File | macOS | Windows | Purpose |
|---|---|---|---|
| Engine binary | `~/.minecut/engine/minecut` | `%USERPROFILE%\.minecut\engine\minecut.exe` | Offline vision engine (about 41 MB). |
| Desktop app | `~/Applications/minecut.app` | `%USERPROFILE%\.minecut\desktop\minecut.exe` | Free edition. |
| Panel plugin | `/Library/Application Support/Blackmagic Design/DaVinci Resolve/Workflow Integration Plugins/dev.micr.minecut` | `%PROGRAMDATA%\Blackmagic Design\DaVinci Resolve\Support\Workflow Integration Plugins\dev.micr.minecut` | Resolve Workflow Integration panel. |
| Tool paths | `~/.minecut/tools.json` | `%USERPROFILE%\.minecut\tools.json` | Absolute `ffmpeg` and `ffprobe` paths written by the installer. |
| Analysis cache | `~/.minecut/work/panel/` | `%USERPROFILE%\.minecut\work\panel\` | Cached detection results so re-analyzing the same clip is instant. |
| Diagnostic log | `~/.minecut/work/panel.log` | `%USERPROFILE%\.minecut\work\panel.log` | Local log of panel actions, file paths, and engine errors. |

Your panel settings (**Break**/**Place**/**Both**, **Before**, **After**, **Seconds**/**Frames**, **Remove overlaps**, **Keep every**, and **Sensitivity**) are saved automatically inside the panel.

## Uninstall

Quit Resolve and minecut, open the installer again and choose **Uninstall**. This removes the panel or app, the automatic launcher and local analysis cache. Your projects and recordings stay in place.

## Troubleshooting

### `minecut` is missing from Workspace > Workflow Integrations

Restart Resolve Studio. In free Resolve, use **Workspace > Scripts > minecut** instead.

### The installer cannot find Resolve

Install Resolve under `/Applications/DaVinci Resolve` on macOS or `%ProgramFiles%\Blackmagic Design\DaVinci Resolve` on Windows and run the installer again.

### Windows blocks writing to the plugin folder

Close Resolve. Right-click the downloaded installer and choose **Run as administrator** from the same account.

### Windows says the engine does not start

If Windows reports a missing `MSVCP140` or `VCRUNTIME140` DLL, install or repair the [Microsoft Visual C++ Redistributable for x64](https://aka.ms/vs/17/release/vc_redist.x64.exe), then run the minecut installer again. The Windows engine uses the x64 runtime even on Windows on Arm.

### The panel says `ffmpeg is missing` or `ffprobe is missing`

Check your internet connection and rerun setup to reinstall both video tools.

### The panel says `No clip found`

Put your recording on a timeline and click **Use timeline clip**, select a clip in the Media Pool and click **Use timeline clip**, or click **Open file…** to pick a video file directly from your computer.

### minecut misses blocks or finds too many

Move the **Sensitivity** slider under **Detection**. Higher values include more candidates; lower values keep only the surest ones. Changes update the stacks and picture strip right away without analyzing again.

### A block has the wrong name

Shaders, texture packs, and mods can fool block naming. Check the pictures under **Breaks** (or **Placements**, or **Breaks and placements**) and click any single picture to add or skip it.

### Any other error

Open `~/.minecut/work/panel.log` (Windows: `%USERPROFILE%\.minecut\work\panel.log`) and share a short, redacted excerpt of the relevant error lines in a [new issue](https://github.com/Microck/minecut-resolve/issues). Remove local usernames, recording paths, and unrelated log history rather than posting private paths or the full log.
