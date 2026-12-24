//! Synchronous offline multitrack tap. All parts go through the same
//! transport, sidechain detector, bus compressor and stereo limiter once.
//! Nothing is allocated for this tap in a real-time device.
use crate::abi::{RATE, STEM_FRAMES};
use crate::effects::Pair;
use crate::master;
use crate::math::BLOCK;

const DELAY: usize = master::latency(RATE);
struct Lane {
    // The part before the common limiter, with its look-ahead delay.
    history: [Pair; BLOCK + DELAY],
    // Planar L, R. The host can stream a block to disk before the next render.
    samples: [f32; STEM_FRAMES * 2],
}
pub struct Stems {
    tracks: Vec<Lane>,
    subtotal: [Pair; BLOCK],
    wet: [f32; STEM_FRAMES * 2],
    bus_gain: [f32; BLOCK],
    protection: [f32; BLOCK],
}
impl Stems {
    pub fn new(tracks: usize) -> Self {
        Self {
            tracks: (0..tracks)
                .map(|_| Lane {
                    history: [[0.; 2]; BLOCK + DELAY],
                    samples: [0.; STEM_FRAMES * 2],
                })
                .collect(),
            subtotal: [[0.; 2]; BLOCK],
            wet: [0.; STEM_FRAMES * 2],
            bus_gain: [1.; BLOCK],
            protection: [1.; BLOCK],
        }
    }

    pub fn count(&self) -> usize {
        self.tracks.len()
    }

    /// The block stays silent where the transport renders nothing.
    pub fn begin(&mut self, n: usize) {
        for lane in self
            .tracks
            .iter_mut()
            .map(|t| &mut t.samples)
            .chain([&mut self.wet])
        {
            lane[..n].fill(0.);
            lane[STEM_FRAMES..STEM_FRAMES + n].fill(0.);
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
        data[if right { STEM_FRAMES } else { 0 }..].as_ptr()
    }

    // Call in the order in which the mix adds the parts to `dry`: each part is
    // the difference from the running sum before it.
    pub fn record(&mut self, j: usize, dry: &[Pair]) {
        let strip = &mut self.tracks[j];
        for (i, &sample) in dry.iter().enumerate() {
            let previous = if j == 0 { [0.; 2] } else { self.subtotal[i] };
            strip.history[DELAY + i] = [sample[0] - previous[0], sample[1] - previous[1]];
            self.subtotal[i] = sample;
        }
    }
    /// The gain of the bus compressor and that of the limiter with the fade of
    /// the transport, which the mix writes between `record` and `finish`.
    pub fn gains(&mut self) -> (&mut [f32; BLOCK], &mut [f32; BLOCK]) {
        (&mut self.bus_gain, &mut self.protection)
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
                t.samples[STEM_FRAMES + offset + i] = r;
                sum[i][0] += l as f64;
                sum[i][1] += r as f64;
            }
            t.history.copy_within(n..n + DELAY, 0);
        }
        // A separate stereo return preserves the shared room and ping-pong
        // network. Include the last few rounding bits for a clean null test.
        for i in 0..n {
            self.wet[offset + i] = (left[i] as f64 - sum[i][0]) as f32;
            self.wet[STEM_FRAMES + offset + i] = (right[i] as f64 - sum[i][1]) as f32;
        }
    }
}
