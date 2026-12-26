# How minecut works

## Architecture

The two interfaces share one engine.

- **The engine** (`engine/`) is a single Rust binary (about 41 MB, with the vision model and ONNX Runtime built in). It lives at `~/.minecut/engine/minecut` (Windows: `%USERPROFILE%\.minecut\engine\minecut.exe`). It uses `ffmpeg` and `ffprobe` to read the video, runs the vision model on the CPU, groups lookalike blocks, and writes a cached JSON result to `~/.minecut/work/panel/`. You can run the engine directly without Resolve:

  ```sh
  ~/.minecut/engine/minecut analyze recording.mp4
  ```

  Optional flags are `--start <seconds>`, `--end <seconds>`, `--work <dir>`, `--ffmpeg <path>`, and `--ffprobe <path>`. The engine prints one JSON object per line for `progress`, then `result` (with the path to the result JSON file) or `error`.

- **The Resolve panel** (`panel/`) is a DaVinci Resolve Studio Workflow Integration panel under **Workspace > Workflow Integrations > minecut**. It reads `ffmpeg` and `ffprobe` paths from `~/.minecut/tools.json`, finds your clip in Resolve (or imports one with **Open file…**), runs the engine on that clip range, lets you pick blocks and settings, and builds a new timeline named `minecut - HHMMSS`. Logs go to `~/.minecut/work/panel.log`.

- **The desktop app** (`app/`) shares the panel interface. The Lua script exports the open timeline as OpenTimelineIO in `~/.minecut/link/`. The app reads the source range, plays selected moments locally and writes the new timeline. The script imports it and exports a copy so the app can check the clip count.

## Detecting blocks

The v0.1.0 detector listened for loud audio peaks and reported breaks that were not there on most footage. Version 0.2.0 replaces it with a small vision model built for minecut.

1. **Picture only, never sound.** `ffmpeg` resamples the video to 20 frames per second and crops a 112x112 square around the crosshair (without the hotbar or hand), plus a 224x126 thumbnail for the panel. Talking, voice chat, and music do not affect detection. The engine only reads audio separately to draw the reference waveform under **Detection**.
2. **Offline on the CPU.** The model runs inside the engine binary using ONNX Runtime on the CPU. Nothing is uploaded. On an M-series Mac, 60 seconds of 60 fps video takes about 3.5 seconds.
3. **Long and variable frame rate recordings.** The engine streams overlapping 32-frame windows (keeping the middle 16 frames of each window) and discards older frames as it goes. Memory use does not grow with recording length, and variable frame rate video is resampled cleanly to 20 frames per second.
4. **Training data.** The model was trained on OpenAI's public [Video Pre-Training](https://github.com/openai/Video-Pre-Training) contractor recordings (MIT license, Minecraft 1.16.5), using Minecraft's own stat logs for break and placement times. Because later Minecraft versions redrew ores and added blocks like copper and deepslate, training also included rendered cave scenes drawn with current Minecraft block textures. Those rendered scenes teach block names only; break and placement timing comes from real gameplay. No Minecraft textures are shipped with minecut.

## Block names and stacks

Every detected break or placement gets one of 28 block names:

| Group | Block names |
|---|---|
| **Ores and ancient debris** (10) | Coal ore, Iron ore, Gold ore, Diamond ore, Redstone ore, Lapis ore, Emerald ore, Quartz ore, Copper ore, Ancient debris |
| **Other blocks** (18) | Stone, Dirt, Sand, Gravel, Clay, Netherrack, Obsidian, Ice, Log, Planks, Leaves, Plant, Bricks, Glass, Wool or concrete, Torch, Furniture, Other |

Within one recording, blocks that look alike around the crosshair (with overall brightness divided out) vote together on one name. FFmpeg uses bit-exact scaling so processor-specific rounding is less likely to change the predictions. Colored pixels carry more weight than gray ones so the stone around ore flecks is less likely to make different ores share a name.

In the panel, breaks and placements are sorted into stacks by block name under **Blocks**:

- Click any stack to add or skip it.
- Click **Ores only**, **Add all**, or **Skip all** to change stacks at once. **Ores only** selects ores and Ancient debris.
- Click any single picture under **Breaks** (or **Placements**, or **Breaks and placements**) to add or skip that moment. If the source timeline is open in Resolve, clicking a picture also moves the playhead to that frame.

A block name can still be wrong, mostly with shaders, texture packs, and mods. Check the pictures before building the timeline.

## Measured accuracy

The v0.1.0 loudness detector reported breaks that were not there on most footage, so 0.2.0 replaces it completely.

- **Held-out gameplay test.** On 179 recordings (17,884 breaks) from players the model never saw, compared with Minecraft's own stat log, minecut scored 98.9% precision and 96.9% recall.
- **YouTube check.** On 46 YouTube clips (45 seconds each, 23 videos) of modern versions, shaders, texture packs, and Bedrock, minecut reported 370 breaks. Checked by eye, 343 were real, 7 were false, and 20 were too dark or too fast to judge.

It misses more small plants (57% found) and torches (71% found), and some breaks in very fast mining. Precision is the share of reported breaks that were real. Recall is the share of real breaks that minecut caught.

The engine saves every candidate down to a low score floor (`0.15`). Moving the **Sensitivity** slider under **Detection** (`0` to `45`, default `20`) filters those saved candidates live without running the model again.

## Building the timeline

For each included break or placement, minecut keeps **Before** and **After** footage, measured in **Seconds** or **Frames**.

- **Remove overlaps** skips a clip when its start falls before the end of the previous kept clip.
- **Keep every** keeps every Nth remaining clip.

The footer shows live counts for clips, total length, and overlaps removed. Clicking **Create timeline** builds a new timeline named `minecut - HHMMSS` from your original media with linked audio. The Studio panel checks source frames and saves the project. The desktop app checks the number of clips Resolve imported. Save the project in Resolve after reviewing the cut. Nothing is re-encoded, your original timeline stays untouched, and you can trim any cut in Resolve.

If you analyze the same clip and range again, minecut reuses the cached result from `~/.minecut/work/panel/` instead of running the model a second time.

## Limits

- Free Resolve uses the desktop app. Studio uses the Workflow Integration panel.
- macOS 13.4 or newer and Windows x86_64 are supported. There is no Linux build, because Resolve has no panels on Linux. The Intel Mac version is tested only through Rosetta.
- Block names can be wrong on recordings with shaders, custom texture packs, or mods.
- minecut analyzes one clip at a time.
