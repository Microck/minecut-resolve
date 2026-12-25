use std::cmp::Ordering;

/// Python/NumPy round: nearest integer, with exact halves going to even.
pub fn round_ties_even(value: f64) -> f64 {
    if !value.is_finite() || value == 0.0 {
        return value;
    }
    let floor = value.floor();
    let fraction = value - floor;
    if fraction < 0.5 {
        floor
    } else if fraction > 0.5 {
        floor + 1.0
    } else if (floor as i128) % 2 == 0 {
        floor
    } else {
        floor + 1.0
    }
}

pub fn seconds_to_frames(seconds: f64, fps: f64) -> i64 {
    round_ties_even(seconds * fps) as i64
}

pub fn total_cmp(a: &f64, b: &f64) -> Ordering {
    a.total_cmp(b)
}

/// NumPy's default linear percentile, including its t >= 0.5 interpolation
/// branch. That branch avoids a different last-bit result from a + (b-a)*t.
pub fn percentile(sorted_values: &[f64], quantile: f64) -> f64 {
    assert!(!sorted_values.is_empty());
    if sorted_values.len() == 1 {
        return sorted_values[0];
    }
    let virtual_index = (sorted_values.len() - 1) as f64 * quantile;
    let previous = virtual_index.floor() as usize;
    let next = (previous + 1).min(sorted_values.len() - 1);
    let gamma = virtual_index - previous as f64;
    let a = sorted_values[previous];
    let b = sorted_values[next];
    let difference = b - a;
    if gamma >= 0.5 {
        b - difference * (1.0 - gamma)
    } else {
        a + difference * gamma
    }
}

pub fn sorted(values: &[f64]) -> Vec<f64> {
    let mut result = values.to_vec();
    result.sort_by(total_cmp);
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn python_rounding_uses_ties_to_even() {
        assert_eq!(seconds_to_frames(0.5, 1.0), 0);
        assert_eq!(seconds_to_frames(1.5, 1.0), 2);
        assert_eq!(seconds_to_frames(2.5, 1.0), 2);
        assert_eq!(seconds_to_frames(-0.5, 1.0), 0);
        assert_eq!(seconds_to_frames(-1.5, 1.0), -2);
    }

    #[test]
    fn percentile_matches_numpy_examples() {
        let values = sorted(&[-60.0, -55.0, -50.0, -45.0, -40.0, -10.0]);
        assert_eq!(percentile(&values, 0.25), -53.75);
        assert_eq!(percentile(&sorted(&[0.0, 10.0]), 0.95), 9.5);
    }
}
