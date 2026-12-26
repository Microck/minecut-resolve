<div align="center">

<a href="https://github.com/Microck/minecut-resolve"><img src="panel/logo.png" width="96" alt="minecut logo"></a>

<h1>minecut for DaVinci Resolve</h1>

<p>minecut finds block breaks and placements in your Minecraft footage and puts the ones you choose on a new Resolve timeline.</p>

<a href="https://github.com/Microck/minecut-resolve/actions/workflows/ci.yml"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/ci/Microck/minecut-resolve.svg?workflow=ci.yml&amp;branch=main&amp;variant=secondary&amp;size=xs&amp;logo=false&amp;mode=dark"><img src="https://shieldcn.dev/github/ci/Microck/minecut-resolve.svg?workflow=ci.yml&amp;branch=main&amp;variant=secondary&amp;size=xs&amp;logo=false&amp;mode=light" alt="CI"></picture></a> <a href="LICENSE"><picture><source media="(prefers-color-scheme: dark)" srcset="https://shieldcn.dev/github/license/Microck/minecut-resolve.svg?variant=secondary&amp;size=xs&amp;logo=false&amp;mode=dark"><img src="https://shieldcn.dev/github/license/Microck/minecut-resolve.svg?variant=secondary&amp;size=xs&amp;logo=false&amp;mode=light" alt="license"></picture></a>

</div>

## Install

[**Download for Mac**](https://github.com/Microck/minecut-resolve/releases/download/v0.4.0/minecut-v0.4.0-mac.zip) · [**Download for Windows**](https://github.com/Microck/minecut-resolve/releases/download/v0.4.0/minecut-v0.4.0-setup.exe)

1. Quit Resolve and minecut.
2. On Mac, unzip the download and open **Install minecut**. On Windows, run `minecut-v0.4.0-setup.exe`.
3. Click **Install**, then **Done**. Reopen Resolve.

The installer detects which edition of Resolve you use. It needs an internet connection to download the video tools and block icons.

The Mac app is signed and notarized. Windows may show an "Unknown publisher" warning because the Windows installer is unsigned.

See the [install guide](docs/install.md) for requirements and troubleshooting.

## Use

Put your recording on a timeline and open the Edit page.

| Resolve edition | Where to open minecut | Which clip it picks |
|---|---|---|
| Free | Workspace > Scripts > minecut | The longest clip on the first video track with media |
| Studio | Workspace > Workflow Integrations > minecut | The clip under the playhead, if available |

If you turned off automatic opening in the free edition, launch the minecut app before choosing it from the Scripts menu.

1. Check the filename. To use a different recording, click **Open file…**.
2. Choose **Break**, **Place**, or **Both** and click **Analyze**.
3. Under **Blocks**, click a stack to include or skip every block of that type. For a mining montage, try **Ores only**.
4. Check the thumbnails. Shaders, texture packs and mods can throw off the block names. Click a thumbnail to include or skip that moment. The app plays the clip. In Studio, the playhead jumps to that frame if the source timeline is open.
5. Adjust **Sensitivity** or **Clip timing** if needed, then click **Create timeline**.

Look for `minecut - HHMMSS` in Resolve. The new timeline uses your original media with linked audio. You can trim each clip in Resolve. minecut leaves your original timeline alone and doesn't re-encode the video.

If the Scripts menu item is missing, open the recording in the minecut app with **Open file…**. Follow the same steps, then save the OTIO file when prompted. In Resolve, choose **File > Import > Timeline** and select that file.

## Settings

By default, minecut keeps six frames per clip. At 60 fps, that gives you about ten cuts a second. If the montage feels rushed, increase **Before** and **After**.

| Setting | Default | What it does |
|---|---|---|
| Break / Place / Both | Break | Choose which actions to find. |
| Blocks | All added | Choose block types individually or use **Ores only**, **Add all** or **Skip all**. |
| Sensitivity | `20` | Under **Detection**, raise the slider to find more matches or lower it to hide uncertain matches. The slider runs from `0` to `45` and updates the list as you drag. |
| Before | `1` frame | How much footage to keep before the action. |
| After | `5` frames | How much footage to keep starting with the frame where the action happens. |
| Seconds / Frames | Frames | Switch units and convert the current values. |
| Remove overlaps | On | Skip a clip if it overlaps the last clip you kept. |
| Keep every | `1` | Keep every clip at `1`, every other clip at `2`, and so on. |

To restore the default timing, switch to **Frames** and set **Before** to `1` and **After** to `5`.

## How it works

The first version listened for loud sounds and often mistook them for block breaks. Since version 0.2.0, minecut has used a vision model that watches the square around the crosshair. Music and voice chat don't affect detection.

The engine runs offline on your CPU and takes up about 41 MB, including the model. Your footage stays on your computer. An M-series Mac took about 3.5 seconds to analyze one minute of 60 fps video.

minecut handles variable frame rates and keeps memory use steady as recordings get longer. It groups breaks and placements under 28 block names, including every ore and ancient debris.

The training footage came from OpenAI's [Video Pre-Training](https://github.com/openai/Video-Pre-Training) contractor recordings of Minecraft 1.16.5, available under the MIT license. Training also included rendered scenes with newer block textures.

### How accurate is it?

Minecraft's logs recorded 17,884 breaks across 179 recordings from players outside the training set. minecut found 96.9% of those breaks. Of the breaks it reported, 98.9% were real.

minecut can miss breaks when you mine fast. It caught 57% of small plant breaks and 71% of torch breaks.

A separate test used 46 clips from 23 YouTube videos. Each clip lasted 45 seconds. The footage included newer versions of Minecraft, Bedrock, shaders and texture packs. A visual check confirmed 343 of the 370 reported breaks and ruled out 7. The other 20 were too dark or too fast to judge.

See [how minecut works](docs/how-it-works.md) for the full block list and command-line instructions.

## Uninstall

Quit Resolve and minecut. Open the installer again and choose **Uninstall**. This removes the panel or app, the automatic launcher and the local analysis cache. Your projects and recordings stay in place.

## Credits

Dawid Kot's [Minecut](https://github.com/Student-FastDev/Minecut) extension for Premiere Pro inspired this project. The Resolve version shares no code or model with the original.

The diamond pickaxe sprite comes from Minecraft Java Edition 1.21.4 and belongs to Mojang.

## License

The [MIT license](LICENSE) covers the code.
