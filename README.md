<div align="center">

<a href="https://github.com/Microck/minecut-resolve"><img src="panel/logo.png" width="96" alt="minecut logo"></a>

<h1>minecut for DaVinci Resolve</h1>

<p>minecut finds blocks you break or place in a Minecraft recording and builds a timeline of short clips around them in DaVinci Resolve.</p>

<a href="https://github.com/Microck/minecut-resolve/actions/workflows/ci.yml"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/ci/Microck/minecut-resolve.svg?workflow=ci.yml&amp;branch=main&amp;variant=secondary&amp;size=xs&amp;logo=false&amp;mode=dark"><img src="https://shieldcn.dev/github/ci/Microck/minecut-resolve.svg?workflow=ci.yml&amp;branch=main&amp;variant=secondary&amp;size=xs&amp;logo=false&amp;mode=light" alt="CI"></picture></a> <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/license/Microck/minecut-resolve.svg?variant=secondary&amp;size=xs&amp;logo=false&amp;mode=dark"><img src="https://shieldcn.dev/github/license/Microck/minecut-resolve.svg?variant=secondary&amp;size=xs&amp;logo=false&amp;mode=light" alt="license"></picture></a>

</div>

## install

[**download for mac**](https://github.com/Microck/minecut-resolve/releases/download/v0.4.0/minecut-v0.4.0-mac.zip) · [**download for windows**](https://github.com/Microck/minecut-resolve/releases/download/v0.4.0/minecut-v0.4.0-setup.exe)

1. Quit Resolve and minecut.
2. On Mac, unzip the download and open **Install minecut**. On Windows, open **minecut-v0.4.0-setup.exe**.
3. Click **Install**. When minecut is ready, click **Done** and reopen Resolve.

The installer detects Free or Studio. It needs internet access to get video tools and block icons. The Mac app is signed and notarized. Windows may show an unknown publisher warning because the Windows installer is unsigned.

See the [install guide](docs/install.md) for requirements and troubleshooting.

## use

1. Put your recording on a timeline and open the Edit page.
2. In **Free**, choose **Workspace > Scripts > minecut**. If you turned off automatic opening, launch the minecut app first. In **Studio**, choose **Workspace > Workflow Integrations > minecut**.
3. Check the filename. The app takes the longest clip on the first video track with media. The panel looks under the playhead first. You can also use **Open file…**. If the script is unavailable, the app saves an OTIO file when you create a timeline. Open it with **File > Import > Timeline** in Resolve.
4. Choose **Break**, **Place**, or **Both**, then click **Analyze**.
5. Under **Blocks**, click a block stack to add or skip it, or use **Ores only**, **Add all**, or **Skip all**.
6. Under **Breaks** (or **Placements**, or **Breaks and placements**), click any single picture to add or skip that moment. The app plays that moment. The Studio panel moves the playhead when the source timeline is open.
7. Adjust **Sensitivity** or **Clip timing** if needed, then click **Create timeline**.

minecut creates a new timeline named `minecut - HHMMSS` with short clips and linked audio from your original video. Your original timeline stays untouched and nothing is re-encoded.

Block names can be wrong, mostly with shaders, texture packs, and mods. Check the pictures before you click **Create timeline**.

## settings

| Setting | Default | Description |
|---|---|---|
| **Break** / **Place** / **Both** | **Break** | Choose whether to cut around broken blocks, placed blocks, or both. |
| **Blocks** | All added | Click a stack to add or skip that block. Use **Ores only**, **Add all**, or **Skip all** to change stacks at once. |
| **Sensitivity** | `20` | Slider from `0` to `45` under **Detection**. Higher values include more candidates; lower values keep only the surest ones. Updates immediately without analyzing again. |
| **Before** | `1` frame | Footage to keep before each block break or placement. |
| **After** | `5` frames | Footage to keep starting at the detected frame. |
| **Seconds** / **Frames** | **Frames** | Unit for **Before** and **After**. Clicking converts the current values. |
| **Remove overlaps** | On | Skips a clip when it overlaps the previous kept clip. |
| **Keep every** | `1` | Keeps every Nth clip, such as every second clip when set to `2`. |

The default cut lasts six source frames, about ten cuts per second at 60 fps. For longer clips, increase **Before** and **After**. If you have saved settings, click **Seconds** to switch to **Frames** and enter `1` and `5` to match the defaults.

## how it works

The v0.1.0 loudness detector reported breaks that were not there on most footage. Version 0.2.0 replaces it with a small vision model built for minecut.

- **Picture only, never sound.** The model looks only at the square around the crosshair. Talking, voice chat, and music do not affect detection.
- **Offline on the CPU.** The model runs locally inside the engine binary (about 41 MB). Nothing is uploaded. On an M-series Mac, 60 seconds of 60 fps video takes about 3.5 seconds.
- **28 block names.** Breaks and placements are sorted into stacks across 28 block names, including every ore, copper ore, and ancient debris.
- **Long and variable frame rate videos.** Variable frame rate recordings are accepted, and memory use does not grow with video length.
- **Training data.** The model was trained on OpenAI's public [Video Pre-Training](https://github.com/openai/Video-Pre-Training) contractor recordings (MIT license, Minecraft 1.16.5), plus rendered scenes drawn with current block textures so it knows blocks added or redrawn since.

On 179 held-out recordings (17,884 breaks) from players the model never saw, compared with the game's own log, minecut scored 98.9% precision and 96.9% recall. On 46 YouTube clips (45 seconds each, 23 videos) of modern versions, shaders, texture packs, and Bedrock, minecut reported 370 breaks. Checked by eye, 343 were real, 7 were false, and 20 were too dark or too fast to judge. It misses more small plants (57% found) and torches (71% found), and some breaks in very fast mining. Precision is the share of reported breaks that were real. Recall is the share of real breaks that minecut caught.

Read [how minecut works](docs/how-it-works.md) for more detail, including the full block list and CLI usage.

## uninstall

Quit Resolve and minecut, open the installer again and choose **Uninstall**. This removes the panel or app, the automatic launcher and local analysis cache. Your projects and recordings stay in place.

## credits

The diamond pickaxe sprite comes from Minecraft Java Edition 1.21.4 and belongs to Mojang. The MIT license covers the code.

This project is inspired by [Minecut](https://github.com/Student-FastDev/Minecut) by Dawid Kot, a Premiere Pro extension. minecut for DaVinci Resolve is written from scratch and shares no code or model with the original.

## license

[MIT](LICENSE)
