<div align="center">

<a href="https://github.com/Microck/minecut-resolve"><img src="assets/logo.svg" width="96" alt="minecut logo"></a>

<h1>minecut for DaVinci Resolve</h1>

<p>minecut finds block-break moments in Minecraft recordings and builds a new timeline around them in DaVinci Resolve Studio.</p>

<a href="https://github.com/Microck/minecut-resolve/actions/workflows/ci.yml"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/ci/Microck/minecut-resolve.svg?workflow=ci.yml&amp;branch=main&amp;variant=secondary&amp;size=xs&amp;logo=false&amp;mode=dark"><img src="https://shieldcn.dev/github/ci/Microck/minecut-resolve.svg?workflow=ci.yml&amp;branch=main&amp;variant=secondary&amp;size=xs&amp;logo=false&amp;mode=light" alt="CI"></picture></a> <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/license/Microck/minecut-resolve.svg?variant=secondary&amp;size=xs&amp;logo=false&amp;mode=dark"><img src="https://shieldcn.dev/github/license/Microck/minecut-resolve.svg?variant=secondary&amp;size=xs&amp;logo=false&amp;mode=light" alt="license"></picture></a>

</div>

[Watch the demo of minecut analyzing a Minecraft clip and creating a new timeline in DaVinci Resolve Studio](assets/demo.mp4)

## Install

minecut requires DaVinci Resolve Studio. The free version of Resolve blocks script windows and external scripting, so minecut cannot run there. minecut is tested end to end on DaVinci Resolve Studio 21.0.0 on macOS (Apple Silicon), including the menu entry, panel, Analyze, Create timeline, and frame-exact cut verification. The Windows and Linux installers are written, but they have not been tested on real machines yet.

On macOS or Linux, open Terminal, paste this command, and press Return:

```sh
curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash
```

On Windows, open PowerShell, paste this command, and press Enter:

```powershell
irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
```

The installer checks `ffmpeg` and installs it with Homebrew on macOS or `winget` on Windows if missing (on Linux, install `ffmpeg` with your package manager first). It downloads a prebuilt release archive for macOS (Apple Silicon or Intel), Linux x86_64, or Windows x86_64. The engine, a single small binary, goes into `~/.minecut/engine/minecut` (Windows: `%USERPROFILE%\.minecut\engine\minecut.exe`), and `minecut.lua` goes into Resolve's `Scripts/Edit` folder. The script runs on Resolve's built-in Lua, so nothing else is needed. When the installer prints `minecut is installed.`, restart Resolve so the menu item appears.

If you run into trouble, see the [step-by-step install guide](docs/install.md).

## Use

1. Open your project on the **Edit** page.
2. Put your Minecraft recording on a timeline as the only clip on track **V1**.
3. Choose **Workspace > Scripts > Edit > minecut**.
4. Choose **Analyze**. The status line shows a summary such as `23 breaks, 2 duplicates removed`, and **Create timeline** becomes enabled.
5. Choose **Create timeline**.

minecut creates a new timeline named `minecut - Break - HHMMSS` with a short clip and linked audio around each break. Your original timeline stays untouched. minecut also adds a marker on the source clip for each detected break so you can review detections before you edit.

## Settings

| Setting | Default | Description |
|---|---|---|
| **Before** | `0.20 s` | Footage to keep before each break, in frames or seconds. |
| **After** | `0.50 s` | Footage to keep after each break, in frames or seconds. |
| **Remove duplicates** | On | Keeps one clip when two break ranges overlap. |
| **Keep every** | `1` | Keeps every Nth break, such as every second break when set to `2`. |
| **Threshold** | `0.75` | Located under **More settings**. Higher values find fewer breaks; lower values find more. |

For short flash cuts, switch the unit next to **Before** and **After** from **Seconds** to **Frames**, such as `3` before and `6` after.

## How it works

Breaking a block makes a sharp, loud sound. minecut measures audio loudness against the clip's own loudness so the threshold adapts to quiet and loud recordings. It groups nearby peaks so one break produces one detection. minecut also records centre-of-frame visual change for each break, while audio loudness drives the detection decision.

On one 29 s hand-labelled test clip, minecut found 23 of 23 breaks with 0 false detections. That is a single-clip result. Voice chat or music on the same track as the game audio can add false detections, and you can raise **Threshold** under **More settings** when a clip needs tuning. Your recording must use a constant frame rate, which OBS and most screen recorders use by default. Read [how minecut works](docs/how-it-works.md) for more detail, including CLI usage.

## Uninstall

On macOS or Linux, run this command in Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash -s -- --uninstall
```

On Windows, run this command in PowerShell:

```powershell
$env:MINECUT_UNINSTALL=1; irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
```

## Credits

The demo video uses footage from [Minecraft Beta 1.7.3 Let's Play: STRIP MINING Ep. 5](https://www.youtube.com/watch?v=kL9NUMOu5bc) by RLPC, licensed under Creative Commons Attribution.

This project is inspired by [Minecut](https://github.com/Student-FastDev/Minecut) by Dawid Kot, a Premiere Pro extension. minecut for DaVinci Resolve is written from scratch and shares no code or model with the original.

## License

[MIT](LICENSE)
