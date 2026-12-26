//! Runs the network over the recording and turns its scores into events.

use crate::{media, names};
use base64::Engine;
use std::collections::VecDeque;
use std::io::Read;
use std::path::Path;
use std::thread;
use ort::session::Session;
use ort::value::TensorRef;

static WEIGHTS: &[u8] = include_bytes!("../model.onnx");
pub const FINGERPRINT: &str = concat!(env!("CARGO_PKG_VERSION"), "-4");

/// Must match KINDS in train/blocks.py.
pub const KINDS: [&str; 28] = [
    "Coal ore", "Iron ore", "Gold ore", "Diamond ore", "Redstone ore", "Lapis ore", "Emerald ore", "Quartz ore",
    "Stone", "Dirt", "Sand", "Gravel", "Clay", "Netherrack", "Obsidian", "Ice",
    "Log", "Planks", "Leaves", "Plant", "Bricks", "Glass", "Wool or concrete", "Torch", "Furniture", "Other",
    "Copper ore", "Ancient debris",
];

/// "Other" says nothing about a block, so it must beat a real name by this much (in log
/// scale) to be used. Same value as in train/test.py.
const OTHER: usize = 25;
const OTHER_COST: f32 = 2.0;

const RATE: f64 = 20.0;
const SIDE: usize = 112; // square around the crosshair
const WINDOW: usize = 32;
const STEP: usize = WINDOW / 2; // windows overlap; only the middle half of each is used
const EDGE: usize = WINDOW / 4;
const THUMB: usize = 224;
const HEIGHT: usize = 126;
const WIDTH: usize = SIDE + THUMB;
const BYTES: usize = WIDTH * HEIGHT * 3 / 2;

pub struct Event {
    pub seconds: f64,
    pub action: &'static str,
    pub score: f32,
    /// Log-probability of each of KINDS, from this moment alone.
    pub votes: Vec<f32>,
    pub look: Vec<f32>,
    pub image: String,
}

type Scores = Vec<([f32; 2], [Vec<f32>; 2])>;

/// Intel Macs load ONNX Runtime from a file beside the engine: Microsoft stopped making
/// it for them after 1.23, and nobody offers a version that can be linked in.
fn runtime() -> ort::Result<ort::environment::Environment> {
    #[cfg(all(target_os = "macos", target_arch = "x86_64"))]
    let builder = {
        let beside = || std::env::current_exe().unwrap_or_default().with_file_name("libonnxruntime.dylib");
        let file = std::env::var_os("ORT_DYLIB_PATH").map_or_else(beside, Into::into);
        ort::init_from(file).map_err(|e| ort::Error::new(e.to_string()))?
    };
    #[cfg(not(all(target_os = "macos", target_arch = "x86_64")))]
    let builder = ort::init();
    builder.build()
}

fn load(environment: &ort::environment::Environment) -> ort::Result<Session> {
    // One thread each: running several windows side by side is faster than splitting one.
    Ok(Session::builder(environment)?.with_intra_threads(1)?.commit_from_memory(WEIGHTS)?)
}

/// One pixel of a yuv420p frame as RGB, 0 to 255. Same formula as training.
fn pixel(frame: &[u8], x: usize, y: usize) -> [f32; 3] {
    let luma = (frame[y * WIDTH + x] as f32 - 16.0) * 1.164;
    let quarter = WIDTH * HEIGHT + (y / 2) * (WIDTH / 2) + x / 2;
    let u = frame[quarter] as f32 - 128.0;
    let v = frame[quarter + WIDTH * HEIGHT / 4] as f32 - 128.0;
    [luma + 1.596 * v, luma - 0.392 * u - 0.813 * v, luma + 2.017 * u].map(|c| c.clamp(0.0, 255.0))
}

fn score(session: &mut Session, frames: &[&[u8]]) -> ort::Result<Scores> {
    let mut data = vec![0f32; WINDOW * 3 * SIDE * SIDE];
    for (t, frame) in frames.iter().enumerate() {
        for y in 0..SIDE {
            for x in 0..SIDE {
                for (c, value) in pixel(frame, x, y).into_iter().enumerate() {
                    data[((t * 3 + c) * SIDE + y) * SIDE + x] = value / 255.0;
                }
            }
        }
    }
    let input = TensorRef::from_array_view(([WINDOW, 3, SIDE, SIDE], data.as_slice()))?;
    let out = session.run(ort::inputs![input])?;
    let (_, action) = out[0].try_extract_tensor::<f32>()?;
    let (_, kind) = out[1].try_extract_tensor::<f32>()?;
    let n = KINDS.len();
    Ok((EDGE..WINDOW - EDGE)
        .map(|t| {
            let p = [0, 1].map(|a| 1.0 / (1.0 + (-action[t * 2 + a]).exp()));
            (p, [0, 1].map(|a| kind[(t * 2 + a) * n..(t * 2 + a + 1) * n].to_vec()))
        })
        .collect())
}

fn jpeg(frame: &[u8], left: usize, top: usize, w: usize, h: usize) -> String {
    let mut rgb = Vec::with_capacity(w * h * 3);
    for y in top..top + h {
        for x in left..left + w {
            rgb.extend(pixel(frame, x, y).map(|c| c as u8));
        }
    }
    let mut out = Vec::new();
    let _ = jpeg_encoder::Encoder::new(&mut out, 80).encode(&rgb, w as u16, h as u16, jpeg_encoder::ColorType::Rgb);
    format!("data:image/jpeg;base64,{}", base64::engine::general_purpose::STANDARD.encode(out))
}

/// A frame is an event if nothing within two frames (0.1 s) scores higher.
fn is_peak(scores: &Scores, at: usize, action: usize, floor: f32) -> bool {
    let p = scores[at].0[action];
    p >= floor
        && (1..=2).all(|d| at < d || p > scores[at - d].0[action])
        && (1..=2).all(|d| scores.get(at + d).is_none_or(|next| p >= next.0[action]))
}

pub fn run(ffmpeg: &str, file: &Path, start: f64, length: f64, floor: f32, mut found: impl FnMut(Event), mut progress: impl FnMut(f64)) -> Result<(), String> {
    // Use the same rounding on SIMD and scalar paths. Small differences in the
    // downscaled pixels can change which events pass the sensitivity threshold.
    let scale_flags = "area+accurate_rnd+bitexact";
    let filter = format!(
        "[0:v:0]fps={RATE},split=2[a][b];\
         [a]crop=trunc(ih*0.26667)*2:trunc(ih*0.26667)*2,scale={SIDE}:{SIDE}:flags={scale_flags}:out_color_matrix=bt601:out_range=tv,setsar=1,format=yuv420p,pad={SIDE}:{HEIGHT}:0:0[c];\
         [b]scale={THUMB}:{HEIGHT}:flags={scale_flags}:force_original_aspect_ratio=increase:out_color_matrix=bt601:out_range=tv,crop={THUMB}:{HEIGHT},setsar=1,format=yuv420p[t];\
         [c][t]hstack=inputs=2[v]"
    );
    let mut child = media::stream(ffmpeg, file, start, length, &["-filter_complex", &filter, "-map", "[v]", "-an", "-f", "rawvideo", "-pix_fmt", "yuv420p"])?;
    let mut pipe = child.stdout.take().unwrap();
    let workers = thread::available_parallelism().map_or(4, |n| n.get().saturating_sub(2).clamp(1, 6));
    let mut sessions = runtime()
        .and_then(|environment| (0..workers).map(|_| load(&environment)).collect::<ort::Result<Vec<_>>>())
        .map_err(|e| format!("The model did not load: {e}"))?;

    let mut frames: VecDeque<Vec<u8>> = VecDeque::new(); // frames[0] is frame number `base`
    let mut base = 0usize;
    let mut total = 0usize;
    let mut open = true;
    let mut scores: Scores = Vec::new();
    let mut checked = 0usize;
    while open || scores.len() < total {
        // The window that scores frames n.. starts EDGE frames before n.
        while open && total < scores.len() + (workers - 1) * STEP + WINDOW - EDGE {
            let mut frame = vec![0u8; BYTES];
            match pipe.read_exact(&mut frame) {
                Ok(()) => {
                    frames.push_back(frame);
                    total += 1;
                }
                Err(_) => open = false,
            }
        }
        if total == 0 {
            return Err("ffmpeg cannot read this clip. Convert it to MP4 and try again.".into());
        }
        let from = scores.len();
        let windows: Vec<Vec<&[u8]>> = (0..workers)
            .map(|w| from + w * STEP)
            .filter(|&first| first < total)
            .map(|first| (0..WINDOW).map(|t| (first + t).saturating_sub(EDGE).clamp(base, total - 1)).map(|i| frames[i - base].as_slice()).collect())
            .collect();
        let parts: Vec<ort::Result<Scores>> = thread::scope(|scope| {
            let handles: Vec<_> = windows.iter().zip(&mut sessions).map(|(w, session)| scope.spawn(move || score(session, w))).collect();
            handles.into_iter().map(|h| h.join().unwrap()).collect()
        });
        for part in parts {
            scores.extend(part.map_err(|e| format!("The analysis failed: {e}"))?);
        }
        scores.truncate(total);
        let ready = if open { scores.len() - 2 } else { scores.len() };
        for at in checked..ready {
            for (action, label) in ["break", "place"].into_iter().enumerate() {
                if !is_peak(&scores, at, action, floor) {
                    continue;
                }
                let logits = &scores[at].1[action];
                let top = logits.iter().cloned().fold(f32::MIN, f32::max);
                let total = top + logits.iter().map(|v| (v - top).exp()).sum::<f32>().ln();
                // The block is whole just before a break and just after a placement.
                let whole = |back: usize| {
                    let i = if action == 0 { at.saturating_sub(back) } else { at + back - 1 };
                    &frames[i.clamp(base, base + frames.len() - 1) - base]
                };
                let picture = whole(3);
                let around = (2..5).flat_map(|back| (31..81).flat_map(move |y| (31..81).map(move |x| pixel(whole(back), x, y))));
                found(Event {
                    seconds: at as f64 / RATE, action: label, score: scores[at].0[action],
                    votes: logits.iter().enumerate().map(|(i, v)| v - total - if i == OTHER { OTHER_COST } else { 0.0 }).collect(), look: names::look(around),
                    image: jpeg(picture, SIDE, 0, THUMB, HEIGHT),
                });
            }
        }
        checked = ready;
        let keep = checked.min(scores.len().saturating_sub(EDGE)).saturating_sub(4);
        while base < keep {
            frames.pop_front();
            base += 1;
            // Names are only needed around the current position.
            scores[base - 1].1 = [Vec::new(), Vec::new()];
        }
        progress(scores.len() as f64 / RATE);
    }
    let _ = child.wait();
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Also proves that ONNX Runtime and the weights work on the system running the tests.
    #[test]
    fn a_still_picture_has_no_events() {
        let environment = runtime().unwrap();
        let mut session = load(&environment).unwrap();
        let still = vec![90u8; BYTES];
        let scores = score(&mut session, &[still.as_slice(); WINDOW]).unwrap();
        assert_eq!(scores.len(), STEP);
        assert_eq!(scores[0].1[0].len(), KINDS.len());
        // 0.25 is the weakest score the panel ever shows, at full sensitivity.
        assert!(scores.iter().all(|(p, _)| p[0] < 0.25 && p[1] < 0.25));
    }
}
