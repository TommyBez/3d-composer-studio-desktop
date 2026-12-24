//! Stereo strip and shared time-based sends. All delay memory is reserved on construction.
use crate::math::{sine, step};
use crate::mixer::Strip;
use crate::BLOCK;
use std::f32::consts::TAU;

pub type Pair = [f32; 2];
pub struct Bus {
    pub dry: [Pair; BLOCK],
    pub room: [Pair; BLOCK],
    pub echo: [Pair; BLOCK],
    pub reduction: [f32; BLOCK],
}
impl Default for Bus {
    fn default() -> Self {
        Self {
            dry: [[0.; 2]; BLOCK],
            room: [[0.; 2]; BLOCK],
            echo: [[0.; 2]; BLOCK],
            reduction: [1.; BLOCK],
        }
    }
}
#[derive(Default)]
pub struct StripFX {
    gain: Pair,
    lo: Pair,
    mid: Pair,
    dc: Pair,
    state: [[f32; 6]; 2],
    phase: f32,
    spin: f32,
    rotor: Vec<Pair>,
    at: usize,
    initialized: bool,
    tone: f32,
    shelves: Pair,
    send: Pair,
}
impl StripFX {
    pub fn new() -> Self {
        Self {
            rotor: vec![[0.; 2]; 256],
            ..Self::default()
        }
    }
    pub fn reset(&mut self) {
        let mut ring = std::mem::take(&mut self.rotor);
        ring.fill([0.; 2]);
        *self = Self {
            rotor: ring,
            ..Self::default()
        }
    }
    #[inline]
    fn filter(&mut self, mut x: Pair, s: &Strip) -> Pair {
        let w = s.width;
        let mid = (x[0] + x[1]) * 0.5;
        let side = (x[0] - x[1]) * 0.5 * w;
        x = [mid + side, mid - side];
        let wobble = if s.phaser > 0. {
            step(&mut self.phase, 0.225 / 48000.)
        } else {
            0.
        };
        let rotation = if s.rotary > 0. {
            self.rotor[self.at] = x;
            step(&mut self.spin, (0.6 + 6.1 * s.rotary * s.rotary) / 48000.)
        } else {
            0.
        };
        for (i, u) in x.iter_mut().enumerate() {
            self.dc[i] += 0.0030 * (*u - self.dc[i]);
            *u -= self.dc[i];
            self.lo[i] += 0.024 * (*u - self.lo[i]);
            self.mid[i] += 0.374 * (*u - self.mid[i]);
            *u += self.lo[i] * self.shelves[0] + (*u - self.mid[i]) * (self.shelves[1] + self.tone);
            if s.drive > 0. {
                let t = *u * (1. + s.drive * 8.);
                *u = t / (1. + 0.34 * t * t) / (1. + 2.8 * s.drive)
            }
            if s.phaser > 0. {
                let coefficient = 0.65 + 0.29 * sine(wobble + i as f32 * 0.19);
                let mut filtered = *u;
                for z in &mut self.state[i] {
                    let y = *z - coefficient * filtered;
                    *z = filtered + coefficient * y;
                    filtered = y;
                }
                *u += s.phaser * (filtered - *u) * 0.46;
            }
            if s.rotary > 0. {
                let angle = rotation + i as f32 * 0.395;
                let delay = 71. + 32. * sine(angle);
                let index = (self.at + 256 - delay as usize) & 255;
                let a = self.rotor[index][i];
                let b = self.rotor[(index + 255) & 255][i];
                let horn = (a + (b - a) * delay.fract()) * (1. + 0.48 * sine(angle + 0.25));
                *u += s.rotary * (horn - *u) * 0.77;
            }
        }
        self.at = (self.at + 1) & 255;
        x
    }
    pub fn mix(&mut self, strip: &Strip, l: &[f32], r: &[f32], bus: &mut Bus, duck: f32) -> f32 {
        let theta = strip.pan * TAU * 0.25;
        let amp = strip.level * std::f32::consts::SQRT_2;
        let gains = [amp * theta.cos(), amp * theta.sin()];
        let tone = (strip.tone - 0.5) * 1.76;
        let eq = [
            2_f32.powf(strip.low / 6.) - 1.,
            2_f32.powf(strip.high / 6.) - 1.,
        ];
        let send = [strip.reverb * 0.66, strip.delay * 0.72];
        if !self.initialized {
            self.gain = gains;
            self.shelves = eq;
            self.tone = tone;
            self.send = send;
            self.initialized = true;
        }
        let mut peak = 0_f32;
        for i in 0..l.len() {
            self.tone += 0.003 * (tone - self.tone);
            let xy = self.filter([l[i], r[i]], strip);
            for c in 0..2 {
                self.shelves[c] += 0.003 * (eq[c] - self.shelves[c]);
                self.send[c] += 0.003 * (send[c] - self.send[c]);
                self.gain[c] += 0.005 * (gains[c] - self.gain[c]);
            }
            for (c, sample) in xy.into_iter().enumerate() {
                let y = sample * self.gain[c] * (1. - duck * (1. - bus.reduction[i]));
                bus.dry[i][c] += y;
                bus.room[i][c] += y * self.send[0];
                bus.echo[i][c] += y * self.send[1];
                peak = peak.max(y.abs());
            }
        }
        peak
    }
}

struct Line {
    buf: Vec<f32>,
    pos: usize,
    low: f32,
    feedback: f32,
}
impl Line {
    fn new(n: usize) -> Self {
        Self {
            buf: vec![0.; n],
            pos: 0,
            low: 0.,
            feedback: (-6.91 * n as f32 / (48000. * 2.65)).exp(),
        }
    }
    fn clear(&mut self) {
        self.buf.fill(0.);
        self.low = 0.;
    }
    #[inline(always)]
    fn tick(&mut self, x: f32) -> f32 {
        let y = self.buf[self.pos];
        self.buf[self.pos] = x;
        self.pos += 1;
        if self.pos == self.buf.len() {
            self.pos = 0;
        }
        y
    }
    fn diffuse(&mut self, x: f32) -> f32 {
        let y = self.buf[self.pos];
        self.tick(x - y * 0.63);
        0.63 * x + (1. - 0.63 * 0.63) * y
    }
}
pub struct Returns {
    room: [Line; 8],
    diffuser: [Line; 6],
    predelay: [Line; 2],
    delay: Vec<Pair>,
    echo_filter: Pair,
    pos: usize,
    detector: f32,
    volume: f32,
    initialized: bool,
}
impl Returns {
    pub fn new() -> Self {
        Self {
            room: [1493, 1709, 1951, 2137, 2381, 2683, 2851, 3011].map(Line::new),
            diffuser: [167, 397, 613, 233, 421, 697].map(Line::new),
            predelay: [813, 889].map(Line::new),
            delay: vec![[0.; 2]; 96004],
            echo_filter: [0.; 2],
            pos: 0,
            detector: 0.,
            volume: 1.,
            initialized: false,
        }
    }
    pub fn clear(&mut self) {
        for line in self
            .room
            .iter_mut()
            .chain(&mut self.diffuser)
            .chain(&mut self.predelay)
        {
            line.clear();
        }
        self.delay.fill([0.; 2]);
        self.echo_filter = [0.; 2];
        self.detector = 0.;
    }
    fn hall(&mut self, mut x: Pair) -> Pair {
        for (c, sample) in x.iter_mut().enumerate() {
            *sample = self.predelay[c].tick(*sample);
            for l in &mut self.diffuser[3 * c..3 * c + 3] {
                *sample = l.diffuse(*sample);
            }
        }
        // Orthogonal Householder matrix. HF absorption increases each round trip.
        let average = self.room.iter().map(|line| line.low).sum::<f32>() * 0.25;
        let mut tail = [0.; 2];
        for (i, line) in self.room.iter_mut().enumerate() {
            let u = line.tick(0.37 * x[i & 1] + line.feedback * (average - line.low));
            line.low += 0.51 * (u - line.low);
            tail[(i >> 1) & 1] += if matches!(i, 0 | 3 | 5 | 6) { u } else { -u };
        }
        [tail[0] * 0.55 + x[0] * 0.20, tail[1] * 0.55 + x[1] * 0.20]
    }
    pub fn mix(
        &mut self,
        bus: &Bus,
        n: usize,
        bpm: f32,
        master: f32,
        output: &mut [f32],
        mut curve: Option<&mut [f32; BLOCK]>,
    ) {
        let time = (48000. * 45. / bpm).round() as usize;
        let size = self.delay.len();
        if !self.initialized {
            self.volume = master;
            self.initialized = true;
        }
        for i in 0..n {
            let wet = self.delay[(size + self.pos - time) % size];
            let mut input = bus.room[i];
            for c in 0..2 {
                self.echo_filter[c] += 0.49 * (wet[1 - c] - self.echo_filter[c]);
                self.delay[self.pos][c] = bus.echo[i][c] + self.echo_filter[c] * 0.38;
                input[c] += wet[c] * 0.31;
            }
            self.pos = (self.pos + 1) % size;
            let hall = self.hall(input);
            let l = bus.dry[i][0] + wet[0] + hall[0];
            let r = bus.dry[i][1] + wet[1] + hall[1];
            let power = 0.5 * (l * l + r * r);
            let coef = if power > self.detector {
                0.0015
            } else {
                0.00016
            };
            self.detector += coef * (power - self.detector);
            self.volume += (master - self.volume) * 0.003;
            // Soft-knee stereo bus, then the independent oversampled peak limiter.
            let norm = 1. + 10. * self.detector;
            let g = self.volume * 1.35 / norm.sqrt().sqrt();
            if let Some(values) = curve.as_deref_mut() {
                values[i] = g
            }
            output[i] = l * g;
            output[i + n] = r * g;
        }
    }
}
