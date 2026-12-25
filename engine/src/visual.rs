use crate::process::{drain_stderr, read_up_to, spawn_streamed, stderr_text};
use std::path::Path;
use std::process::Command;

pub const PROXY: usize = 160;
const INNER_LO: usize = 32;
const INNER_HI: usize = 128;
const MASK_LO: usize = 74;
const MASK_HI: usize = 86;

pub fn median3(values: &[f64]) -> Vec<f64> {
    if values.len() < 3 {
        return values.to_vec();
    }
    (0..values.len())
        .map(|index| {
            let mut window = [
                values[index.saturating_sub(1)],
                values[index],
                values[(index + 1).min(values.len() - 1)],
            ];
            window.sort_by(f64::total_cmp);
            window[1]
        })
        .collect()
}

pub fn visual_scores(
    path: &Path,
    ffmpeg: &str,
    width: i64,
    height: i64,
    video_stream_index: i64,
    start_s: f64,
    n_frames: i64,
) -> Result<Vec<f64>, String> {
    let side = (width.min(height) / 2) & !1;
    if side < 32 {
        return Err(format!("Frame too small for centre crop: {width}x{height}"));
    }
    let x = (width - side) / 2;
    let y = (height - side) / 2;
    let filter = format!("crop={side}:{side}:{x}:{y},scale={PROXY}:{PROXY},format=gray");
    let mut command = Command::new(ffmpeg);
    command.arg("-v").arg("error");
    if start_s > 0.0 {
        command.arg("-ss").arg(format!("{start_s:.6}"));
    }
    command
        .arg("-i")
        .arg(path)
        .arg("-map")
        .arg(format!("0:{video_stream_index}"))
        .arg("-vf")
        .arg(filter)
        .arg("-frames:v")
        .arg(n_frames.to_string())
        .arg("-f")
        .arg("rawvideo")
        .arg("-");
    let mut child = spawn_streamed(&mut command)?;
    let mut stdout = child.stdout.take().unwrap();
    let stderr = drain_stderr(child.stderr.take().unwrap());
    let frame_bytes = PROXY * PROXY;
    let mut scores = vec![0.0; n_frames.max(0) as usize];
    let mut previous: Option<Vec<u8>> = None;
    let mut current = vec![0_u8; frame_bytes];
    let roi_area = ((INNER_HI - INNER_LO).pow(2) - (MASK_HI - MASK_LO).pow(2)) as f64;
    let mut have = 0_usize;
    let mut decode_error = None;

    while have < n_frames.max(0) as usize {
        let raw = match read_up_to(&mut stdout, frame_bytes) {
            Ok(raw) => raw,
            Err(error) => {
                decode_error = Some(error.to_string());
                break;
            }
        };
        if raw.len() < frame_bytes {
            break;
        }
        current.copy_from_slice(&raw);
        if let Some(previous) = &previous {
            let mut masked_sum = 0_i64;
            for row in INNER_LO..INNER_HI {
                for column in INNER_LO..INNER_HI {
                    if (MASK_LO..MASK_HI).contains(&row) && (MASK_LO..MASK_HI).contains(&column) {
                        continue;
                    }
                    let index = row * PROXY + column;
                    masked_sum +=
                        (current[index] as i16 - previous[index] as i16).unsigned_abs() as i64;
                }
            }
            // NumPy sums the full inner integer array, then subtracts the mask.
            // Integer addition is associative, so this gives the identical sum.
            scores[have] = masked_sum as f64 / roi_area;
        }
        previous = Some(current.clone());
        have += 1;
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
    if have == 0 {
        return Err(format!(
            "ffmpeg decoded no video frames from {}: {}",
            path.display(),
            stderr_text(&errors)
        ));
    }
    if !status.success() {
        return Err(format!(
            "ffmpeg video decode failed: {}",
            stderr_text(&errors)
        ));
    }
    if have < scores.len() {
        let last = scores[have - 1];
        scores[have..].fill(last);
    }
    Ok(median3(&scores))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn median3_matches_edge_padding() {
        assert_eq!(median3(&[1.0, 9.0, 2.0, 8.0]), [1.0, 2.0, 8.0, 8.0]);
        assert_eq!(median3(&[4.0, 5.0]), [4.0, 5.0]);
    }
}
