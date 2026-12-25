use crate::model::{Candidate, CutParams, DetectParams, Range, SignalMode};
use crate::num::{percentile, round_ties_even, seconds_to_frames, sorted};
use std::collections::{BTreeMap, BTreeSet};

pub const SAMPLE_RATE: usize = 16_000;
pub const HOP: usize = 160;
pub const HOPS_PER_SECOND: f64 = SAMPLE_RATE as f64 / HOP as f64;

pub fn percentile_ranks(values: &[f64]) -> Vec<f64> {
    if values.is_empty() {
        return Vec::new();
    }
    if values.len() == 1 {
        return vec![1.0];
    }
    let mut order: Vec<usize> = (0..values.len()).collect();
    order.sort_by(|a, b| values[*a].total_cmp(&values[*b]).then(a.cmp(b)));
    let mut ranks = vec![0.0; values.len()];
    for (rank, index) in order.into_iter().enumerate() {
        ranks[index] = rank as f64 / (values.len() - 1) as f64;
    }
    ranks
}

fn numpy_median(values: &[f64]) -> f64 {
    let ordered = sorted(values);
    let middle = ordered.len() / 2;
    if ordered.len() % 2 == 1 {
        ordered[middle]
    } else {
        (ordered[middle - 1] + ordered[middle]) / 2.0
    }
}

pub fn mad_threshold(values: &[f64], k: f64) -> f64 {
    if values.is_empty() {
        return f64::INFINITY;
    }
    let center = numpy_median(values);
    let deviations: Vec<f64> = values.iter().map(|value| (value - center).abs()).collect();
    let mad = numpy_median(&deviations) * 1.4826;
    if mad <= 0.0 {
        percentile(&sorted(values), 0.95)
    } else {
        center + k * mad
    }
}

pub fn rms_db(rms: &[f64]) -> Vec<f64> {
    rms.iter()
        .map(|value| 20.0 * value.max(1e-15).log10())
        .collect()
}

pub fn threshold_from_db(db: &[f64], sensitivity: f64, floor_db: f64) -> f64 {
    let ordered = sorted(db);
    let low = percentile(&ordered, 0.95);
    let high = percentile(&ordered, 0.98);
    (low + sensitivity * (high - low)).max(numpy_median(db) + floor_db)
}

pub fn rms_threshold_db(rms: &[f64], sensitivity: f64, floor_db: f64) -> f64 {
    if rms.is_empty() {
        f64::INFINITY
    } else {
        threshold_from_db(&rms_db(rms), sensitivity, floor_db)
    }
}

/// Strongest-first NMS over contiguous above-threshold runs. Flat runs use
/// their earliest hop; endpoints compare against their only neighbor.
pub fn local_maxima(values: &[f64], threshold: f64, radius: i64) -> Vec<usize> {
    let above: Vec<usize> = values
        .iter()
        .enumerate()
        .filter_map(|(index, value)| (*value > threshold).then_some(index))
        .collect();
    if above.is_empty() {
        return Vec::new();
    }
    let mut candidates = Vec::new();
    let mut start = 0;
    while start < above.len() {
        let mut end = start;
        while end + 1 < above.len() && above[end + 1] == above[end] + 1 {
            end += 1;
        }
        let first = above[start];
        let last = above[end];
        let left_ok = first == 0 || values[first] >= values[first - 1];
        let right_ok = last == values.len() - 1 || values[last] >= values[last + 1];
        if left_ok && right_ok {
            candidates.push(first);
        } else if right_ok {
            candidates.push(last);
        }
        start = end + 1;
    }
    // Python reverses a stable ascending argsort: equal values are considered
    // latest-first, while the final result is sorted back into time order.
    candidates.sort_by(|a, b| values[*b].total_cmp(&values[*a]).then_with(|| b.cmp(a)));
    let mut chosen: Vec<usize> = Vec::new();
    for index in candidates {
        if chosen
            .iter()
            .all(|other| (index as i64 - *other as i64).abs() >= radius)
        {
            chosen.push(index);
        }
    }
    chosen.sort_unstable();
    chosen
}

pub fn burst_onset(db: &[f64], peak: usize, lookback: usize, margin_db: f64) -> usize {
    let low = peak.saturating_sub(lookback);
    let window = sorted(&db[low..=peak]);
    let threshold = percentile(&window, 0.25) + margin_db;
    db[low..=peak]
        .iter()
        .position(|value| *value > threshold)
        .map(|position| low + position)
        .unwrap_or(peak)
}

fn merge_close(
    items: Vec<Candidate>,
    min_gap_frames: i64,
    strength: fn(&Candidate) -> f64,
) -> Vec<Candidate> {
    if items.is_empty() || min_gap_frames <= 0 {
        return items;
    }
    let mut items = items;
    items.sort_by_key(|item| item.frame);
    let mut merged: Vec<Candidate> = Vec::new();
    for item in items {
        if let Some(previous) = merged.last_mut() {
            if item.frame - previous.frame < min_gap_frames {
                if strength(&item) > strength(previous) {
                    *previous = item;
                }
                continue;
            }
        }
        merged.push(item);
    }
    merged
}

fn visual_at(visual: Option<&[f64]>, visual_pct: Option<&[f64]>, frame_rel: i64) -> (f64, f64) {
    let (Some(visual), Some(visual_pct)) = (visual, visual_pct) else {
        return (0.0, 0.0);
    };
    if visual.is_empty() || frame_rel < 0 || frame_rel as usize >= visual.len() {
        return (0.0, 0.0);
    }
    let low = (frame_rel - 2).max(0) as usize;
    let high = ((frame_rel + 4).max(0) as usize).min(visual.len());
    if low >= high {
        return (0.0, 0.0);
    }
    // np.argmax returns the first maximum.
    let mut best = low;
    for index in low + 1..high {
        if visual[index] > visual[best] {
            best = index;
        }
    }
    (visual[best], visual_pct[best])
}

fn reject_reason(score: f64, min_score: f64) -> String {
    if score < min_score {
        "below_min_score".into()
    } else {
        "weak_signal".into()
    }
}

#[allow(clippy::too_many_arguments)]
pub fn detect_events(
    start_frame: i64,
    end_frame: i64,
    fps: f64,
    flux: Option<&[f64]>,
    hop_times_s: Option<&[f64]>,
    visual: Option<&[f64]>,
    params: &DetectParams,
    rms: Option<&[f64]>,
) -> Result<(Vec<Candidate>, Vec<Candidate>), String> {
    let mut mode = params.signal_mode;
    let has_audio = flux.is_some_and(|values| !values.is_empty());
    let has_visual = visual.is_some_and(|values| !values.is_empty());
    if !has_audio && !has_visual {
        return Ok((Vec::new(), Vec::new()));
    }
    if !has_audio && mode == SignalMode::AudioOnly {
        return Err("audio-only analysis requires an audio stream".into());
    }
    if !has_audio {
        mode = SignalMode::VisualOnly;
    }
    if !has_visual && mode == SignalMode::AudioVisual {
        mode = SignalMode::AudioOnly;
    }

    let visual_pct = has_visual.then(|| percentile_ranks(visual.unwrap()));
    let mut candidates = Vec::new();

    if rms.is_some_and(|values| !values.is_empty()) && has_audio && mode != SignalMode::VisualOnly {
        let flux = flux.unwrap();
        let hop_times_s = hop_times_s.ok_or("RMS detection requires hop times")?;
        let rms = rms.unwrap();
        let db = rms_db(rms);
        let threshold = threshold_from_db(&db, params.rms_sensitivity, params.rms_floor_db);
        let radius =
            (round_ties_even(params.min_gap_frames as f64 / fps * HOPS_PER_SECOND) as i64).max(1);
        let peaks = local_maxima(&db, threshold, radius);
        let audio_pct = percentile_ranks(&db);
        let onsets: Vec<usize> = peaks
            .iter()
            .map(|peak| {
                burst_onset(
                    &db,
                    *peak,
                    params.onset_lookback_hops,
                    params.onset_margin_db,
                )
            })
            .collect();
        let mut groups: Vec<Vec<usize>> = Vec::new();
        for (position, onset) in onsets.iter().enumerate() {
            if let Some(group) = groups.last_mut() {
                let previous = onsets[*group.last().unwrap()];
                if *onset as i64 - (previous as i64) < radius {
                    group.push(position);
                    continue;
                }
            }
            groups.push(vec![position]);
        }
        for group in groups {
            // max((percentile, -position)) chooses the strongest, then earliest.
            let position = *group
                .iter()
                .max_by(|a, b| {
                    audio_pct[peaks[**a]]
                        .total_cmp(&audio_pct[peaks[**b]])
                        .then_with(|| b.cmp(a))
                })
                .unwrap();
            let peak = peaks[position];
            let index = onsets[position];
            let frame = start_frame + seconds_to_frames(hop_times_s[index], fps);
            if frame < start_frame || frame >= end_frame {
                continue;
            }
            let frame_rel = (frame - start_frame) as usize;
            let visual_raw = if has_visual {
                visual.unwrap()[frame_rel]
            } else {
                0.0
            };
            let visual_score = visual_pct.as_ref().map_or(0.0, |values| values[frame_rel]);
            candidates.push(Candidate::new(
                frame,
                audio_pct[peak],
                audio_pct[index],
                visual_score,
                visual_raw,
                flux[peak],
                mode,
                true,
                String::new(),
            ));
        }
    } else if matches!(mode, SignalMode::AudioVisual | SignalMode::AudioOnly) && has_audio {
        let flux = flux.unwrap();
        let hop_times_s = hop_times_s.ok_or("audio detection requires hop times")?;
        let audio_pct = percentile_ranks(flux);
        let threshold = mad_threshold(flux, params.audio_sensitivity);
        let window_hops = (round_ties_even(params.min_gap_frames as f64 / fps * HOPS_PER_SECOND)
            as i64)
            .max(2) as usize;
        let mut raw = Vec::new();
        for index in 0..flux.len() {
            let low = index.saturating_sub(window_hops);
            let high = (index + window_hops + 1).min(flux.len());
            let window_max = flux[low..high]
                .iter()
                .copied()
                .fold(f64::NEG_INFINITY, f64::max);
            if flux[index] > threshold && flux[index] >= window_max {
                let frame = start_frame + seconds_to_frames(hop_times_s[index], fps);
                if frame >= start_frame && frame < end_frame {
                    raw.push(Candidate::new(
                        frame,
                        audio_pct[index],
                        audio_pct[index],
                        0.0,
                        0.0,
                        flux[index],
                        mode,
                        true,
                        String::new(),
                    ));
                }
            }
        }
        raw = merge_close(raw, params.min_gap_frames, |candidate| candidate.raw_flux);
        for candidate in raw {
            let frame_rel = candidate.frame - start_frame;
            let audio_score = candidate.raw_audio_score;
            let (visual_raw, visual_score) = visual_at(visual, visual_pct.as_deref(), frame_rel);
            let (score, strong, signal) = if mode == SignalMode::AudioOnly {
                (audio_score, audio_score >= 0.95, SignalMode::AudioOnly)
            } else {
                (
                    (audio_score + visual_score) / 2.0,
                    audio_score >= 0.95 || visual_score >= 0.95,
                    SignalMode::AudioVisual,
                )
            };
            let accepted = score >= params.min_score && strong;
            candidates.push(Candidate::new(
                candidate.frame,
                score,
                audio_score,
                visual_score,
                visual_raw,
                candidate.raw_flux,
                signal,
                accepted,
                if accepted {
                    String::new()
                } else {
                    reject_reason(score, params.min_score)
                },
            ));
        }
    } else if mode == SignalMode::VisualOnly && has_visual {
        let visual = visual.unwrap();
        let visual_pct = visual_pct.as_ref().unwrap();
        let threshold = mad_threshold(visual, params.audio_sensitivity);
        let mut raw = Vec::new();
        for index in 0..visual.len() {
            let previous = if index == 0 {
                f64::NEG_INFINITY
            } else {
                visual[index - 1]
            };
            let next = if index + 1 == visual.len() {
                f64::NEG_INFINITY
            } else {
                visual[index + 1]
            };
            if visual[index] > threshold && visual[index] >= previous && visual[index] >= next {
                raw.push(Candidate::new(
                    start_frame + index as i64,
                    visual_pct[index],
                    0.0,
                    visual_pct[index],
                    visual[index],
                    0.0,
                    SignalMode::VisualOnly,
                    true,
                    String::new(),
                ));
            }
        }
        raw = merge_close(raw, params.min_gap_frames, |candidate| {
            candidate.raw_visual_raw
        });
        for candidate in raw {
            let score = candidate.raw_visual_score;
            let accepted = score >= params.min_score;
            candidates.push(Candidate::new(
                candidate.frame,
                score,
                0.0,
                score,
                candidate.raw_visual_raw,
                0.0,
                SignalMode::VisualOnly,
                accepted,
                if accepted {
                    String::new()
                } else {
                    reject_reason(score, params.min_score)
                },
            ));
        }
    }

    candidates.sort_by_key(|candidate| candidate.frame);
    let events = candidates
        .iter()
        .filter(|candidate| candidate.accepted)
        .cloned()
        .collect();
    Ok((events, candidates))
}

pub fn form_cuts(
    events: &[Candidate],
    start_frame: i64,
    end_frame: i64,
    fps: f64,
    params: &CutParams,
) -> (Vec<Range>, BTreeMap<usize, String>, usize) {
    let mut dropped = BTreeMap::new();
    let mut ranges = Vec::new();
    let mut ordered: Vec<(usize, &Candidate)> = events.iter().enumerate().collect();
    ordered.sort_by_key(|(index, event)| (event.frame, *index));
    for (index, event) in ordered {
        let start = start_frame.max(event.frame - params.before_frames);
        let end = end_frame.min(event.frame + params.after_frames);
        if end <= start {
            dropped.insert(index, "empty_range".into());
            continue;
        }
        ranges.push(Range {
            start,
            end,
            event_frame: event.frame,
            event_index: index,
            score: event.score,
        });
    }

    let mut duplicates_removed = 0;
    if params.remove_duplicates && !ranges.is_empty() {
        let mut groups: Vec<Vec<Range>> = Vec::new();
        let mut current = vec![ranges[0].clone()];
        let mut current_end = ranges[0].end;
        for item in ranges.iter().skip(1) {
            if item.start < current_end {
                current_end = current_end.max(item.end);
                current.push(item.clone());
            } else {
                groups.push(current);
                current = vec![item.clone()];
                current_end = item.end;
            }
        }
        groups.push(current);
        let mut kept = Vec::new();
        for group in groups {
            let winner = match params.duplicate_winner.as_str() {
                "first" => group.iter().min_by_key(|range| range.event_frame).unwrap(),
                "last" => group.iter().max_by_key(|range| range.event_frame).unwrap(),
                _ => {
                    let mut winner = &group[0];
                    for item in &group[1..] {
                        let candidate = (item.score, -item.event_frame);
                        let current = (winner.score, -winner.event_frame);
                        if candidate.0 > current.0
                            || (candidate.0 == current.0 && candidate.1 > current.1)
                        {
                            winner = item;
                        }
                    }
                    winner
                }
            };
            for item in &group {
                if item.event_index != winner.event_index {
                    dropped.insert(item.event_index, "duplicate".into());
                    duplicates_removed += 1;
                }
            }
            kept.push(winner.clone());
        }
        ranges = kept;
    }
    ranges.sort_by_key(|range| range.start);

    if params.keep_every > 1 || params.keep_offset > 0 {
        let mut filtered = Vec::new();
        for (position, item) in ranges.iter().enumerate() {
            if position >= params.keep_offset
                && (position - params.keep_offset) % params.keep_every == 0
            {
                filtered.push(item.clone());
            } else {
                dropped.insert(item.event_index, "keep_every".into());
            }
        }
        ranges = filtered;
    }

    if params.min_source_gap_frames > 0 && !ranges.is_empty() {
        let mut filtered = Vec::new();
        let mut previous_end = None;
        for item in ranges {
            if previous_end.is_some_and(|end| item.start < end + params.min_source_gap_frames) {
                dropped.insert(item.event_index, "min_source_gap".into());
                continue;
            }
            previous_end = Some(item.end);
            filtered.push(item);
        }
        ranges = filtered;
    }

    if params.max_clips > 0 && ranges.len() > params.max_clips {
        let chosen: BTreeSet<usize> =
            if params.max_clips_mode == "spread" && params.max_clips > 1 && ranges.len() > 1 {
                (0..params.max_clips)
                    .map(|index| {
                        round_ties_even(
                            index as f64 * (ranges.len() - 1) as f64
                                / (params.max_clips - 1) as f64,
                        ) as usize
                    })
                    .collect()
            } else {
                (0..params.max_clips).collect()
            };
        for (position, item) in ranges.iter().enumerate() {
            if !chosen.contains(&position) {
                dropped.insert(item.event_index, "max_clips".into());
            }
        }
        ranges = ranges
            .iter()
            .enumerate()
            .filter_map(|(position, item)| chosen.contains(&position).then_some(item.clone()))
            .collect();
    }

    if params.max_seconds > 0.0 && !ranges.is_empty() {
        let budget = seconds_to_frames(params.max_seconds, fps);
        let mut used = 0;
        let mut filtered = Vec::new();
        for item in ranges {
            let length = item.end - item.start;
            if used + length > budget {
                dropped.insert(item.event_index, "max_seconds".into());
                continue;
            }
            used += length;
            filtered.push(item);
        }
        ranges = filtered;
    }

    if params.reverse {
        ranges.reverse();
    }
    (ranges, dropped, duplicates_removed)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn event(frame: i64, score: f64) -> Candidate {
        Candidate::new(
            frame,
            score,
            0.0,
            0.0,
            0.0,
            0.0,
            SignalMode::AudioOnly,
            true,
            String::new(),
        )
    }

    fn form(
        events: Vec<Candidate>,
        params: CutParams,
    ) -> (Vec<Range>, BTreeMap<usize, String>, usize) {
        form_cuts(&events, 0, 1000, 60.0, &params)
    }

    #[test]
    fn percentile_ranks_are_stable_and_scaled() {
        assert_eq!(percentile_ranks(&[]), Vec::<f64>::new());
        assert_eq!(percentile_ranks(&[4.0]), [1.0]);
        assert_eq!(percentile_ranks(&[2.0, 1.0, 2.0]), [0.5, 0.0, 1.0]);
    }

    #[test]
    fn mad_threshold_has_percentile_floor_for_flat_audio() {
        let values = vec![2.0; 100];
        assert_eq!(mad_threshold(&values, 6.0), 2.0);
        assert_eq!(mad_threshold(&[], 6.0), f64::INFINITY);
    }

    #[test]
    fn intra_burst_fluctuations_are_suppressed() {
        let mut flux = vec![0.0; 120];
        flux[50] = 10.0;
        flux[52] = 20.0;
        let times: Vec<f64> = (0..120).map(|index| index as f64 / 100.0).collect();
        let params = DetectParams {
            min_gap_frames: 5,
            signal_mode: SignalMode::AudioOnly,
            ..DetectParams::default()
        };
        let (events, candidates) = detect_events(
            0,
            120,
            100.0,
            Some(&flux),
            Some(&times),
            None,
            &params,
            None,
        )
        .unwrap();
        assert_eq!(candidates.len(), 1);
        assert_eq!(events[0].frame, 52);
    }

    #[test]
    fn rms_threshold_has_constant_audio_headroom() {
        let threshold = rms_threshold_db(&vec![0.01; 100], 0.75, 6.0);
        assert!((threshold - (20.0 * 0.01_f64.log10() + 6.0)).abs() < 1e-12);
    }

    #[test]
    fn rms_threshold_uses_bounded_upper_percentiles() {
        let db: Vec<f64> = (0..100)
            .map(|index| -50.0 + index as f64 * 40.0 / 99.0)
            .collect();
        let rms: Vec<f64> = db.iter().map(|value| 10_f64.powf(value / 20.0)).collect();
        let ordered = sorted(&db);
        let low = percentile(&ordered, 0.95);
        let high = percentile(&ordered, 0.98);
        let expected = low + 0.75 * (high - low);
        assert!((rms_threshold_db(&rms, 0.75, 6.0) - expected).abs() < 1e-10);
    }

    #[test]
    fn burst_onset_uses_local_noise_floor_and_peak_fallback() {
        let db = [-60.0, -55.0, -50.0, -45.0, -40.0, -10.0];
        assert_eq!(burst_onset(&db, 5, 5, 2.0), 2);
        assert_eq!(burst_onset(&vec![-30.0; 20], 10, 5, 2.0), 10);
    }

    #[test]
    fn flat_runs_and_endpoints_have_one_representative() {
        assert_eq!(local_maxima(&[10.0, 10.0, 10.0], 5.0, 2), [0]);
        assert_eq!(local_maxima(&[0.0, 10.0, 10.0, 10.0, 0.0], 5.0, 2), [1]);
        assert_eq!(local_maxima(&[10.0, 0.0], 5.0, 2), [0]);
        assert_eq!(local_maxima(&[0.0, 10.0], 5.0, 2), [1]);
    }

    #[test]
    fn visual_only_ignores_rms() {
        let flux = vec![1.0; 120];
        let rms = vec![1.0; 120];
        let times: Vec<f64> = (0..120).map(|index| index as f64 / 100.0).collect();
        let mut visual = vec![0.0; 120];
        visual[50] = 10.0;
        let params = DetectParams {
            signal_mode: SignalMode::VisualOnly,
            ..DetectParams::default()
        };
        let (events, _) = detect_events(
            0,
            120,
            100.0,
            Some(&flux),
            Some(&times),
            Some(&visual),
            &params,
            Some(&rms),
        )
        .unwrap();
        assert_eq!(
            events.iter().map(|event| event.frame).collect::<Vec<_>>(),
            [50]
        );
        assert_eq!(events[0].signal, SignalMode::VisualOnly);
    }

    #[test]
    fn audio_only_does_not_fall_back_to_visual() {
        let visual = vec![1.0; 120];
        let params = DetectParams {
            signal_mode: SignalMode::AudioOnly,
            ..DetectParams::default()
        };
        assert!(detect_events(0, 120, 100.0, None, None, Some(&visual), &params, None).is_err());
    }

    #[test]
    fn rms_records_visual_scores_without_fusion() {
        let mut rms = vec![0.001; 120];
        rms[50] = 0.1;
        let flux = vec![0.0; 120];
        let times: Vec<f64> = (0..120).map(|index| index as f64 / 100.0).collect();
        let visual = vec![0.0; 120];
        let params = DetectParams {
            min_score: 1.1,
            ..DetectParams::default()
        };
        let (events, _) = detect_events(
            0,
            120,
            100.0,
            Some(&flux),
            Some(&times),
            Some(&visual),
            &params,
            Some(&rms),
        )
        .unwrap();
        assert_eq!(events.len(), 1);
        assert_eq!(events[0].signal, SignalMode::AudioVisual);
        assert_eq!(events[0].visual_score, 0.4202);
        assert!(events[0].accepted);
    }

    #[test]
    fn ranges_are_clamped() {
        let params = CutParams {
            before_frames: 12,
            after_frames: 30,
            ..CutParams::default()
        };
        let (ranges, _, _) = form(vec![event(5, 0.9), event(995, 0.9)], params);
        assert_eq!(
            ranges
                .iter()
                .map(|range| (range.start, range.end))
                .collect::<Vec<_>>(),
            [(0, 35), (983, 1000)]
        );
    }

    #[test]
    fn duplicate_winner_score_first_last() {
        let events = vec![event(100, 0.80), event(110, 0.95), event(120, 0.85)];
        let base = CutParams {
            before_frames: 20,
            after_frames: 20,
            ..CutParams::default()
        };
        let (ranges, _, duplicates) = form(events.clone(), base.clone());
        assert_eq!(duplicates, 2);
        assert_eq!(ranges[0].event_frame, 110);
        let (ranges, _, _) = form(
            events.clone(),
            CutParams {
                duplicate_winner: "first".into(),
                ..base.clone()
            },
        );
        assert_eq!(ranges[0].event_frame, 100);
        let (ranges, _, _) = form(
            events,
            CutParams {
                duplicate_winner: "last".into(),
                ..base
            },
        );
        assert_eq!(ranges[0].event_frame, 120);
    }

    #[test]
    fn touching_ranges_are_not_duplicates_and_duplicates_can_be_kept() {
        let params = CutParams {
            before_frames: 15,
            after_frames: 15,
            ..CutParams::default()
        };
        let (ranges, _, duplicates) = form(vec![event(100, 0.9), event(130, 0.9)], params);
        assert_eq!(duplicates, 0);
        assert_eq!(ranges.len(), 2);
        let params = CutParams {
            before_frames: 20,
            after_frames: 20,
            remove_duplicates: false,
            ..CutParams::default()
        };
        let (ranges, _, duplicates) = form(vec![event(100, 0.9), event(110, 0.9)], params);
        assert_eq!(duplicates, 0);
        assert_eq!(ranges.len(), 2);
    }

    #[test]
    fn keep_every_honors_offset() {
        let events = (1..8).map(|index| event(100 * index, 0.9)).collect();
        let params = CutParams {
            before_frames: 5,
            after_frames: 5,
            keep_every: 3,
            keep_offset: 1,
            ..CutParams::default()
        };
        let (ranges, dropped, _) = form(events, params);
        assert_eq!(
            ranges
                .iter()
                .map(|range| range.event_frame)
                .collect::<Vec<_>>(),
            [200, 500]
        );
        assert_eq!(dropped.len(), 5);
    }

    #[test]
    fn source_gap_skips_close_cuts() {
        let params = CutParams {
            before_frames: 10,
            after_frames: 10,
            min_source_gap_frames: 50,
            ..CutParams::default()
        };
        let (ranges, dropped, _) = form(
            vec![event(100, 0.9), event(160, 0.9), event(300, 0.9)],
            params,
        );
        assert_eq!(
            ranges
                .iter()
                .map(|range| range.event_frame)
                .collect::<Vec<_>>(),
            [100, 300]
        );
        assert!(dropped.values().any(|reason| reason == "min_source_gap"));
    }

    #[test]
    fn max_clips_supports_first_and_spread() {
        let events = (1..11)
            .map(|index| event(100 * index, 0.9))
            .collect::<Vec<_>>();
        let base = CutParams {
            before_frames: 5,
            after_frames: 5,
            max_clips: 3,
            ..CutParams::default()
        };
        let (ranges, _, _) = form(events.clone(), base.clone());
        assert_eq!(
            ranges
                .iter()
                .map(|range| range.event_frame)
                .collect::<Vec<_>>(),
            [100, 200, 300]
        );
        let (ranges, _, _) = form(
            events,
            CutParams {
                max_clips_mode: "spread".into(),
                ..base
            },
        );
        assert_eq!(
            ranges
                .iter()
                .map(|range| range.event_frame)
                .collect::<Vec<_>>(),
            [100, 500, 1000]
        );
    }

    #[test]
    fn max_seconds_keeps_whole_clips_only() {
        let params = CutParams {
            before_frames: 10,
            after_frames: 10,
            max_seconds: 0.6,
            ..CutParams::default()
        };
        let (ranges, dropped, _) = form(
            vec![event(100, 0.9), event(300, 0.9), event(500, 0.9)],
            params,
        );
        assert_eq!(
            ranges
                .iter()
                .map(|range| range.event_frame)
                .collect::<Vec<_>>(),
            [100]
        );
        assert_eq!(dropped.get(&1).map(String::as_str), Some("max_seconds"));
    }

    #[test]
    fn zero_caps_are_unlimited_and_reverse_changes_order() {
        let params = CutParams {
            before_frames: 5,
            after_frames: 5,
            ..CutParams::default()
        };
        let (ranges, _, _) = form(vec![event(100, 0.9), event(300, 0.9)], params.clone());
        assert_eq!(ranges.len(), 2);
        let (ranges, _, _) = form(
            vec![event(100, 0.9), event(300, 0.9)],
            CutParams {
                reverse: true,
                ..params
            },
        );
        assert_eq!(
            ranges
                .iter()
                .map(|range| range.event_frame)
                .collect::<Vec<_>>(),
            [300, 100]
        );
    }

    #[test]
    fn unsorted_events_are_grouped_chronologically() {
        let params = CutParams {
            before_frames: 5,
            after_frames: 5,
            ..CutParams::default()
        };
        let (ranges, _, duplicates) = form(
            vec![event(300, 0.9), event(100, 0.9), event(108, 0.9)],
            params,
        );
        assert_eq!(duplicates, 1);
        assert_eq!(
            ranges
                .iter()
                .map(|range| range.event_frame)
                .collect::<Vec<_>>(),
            [100, 300]
        );
    }
}
