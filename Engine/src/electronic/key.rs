//! The controls of a held key and the envelopes drawn from them.
use crate::gesture::Gesture;
use crate::math::{ease, sine, Chunk, Noise, CHUNK};
use crate::note::Note;
use crate::simd::F4;

// What a player controls while a key is held, common to every patch.
pub struct Key {
    pub gesture: Gesture,
    pub noise: Noise,
    pub hz: f32,
    pub rate: f32,
    pub velocity: f32,
    pub energy: f32,
    pub touch: f32,
    pub motion: f32,
    pub tied: bool,
    // Semitones from the previous note of a connected phrase.
    glide: f32,
    pub elapsed: f32,
    // Seconds from the attack to the release.
    pub end: f32,
    pub chunks: u32,
    pub sway: f32,
    // Cycles per sample, bends included, and the pressure of a sung gesture.
    pub pitch: Chunk,
    pub pressure: Chunk,
    bent: Option<f32>,
}

impl Key {
    pub fn new(n: &Note) -> Self {
        let mut noise = Noise(n.seed);
        let sway = noise.next().abs();
        Self {
            gesture: n.gesture,
            noise,
            hz: n.hz,
            rate: n.rate,
            velocity: n.v,
            energy: n.energy(),
            touch: n.touch,
            motion: n.motion,
            tied: n.glide != 0.,
            glide: if n.gesture.present() { 0. } else { n.glide },
            elapsed: n.elapsed,
            end: n.elapsed + n.gate,
            chunks: 0,
            sway,
            pitch: [0.; CHUNK],
            pressure: [1.; CHUNK],
            bent: None,
        }
    }

    pub fn time(&self) -> f32 {
        self.elapsed + (self.chunks * CHUNK as u32) as f32 / self.rate
    }

    fn next(&self) -> f32 {
        self.time() + CHUNK as f32 / self.rate
    }

    #[inline(always)]
    pub fn line(&self, at: impl Fn(f32) -> f32) -> Chunk {
        ramp(at(self.time()), at(self.next()))
    }

    #[inline(always)]
    pub fn tune(&mut self, bend: impl Fn(&Self, f32) -> f32) {
        let cycle = self.hz / self.rate;
        let at = |t| cycle * (bend(self, t) / 12.).exp2();
        let to = at(self.next());
        self.pitch = ramp(self.bent.unwrap_or_else(|| at(self.time())), to);
        self.bent = Some(to);
        if self.gesture.present() {
            for (pitch, pressure) in self.pitch.iter_mut().zip(&mut self.pressure) {
                let (ratio, force) = self.gesture.tick();
                *pitch *= ratio;
                *pressure = force;
            }
        }
    }

    pub fn slide(&self, t: f32, seconds: f32) -> f32 {
        if self.glide == 0. {
            0.
        } else {
            self.glide * fall(t, seconds)
        }
    }

    // The hand waits before it starts to shake. A sung line brings its own.
    pub fn vibrato(&self, t: f32, speed: f32, semitones: f32, delay: f32) -> f32 {
        let own = if self.gesture.present() { 0.2 } else { 1. };
        own * semitones * ease((t - delay) * 2.6) * sine(t * speed + self.sway)
    }

    pub fn open(&self, octaves: f32) -> f32 {
        ((self.energy - 0.6) * octaves).exp2()
    }
}

pub fn audible(hz: f32, rate: f32) -> f32 {
    ((0.45 - hz / rate) * 20.).clamp(0., 1.)
}

fn ramp(from: f32, to: f32) -> Chunk {
    let slope = (to - from) / CHUNK as f32;
    std::array::from_fn(|i| from + slope * i as f32)
}

#[derive(Default)]
pub struct Lanes(Option<F4>);
impl Lanes {
    #[inline(always)]
    pub fn follow(&mut self, key: &Key, at: impl Fn(f32) -> F4) -> [F4; CHUNK] {
        let to = at(key.next());
        let from = self.0.replace(to).unwrap_or_else(|| at(key.time()));
        let slope = (to - from) * F4::splat(1. / CHUNK as f32);
        std::array::from_fn(|i| from + slope * F4::splat(i as f32))
    }
}

pub fn fall(t: f32, seconds: f32) -> f32 {
    (-t.max(0.) / seconds).exp()
}
