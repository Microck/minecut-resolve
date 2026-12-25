use crate::audio::{decode_audio_features, pick_loudest_audio_stream};
use crate::detect::{detect_events, form_cuts, HOPS_PER_SECOND};
use crate::eval::{evaluate, load_truth, Report};
use crate::model::{AnalyzedRange, CutParams, DetectParams, Fps, Plan, SignalMode, Stats};
use crate::num::{round_ties_even, seconds_to_frames};
use crate::plan::{
    default_out_dir, load_plan, output_frames, write_events_csv, write_json, write_otio,
};
use crate::probe::{check_cfr, probe_file, ProbeResult};
use crate::visual::visual_scores;
use serde_json::Value;
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet};
use std::env;
use std::fs;
use std::path::{Path, PathBuf};
use std::thread;

const PARAM_NAMES: [&str; 21] = [
    "unit",
    "before",
    "after",
    "min_score",
    "min_gap",
    "audio_sensitivity",
    "rms_sensitivity",
    "rms_floor_db",
    "onset_lookback",
    "onset_margin_db",
    "remove_duplicates",
    "duplicate_winner",
    "keep_every",
    "keep_offset",
    "min_source_gap",
    "max_clips",
    "max_clips_mode",
    "max_seconds",
    "audio_track",
    "signal_mode",
    "reverse",
];

#[derive(Clone, Debug)]
struct Options {
    positionals: Vec<String>,
    values: BTreeMap<String, String>,
    flags: BTreeSet<String>,
}

impl Options {
    fn parse(arguments: &[String]) -> Result<Self, String> {
        let mut result = Self {
            positionals: Vec::new(),
            values: BTreeMap::new(),
            flags: BTreeSet::new(),
        };
        let value_options: BTreeSet<&str> = [
            "start",
            "end",
            "out",
            "ffmpeg",
            "ffprobe",
            "unit",
            "before",
            "after",
            "min-score",
            "min-gap",
            "audio-sensitivity",
            "rms-sensitivity",
            "rms-floor-db",
            "onset-lookback",
            "onset-margin-db",
            "duplicate-winner",
            "keep-every",
            "keep-offset",
            "min-source-gap",
            "max-clips",
            "max-clips-mode",
            "max-seconds",
            "audio-track",
            "signal-mode",
            "config",
            "tolerance",
            "plan",
        ]
        .into_iter()
        .collect();
        let flag_options: BTreeSet<&str> = [
            "otio",
            "skip-cfr-check",
            "remove-duplicates",
            "no-remove-duplicates",
            "reverse",
            "no-reverse",
            "help",
        ]
        .into_iter()
        .collect();
        let mut index = 0;
        while index < arguments.len() {
            let argument = &arguments[index];
            if argument == "--" {
                result
                    .positionals
                    .extend(arguments[index + 1..].iter().cloned());
                break;
            }
            if let Some(option) = argument.strip_prefix("--") {
                let (name, inline_value) = option
                    .split_once('=')
                    .map(|(name, value)| (name, Some(value.to_string())))
                    .unwrap_or((option, None));
                if value_options.contains(name) {
                    let value = match inline_value {
                        Some(value) => value,
                        None => {
                            index += 1;
                            arguments
                                .get(index)
                                .ok_or_else(|| format!("argument --{name}: expected one argument"))?
                                .clone()
                        }
                    };
                    result.values.insert(name.replace('-', "_"), value);
                } else if flag_options.contains(name) {
                    if inline_value.is_some() {
                        return Err(format!("argument --{name}: ignored explicit argument"));
                    }
                    result.flags.insert(name.replace('-', "_"));
                } else {
                    return Err(format!("unrecognized argument: {argument}"));
                }
            } else if argument.starts_with('-') && argument.parse::<f64>().is_err() {
                return Err(format!("unrecognized argument: {argument}"));
            } else {
                result.positionals.push(argument.clone());
            }
            index += 1;
        }
        Ok(result)
    }

    fn value(&self, name: &str) -> Option<&str> {
        self.values.get(name).map(String::as_str)
    }

    fn flag(&self, name: &str) -> bool {
        self.flags.contains(name)
    }
}

fn default_params() -> BTreeMap<String, Value> {
    let mut params = BTreeMap::new();
    params.insert("unit".into(), Value::String("seconds".into()));
    params.insert("before".into(), json_number(0.20));
    params.insert("after".into(), json_number(0.50));
    params.insert("min_score".into(), json_number(0.85));
    params.insert("min_gap".into(), json_number(0.08));
    params.insert("audio_sensitivity".into(), json_number(6.0));
    params.insert("rms_sensitivity".into(), json_number(0.75));
    params.insert("rms_floor_db".into(), json_number(6.0));
    params.insert("onset_lookback".into(), json_number(18.0 / HOPS_PER_SECOND));
    params.insert("onset_margin_db".into(), json_number(2.0));
    params.insert("remove_duplicates".into(), Value::Bool(true));
    params.insert("duplicate_winner".into(), Value::String("score".into()));
    params.insert("keep_every".into(), Value::Number(1.into()));
    params.insert("keep_offset".into(), Value::Number(0.into()));
    params.insert("min_source_gap".into(), json_number(0.0));
    params.insert("max_clips".into(), Value::Number(0.into()));
    params.insert("max_clips_mode".into(), Value::String("first".into()));
    params.insert("max_seconds".into(), json_number(0.0));
    params.insert("audio_track".into(), Value::String("auto".into()));
    params.insert("signal_mode".into(), Value::String("audio+visual".into()));
    params.insert("reverse".into(), Value::Bool(false));
    params
}

fn json_number(value: f64) -> Value {
    serde_json::Number::from_f64(value)
        .map(Value::Number)
        .unwrap_or(Value::Null)
}

fn load_config(path: Option<&str>) -> Result<BTreeMap<String, Value>, String> {
    let Some(path) = path else {
        return Ok(BTreeMap::new());
    };
    let expanded = expand_user(path);
    let data: Value = serde_json::from_slice(
        &fs::read(&expanded)
            .map_err(|error| format!("could not read config {}: {error}", expanded.display()))?,
    )
    .map_err(|error| format!("invalid config JSON {}: {error}", expanded.display()))?;
    let object = data
        .as_object()
        .ok_or_else(|| format!("Config must be a JSON object: {path}"))?;
    Ok(object
        .iter()
        .filter(|(key, _)| PARAM_NAMES.contains(&key.as_str()) || *key == "reverse")
        .map(|(key, value)| (key.clone(), value.clone()))
        .collect())
}

fn cli_params(options: &Options) -> Result<BTreeMap<String, Value>, String> {
    let mut params = BTreeMap::new();
    for (name, value) in &options.values {
        if !PARAM_NAMES.contains(&name.as_str()) {
            continue;
        }
        let parsed =
            match name.as_str() {
                "unit" | "duplicate_winner" | "max_clips_mode" | "signal-mode" | "signal_mode" => {
                    Value::String(value.clone())
                }
                "audio_track" if value == "auto" => Value::String(value.clone()),
                "audio_track" => value
                    .parse::<i64>()
                    .map(|number| Value::Number(number.into()))
                    .unwrap_or_else(|_| Value::String(value.clone())),
                "remove_duplicates" => Value::Bool(value == "true"),
                "keep_every" | "keep_offset" | "max_clips" => Value::Number(
                    value
                        .parse::<i64>()
                        .map_err(|_| {
                            format!("invalid integer for --{}: {value}", name.replace('_', "-"))
                        })?
                        .into(),
                ),
                _ => json_number(value.parse::<f64>().map_err(|_| {
                    format!("invalid float for --{}: {value}", name.replace('_', "-"))
                })?),
            };
        params.insert(name.clone(), parsed);
    }
    if options.flag("remove_duplicates") {
        params.insert("remove_duplicates".into(), Value::Bool(true));
    }
    if options.flag("no_remove_duplicates") {
        params.insert("remove_duplicates".into(), Value::Bool(false));
    }
    if options.flag("reverse") {
        params.insert("reverse".into(), Value::Bool(true));
    }
    if options.flag("no_reverse") {
        params.insert("reverse".into(), Value::Bool(false));
    }
    Ok(params)
}

fn effective_params(options: &Options) -> Result<BTreeMap<String, Value>, String> {
    let mut params = load_config(options.value("config"))?;
    params.extend(cli_params(options)?);
    Ok(params)
}

fn expand_user(text: &str) -> PathBuf {
    if let Some(rest) = text.strip_prefix("~/") {
        if let Some(home) = env::var_os("HOME") {
            return PathBuf::from(home).join(rest);
        }
    }
    PathBuf::from(text)
}

fn find_tool(name: &str, explicit: Option<&str>) -> Result<String, String> {
    if let Some(explicit) = explicit {
        return Ok(explicit.into());
    }
    if let Some(paths) = env::var_os("PATH") {
        for directory in env::split_paths(&paths) {
            let candidate = directory.join(name);
            if candidate.is_file() {
                return Ok(candidate.to_string_lossy().into_owned());
            }
        }
    }
    for directory in ["/opt/homebrew/bin", "/usr/local/bin"] {
        let candidate = Path::new(directory).join(name);
        if candidate.is_file() {
            return Ok(candidate.to_string_lossy().into_owned());
        }
    }
    Err(format!(
        "Cannot find {name}. Install ffmpeg (Homebrew) or pass its path."
    ))
}

fn param_f64(params: &BTreeMap<String, Value>, name: &str) -> Result<f64, String> {
    match params.get(name) {
        Some(Value::Number(number)) => number
            .as_f64()
            .ok_or_else(|| format!("{name} must be a number")),
        Some(Value::String(text)) => text.parse().map_err(|_| format!("{name} must be a number")),
        Some(_) => Err(format!("{name} must be a number")),
        None => Err(format!("missing parameter {name}")),
    }
}

fn param_i64(params: &BTreeMap<String, Value>, name: &str) -> Result<i64, String> {
    match params.get(name) {
        Some(Value::Number(number)) => number
            .as_i64()
            .or_else(|| number.as_f64().map(|value| value as i64))
            .ok_or_else(|| format!("{name} must be an integer")),
        Some(Value::String(text)) => text
            .parse()
            .map_err(|_| format!("{name} must be an integer")),
        _ => Err(format!("{name} must be an integer")),
    }
}

fn param_bool(params: &BTreeMap<String, Value>, name: &str) -> Result<bool, String> {
    match params.get(name) {
        Some(Value::Bool(value)) => Ok(*value),
        Some(Value::Number(number)) => Ok(number.as_f64().unwrap_or(0.0) != 0.0),
        Some(Value::String(text)) => Ok(!text.is_empty()),
        _ => Err(format!("{name} must be a boolean")),
    }
}

fn param_string<'a>(params: &'a BTreeMap<String, Value>, name: &str) -> Result<&'a str, String> {
    params
        .get(name)
        .and_then(Value::as_str)
        .ok_or_else(|| format!("{name} must be a string"))
}

fn to_frames(value: f64, unit: &str, fps: f64) -> i64 {
    if unit == "frames" {
        round_ties_even(value) as i64
    } else {
        seconds_to_frames(value, fps)
    }
}

fn choose_audio_stream(
    probe: &ProbeResult,
    ffmpeg: &str,
    audio_track: &Value,
    start_s: f64,
    duration_s: f64,
    decode_audio: bool,
) -> Result<(Option<i64>, Option<String>), String> {
    let usable: Vec<_> = probe
        .audio_streams
        .iter()
        .filter(|stream| (1..=2).contains(&stream.channels))
        .collect();
    if usable.is_empty() {
        return Ok((
            None,
            Some(
                if probe.audio_streams.is_empty() {
                    "no audio stream; visual-only analysis used"
                } else {
                    "source audio is not mono/stereo; visual-only analysis used"
                }
                .into(),
            ),
        ));
    }
    let automatic = match audio_track {
        Value::String(text) => text == "auto",
        _ => false,
    };
    if !automatic {
        let wanted = match audio_track {
            Value::Number(number) => number.as_i64().unwrap_or(-1),
            Value::String(text) => text.parse().unwrap_or(-1),
            _ => -1,
        };
        let selected = usable
            .iter()
            .find(|stream| stream.index == wanted)
            .ok_or_else(|| {
                format!(
                    "Audio track {wanted} is not a mono/stereo stream in {}. Available indexes: {:?}",
                    probe.path.display(),
                    usable.iter().map(|stream| stream.index).collect::<Vec<_>>()
                )
            })?;
        return Ok((Some(selected.index), None));
    }
    if usable.len() == 1 {
        return Ok((Some(usable[0].index), None));
    }
    if !decode_audio {
        return Ok((
            Some(usable[0].index),
            Some("first audio stream recorded; visual-only mode does not decode audio".into()),
        ));
    }
    let indices: Vec<i64> = usable.iter().map(|stream| stream.index).collect();
    let picked = pick_loudest_audio_stream(
        &probe.path,
        ffmpeg,
        &indices,
        start_s,
        60.0_f64.min(duration_s.max(1.0)),
    )?;
    match picked {
        Some(index) => Ok((
            Some(index),
            Some(format!(
                "audio stream {index} selected as loudest of {indices:?}"
            )),
        )),
        None => Ok((
            Some(usable[0].index),
            Some("all audio streams probed silent; first stream used".into()),
        )),
    }
}

#[derive(Clone, Debug)]
pub struct AnalyzeOptions {
    pub source: PathBuf,
    pub start: Option<i64>,
    pub end: Option<i64>,
    pub out_dir: Option<PathBuf>,
    pub params: BTreeMap<String, Value>,
    pub ffmpeg: Option<String>,
    pub ffprobe: Option<String>,
    pub skip_cfr_check: bool,
    pub write_otio: bool,
}

pub struct Analysis {
    pub plan: Plan,
    pub out_dir: PathBuf,
}

pub fn analyze_file(options: &AnalyzeOptions) -> Result<Analysis, String> {
    let mut params = default_params();
    let overrides: Vec<(String, Value)> = options
        .params
        .iter()
        .filter(|(key, _)| params.contains_key(*key))
        .map(|(key, value)| (key.clone(), value.clone()))
        .collect();
    params.extend(overrides);
    let ffmpeg = find_tool("ffmpeg", options.ffmpeg.as_deref())?;
    let ffprobe = find_tool("ffprobe", options.ffprobe.as_deref())?;
    let probe = probe_file(&options.source, &ffprobe)?;
    let fps = probe.fps();
    let range_start = options.start.unwrap_or(0);
    let mut range_end = options.end.unwrap_or(probe.nb_frames);
    if probe.nb_frames > 0 {
        range_end = range_end.min(probe.nb_frames);
    }
    if range_end <= range_start {
        return Err(format!(
            "Empty analyzed range [{range_start}, {range_end}) for {} ({} frames).",
            probe.path.display(),
            probe.nb_frames
        ));
    }
    let start_s = range_start as f64 / fps;
    let range_duration_s = (range_end - range_start) as f64 / fps;
    if !options.skip_cfr_check {
        check_cfr(
            &probe.path,
            &ffprobe,
            fps,
            probe.video_stream_index,
            0.5,
            start_s,
            Some(range_duration_s),
        )?;
    }
    let requested_mode = SignalMode::parse(param_string(&params, "signal_mode")?)?;
    let (audio_index, audio_note) = choose_audio_stream(
        &probe,
        &ffmpeg,
        params.get("audio_track").unwrap(),
        start_s,
        range_duration_s,
        requested_mode != SignalMode::VisualOnly,
    )?;
    let mut effective_mode = requested_mode;
    if audio_index.is_none() && requested_mode == SignalMode::AudioOnly {
        return Err("audio-only analysis requires an audio stream".into());
    }
    if audio_index.is_none() && requested_mode == SignalMode::AudioVisual {
        effective_mode = SignalMode::VisualOnly;
    }
    let need_audio = audio_index.is_some()
        && matches!(
            effective_mode,
            SignalMode::AudioVisual | SignalMode::AudioOnly
        );
    let need_visual = matches!(
        effective_mode,
        SignalMode::AudioVisual | SignalMode::VisualOnly
    );

    let (features, visual) = if need_audio && need_visual {
        let audio_path = probe.path.clone();
        let audio_ffmpeg = ffmpeg.clone();
        let audio_index_value = audio_index.unwrap();
        let audio_thread = thread::spawn(move || {
            decode_audio_features(
                &audio_path,
                &audio_ffmpeg,
                audio_index_value,
                start_s,
                Some(range_duration_s),
            )
        });
        let visual_result = visual_scores(
            &probe.path,
            &ffmpeg,
            probe.width,
            probe.height,
            probe.video_stream_index,
            start_s,
            range_end - range_start,
        );
        let audio_result = audio_thread
            .join()
            .map_err(|_| "audio decoder thread panicked".to_string())?;
        (Some(audio_result?), Some(visual_result?))
    } else {
        let features = if need_audio {
            Some(decode_audio_features(
                &probe.path,
                &ffmpeg,
                audio_index.unwrap(),
                start_s,
                Some(range_duration_s),
            )?)
        } else {
            None
        };
        let visual = if need_visual {
            Some(visual_scores(
                &probe.path,
                &ffmpeg,
                probe.width,
                probe.height,
                probe.video_stream_index,
                start_s,
                range_end - range_start,
            )?)
        } else {
            None
        };
        (features, visual)
    };

    let unit = param_string(&params, "unit")?;
    if !matches!(unit, "frames" | "seconds") {
        return Err(format!("invalid --unit: {unit}"));
    }
    let before_frames = to_frames(param_f64(&params, "before")?, unit, fps);
    let after_frames = to_frames(param_f64(&params, "after")?, unit, fps);
    let min_gap_frames = seconds_to_frames(param_f64(&params, "min_gap")?, fps).max(1);
    let detect_params = DetectParams {
        min_score: param_f64(&params, "min_score")?,
        audio_sensitivity: param_f64(&params, "audio_sensitivity")?,
        min_gap_frames,
        signal_mode: effective_mode,
        rms_sensitivity: param_f64(&params, "rms_sensitivity")?,
        rms_floor_db: param_f64(&params, "rms_floor_db")?,
        onset_lookback_hops: (round_ties_even(
            param_f64(&params, "onset_lookback")? * HOPS_PER_SECOND,
        ) as i64)
            .max(1) as usize,
        onset_margin_db: param_f64(&params, "onset_margin_db")?,
    };
    let (events, candidates) = detect_events(
        range_start,
        range_end,
        fps,
        features.as_ref().map(|features| features.flux.as_slice()),
        features
            .as_ref()
            .map(|features| features.hop_times_s.as_slice()),
        visual.as_deref(),
        &detect_params,
        features.as_ref().map(|features| features.rms.as_slice()),
    )?;
    let duplicate_winner = param_string(&params, "duplicate_winner")?.to_string();
    if !matches!(duplicate_winner.as_str(), "score" | "first" | "last") {
        return Err(format!("invalid --duplicate-winner: {duplicate_winner}"));
    }
    let max_clips_mode = param_string(&params, "max_clips_mode")?.to_string();
    if !matches!(max_clips_mode.as_str(), "first" | "spread") {
        return Err(format!("invalid --max-clips-mode: {max_clips_mode}"));
    }
    let cut_params = CutParams {
        before_frames,
        after_frames,
        remove_duplicates: param_bool(&params, "remove_duplicates")?,
        duplicate_winner,
        keep_every: param_i64(&params, "keep_every")?.max(1) as usize,
        keep_offset: param_i64(&params, "keep_offset")?.max(0) as usize,
        min_source_gap_frames: seconds_to_frames(param_f64(&params, "min_source_gap")?, fps),
        max_clips: param_i64(&params, "max_clips")?.max(0) as usize,
        max_clips_mode,
        max_seconds: param_f64(&params, "max_seconds")?,
        reverse: param_bool(&params, "reverse")?,
    };
    let (ranges, dropped, duplicates_removed) =
        form_cuts(&events, range_start, range_end, fps, &cut_params);
    let out_dir = options
        .out_dir
        .clone()
        .unwrap_or_else(|| default_out_dir(&probe.path));
    fs::create_dir_all(&out_dir)
        .map_err(|error| format!("could not create {}: {error}", out_dir.display()))?;
    let plan_id_source = format!(
        "{}:{range_start}:{range_end}:{fps:.6}",
        probe.path.file_name().unwrap_or_default().to_string_lossy()
    );
    let plan_id = format!("{:x}", Sha256::digest(plan_id_source.as_bytes()))[..12].to_string();
    if let Some(note) = audio_note {
        params.insert("audio_note".into(), Value::String(note));
    }
    params.insert(
        "signal_mode".into(),
        Value::String(effective_mode.as_str().into()),
    );
    let output_frame_count = output_frames(&ranges);
    let plan = Plan {
        schema_version: 1,
        plan_id,
        source_path: probe.path.to_string_lossy().into_owned(),
        source_name: probe
            .path
            .file_name()
            .unwrap_or_default()
            .to_string_lossy()
            .into_owned(),
        fps: Fps {
            num: probe.fps_num,
            den: probe.fps_den,
            value: fps,
        },
        frame_count: probe.nb_frames,
        width: probe.width,
        height: probe.height,
        duration_seconds: probe.duration_s,
        analyzed_range: AnalyzedRange {
            start: range_start,
            end: range_end,
        },
        audio_stream_index: audio_index,
        before_frames,
        after_frames,
        params: params.clone(),
        stats: Stats {
            candidates: candidates.len(),
            matched: events.len(),
            clips: ranges.len(),
            output_frames: output_frame_count,
            output_seconds: python_output_seconds(output_frame_count, fps),
            duplicates_removed,
        },
        events,
        candidates,
        ranges,
    };
    write_json(&out_dir.join("plan.json"), &plan)?;
    let kept: BTreeSet<usize> = plan.ranges.iter().map(|range| range.event_index).collect();
    write_events_csv(
        &out_dir.join("events.csv"),
        &plan.candidates,
        &kept,
        &dropped,
        fps,
    )?;
    write_json(&out_dir.join("minecut.json"), &params)?;
    if options.write_otio {
        write_otio(
            &out_dir.join("minecut.otio"),
            &format!(
                "minecut - Break ({})",
                probe.path.file_stem().unwrap_or_default().to_string_lossy()
            ),
            &probe.path,
            &plan.ranges,
            fps,
        )?;
    }
    Ok(Analysis { plan, out_dir })
}

fn python_output_seconds(frames: i64, fps: f64) -> f64 {
    crate::model::python_round(frames as f64 / fps, 3)
}

fn plural(count: usize, word: &str) -> String {
    if count == 1 {
        format!("{count} {word}")
    } else {
        format!("{count} {word}s")
    }
}

fn print_analyze(analysis: &Analysis) {
    let stats = &analysis.plan.stats;
    println!(
        "Found {} ({} frames before, {} after). {} removed.",
        plural(stats.matched, "break"),
        analysis.plan.before_frames,
        analysis.plan.after_frames,
        plural(stats.duplicates_removed, "duplicate")
    );
    println!("Plan: {}", analysis.out_dir.join("plan.json").display());
    println!("Next: in Resolve, open the clip, then run Workspace > Scripts > Edit > minecut.");
}

fn print_eval(report: &Report, out_path: &Path) {
    println!(
        "Precision {:.3}  Recall {:.3}  F1 {:.3}  (matched {}/{} truth, {} predicted, tolerance ±{} frames)",
        report.precision,
        report.recall,
        report.f1,
        report.matched,
        report.truth,
        report.predicted,
        report.tolerance_frames
    );
    if let Some(mean) = report.mean_abs_error_frames {
        println!(
            "Timing error: mean {} frames, max {} frames",
            mean,
            report.max_abs_error_frames.unwrap_or(0)
        );
    }
    println!("Report: {}", out_path.display());
}

fn analyze_options(options: &Options, eval: bool) -> Result<AnalyzeOptions, String> {
    let expected = if eval { 2 } else { 1 };
    if options.positionals.len() != expected {
        return Err(if eval {
            "usage: minecut eval <clip> <truth> [--out DIR]".into()
        } else {
            "usage: minecut analyze <file> [--start F --end F --out DIR]".into()
        });
    }
    let start = options
        .value("start")
        .map(|value| {
            value
                .parse::<i64>()
                .map_err(|_| "invalid --start".to_string())
        })
        .transpose()?;
    let end = options
        .value("end")
        .map(|value| {
            value
                .parse::<i64>()
                .map_err(|_| "invalid --end".to_string())
        })
        .transpose()?;
    Ok(AnalyzeOptions {
        source: PathBuf::from(&options.positionals[0]),
        start,
        end,
        out_dir: options.value("out").map(expand_user),
        params: effective_params(options)?,
        ffmpeg: options.value("ffmpeg").map(str::to_string),
        ffprobe: options.value("ffprobe").map(str::to_string),
        skip_cfr_check: options.flag("skip_cfr_check"),
        write_otio: options.flag("otio"),
    })
}

pub fn main(arguments: &[String]) -> i32 {
    match run(arguments) {
        Ok(()) => 0,
        Err(error) => {
            eprintln!("minecut: {error}");
            1
        }
    }
}

fn run(arguments: &[String]) -> Result<(), String> {
    let Some(command) = arguments.first() else {
        return Err("usage: minecut <analyze|eval> ...".into());
    };
    if command == "--help" || command == "-h" || command == "help" {
        print_help();
        return Ok(());
    }
    if command != "analyze" && command != "eval" {
        return Err(format!("unrecognized command: {command}"));
    }
    let options = Options::parse(&arguments[1..])?;
    let expected_positionals = if command == "eval" { 2 } else { 1 };
    if options.positionals.len() != expected_positionals {
        return Err(if command == "eval" {
            "usage: minecut eval <clip> <truth> [--out DIR]".into()
        } else {
            "usage: minecut analyze <file> [--start F --end F --out DIR]".into()
        });
    }
    if options.flag("help") {
        print_help();
        return Ok(());
    }
    if command == "analyze" {
        let analysis = analyze_file(&analyze_options(&options, false)?)?;
        print_analyze(&analysis);
        return Ok(());
    }

    let tolerance = options
        .value("tolerance")
        .unwrap_or("3")
        .parse::<i64>()
        .map_err(|_| "invalid --tolerance".to_string())?;
    let (analysis, out_dir) = if let Some(plan_path) = options.value("plan") {
        let path = expand_user(plan_path);
        let plan = load_plan(&path)?;
        let out_dir = fs::canonicalize(&path)
            .unwrap_or(path.clone())
            .parent()
            .unwrap_or(Path::new("."))
            .to_path_buf();
        (plan, out_dir)
    } else {
        let analysis = analyze_file(&analyze_options(&options, true)?)?;
        let out_dir = analysis.out_dir.clone();
        (analysis.plan, out_dir)
    };
    let fps = analysis.fps.value;
    let truth_path = PathBuf::from(&options.positionals[1]);
    let truth = load_truth(&truth_path, fps)?;
    let predicted: Vec<i64> = analysis.events.iter().map(|event| event.frame).collect();
    let mut report = evaluate(&predicted, &truth, tolerance);
    report.clip = Some(options.positionals[0].clone());
    report.truth_file = Some(options.positionals[1].clone());
    let out_path = out_dir.join("eval.json");
    write_json(&out_path, &report)?;
    print_eval(&report, &out_path);
    Ok(())
}

fn print_help() {
    println!("Detect block breaks in gameplay footage and write a cut plan.");
    println!("usage: minecut analyze <file> [--start F --end F --out DIR] [params]");
    println!("       minecut eval <clip> <truth> [--tolerance 3] [--plan PLAN --out DIR] [params]");
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use std::process::{Command, Stdio};

    #[test]
    fn resolve_flags_and_boolean_optionals_parse() {
        let arguments = [
            "clip.mp4",
            "--start",
            "10",
            "--end",
            "200",
            "--out",
            "out",
            "--ffmpeg",
            "/bin/ffmpeg",
            "--ffprobe",
            "/bin/ffprobe",
            "--unit",
            "frames",
            "--before",
            "12",
            "--after",
            "30",
            "--min-score",
            "0.85",
            "--keep-every",
            "2",
            "--no-remove-duplicates",
            "--reverse",
        ]
        .map(str::to_string);
        let options = Options::parse(&arguments).unwrap();
        let params = effective_params(&options).unwrap();
        assert_eq!(options.value("start"), Some("10"));
        assert_eq!(options.value("end"), Some("200"));
        assert_eq!(param_f64(&params, "before").unwrap(), 12.0);
        assert_eq!(param_i64(&params, "keep_every").unwrap(), 2);
        assert!(!param_bool(&params, "remove_duplicates").unwrap());
        assert!(param_bool(&params, "reverse").unwrap());
    }

    #[test]
    fn config_is_overridden_only_by_explicit_cli_values() {
        let path = env::temp_dir().join(format!("minecut-config-{}.json", std::process::id()));
        fs::write(&path, r#"{"before": 9, "after": 0.7, "unknown": 4}"#).unwrap();
        let arguments = vec![
            "--config".to_string(),
            path.to_string_lossy().into_owned(),
            "--after".to_string(),
            "0.8".to_string(),
        ];
        let params = effective_params(&Options::parse(&arguments).unwrap()).unwrap();
        assert_eq!(param_f64(&params, "before").unwrap(), 9.0);
        assert_eq!(param_f64(&params, "after").unwrap(), 0.8);
        assert!(!params.contains_key("unknown"));
        fs::remove_file(path).unwrap();
    }

    #[test]
    fn synthetic_bursts_are_detected_and_pan_is_rejected() {
        if Command::new("ffmpeg").arg("-version").output().is_err()
            || Command::new("ffprobe").arg("-version").output().is_err()
        {
            eprintln!("skipping synthetic ffmpeg test: tools unavailable");
            return;
        }
        let root = env::temp_dir().join(format!("minecut-synthetic-{}", std::process::id()));
        let _ = fs::remove_dir_all(&root);
        fs::create_dir_all(&root).unwrap();
        let clip = root.join("synthetic.mkv");
        make_synthetic_clip(&clip);
        let analysis = analyze_file(&AnalyzeOptions {
            source: clip,
            start: None,
            end: None,
            out_dir: Some(root.join("out")),
            params: BTreeMap::new(),
            ffmpeg: None,
            ffprobe: None,
            skip_cfr_check: false,
            write_otio: false,
        })
        .unwrap();
        let frames: Vec<i64> = analysis
            .plan
            .events
            .iter()
            .map(|event| event.frame)
            .collect();
        assert_eq!(frames.len(), 3, "unexpected frames: {frames:?}");
        for (actual, expected) in frames.iter().zip([45, 150, 270]) {
            assert!((actual - expected).abs() <= 1, "frames: {frames:?}");
        }
        assert!(!frames.iter().any(|frame| (180..240).contains(frame)));
        assert_eq!(analysis.plan.stats.matched, 3);
        assert_eq!(analysis.plan.stats.clips, 3);
        assert_eq!(analysis.plan.fps.num, 30);
        assert_eq!(analysis.plan.fps.den, 1);
        let csv = fs::read_to_string(root.join("out/events.csv")).unwrap();
        assert!(csv.contains("frame,timecode,score"));
        fs::remove_dir_all(root).unwrap();
    }

    fn make_synthetic_clip(path: &Path) {
        const FPS: usize = 30;
        const FRAMES: usize = 360;
        const WIDTH: usize = 320;
        const HEIGHT: usize = 240;
        const RATE: usize = 44_100;
        const BREAKS: [usize; 3] = [45, 150, 270];
        let samples = FRAMES / FPS * RATE;
        // Store final PCM for the three reference bursts. The quiet tone and all
        // other samples are generated below; no Python or RNG is needed at test time.
        let mut pcm = vec![0_i16; samples];
        for (index, sample) in pcm.iter_mut().enumerate() {
            let time = index as f64 / RATE as f64;
            let tone = 0.05 * (2.0 * std::f64::consts::PI * 220.0 * time).sin();
            *sample = (tone * 32767.0) as i16;
        }
        let fixture = include_bytes!("../tests/synthetic-bursts.pcm");
        let burst_samples = (0.08 * RATE as f64) as usize;
        for (burst_index, break_frame) in BREAKS.iter().enumerate() {
            let start = break_frame * RATE / FPS;
            for offset in 0..burst_samples {
                let byte = (burst_index * burst_samples + offset) * 2;
                pcm[start + offset] = i16::from_le_bytes([fixture[byte], fixture[byte + 1]]);
            }
        }
        let wav = path.with_extension("wav");
        write_wav(&wav, &pcm, RATE);
        let mut child = Command::new("ffmpeg")
            .args([
                "-y", "-v", "error", "-f", "rawvideo", "-pix_fmt", "gray", "-s",
            ])
            .arg(format!("{WIDTH}x{HEIGHT}"))
            .args(["-r", "30", "-i", "-", "-i"])
            .arg(&wav)
            .args([
                "-map",
                "0:v",
                "-map",
                "1:a",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
                "-c:a",
                "pcm_s16le",
            ])
            .arg(path)
            .stdin(Stdio::piped())
            .spawn()
            .unwrap();
        let mut stdin = child.stdin.take().unwrap();
        let mut pan_offset = 0_usize;
        for frame in 0..FRAMES {
            if (180..240).contains(&frame) {
                pan_offset += 2;
            }
            let mut image = vec![0_u8; WIDTH * HEIGHT];
            for y in 0..HEIGHT {
                for x in 0..WIDTH {
                    let source_x = (x + WIDTH - pan_offset % WIDTH) % WIDTH;
                    image[y * WIDTH + x] = (((source_x / 16) % 2) as u8) * 120 + 40;
                }
            }
            for y in 100..140 {
                for x in 140..180 {
                    image[y * WIDTH + x] = 200;
                }
            }
            if BREAKS.contains(&frame) {
                for y in 100..140 {
                    for x in 140..180 {
                        image[y * WIDTH + x] = 40;
                    }
                }
                for y in 95..145 {
                    for x in 135..185 {
                        image[y * WIDTH + x] = image[y * WIDTH + x].max(230);
                    }
                }
                for y in 110..130 {
                    for x in 245..265 {
                        image[y * WIDTH + x] = 230;
                    }
                }
            } else if BREAKS
                .iter()
                .any(|break_frame| *break_frame < frame && frame <= *break_frame + 1)
            {
                for y in 100..140 {
                    for x in 140..180 {
                        image[y * WIDTH + x] = 40;
                    }
                }
            }
            stdin.write_all(&image).unwrap();
        }
        drop(stdin);
        assert!(child.wait().unwrap().success());
        fs::remove_file(wav).unwrap();
    }

    fn write_wav(path: &Path, samples: &[i16], rate: usize) {
        let data: Vec<u8> = samples
            .iter()
            .flat_map(|sample| sample.to_le_bytes())
            .collect();
        let mut bytes = Vec::new();
        bytes.extend_from_slice(b"RIFF");
        bytes.extend_from_slice(&(36 + data.len() as u32).to_le_bytes());
        bytes.extend_from_slice(b"WAVEfmt ");
        bytes.extend_from_slice(&16_u32.to_le_bytes());
        bytes.extend_from_slice(&1_u16.to_le_bytes());
        bytes.extend_from_slice(&1_u16.to_le_bytes());
        bytes.extend_from_slice(&(rate as u32).to_le_bytes());
        bytes.extend_from_slice(&(rate as u32 * 2).to_le_bytes());
        bytes.extend_from_slice(&2_u16.to_le_bytes());
        bytes.extend_from_slice(&16_u16.to_le_bytes());
        bytes.extend_from_slice(b"data");
        bytes.extend_from_slice(&(data.len() as u32).to_le_bytes());
        bytes.extend_from_slice(&data);
        fs::write(path, bytes).unwrap();
    }
}
