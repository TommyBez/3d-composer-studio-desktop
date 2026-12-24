use crate::abi::{ExpressionPoint, BEND_CENTS, POINTS, PRESSURE_PERCENT};
use crate::math::cents;

#[derive(Clone, Copy)]
pub struct Gesture {
    values: [[f32; 2]; POINTS],
    count: usize,
    index: f32,
    increment: f32,
}
impl Default for Gesture {
    fn default() -> Self {
        Self {
            values: [[1., 1.]; POINTS],
            count: 0,
            index: 0.,
            increment: 0.,
        }
    }
}
impl Gesture {
    // Copy a curve that spans `elapsed` and `duration`, both in seconds. The
    // score may retire its points while the voice still plays them.
    pub fn new(points: &[ExpressionPoint], elapsed: f32, duration: f32, rate: f32) -> Self {
        let mut gesture = Self {
            count: points.len(),
            ..Self::default()
        };
        for (value, point) in gesture.values.iter_mut().zip(points) {
            *value = [
                cents((point.cents as f32).clamp(-BEND_CENTS, BEND_CENTS)),
                (point.pressure as f32).clamp(0., PRESSURE_PERCENT) / 100.,
            ];
        }
        let span = points.len().saturating_sub(1) as f32;
        let per_second = span / (elapsed + duration).max(0.001);
        gesture.increment = per_second / rate;
        gesture.index = (elapsed * per_second).min(span);
        gesture
    }
    pub fn present(&self) -> bool {
        self.count > 1
    }
    #[inline]
    pub fn tick(&mut self) -> (f32, f32) {
        if !self.present() {
            return (1., 1.);
        }
        let current = (self.index as usize).min(self.count - 2);
        let x = (self.index - current as f32).min(1.0);
        let a = self.values[current];
        let b = self.values[current + 1];
        self.index += self.increment;
        (a[0] + x * (b[0] - a[0]), a[1] + x * (b[1] - a[1]))
    }
}
