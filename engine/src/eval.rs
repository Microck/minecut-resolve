use crate::model::python_round;
use crate::num::{round_ties_even, seconds_to_frames};
use serde::Serialize;
use serde_json::Value;
use std::collections::BTreeSet;
use std::fs;
use std::path::Path;

fn entry_frame(entry: &Value, fps: f64) -> Option<i64> {
    match entry {
        Value::Bool(_) | Value::Null | Value::Array(_) => None,
        Value::Number(number) => {
            if let Some(value) = number.as_i64() {
                Some(value)
            } else if let Some(value) = number.as_u64() {
                Some(value as i64)
            } else {
                let value = number.as_f64()?;
                Some(if value.fract() == 0.0 {
                    value as i64
                } else {
                    seconds_to_frames(value, fps)
                })
            }
        }
        Value::String(text) => string_frame(text, fps),
        Value::Object(object) => {
            for key in ["frame", "frame_number", "source_frame", "f"] {
                if let Some(value) = object.get(key) {
                    return entry_frame(value, fps);
                }
            }
            for key in [
                "time_seconds",
                "time",
                "timestamp",
                "t",
                "seconds",
                "start_seconds",
            ] {
                if let Some(value) = object.get(key) {
                    let seconds = match value {
                        Value::Number(number) => number.as_f64(),
                        Value::String(text) => text.parse().ok(),
                        _ => None,
                    }?;
                    return Some(seconds_to_frames(seconds, fps));
                }
            }
            for key in ["timecode", "tc"] {
                if let Some(value) = object.get(key) {
                    return string_frame(&value.to_string().trim_matches('"').to_string(), fps);
                }
            }
            None
        }
    }
}

fn string_frame(text: &str, fps: f64) -> Option<i64> {
    let text = text.trim();
    if text.contains(':') {
        let parts: Vec<&str> = text.split(':').collect();
        if parts.len() != 4 {
            return None;
        }
        let values: Option<Vec<i64>> = parts
            .iter()
            .map(|part| part.parse::<f64>().ok().map(|value| value as i64))
            .collect();
        let values = values?;
        let [hours, minutes, seconds, frames] = values.as_slice() else {
            return None;
        };
        return Some(
            ((hours * 60 + minutes) * 60 + seconds) * round_ties_even(fps) as i64 + frames,
        );
    }
    let value = text.parse::<f64>().ok()?;
    Some(if value.fract() == 0.0 {
        value as i64
    } else {
        seconds_to_frames(value, fps)
    })
}

pub fn load_truth(path: &Path, fps: f64) -> Result<Vec<i64>, String> {
    let data: Value = serde_json::from_slice(
        &fs::read(path).map_err(|error| format!("could not read {}: {error}", path.display()))?,
    )
    .map_err(|error| format!("invalid truth JSON {}: {error}", path.display()))?;
    let entries = if let Value::Array(entries) = &data {
        entries.clone()
    } else if let Value::Object(object) = &data {
        ["breaks", "events", "frames", "timestamps", "labels"]
            .iter()
            .find_map(|key| object.get(*key).and_then(Value::as_array))
            .cloned()
            .unwrap_or_default()
    } else {
        Vec::new()
    };
    let frames: BTreeSet<i64> = entries
        .iter()
        .filter_map(|entry| entry_frame(entry, fps))
        .filter(|frame| *frame >= 0)
        .collect();
    Ok(frames.into_iter().collect())
}

pub fn match_events(predicted: &[i64], truth: &[i64], tolerance: i64) -> Vec<(i64, i64, i64)> {
    let mut ordered: Vec<(usize, i64)> = truth.iter().copied().enumerate().collect();
    ordered.sort_by_key(|(index, frame)| (*frame, *index));
    let frames: Vec<i64> = ordered.iter().map(|(_, frame)| *frame).collect();
    let mut used = BTreeSet::new();
    let mut pairs = Vec::new();
    for prediction in predicted {
        let low = frames.partition_point(|frame| *frame < prediction - tolerance);
        let high = frames.partition_point(|frame| *frame <= prediction + tolerance);
        let mut best: Option<(i64, usize, i64)> = None;
        for position in low..high {
            let (original_index, wanted) = ordered[position];
            if used.contains(&original_index) {
                continue;
            }
            let error = (prediction - wanted).abs();
            let candidate = (error, original_index, wanted);
            if best.is_none_or(|current| candidate < current) {
                best = Some(candidate);
            }
        }
        if let Some((_, original_index, wanted)) = best {
            used.insert(original_index);
            pairs.push((*prediction, wanted, prediction - wanted));
        }
    }
    pairs
}

#[derive(Clone, Debug, Serialize)]
pub struct Match {
    pub predicted_frame: i64,
    pub truth_frame: i64,
    pub error_frames: i64,
}

#[derive(Clone, Debug, Serialize)]
pub struct Report {
    pub tolerance_frames: i64,
    pub predicted: usize,
    pub truth: usize,
    pub matched: usize,
    pub false_positives: usize,
    pub false_negatives: usize,
    pub precision: f64,
    pub recall: f64,
    pub f1: f64,
    pub mean_abs_error_frames: Option<f64>,
    pub max_abs_error_frames: Option<i64>,
    pub matches: Vec<Match>,
    pub unmatched_predicted: Vec<i64>,
    pub unmatched_truth: Vec<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub clip: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub truth_file: Option<String>,
}

pub fn evaluate(predicted: &[i64], truth: &[i64], tolerance: i64) -> Report {
    let matches = match_events(predicted, truth, tolerance);
    let matched = matches.len();
    let false_positives = predicted.len() - matched;
    let false_negatives = truth.len() - matched;
    let precision = if matched + false_positives > 0 {
        matched as f64 / (matched + false_positives) as f64
    } else {
        0.0
    };
    let recall = if matched + false_negatives > 0 {
        matched as f64 / (matched + false_negatives) as f64
    } else {
        0.0
    };
    let errors: Vec<i64> = matches.iter().map(|(_, _, error)| error.abs()).collect();
    let matched_predicted: BTreeSet<i64> = matches
        .iter()
        .map(|(prediction, _, _)| *prediction)
        .collect();
    let matched_truth: BTreeSet<i64> = matches.iter().map(|(_, wanted, _)| *wanted).collect();
    let predicted_set: BTreeSet<i64> = predicted.iter().copied().collect();
    let truth_set: BTreeSet<i64> = truth.iter().copied().collect();
    Report {
        tolerance_frames: tolerance,
        predicted: predicted.len(),
        truth: truth.len(),
        matched,
        false_positives,
        false_negatives,
        precision: python_round(precision, 4),
        recall: python_round(recall, 4),
        f1: if precision + recall > 0.0 {
            python_round(2.0 * precision * recall / (precision + recall), 4)
        } else {
            0.0
        },
        mean_abs_error_frames: if errors.is_empty() {
            None
        } else {
            Some(python_round(
                errors.iter().sum::<i64>() as f64 / errors.len() as f64,
                3,
            ))
        },
        max_abs_error_frames: errors.iter().copied().max(),
        matches: matches
            .iter()
            .map(|(prediction, wanted, error)| Match {
                predicted_frame: *prediction,
                truth_frame: *wanted,
                error_frames: *error,
            })
            .collect(),
        unmatched_predicted: predicted_set
            .difference(&matched_predicted)
            .copied()
            .collect(),
        unmatched_truth: truth_set.difference(&matched_truth).copied().collect(),
        clip: None,
        truth_file: None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn truth_accepts_floats_objects_and_timecodes() {
        let path = std::env::temp_dir().join(format!("minecut-truth-{}.json", std::process::id()));
        fs::write(
            &path,
            "[123.0,2.5,{\"frame\":12},{\"time_seconds\":2.0},{\"timecode\":\"00:00:03:15\"}]",
        )
        .unwrap();
        assert_eq!(load_truth(&path, 30.0).unwrap(), [12, 60, 75, 105, 123]);
        fs::remove_file(path).unwrap();
    }

    #[test]
    fn evaluate_counts_within_tolerance() {
        let report = evaluate(&[101, 202, 999], &[100, 205], 3);
        assert_eq!(report.matched, 2);
        assert_eq!(report.false_positives, 1);
        assert_eq!(report.false_negatives, 0);
        assert_eq!(report.precision, 0.6667);
        assert_eq!(report.recall, 1.0);
        assert_eq!(report.unmatched_predicted, [999]);
    }

    #[test]
    fn matching_is_one_to_one() {
        let report = evaluate(&[100, 101], &[100], 3);
        assert_eq!(report.matched, 1);
        assert_eq!(report.false_positives, 1);
    }
}
