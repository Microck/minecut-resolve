//! Finds every block broken or placed in a Minecraft recording.
//!
//! ffmpeg does the decoding: the recording is resampled to 20 frames per second and
//! cut down to the square around the crosshair plus a thumbnail. The model (trained
//! by us, see train/) scores each frame. Prints one JSON object per line: progress,
//! then result or error. Memory use does not grow with the length of the recording.

mod media;
mod model;
mod names;

use serde_json::{json, Value};
use std::path::{Path, PathBuf};
use std::{env, fs, process};

/// Weakest candidate worth keeping. The panel's slider picks the real threshold.
const FLOOR: f32 = 0.15;

struct Args {
    file: PathBuf,
    ffmpeg: String,
    ffprobe: String,
    work: PathBuf,
    start: i64,
    end: Option<i64>,
    fps: Option<f64>,
}

fn parse() -> Result<Args, String> {
    let mut list = env::args().skip(1);
    let usage = "Usage: minecut analyze <video> [--start frame] [--end frame] [--fps rate] [--work dir] [--ffmpeg path] [--ffprobe path]";
    match list.next().as_deref() {
        Some("analyze") => {}
        Some("--version") => {
            println!("minecut {}", env!("CARGO_PKG_VERSION"));
            process::exit(0);
        }
        _ => return Err(usage.into()),
    }
    let mut args = Args {
        file: PathBuf::new(),
        ffmpeg: "ffmpeg".into(),
        ffprobe: "ffprobe".into(),
        work: env::temp_dir().join("minecut"),
        start: 0,
        end: None,
        fps: None,
    };
    while let Some(arg) = list.next() {
        if !arg.starts_with("--") {
            args.file = arg.into();
            continue;
        }
        let value = list.next().ok_or(usage)?;
        let frame = || value.parse::<i64>().map_err(|_| format!("{arg} needs a frame number."));
        match arg.as_str() {
            "--ffmpeg" => args.ffmpeg = value,
            "--ffprobe" => args.ffprobe = value,
            "--work" => args.work = value.into(),
            "--start" => args.start = frame()?,
            "--end" => args.end = Some(frame()?),
            // The rate the editor counts this clip in. Only used when the frames are unevenly
            // spaced: Resolve then counts at a steady rate of its own choice.
            "--fps" => args.fps = Some(value.parse().ok().filter(|v| *v > 0.0).ok_or("--fps needs a frame rate.")?),
            _ => return Err(usage.into()),
        }
    }
    if args.file.as_os_str().is_empty() {
        return Err(usage.into());
    }
    Ok(args)
}

fn emit(value: Value) {
    println!("{value}");
}

/// Same file, same part, same model: reuse the earlier result.
fn cache_name(args: &Args) -> Result<String, String> {
    let meta = fs::metadata(&args.file).map_err(|_| "Cannot open this video. Choose another clip.".to_string())?;
    let modified = meta.modified().ok().and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map_or(0, |d| d.as_nanos());
    let key = format!("{:?}|{}|{modified}|{}|{:?}|{:?}|{}", fs::canonicalize(&args.file), meta.len(), args.start, args.end, args.fps, model::FINGERPRINT);
    let hash = key.bytes().fold(0xcbf29ce484222325u64, |h, b| (h ^ b as u64).wrapping_mul(0x100000001b3));
    Ok(format!("{hash:016x}.json"))
}

fn analyze(args: &Args) -> Result<PathBuf, String> {
    let out = args.work.join(cache_name(args)?);
    if out.exists() {
        return Ok(out);
    }
    fs::create_dir_all(&args.work).map_err(|e| format!("Cannot write to {}: {e}", args.work.display()))?;
    let info = media::probe(&args.ffprobe, &args.file)?;
    let fps = args.fps.filter(|_| info.uneven).unwrap_or(info.fps);
    let whole = (info.duration * fps).round() as i64;
    let (first, last) = (args.start, args.end.unwrap_or(whole).min(whole));
    if last <= first {
        return Err("This part of the clip is empty. Choose another clip.".into());
    }
    let (start, length) = (first as f64 / fps, (last - first) as f64 / fps);
    let mut events = Vec::new();
    model::run(&args.ffmpeg, &args.file, start, length, FLOOR, |found| events.push(found), |done| {
        emit(json!({"type": "progress", "stage": "Finding blocks", "fraction": (done / length).min(1.0) * 0.97}));
    })?;
    let mut named = vec![0; events.len()];
    for action in ["break", "place"] {
        // Surest first, so groups form around clear examples.
        let mut order: Vec<usize> = (0..events.len()).filter(|&i| events[i].action == action).collect();
        order.sort_by(|&a, &b| events[b].score.total_cmp(&events[a].score));
        let items: Vec<(&[f32], &[f32])> = order.iter().map(|&i| (&events[i].look[..], &events[i].votes[..])).collect();
        for (&i, name) in order.iter().zip(names::agree(&items)) {
            named[i] = name;
        }
    }
    let events: Vec<Value> = events
        .iter()
        .zip(named)
        .map(|(e, name)| {
            let name = model::KINDS[name];
            json!({
                "frame": (first + (e.seconds * fps).round() as i64).min(last - 1), "action": e.action, "score": (e.score * 1000.0).round() / 1000.0,
                "name": name, "stack": format!("{}-{name}", e.action), "image": e.image,
            })
        })
        .collect();
    let wave = if info.audio { media::loudness(&args.ffmpeg, &args.file, start, length, 600)? } else { vec![] };
    let result = json!({"fps": fps, "start": first, "end": last, "wave_start": first, "wave_end": last, "wave": wave, "events": events});
    let part = out.with_extension("part");
    write(&part, &result)?;
    fs::rename(&part, &out).map_err(|e| e.to_string())?;
    Ok(out)
}

fn write(path: &Path, value: &Value) -> Result<(), String> {
    fs::write(path, value.to_string()).map_err(|e| format!("Cannot write {}: {e}", path.display()))
}

fn main() {
    match parse().and_then(|args| analyze(&args)) {
        Ok(path) => emit(json!({"type": "result", "path": path})),
        Err(message) => {
            emit(json!({"type": "error", "message": message}));
            process::exit(1);
        }
    }
}
