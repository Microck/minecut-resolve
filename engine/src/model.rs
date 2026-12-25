use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::BTreeMap;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum SignalMode {
    #[serde(rename = "audio+visual")]
    AudioVisual,
    #[serde(rename = "audio-only")]
    AudioOnly,
    #[serde(rename = "visual-only")]
    VisualOnly,
}

impl SignalMode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::AudioVisual => "audio+visual",
            Self::AudioOnly => "audio-only",
            Self::VisualOnly => "visual-only",
        }
    }

    pub fn parse(value: &str) -> Result<Self, String> {
        match value {
            "audio+visual" => Ok(Self::AudioVisual),
            "audio-only" => Ok(Self::AudioOnly),
            "visual-only" => Ok(Self::VisualOnly),
            _ => Err(format!("invalid --signal-mode: {value}")),
        }
    }
}

#[derive(Clone, Debug)]
pub struct DetectParams {
    pub min_score: f64,
    pub audio_sensitivity: f64,
    pub min_gap_frames: i64,
    pub signal_mode: SignalMode,
    pub rms_sensitivity: f64,
    pub rms_floor_db: f64,
    pub onset_lookback_hops: usize,
    pub onset_margin_db: f64,
}

impl Default for DetectParams {
    fn default() -> Self {
        Self {
            min_score: 0.85,
            audio_sensitivity: 6.0,
            min_gap_frames: 5,
            signal_mode: SignalMode::AudioVisual,
            rms_sensitivity: 0.75,
            rms_floor_db: 6.0,
            onset_lookback_hops: 18,
            onset_margin_db: 2.0,
        }
    }
}

#[derive(Clone, Debug)]
pub struct CutParams {
    pub before_frames: i64,
    pub after_frames: i64,
    pub remove_duplicates: bool,
    pub duplicate_winner: String,
    pub keep_every: usize,
    pub keep_offset: usize,
    pub min_source_gap_frames: i64,
    pub max_clips: usize,
    pub max_clips_mode: String,
    pub max_seconds: f64,
    pub reverse: bool,
}

impl Default for CutParams {
    fn default() -> Self {
        Self {
            before_frames: 12,
            after_frames: 30,
            remove_duplicates: true,
            duplicate_winner: "score".into(),
            keep_every: 1,
            keep_offset: 0,
            min_source_gap_frames: 0,
            max_clips: 0,
            max_clips_mode: "first".into(),
            max_seconds: 0.0,
            reverse: false,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Candidate {
    pub frame: i64,
    pub score: f64,
    pub audio_score: f64,
    pub visual_score: f64,
    pub visual_raw: f64,
    pub flux: f64,
    pub signal: SignalMode,
    pub accepted: bool,
    pub reason: String,
    #[serde(skip)]
    pub raw_audio_score: f64,
    #[serde(skip)]
    pub raw_visual_score: f64,
    #[serde(skip)]
    pub raw_visual_raw: f64,
    #[serde(skip)]
    pub raw_flux: f64,
}

impl Candidate {
    #[allow(clippy::too_many_arguments)]
    pub fn new(
        frame: i64,
        score: f64,
        audio_score: f64,
        visual_score: f64,
        visual_raw: f64,
        flux: f64,
        signal: SignalMode,
        accepted: bool,
        reason: String,
    ) -> Self {
        Self {
            frame,
            score: python_round(score, 4),
            audio_score: python_round(audio_score, 4),
            visual_score: python_round(visual_score, 4),
            visual_raw: python_round(visual_raw, 4),
            flux: python_round(flux, 4),
            signal,
            accepted,
            reason,
            raw_audio_score: audio_score,
            raw_visual_score: visual_score,
            raw_visual_raw: visual_raw,
            raw_flux: flux,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Range {
    pub start: i64,
    pub end: i64,
    pub event_frame: i64,
    pub event_index: usize,
    pub score: f64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Stats {
    pub candidates: usize,
    pub matched: usize,
    pub clips: usize,
    pub output_frames: i64,
    pub output_seconds: f64,
    pub duplicates_removed: usize,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Fps {
    pub num: i64,
    pub den: i64,
    pub value: f64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct AnalyzedRange {
    pub start: i64,
    pub end: i64,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Plan {
    pub schema_version: u32,
    pub plan_id: String,
    pub source_path: String,
    pub source_name: String,
    pub fps: Fps,
    pub frame_count: i64,
    pub width: i64,
    pub height: i64,
    pub duration_seconds: f64,
    pub analyzed_range: AnalyzedRange,
    pub audio_stream_index: Option<i64>,
    pub before_frames: i64,
    pub after_frames: i64,
    pub params: BTreeMap<String, Value>,
    pub events: Vec<Candidate>,
    pub candidates: Vec<Candidate>,
    pub ranges: Vec<Range>,
    pub stats: Stats,
}

pub fn python_round(value: f64, digits: i32) -> f64 {
    if !value.is_finite() {
        return value;
    }
    // Rust and Python both use correctly-rounded decimal formatting here.
    // Scaling first would mis-round values such as Python's round(2.675, 2).
    format!("{value:.precision$}", precision = digits as usize)
        .parse()
        .expect("formatted float parses")
}

#[cfg(test)]
mod tests {
    use super::python_round;

    #[test]
    fn decimal_rounding_matches_python() {
        assert_eq!(python_round(2.675, 2), 2.67);
        assert_eq!(python_round(0.12345, 4), 0.1235);
    }
}
