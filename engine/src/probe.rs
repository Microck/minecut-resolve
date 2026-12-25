use crate::num::seconds_to_frames;
use crate::process::{drain_stderr, spawn_streamed};
use serde_json::Value;
use std::fs;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::Command;

#[derive(Clone, Debug)]
pub struct AudioStream {
    pub index: i64,
    pub channels: i64,
}

#[derive(Clone, Debug)]
pub struct ProbeResult {
    pub path: PathBuf,
    pub width: i64,
    pub height: i64,
    pub fps_num: i64,
    pub fps_den: i64,
    pub nb_frames: i64,
    pub duration_s: f64,
    pub video_stream_index: i64,
    pub audio_streams: Vec<AudioStream>,
}

impl ProbeResult {
    pub fn fps(&self) -> f64 {
        self.fps_num as f64 / self.fps_den as f64
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Fraction {
    numerator: i128,
    denominator: i128,
}

impl Fraction {
    fn parse(text: &str) -> Option<Self> {
        if text.is_empty() || text == "0/0" {
            return None;
        }
        if let Some((numerator, denominator)) = text.split_once('/') {
            let numerator = numerator.parse::<i128>().ok()?;
            let denominator = denominator.parse::<i128>().ok()?;
            if denominator == 0 {
                return None;
            }
            return Some(Self::new(numerator, denominator));
        }
        let negative = text.starts_with('-');
        let unsigned = text.trim_start_matches(['-', '+']);
        let (whole, decimal) = unsigned.split_once('.').unwrap_or((unsigned, ""));
        if whole.is_empty() && decimal.is_empty()
            || !whole.chars().all(|character| character.is_ascii_digit())
            || !decimal.chars().all(|character| character.is_ascii_digit())
        {
            return None;
        }
        let denominator = 10_i128.checked_pow(decimal.len() as u32)?;
        let numerator = format!("{whole}{decimal}").parse::<i128>().ok()?;
        Some(Self::new(
            if negative { -numerator } else { numerator },
            denominator,
        ))
    }

    fn new(numerator: i128, denominator: i128) -> Self {
        let divisor = gcd(numerator.unsigned_abs(), denominator.unsigned_abs()) as i128;
        let sign = if denominator < 0 { -1 } else { 1 };
        Self {
            numerator: sign * numerator / divisor,
            denominator: sign * denominator / divisor,
        }
    }

    fn value(self) -> f64 {
        self.numerator as f64 / self.denominator as f64
    }

    fn limit_denominator(self, maximum: i128) -> Self {
        if self.denominator <= maximum {
            return self;
        }
        let (mut p0, mut q0, mut p1, mut q1) = (0_i128, 1_i128, 1_i128, 0_i128);
        let (mut numerator, mut denominator) = (self.numerator, self.denominator);
        loop {
            let integer = numerator.div_euclid(denominator);
            let q2 = q0 + integer * q1;
            if q2 > maximum {
                break;
            }
            (p0, q0, p1, q1) = (p1, q1, p0 + integer * p1, q2);
            (numerator, denominator) = (denominator, numerator - integer * denominator);
            if denominator == 0 {
                break;
            }
        }
        let k = (maximum - q0) / q1;
        let bound1 = Self::new(p0 + k * p1, q0 + k * q1);
        let bound2 = Self::new(p1, q1);
        let target = self.value();
        if (bound2.value() - target).abs() <= (bound1.value() - target).abs() {
            bound2
        } else {
            bound1
        }
    }
}

fn gcd(mut a: u128, mut b: u128) -> u128 {
    while b != 0 {
        (a, b) = (b, a % b);
    }
    a.max(1)
}

fn integer(value: Option<&Value>) -> i64 {
    match value {
        Some(Value::Number(number)) => number
            .as_i64()
            .or_else(|| number.as_u64().map(|value| value as i64))
            .or_else(|| number.as_f64().map(|value| value as i64))
            .unwrap_or(0),
        Some(Value::String(text)) => text.parse::<f64>().map(|value| value as i64).unwrap_or(0),
        _ => 0,
    }
}

fn float(value: Option<&Value>) -> f64 {
    match value {
        Some(Value::Number(number)) => number.as_f64().unwrap_or(0.0),
        Some(Value::String(text)) => text.parse().unwrap_or(0.0),
        _ => 0.0,
    }
}

fn string(value: Option<&Value>) -> String {
    match value {
        Some(Value::String(text)) => text.clone(),
        Some(Value::Number(number)) => number.to_string(),
        _ => String::new(),
    }
}

pub fn probe_file(path: &Path, ffprobe: &str) -> Result<ProbeResult, String> {
    let expanded = if path.to_string_lossy().starts_with("~/") {
        std::env::var_os("HOME")
            .map(PathBuf::from)
            .map(|home| home.join(path.strip_prefix("~/").unwrap()))
            .unwrap_or_else(|| path.to_path_buf())
    } else {
        path.to_path_buf()
    };
    let path = fs::canonicalize(&expanded)
        .map_err(|_| format!("File not found: {}", expanded.display()))?;
    if !path.is_file() {
        return Err(format!("File not found: {}", path.display()));
    }
    let output = Command::new(ffprobe)
        .args([
            "-v",
            "error",
            "-show_streams",
            "-show_format",
            "-of",
            "json",
        ])
        .arg(&path)
        .output()
        .map_err(|error| format!("could not run {ffprobe}: {error}"))?;
    if !output.status.success() {
        return Err(format!(
            "ffprobe failed for {}: {}",
            path.display(),
            String::from_utf8_lossy(&output.stderr).trim()
        ));
    }
    let data: Value = serde_json::from_slice(&output.stdout)
        .map_err(|error| format!("invalid ffprobe JSON for {}: {error}", path.display()))?;
    let empty = Vec::new();
    let streams = data
        .get("streams")
        .and_then(Value::as_array)
        .unwrap_or(&empty);
    let video = streams
        .iter()
        .find(|stream| stream.get("codec_type").and_then(Value::as_str) == Some("video"))
        .ok_or_else(|| format!("No video stream in {}", path.display()))?;
    let rate = Fraction::parse(&string(video.get("avg_frame_rate")))
        .filter(|rate| rate.numerator != 0)
        .or_else(|| {
            Fraction::parse(&string(video.get("r_frame_rate"))).filter(|rate| rate.numerator != 0)
        })
        .ok_or_else(|| format!("Cannot determine frame rate of {}", path.display()))?
        .limit_denominator(1001);
    let format = data.get("format").unwrap_or(&Value::Null);
    let video_duration = float(video.get("duration"));
    let format_duration = float(format.get("duration"));
    let duration = if video_duration != 0.0 {
        video_duration
    } else {
        format_duration
    };
    let mut nb_frames = integer(video.get("nb_frames"));
    if nb_frames <= 0 && duration > 0.0 {
        nb_frames = seconds_to_frames(duration, rate.value());
    }
    let audio_streams = streams
        .iter()
        .filter(|stream| stream.get("codec_type").and_then(Value::as_str) == Some("audio"))
        .map(|stream| AudioStream {
            index: integer(stream.get("index")),
            channels: integer(stream.get("channels")),
        })
        .collect();
    Ok(ProbeResult {
        path,
        width: integer(video.get("width")),
        height: integer(video.get("height")),
        fps_num: rate.numerator as i64,
        fps_den: rate.denominator as i64,
        nb_frames,
        duration_s: duration,
        video_stream_index: integer(video.get("index")),
        audio_streams,
    })
}

pub fn check_cfr(
    path: &Path,
    ffprobe: &str,
    fps: f64,
    video_stream_index: i64,
    tolerance_frames: f64,
    start_s: f64,
    duration_s: Option<f64>,
) -> Result<f64, String> {
    let mut command = Command::new(ffprobe);
    command
        .arg("-v")
        .arg("error")
        .arg("-select_streams")
        .arg(video_stream_index.to_string())
        .arg("-show_entries")
        .arg("frame=best_effort_timestamp_time")
        .arg("-of")
        .arg("csv=p=0");
    if let Some(duration) = duration_s.filter(|duration| *duration > 0.0) {
        command
            .arg("-read_intervals")
            .arg(format!("{start_s:.6}%+{duration:.6}"));
    }
    command.arg(path);
    let mut child = spawn_streamed(&mut command)?;
    let stdout = child.stdout.take().unwrap();
    let stderr = drain_stderr(child.stderr.take().unwrap());
    let mut first_pts = None;
    let mut worst: f64 = 0.0;
    let mut count = 0_i64;
    let mut cfr_error = None;
    for line in BufReader::new(stdout).lines() {
        let line = line.map_err(|error| error.to_string())?;
        let text = line.trim().trim_matches(',');
        if text.is_empty() {
            continue;
        }
        let Ok(pts) = text.parse::<f64>() else {
            continue;
        };
        let initial = *first_pts.get_or_insert(pts);
        let deviation = ((pts - initial) * fps - count as f64).abs();
        worst = worst.max(deviation);
        count += 1;
        if worst > tolerance_frames {
            cfr_error = Some(
                "Variable frame rate detected. Re-export the clip as constant frame rate."
                    .to_string(),
            );
            break;
        }
    }
    let status = child.wait().map_err(|error| error.to_string())?;
    let _ = stderr.join();
    if let Some(error) = cfr_error {
        return Err(error);
    }
    if count < 2 || first_pts.is_none() {
        return Err(format!(
            "ffprobe returned no frame timestamps for {}",
            path.display()
        ));
    }
    if !status.success() && count == 0 {
        return Err(format!("ffprobe frame check failed for {}", path.display()));
    }
    Ok(worst)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_and_limits_frame_rates() {
        let rate = Fraction::parse("30000/1001")
            .unwrap()
            .limit_denominator(1001);
        assert_eq!((rate.numerator, rate.denominator), (30000, 1001));
        let rate = Fraction::parse("29.97002997002997")
            .unwrap()
            .limit_denominator(1001);
        assert_eq!((rate.numerator, rate.denominator), (30000, 1001));
        assert!(Fraction::parse("0/0").is_none());
    }
}
