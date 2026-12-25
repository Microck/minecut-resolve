use crate::model::{python_round, Candidate, Plan, Range};
use crate::num::round_ties_even;
use serde_json::{json, Value};
use std::collections::{BTreeMap, BTreeSet};
use std::fmt::Write as _;
use std::fs;
use std::path::{Path, PathBuf};

pub fn timecode(frame: i64, fps: f64) -> String {
    let fps_int = round_ties_even(fps).max(1.0) as i64;
    let total_seconds = frame.div_euclid(fps_int);
    let frames = frame.rem_euclid(fps_int);
    let hours = total_seconds.div_euclid(3600);
    let minutes = total_seconds.rem_euclid(3600).div_euclid(60);
    let seconds = total_seconds.rem_euclid(60);
    format!("{hours:02}:{minutes:02}:{seconds:02}:{frames:02}")
}

fn push_csv_field(output: &mut String, value: &str) {
    if value.contains([',', '"', '\n', '\r']) {
        output.push('"');
        output.push_str(&value.replace('"', "\"\""));
        output.push('"');
    } else {
        output.push_str(value);
    }
}

fn number(value: f64) -> String {
    if value == 0.0 {
        if value.is_sign_negative() {
            "-0.0".into()
        } else {
            "0.0".into()
        }
    } else if value.fract() == 0.0 {
        format!("{value:.1}")
    } else {
        value.to_string()
    }
}

pub fn write_events_csv(
    path: &Path,
    candidates: &[Candidate],
    kept_event_indexes: &BTreeSet<usize>,
    dropped: &BTreeMap<usize, String>,
    fps: f64,
) -> Result<(), String> {
    let mut event_positions = BTreeMap::new();
    let mut accepted_position = 0_usize;
    for (position, candidate) in candidates.iter().enumerate() {
        if candidate.accepted {
            event_positions.insert(position, accepted_position);
            accepted_position += 1;
        }
    }
    let mut output = String::from(
        "frame,timecode,score,audio_score,visual_score,signal,accepted,kept,reason\r\n",
    );
    for (position, candidate) in candidates.iter().enumerate() {
        let (kept, reason) = if candidate.accepted {
            let event_index = event_positions[&position];
            (
                if kept_event_indexes.contains(&event_index) {
                    "yes"
                } else {
                    "no"
                },
                dropped.get(&event_index).cloned().unwrap_or_default(),
            )
        } else {
            ("no", candidate.reason.clone())
        };
        let fields = [
            candidate.frame.to_string(),
            timecode(candidate.frame, fps),
            number(candidate.score),
            number(candidate.audio_score),
            number(candidate.visual_score),
            candidate.signal.as_str().into(),
            if candidate.accepted {
                "yes".into()
            } else {
                "no".into()
            },
            kept.into(),
            reason,
        ];
        for (index, field) in fields.iter().enumerate() {
            if index > 0 {
                output.push(',');
            }
            push_csv_field(&mut output, field);
        }
        output.push_str("\r\n");
    }
    fs::write(path, output).map_err(|error| format!("could not write {}: {error}", path.display()))
}

pub fn write_json<T: serde::Serialize>(path: &Path, value: &T) -> Result<(), String> {
    let mut output = serde_json::to_string_pretty(value)
        .map_err(|error| format!("could not serialize {}: {error}", path.display()))?;
    output.push('\n');
    fs::write(path, output).map_err(|error| format!("could not write {}: {error}", path.display()))
}

fn percent_encode_path(path: &Path) -> String {
    let text = path.to_string_lossy();
    let mut output = String::new();
    for byte in text.bytes() {
        if byte.is_ascii_alphanumeric() || b"_.-~/".contains(&byte) {
            output.push(byte as char);
        } else {
            write!(output, "%{byte:02X}").unwrap();
        }
    }
    output
}

fn rational_time(seconds: f64, fps: f64) -> Value {
    json!({
        "OTIO_SCHEMA": "RationalTime.1",
        "time": python_round(seconds, 6),
        "rate": fps,
    })
}

pub fn write_otio(
    path: &Path,
    timeline_name: &str,
    source_path: &Path,
    ranges: &[Range],
    fps: f64,
) -> Result<(), String> {
    let canonical = fs::canonicalize(source_path).unwrap_or_else(|_| source_path.to_path_buf());
    let url = format!("file://{}", percent_encode_path(&canonical));
    let clip = |item: &Range, label: &str| {
        json!({
            "OTIO_SCHEMA": "Clip.2",
            "name": format!("{label} {}", item.event_frame),
            "media_reference": {
                "OTIO_SCHEMA": "ExternalReference.1",
                "target_url": url,
                "available": true,
            },
            "source_range": {
                "OTIO_SCHEMA": "TimeRange.1",
                "start_time": rational_time(item.start as f64 / fps, fps),
                "duration": rational_time((item.end - item.start) as f64 / fps, fps),
            }
        })
    };
    let tracks: Vec<Value> = ["Video", "Audio"]
        .iter()
        .map(|kind| {
            json!({
                "OTIO_SCHEMA": "Track.1",
                "name": format!("{kind} 1"),
                "kind": kind,
                "children": ranges.iter().map(|range| clip(range, kind)).collect::<Vec<_>>(),
            })
        })
        .collect();
    let timeline = json!({
        "OTIO_SCHEMA": "Timeline.1",
        "name": timeline_name,
        "tracks": {
            "OTIO_SCHEMA": "Stack.1",
            "children": tracks,
        }
    });
    write_json(path, &timeline)
}

pub fn load_plan(path: &Path) -> Result<Plan, String> {
    let data: Value = serde_json::from_slice(
        &fs::read(path).map_err(|error| format!("could not read {}: {error}", path.display()))?,
    )
    .map_err(|error| format!("invalid plan JSON {}: {error}", path.display()))?;
    if data.get("ranges").is_none() {
        return Err(format!("Not a minecut plan file: {}", path.display()));
    }
    serde_json::from_value(data)
        .map_err(|error| format!("invalid plan schema {}: {error}", path.display()))
}

pub fn default_out_dir(source: &Path) -> PathBuf {
    std::env::current_dir()
        .unwrap_or_else(|_| PathBuf::from("."))
        .join("minecut-work")
        .join(source.file_stem().unwrap_or_default())
}

pub fn output_frames(ranges: &[Range]) -> i64 {
    ranges.iter().map(|range| range.end - range.start).sum()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn timecode_uses_source_frame_conventions() {
        assert_eq!(timecode(0, 30.0), "00:00:00:00");
        assert_eq!(timecode(105, 30.0), "00:00:03:15");
        assert_eq!(timecode(105, 30.0).len(), 11);
        assert_eq!(timecode(90_000, 30.0), "00:50:00:00");
    }
}
