use crate::num::round_ties_even;
use crate::process::{drain_stderr, read_up_to, spawn_streamed, stderr_text};
use rustfft::{num_complex::Complex, FftPlanner};
use std::f64::consts::PI;
use std::path::Path;
use std::process::Command;
use std::sync::Arc;

pub const SAMPLE_RATE: usize = 16_000;
pub const HOP: usize = 160;
pub const WINDOW: usize = 400;
pub const FFT_SIZE: usize = 512;
pub const N_BANDS: usize = 16;
const BAND_LO_HZ: f64 = 50.0;
const BAND_HI_HZ: f64 = 8000.0;

pub struct AudioFeatures {
    pub flux: Vec<f64>,
    pub hop_times_s: Vec<f64>,
    pub rms: Vec<f64>,
}

struct BandWeights {
    ranges: Vec<(usize, usize)>,
}

impl BandWeights {
    fn new() -> Self {
        let bin_hz = SAMPLE_RATE as f64 / FFT_SIZE as f64;
        let log_low = BAND_LO_HZ.ln();
        let step = (BAND_HI_HZ.ln() - log_low) / N_BANDS as f64;
        let edge = |index: usize| {
            if index == N_BANDS {
                BAND_HI_HZ
            } else {
                (log_low + index as f64 * step).exp()
            }
        };
        let mut ranges = Vec::new();
        for band in 0..N_BANDS {
            let low_hz = edge(band);
            let high_hz = edge(band + 1);
            let low = (round_ties_even(low_hz / bin_hz) as isize).max(1) as usize;
            let high = (round_ties_even(high_hz / bin_hz) as isize)
                .max(low as isize + 1)
                .min((FFT_SIZE / 2 + 1) as isize) as usize;
            ranges.push((low, high));
        }
        Self { ranges }
    }

    fn apply(&self, spectrum: &[f64]) -> Vec<f64> {
        self.ranges
            .iter()
            .map(|(low, high)| {
                // The Python matrix contains 1/(hi-lo) in every included bin;
                // log1p then preserves small band changes near zero.
                let weight = 1.0 / (high - low) as f64;
                let mut sum = 0.0;
                for value in &spectrum[*low..*high] {
                    sum += value * weight;
                }
                sum.ln_1p()
            })
            .collect()
    }
}

struct FeatureEncoder {
    fft: Arc<dyn rustfft::Fft<f64>>,
    hann: Vec<f64>,
    weights: BandWeights,
    previous_bands: Option<Vec<f64>>,
    flux: Vec<f64>,
    rms: Vec<f64>,
}

impl FeatureEncoder {
    fn new() -> Self {
        let mut planner = FftPlanner::<f64>::new();
        // np.hanning uses n = arange(1-M, M, 2), then
        // 0.5 + 0.5*cos(pi*n/(M-1)). Keep that operation order for parity.
        let hann = (0..WINDOW)
            .map(|index| {
                let n = (2 * index + 1) as isize - WINDOW as isize;
                0.5 + 0.5 * (PI * n as f64 / (WINDOW - 1) as f64).cos()
            })
            .collect();
        Self {
            fft: planner.plan_fft_forward(FFT_SIZE),
            hann,
            weights: BandWeights::new(),
            previous_bands: None,
            flux: Vec::new(),
            rms: Vec::new(),
        }
    }

    fn push_batch(&mut self, batch: &[Vec<f64>]) {
        if batch.is_empty() {
            return;
        }
        let mut all_bands = Vec::with_capacity(batch.len());
        for samples in batch {
            let mut spectrum: Vec<Complex<f64>> = samples
                .iter()
                .zip(&self.hann)
                .map(|(sample, window)| Complex::new(sample * window, 0.0))
                .chain(std::iter::repeat(Complex::new(0.0, 0.0)).take(FFT_SIZE - WINDOW))
                .collect();
            self.fft.process(&mut spectrum);
            let magnitudes: Vec<f64> = spectrum[..=FFT_SIZE / 2]
                .iter()
                .map(|value| value.norm())
                .collect();
            all_bands.push(self.weights.apply(&magnitudes));
            let mean_square =
                samples.iter().map(|sample| sample * sample).sum::<f64>() / WINDOW as f64;
            self.rms.push((mean_square + 1e-15).sqrt());
        }
        for index in 0..batch.len() {
            let flux = if index == 0 {
                match &self.previous_bands {
                    Some(previous) => previous
                        .iter()
                        .zip(&all_bands[0])
                        .map(|(before, after)| (after - before).max(0.0))
                        .sum(),
                    None => 0.0,
                }
            } else {
                all_bands[index - 1]
                    .iter()
                    .zip(&all_bands[index])
                    .map(|(before, after)| (after - before).max(0.0))
                    .sum()
            };
            self.flux.push(flux);
        }
        self.previous_bands = all_bands.pop();
    }
}

pub fn decode_audio_features(
    path: &Path,
    ffmpeg: &str,
    audio_stream_index: i64,
    start_s: f64,
    duration_s: Option<f64>,
) -> Result<AudioFeatures, String> {
    let mut command = Command::new(ffmpeg);
    command.arg("-v").arg("error");
    if start_s > 0.0 {
        command.arg("-ss").arg(format!("{start_s:.6}"));
    }
    command
        .arg("-i")
        .arg(path)
        .arg("-map")
        .arg(format!("0:{audio_stream_index}"))
        .arg("-vn")
        .arg("-sn")
        .arg("-dn")
        .arg("-ac")
        .arg("1")
        .arg("-ar")
        .arg(SAMPLE_RATE.to_string());
    if let Some(duration) = duration_s.filter(|duration| *duration > 0.0) {
        command.arg("-t").arg(format!("{duration:.6}"));
    }
    command.arg("-f").arg("s16le").arg("-");
    let mut child = spawn_streamed(&mut command)?;
    let mut stdout = child.stdout.take().unwrap();
    let stderr = drain_stderr(child.stderr.take().unwrap());
    let mut encoder = FeatureEncoder::new();
    let mut buffer: Vec<f64> = Vec::with_capacity(SAMPLE_RATE + WINDOW);
    let mut decode_error = None;

    loop {
        let raw = match read_up_to(&mut stdout, SAMPLE_RATE * 2) {
            Ok(raw) => raw,
            Err(error) => {
                decode_error = Some(error.to_string());
                break;
            }
        };
        if raw.is_empty() {
            break;
        }
        buffer.extend(
            raw.chunks_exact(2)
                .map(|bytes| i16::from_le_bytes([bytes[0], bytes[1]]) as f64 / 32768.0),
        );
        if buffer.len() >= WINDOW {
            let frame_count = (buffer.len() - WINDOW) / HOP + 1;
            let batch: Vec<Vec<f64>> = (0..frame_count)
                .map(|frame| buffer[frame * HOP..frame * HOP + WINDOW].to_vec())
                .collect();
            encoder.push_batch(&batch);
            let consumed = frame_count * HOP;
            buffer.drain(..consumed);
        }
    }
    if decode_error.is_none() && buffer.len() >= HOP {
        let mut padded = vec![0.0; WINDOW];
        padded[..buffer.len()].copy_from_slice(&buffer);
        encoder.push_batch(&[padded]);
    }
    drop(stdout);
    if decode_error.is_some() {
        let _ = child.kill();
    }
    let status = child.wait().map_err(|error| error.to_string())?;
    let errors = stderr.join().unwrap_or_default();
    if let Some(error) = decode_error {
        return Err(error);
    }
    if encoder.flux.is_empty() {
        return Err(format!(
            "ffmpeg decoded no audio from {}: {}",
            path.display(),
            stderr_text(&errors)
        ));
    }
    if !status.success() {
        return Err(format!(
            "ffmpeg audio decode failed: {}",
            stderr_text(&errors)
        ));
    }
    let hop_times_s = (0..encoder.flux.len())
        .map(|index| (index * HOP + WINDOW / 2) as f64 / SAMPLE_RATE as f64)
        .collect();
    Ok(AudioFeatures {
        flux: encoder.flux,
        hop_times_s,
        rms: encoder.rms,
    })
}

pub fn pick_loudest_audio_stream(
    path: &Path,
    ffmpeg: &str,
    stream_indices: &[i64],
    start_s: f64,
    probe_seconds: f64,
) -> Result<Option<i64>, String> {
    let mut best: Option<(f64, i64)> = None;
    let mut probe_failed = false;
    for index in stream_indices {
        let mut command = Command::new(ffmpeg);
        command.arg("-v").arg("info");
        if start_s > 0.0 {
            command.arg("-ss").arg(format!("{start_s:.6}"));
        }
        let output = command
            .arg("-i")
            .arg(path)
            .arg("-map")
            .arg(format!("0:{index}"))
            .arg("-vn")
            .arg("-sn")
            .arg("-dn")
            .arg("-t")
            .arg(format!("{probe_seconds:.3}"))
            .arg("-af")
            .arg("volumedetect")
            .arg("-f")
            .arg("null")
            .arg("-")
            .output()
            .map_err(|error| error.to_string())?;
        let text = String::from_utf8_lossy(&output.stderr);
        let measurement = parse_mean_volume(&text);
        if !output.status.success() || measurement.is_none() {
            probe_failed = true;
            continue;
        }
        // A valid -inf measurement is silence, not a probe failure.
        if let Some(level) = measurement.unwrap() {
            if best.is_none_or(|(best_level, _)| level > best_level) {
                best = Some((level, *index));
            }
        }
    }
    if best.is_none() && probe_failed {
        return Err(format!(
            "ffmpeg could not measure audio volume in {}",
            path.display()
        ));
    }
    Ok(best.map(|(_, index)| index))
}

fn parse_mean_volume(text: &str) -> Option<Option<f64>> {
    let start = text.find("mean_volume:")? + "mean_volume:".len();
    let rest = text[start..].trim_start();
    let end = rest.find(" dB")?;
    match &rest[..end] {
        "-inf" => Some(None),
        value => value.parse().ok().map(Some),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn band_edges_match_python_formula() {
        let weights = BandWeights::new();
        assert_eq!(weights.ranges.len(), N_BANDS);
        assert_eq!(weights.ranges[0].0, 2);
        assert!(weights
            .ranges
            .iter()
            .all(|(low, high)| low < high && *high <= FFT_SIZE / 2 + 1));
    }

    #[test]
    fn hann_matches_numpy_endpoints() {
        let encoder = FeatureEncoder::new();
        assert_eq!(encoder.hann[0], 0.0);
        assert_eq!(encoder.hann[WINDOW - 1], 0.0);
        let numpy_reference = [
            0.9996125837088883,
            0.9998605186060137,
            0.9999845014267927,
            0.9999845014267927,
            0.9998605186060137,
            0.9996125837088883,
        ];
        for (actual, expected) in encoder.hann[197..203].iter().zip(numpy_reference) {
            assert_eq!(*actual, expected);
        }
    }

    #[test]
    fn volume_parser_handles_finite_and_infinite_levels() {
        assert_eq!(
            parse_mean_volume("[Parsed_volumedetect_0 @ 0x0] mean_volume: -23.5 dB"),
            Some(Some(-23.5))
        );
        assert_eq!(parse_mean_volume("mean_volume: -inf dB"), Some(None));
        assert_eq!(parse_mean_volume("no measurement"), None);
    }
}
