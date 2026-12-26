//! Names each event, letting lookalikes in the same recording vote together.
//!
//! A shader or a dark cave can fool the model on a single block, but rarely the same
//! way every time. Events that look alike share one name: the one they agree on most.

const BINS: [usize; 3] = [9, 9, 4];
const ALIKE: f32 = 0.86; // cosine similarity to the middle of a group

/// Colour around the crosshair, with overall brightness divided out.
/// `pixels` holds one or more small RGB pictures of the same block.
pub fn look(pixels: impl Iterator<Item = [f32; 3]>) -> Vec<f32> {
    let samples: Vec<_> = pixels.map(|[r, g, b]| {
        let chroma = r.max(g).max(b) - r.min(g).min(b);
        ([r, g, b].map(|c| (c + 4.0).ln()), chroma)
    }).collect();
    let mean = samples.iter().flat_map(|(p, _)| p).sum::<f32>() / (samples.len() * 3).max(1) as f32;
    // Keep neutral blocks visible. Scale their base weight with the light so
    // dimming the whole picture preserves the relative weight of ore flecks.
    let neutral_weight = (mean.exp() / 4.0).powi(2);
    let mut hist = vec![0f32; BINS.iter().product()];
    for (p, chroma) in samples {
        let [r, g, b] = p.map(|c| c - mean);
        let axes = [(r - g + 0.6) / 1.5, (b - (r + g) / 2.0 + 0.9) / 1.5, ((r + g + b) / 3.0 + 1.2) / 2.4];
        let at = |i: usize| ((axes[i] * BINS[i] as f32) as isize).clamp(0, BINS[i] as isize - 1) as usize;
        hist[(at(0) * BINS[1] + at(1)) * BINS[2] + at(2)] += neutral_weight + chroma * chroma;
    }
    unit(hist.iter().map(|v| v.sqrt()).collect())
}

fn unit(mut v: Vec<f32>) -> Vec<f32> {
    let length = v.iter().map(|x| x * x).sum::<f32>().sqrt().max(1e-6);
    v.iter_mut().for_each(|x| *x /= length);
    v
}

/// For each (look, log-probabilities) returns the index of the agreed name.
pub fn agree(items: &[(&[f32], &[f32])]) -> Vec<usize> {
    struct Group {
        sum: Vec<f32>,
        votes: Vec<f32>,
    }
    let mut groups: Vec<Group> = Vec::new();
    let member: Vec<usize> = items
        .iter()
        .map(|(look, votes)| {
            let near = |g: &Group| {
                let length = g.sum.iter().map(|x| x * x).sum::<f32>().sqrt();
                g.sum.iter().zip(*look).map(|(a, b)| a * b).sum::<f32>() / length
            };
            let best = groups.iter().enumerate().map(|(i, g)| (i, near(g))).max_by(|a, b| a.1.total_cmp(&b.1));
            let i = match best {
                Some((i, score)) if score >= ALIKE => i,
                _ => {
                    groups.push(Group { sum: vec![0.0; look.len()], votes: vec![0.0; votes.len()] });
                    groups.len() - 1
                }
            };
            groups[i].sum.iter_mut().zip(*look).for_each(|(a, b)| *a += b);
            // Capped, so one very sure mistake cannot outvote the rest.
            groups[i].votes.iter_mut().zip(*votes).for_each(|(a, b)| *a += b.max(-4.0));
            i
        })
        .collect();
    member
        .iter()
        .map(|&i| groups[i].votes.iter().enumerate().max_by(|a, b| a.1.total_cmp(b.1)).map_or(0, |(name, _)| name))
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lookalikes_outvote_one_wrong_guess() {
        let red = look([[200.0, 20.0, 20.0]; 50].into_iter());
        let grey = look([[90.0, 90.0, 90.0]; 50].into_iter());
        let sure = [-0.1, -3.0];
        let wrong = [-1.5, -0.3];
        let names = agree(&[(&red, &sure), (&red, &wrong), (&grey, &wrong), (&red, &sure)]);
        assert_eq!(names, [0, 0, 1, 0]);
    }

    #[test]
    fn ore_flecks_distinguish_blocks_with_the_same_stone_background() {
        let ore = |fleck| look((0..100).map(|i| if i < 8 { fleck } else { [80.0; 3] }));
        let gold = ore([250.0, 192.0, 32.0]);
        let iron = ore([230.0, 184.0, 145.0]);
        let names = agree(&[(&gold, &[-0.1, -3.0]), (&iron, &[-2.0, -0.2])]);
        assert_eq!(names, [0, 1]);
    }

    #[test]
    fn brightness_does_not_change_the_look() {
        let block = |light: f32| look((0..100).map(|i| if i % 4 == 0 { [230.0, 60.0, 50.0] } else { [110.0, 104.0, 98.0] }.map(|c: f32| c * light)));
        let (light, dark) = (block(1.0), block(0.6));
        assert!(light.iter().zip(&dark).map(|(a, b)| a * b).sum::<f32>() > 0.99);
    }
}
