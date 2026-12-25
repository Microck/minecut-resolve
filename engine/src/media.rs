//! Everything that talks to ffmpeg and ffprobe.

use std::io::Read;
use std::path::Path;
use std::process::{Child, Command, Stdio};

pub struct Info {
    pub fps: f64,
    /// Frames are not evenly spaced, as in recordings from phones and overloaded recorders.
    pub uneven: bool,
    pub duration: f64,
    pub audio: bool,
}

fn quiet(program: &str) -> Command {
    #[allow(unused_mut)]
    let mut command = Command::new(program);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0800_0000); // no console window
    }
    command
}

pub fn probe(ffprobe: &str, file: &Path) -> Result<Info, String> {
    let out = quiet(ffprobe)
        .args(["-v", "error", "-show_entries", "stream=codec_type,avg_frame_rate,r_frame_rate:stream_disposition=attached_pic:format=duration", "-of", "json"])
        .arg(file)
        .output()
        .map_err(|_| "ffprobe is missing. Run the minecut installer again.".to_string())?;
    let data: serde_json::Value = serde_json::from_slice(&out.stdout).unwrap_or_default();
    let streams = data["streams"].as_array().cloned().unwrap_or_default();
    let video = streams
        .iter()
        .find(|s| s["codec_type"] == "video" && s["disposition"]["attached_pic"] != 1)
        .ok_or("This file has no video. Choose another clip.")?;
    let rate = |key: &str| {
        let (a, b) = video[key].as_str()?.split_once('/')?;
        let value = a.parse::<f64>().ok()? / b.parse::<f64>().ok()?;
        (value.is_finite() && value > 0.0).then_some(value)
    };
    let (average, base) = (rate("avg_frame_rate"), rate("r_frame_rate"));
    let fps = average.or(base).ok_or("Cannot read the frame rate. Convert the clip to MP4 and try again.")?;
    Ok(Info {
        fps,
        uneven: base.is_some_and(|base| (base / fps - 1.0).abs() > 0.0005),
        duration: data["format"]["duration"].as_str().and_then(|d| d.parse().ok()).ok_or("Cannot read the length of this clip. Convert it to MP4 and try again.")?,
        audio: streams.iter().any(|s| s["codec_type"] == "audio"),
    })
}

/// Starts ffmpeg writing raw frames or samples to stdout.
pub fn stream(ffmpeg: &str, file: &Path, start: f64, length: f64, output: &[&str]) -> Result<Child, String> {
    quiet(ffmpeg)
        .args(["-nostdin", "-loglevel", "error", "-ss", &format!("{start:.6}"), "-i"])
        .arg(file)
        .args(["-t", &format!("{length:.6}")])
        .args(output)
        .arg("-")
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|_| "ffmpeg is missing. Run the minecut installer again.".to_string())
}

/// Audio level across the clip, 0 to 1, for the waveform.
pub fn loudness(ffmpeg: &str, file: &Path, start: f64, length: f64, bins: usize) -> Result<Vec<f32>, String> {
    let rate = 8000.0;
    let mut child = stream(ffmpeg, file, start, length, &["-vn", "-ac", "1", "-ar", "8000", "-f", "s16le"])?;
    let mut pipe = child.stdout.take().unwrap();
    let mut level = vec![0f32; bins];
    let (mut chunk, mut held, mut at) = (vec![0u8; 1 << 16], None, 0f64);
    loop {
        let n = pipe.read(&mut chunk).map_err(|e| e.to_string())?;
        if n == 0 {
            break;
        }
        for &byte in &chunk[..n] {
            let Some(low) = held.take() else {
                held = Some(byte);
                continue;
            };
            let bin = (at / (length * rate) * bins as f64) as usize;
            let value = (i16::from_le_bytes([low, byte]) as f32 / 32768.0).abs();
            let slot = &mut level[bin.min(bins - 1)];
            *slot = slot.max(value);
            at += 1.0;
        }
    }
    let _ = child.wait();
    let top = level.iter().cloned().fold(0.0, f32::max).max(1e-4);
    Ok(level.iter().map(|v| ((v / top).sqrt() * 1000.0).round() / 1000.0).collect())
}
