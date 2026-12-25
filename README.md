<div align="center">

<a href="https://github.com/Microck/minecut-resolve"><img src="assets/logo.svg" width="96" alt="minecut logo"></a>

<h1>minecut for DaVinci Resolve</h1>

<p>minecut finds every block you break or place in a Minecraft recording and builds a timeline of short clips around them in DaVinci Resolve Studio.</p>

<a href="https://github.com/Microck/minecut-resolve/actions/workflows/ci.yml"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/ci/Microck/minecut-resolve.svg?workflow=ci.yml&amp;branch=main&amp;variant=secondary&amp;size=xs&amp;logo=false&amp;mode=dark"><img src="https://shieldcn.dev/github/ci/Microck/minecut-resolve.svg?workflow=ci.yml&amp;branch=main&amp;variant=secondary&amp;size=xs&amp;logo=false&amp;mode=light" alt="CI"></picture></a> <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/license/Microck/minecut-resolve.svg?variant=secondary&amp;size=xs&amp;logo=false&amp;mode=dark"><img src="https://shieldcn.dev/github/license/Microck/minecut-resolve.svg?variant=secondary&amp;size=xs&amp;logo=false&amp;mode=light" alt="license"></picture></a>

</div>

## Install

minecut requires DaVinci Resolve Studio 19 or newer. The free version of Resolve has no panels, so minecut cannot run there.

minecut is tested on DaVinci Resolve Studio 21.0.0 on macOS with Apple Silicon (macOS 13.4 or newer). On Windows, the installer and the engine are tested on Windows 10, but the panel has not been opened inside Resolve yet. The Intel Mac version is tested only through Rosetta on Apple Silicon. Linux is not supported, because Resolve has no panels there.

On macOS, open Terminal, paste this command, and press Return:

```sh
curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash
```

On Windows, open PowerShell, paste this command, and press Enter:

```powershell
irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
```

The installer checks for `ffmpeg` and installs it with Homebrew on macOS or `winget` on Windows if it is missing. It downloads the engine binary (about 41 MB, with the vision model built in) into `~/.minecut/engine/minecut` (Windows: `%USERPROFILE%\.minecut\engine\minecut.exe`) and installs the panel into Resolve's Workflow Integration Plugins folder. The block icons are Minecraft's own textures, which the installer downloads from Mojang.

To upgrade from v0.1.0, run the same install command. The installer removes the old script automatically. When the installer prints `minecut is installed.`, restart Resolve so the panel appears in the menu.

If you run into trouble, see the [step-by-step install guide](docs/install.md).

## Use

1. Open your project in DaVinci Resolve Studio and put your Minecraft recording on a timeline.
2. Choose **Workspace > Workflow Integrations > minecut**.
3. The panel picks the clip under the playhead, the first clip on video track 1, or the selected clip in the Media Pool. You can also click **Use timeline clip** or **Open file…** to pick a video file from your computer.
4. Choose **Break**, **Place**, or **Both**, then click **Analyze**.
5. Under **Blocks**, click a block stack to add or skip it, or use **Ores only**, **Add all**, or **Skip all**.
6. Under **Breaks** (or **Placements**, or **Breaks and placements**), click any single picture to add or skip that moment. Clicking a picture also jumps the Resolve playhead to that frame when the source timeline is open.
7. Adjust **Sensitivity** or **Clip timing** if needed, then click **Create timeline**.

minecut creates a new timeline named `minecut - HHMMSS` with short clips and linked audio from your original video. Your original timeline stays untouched and nothing is re-encoded.

Block names can be wrong, mostly with shaders, texture packs, and mods. Check the pictures before you click **Create timeline**.

## Settings

| Setting | Default | Description |
|---|---|---|
| **Break** / **Place** / **Both** | **Break** | Choose whether to cut around broken blocks, placed blocks, or both. |
| **Blocks** | All added | Click a stack to add or skip that block. Use **Ores only**, **Add all**, or **Skip all** to change stacks at once. |
| **Sensitivity** | `20` | Slider from `0` to `45` under **Detection**. Higher values include more candidates; lower values keep only the surest ones. Updates immediately without analyzing again. |
| **Before** | `0.2` s | Footage to keep before each block break or placement. |
| **After** | `0.5` s | Footage to keep after each block break or placement. |
| **Seconds** / **Frames** | **Seconds** | Unit for **Before** and **After**. Clicking converts the current values. |
| **Remove overlaps** | On | Skips a clip when it overlaps the previous kept clip. |
| **Keep every** | `1` | Keeps every Nth clip, such as every second clip when set to `2`. |

For fast flash cuts, click **Seconds** to switch to **Frames**, such as `3` before and `6` after.

## How it works

The v0.1.0 loudness detector reported breaks that were not there on most footage. Version 0.2.0 replaces it with a small vision model built for minecut.

- **Picture only, never sound.** The model looks only at the square around the crosshair. Talking, voice chat, and music do not affect detection.
- **Offline on the CPU.** The model runs locally inside the engine binary (about 41 MB). Nothing is uploaded. On an M-series Mac, 60 seconds of 60 fps video takes about 3.5 seconds.
- **28 block names.** Breaks and placements are sorted into stacks across 28 block names, including every ore, copper ore, and ancient debris.
- **Long and variable frame rate videos.** Variable frame rate recordings are accepted, and memory use does not grow with video length.
- **Training data.** The model was trained on OpenAI's public [Video Pre-Training](https://github.com/openai/Video-Pre-Training) contractor recordings (MIT license, Minecraft 1.16.5), plus rendered scenes drawn with current block textures so it knows blocks added or redrawn since.

On 179 held-out recordings (17,884 breaks) from players the model never saw, compared with the game's own log, minecut scored 98.9% precision and 96.9% recall. On 46 YouTube clips (45 seconds each, 23 videos) of modern versions, shaders, texture packs, and Bedrock, minecut reported 370 breaks. Checked by eye, 343 were real, 7 were false, and 20 were too dark or too fast to judge. It misses more small plants (57% found) and torches (71% found), and some breaks in very fast mining. Precision is the share of reported breaks that were real. Recall is the share of real breaks that minecut caught.

Read [how minecut works](docs/how-it-works.md) for more detail, including the full block list and CLI usage.

## Uninstall

On macOS, run this command in Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.sh | bash -s -- --uninstall
```

On Windows, run this command in PowerShell:

```powershell
$env:MINECUT_UNINSTALL=1; irm https://raw.githubusercontent.com/Microck/minecut-resolve/main/install.ps1 | iex
```

## Credits

This project is inspired by [Minecut](https://github.com/Student-FastDev/Minecut) by Dawid Kot, a Premiere Pro extension. minecut for DaVinci Resolve is written from scratch and shares no code or model with the original.

## License

[MIT](LICENSE)
