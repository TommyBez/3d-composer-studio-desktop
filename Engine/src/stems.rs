//! Synchronous offline multitrack tap. All parts go through the same
//! transport, sidechain detector, bus compressor and stereo limiter once.
//! Nothing is allocated for this tap in a real-time device.
use crate::effects::Pair;
use crate::BLOCK;

pub const DELAY: usize = 288;
pub const CAPACITY: usize = 4096;
struct Lane {
    // The part before the common limiter, with its look-ahead delay.
    history: [Pair; BLOCK + DELAY],
    // Planar L, R. The host can stream a block to disk before the next render.
    samples: [f32; CAPACITY * 2],
}
pub struct Stems {
    tracks: Vec<Lane>,
    subtotal: [Pair; BLOCK],
    wet: [f32; CAPACITY * 2],
    pub bus_gain: [f32; BLOCK],
    pub protection: [f32; BLOCK],
}
impl Stems {
    pub fn new(tracks: usize) -> Self {
        Self {
            tracks: (0..tracks)
                .map(|_| Lane {
                    history: [[0.; 2]; BLOCK + DELAY],
                    samples: [0.; CAPACITY * 2],
                })
                .collect(),
            subtotal: [[0.; 2]; BLOCK],
            wet: [0.; CAPACITY * 2],
            bus_gain: [1.; BLOCK],
            protection: [1.; BLOCK],
        }
    }

    pub fn count(&self) -> usize {
        self.tracks.len()
    }

    pub fn clear_block(&mut self, n: usize) {
        for lane in self
            .tracks
            .iter_mut()
            .map(|t| &mut t.samples)
            .chain([&mut self.wet])
        {
            lane[..n].fill(0.);
            lane[CAPACITY..CAPACITY + n].fill(0.);
        }
    }

    pub fn read(&self, index: usize, right: bool) -> *const f32 {
        let data = if index == self.tracks.len() {
            &self.wet
        } else if let Some(t) = self.tracks.get(index) {
            &t.samples
        } else {
            return std::ptr::null();
        };
        data[if right { CAPACITY } else { 0 }..].as_ptr()
    }

    // Subtract the previous subtotal in the same order as the mix accumulator.
    // Includes stereo position, ducking, insert FX and the smoothed fader.
    pub fn record(&mut self, j: usize, dry: &[Pair]) {
        let strip = &mut self.tracks[j];
        for (i, &sample) in dry.iter().enumerate() {
            let previous = if j == 0 { [0.; 2] } else { self.subtotal[i] };
            strip.history[DELAY + i] = [sample[0] - previous[0], sample[1] - previous[1]];
            self.subtotal[i] = sample;
        }
    }
    pub fn finish(&mut self, offset: usize, left: &[f32], right: &[f32]) {
        let n = left.len();
        let mut sum = [[0.0_f64; 2]; BLOCK];
        for t in &mut self.tracks {
            for (i, h) in t.history[DELAY..DELAY + n].iter_mut().enumerate() {
                h[0] *= self.bus_gain[i];
                h[1] *= self.bus_gain[i];
            }
            for (i, h) in t.history[..n].iter().enumerate() {
                let l = h[0] * self.protection[i];
                let r = h[1] * self.protection[i];
                t.samples[offset + i] = l;
                t.samples[CAPACITY + offset + i] = r;
                sum[i][0] += l as f64;
                sum[i][1] += r as f64;
            }
            t.history.copy_within(n..n + DELAY, 0);
        }
        // A separate stereo return preserves the shared room and ping-pong
        // network. Include the last few rounding bits for a clean null test.
        for i in 0..n {
            self.wet[offset + i] = (left[i] as f64 - sum[i][0]) as f32;
            self.wet[CAPACITY + offset + i] = (right[i] as f64 - sum[i][1]) as f32;
        }
    }
}
