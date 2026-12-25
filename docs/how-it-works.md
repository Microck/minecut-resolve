# How minecut works

## Architecture

minecut has two parts:

- **The engine** (`engine/`) is a single Rust binary (about 1.8 MB) installed to `~/.minecut/engine/minecut` (Windows: `%USERPROFILE%\.minecut\engine\minecut.exe`). It reads a video file with `ffmpeg` and `ffprobe`, detects block-break moments, and writes a cut plan (`plan.json`) and a table of detected breaks (`events.csv`). You can run the engine directly without Resolve:

  ```sh
  ~/.minecut/engine/minecut analyze recording.mp4
  ```

  You can also score detections against a labelled truth file and write `eval.json`:

  ```sh
  ~/.minecut/engine/minecut eval clip.mp4 truth.json
  ```

- **The Resolve script** (`resolve/minecut.lua`) runs on Resolve's built-in Lua under **Workspace > Scripts > Edit > minecut**. It loads tool paths from `~/.minecut/tools.json`, restores your last panel values from `~/.minecut/minecut-panel.json`, applies any overrides from `~/.minecut/minecut.json` (which the installer never touches), locates your clip in Resolve, runs the engine on it, adds a marker on the source clip for each break, and builds a new timeline named `minecut - Break - HHMMSS` from `plan.json`. Logs are written to `~/.minecut/work/build.log`.

## Detecting breaks

Breaking a block in Minecraft produces a short, loud sound compared to the quieter mining hits before it.

1. **Adaptive loudness detection.** The engine measures audio loudness across the clip and sets a threshold from the clip's own loudness distribution. Quiet and loud recordings both work without manual volume changes.
2. **Peak grouping.** For each loud burst above the threshold, the engine finds the start of the burst and groups nearby peaks so one break produces one detection.
3. **Visual change measurement.** The engine crops the centre of each frame to measure visual change under the crosshair and saves that value with each break in `events.csv` and `plan.json`.

Audio loudness drives the detection decision. The picture does not have to confirm each break.

## Measured accuracy

On one 29 s hand-labelled test clip, minecut detected 23 of 23 breaks with 0 false detections. That is a single-clip result, not a guarantee across all recordings.

Voice chat or music mixed onto the same track as the game audio can add false detections. You can adjust **Threshold** under **More settings** in the panel (default `0.75`; higher values find fewer breaks, lower values find more) or pass `--rms-sensitivity` to the engine CLI to tune results for a clip.

## Building the timeline

For each detected break, minecut keeps a short range around the break using **Before** and **After**, measured in **Frames** or **Seconds**.

- **Remove duplicates** keeps only one clip when two break ranges overlap.
- **Keep every** keeps every Nth break for a sparser edit.

After **Analyze** finishes, the status line shows a summary such as `23 breaks, 2 duplicates removed` and enables **Create timeline**. Choosing **Create timeline** builds a new timeline named `minecut - Break - HHMMSS` directly from your original media with linked audio, then checks every placed cut against the plan. Nothing is re-encoded, your original timeline stays untouched, and you can trim every cut in Resolve. minecut also adds markers on the source clip so you can review the detected breaks.

## Limits

- minecut analyzes one clip at a time.
- Your clip must have a constant frame rate. Variable frame rate recordings are rejected before analysis.
- Game audio must be mono or stereo. Voice or music on the same track as the game sound can add false detections.
- Placing blocks is not detected.
- DaVinci Resolve Studio is required because the free version blocks script windows and external scripting.
