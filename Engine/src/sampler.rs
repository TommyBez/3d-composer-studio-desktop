//! All instrument data is immutable and shared between live and file renderers.
use crate::{
    mixer::{Event, Strip},
    Gesture, Sound, SOUNDS,
};
const RATE: f32 = 48000.;
const VOICES: usize = 48;

#[repr(C)]
#[derive(Clone, Copy, Default)]
pub struct Zone {
    key: u32,
    velocity: u32,
    rr: u32,
    offset: u32,
    length: u32,
    loop_at: u32,
    cents: f32,
}
#[derive(Default)]
pub struct Bank {
    slots: Vec<Option<Instrument>>,
}
pub struct Instrument {
    zones: Vec<Zone>,
    left: Vec<f32>,
    right: Vec<f32>,
}
impl Bank {
    pub fn insert(&mut self, slot: usize, left: &[f32], right: &[f32], zones: &[Zone]) -> bool {
        if slot >= SOUNDS.len()
            || zones.is_empty()
            || zones.len() > 512
            || zones.iter().any(|z| {
                z.offset as usize + z.length as usize > left.len()
                    || z.length < 8
                    || z.key > 127
                    || z.loop_at + 4 >= z.length
                    || !z.cents.is_finite()
            })
            || (!right.is_empty() && left.len() != right.len())
        {
            return false;
        }
        if self.slots.len() <= slot {
            self.slots.resize_with(slot + 1, Default::default);
        }
        self.slots[slot] = Some(Instrument {
            zones: zones.to_vec(),
            left: left.to_vec(),
            right: right.to_vec(),
        });
        true
    }
    fn get(&self, slot: usize) -> Option<&Instrument> {
        self.slots.get(slot)?.as_ref()
    }
}
impl Instrument {
    fn choose(&self, pitch: u32, velocity: u32, seed: u32, fixed: bool) -> Option<Zone> {
        let mut best = u32::MAX;
        let mut chosen = None;
        let mut matches = 0u32;
        for &z in &self.zones {
            let distance = z.key.abs_diff(pitch);
            if fixed && distance != 0 {
                continue;
            }
            let score = distance * 256 + z.velocity.abs_diff(velocity);
            if score < best {
                best = score;
                chosen = Some(z);
                matches = 1;
            } else if score == best {
                matches += 1;
                if seed.is_multiple_of(matches) {
                    chosen = Some(z)
                }
            }
        }
        chosen
    }
}
struct Playing {
    zone: Zone,
    gesture: Gesture,
    slot: usize,
    key: u32,
    position: f64,
    step: f64,
    gain: [f32; 2],
    duration: u32,
    envelope: f32,
    attack: f32,
    release: f32,
    filter: f32,
    z: [f32; 2],
    vibrato: f32,
    drift: f32,
    age: u32,
    alive: bool,
}
impl Playing {
    fn off(&mut self, hard: bool) {
        self.duration = 0;
        if hard {
            self.release = 0.994;
        }
    }
    #[inline]
    fn hermite(data: &[f32], i: usize, t: f32) -> f32 {
        let a = data[i - 1];
        let b = data[i];
        let c = data[i + 1];
        let d = data[i + 2];
        b + 0.5 * t * ((c - a) + t * ((2. * a - 5. * b + 4. * c - d) + t * (3. * (b - c) + d - a)))
    }
    fn process(&mut self, bank: &Bank, left: &mut [f32], right: &mut [f32]) {
        let Some(instrument) = bank.get(self.slot) else {
            self.alive = false;
            return;
        };
        let z = self.zone;
        let stereo = !instrument.right.is_empty();
        let limit = (z.length - 2) as f64;
        for (l, r) in left.iter_mut().zip(right.iter_mut()) {
            if self.position >= limit {
                if z.loop_at == 0 {
                    self.alive = false;
                    break;
                }
                self.position =
                    z.loop_at as f64 + (self.position - limit) % (limit - z.loop_at as f64);
            }
            if self.duration == 0 {
                self.envelope *= self.release;
                if self.envelope < 0.00006 {
                    self.alive = false;
                    break;
                }
            } else {
                self.duration -= 1;
                self.envelope += self.attack * (1. - self.envelope);
            }
            if self.vibrato > 0. && self.age & 63 == 0 {
                self.drift = 1. + self.vibrato * crate::math::sine(self.age as f32 * (5.17 / RATE));
            }
            let ix = self.position as usize;
            let f = (self.position - ix as f64) as f32;
            let base = z.offset as usize + ix;
            let x = Self::hermite(&instrument.left, base, f);
            let y = if stereo {
                Self::hermite(&instrument.right, base, f)
            } else {
                x
            };
            self.z[0] += self.filter * (x - self.z[0]);
            self.z[1] += self.filter * (y - self.z[1]);
            let (bend, pressure) = self.gesture.tick();
            let level = self.envelope * pressure;
            *l += self.z[0] * level * self.gain[0];
            *r += self.z[1] * level * self.gain[1];
            self.position += self.step * (self.drift * bend) as f64;
            self.age = self.age.wrapping_add(1);
        }
    }
}

pub struct Sampler {
    voices: Vec<Playing>,
    take: u32,
}
impl Sampler {
    pub fn new() -> Self {
        Self {
            voices: Vec::with_capacity(VOICES),
            take: 0,
        }
    }
    pub fn reset(&mut self) {
        self.voices.clear();
        self.take = 0;
    }
    pub fn stop(&mut self, key: Option<u32>) {
        for v in &mut self.voices {
            if key.is_none() || key == Some(v.key) {
                v.off(key.is_none());
            }
        }
    }
    /// Seat the mono spot microphones from the player's perspective. Keep
    /// the anchors in the centre and leave real stereo rooms untouched.
    fn placement(sound: Sound, key: u32) -> [f32; 2] {
        let p = match sound {
            Sound::Grand | Sound::House => ((key as f32 - 61.) * 0.014).clamp(-0.49, 0.49),
            Sound::Steel | Sound::Nylon => ((key as f32 - 59.) * 0.009).clamp(-0.17, 0.17),
            Sound::Pizzicato => ((59. - key as f32) * 0.012).clamp(-0.27, 0.27),
            Sound::Acoustic => match key {
                42 | 44 | 46 => -0.32,
                49 => -0.39,
                51 | 53 => 0.39,
                41 => 0.42,
                45 => 0.14,
                48 => -0.18,
                37 => -0.08,
                38 => -0.04,
                _ => 0.,
            },
            _ => 0.,
        };
        [(1. - p).sqrt(), (1. + p).sqrt()]
    }

    pub fn start(
        &mut self,
        bank: &Bank,
        s: &Strip,
        e: Event,
        skip: u32,
        gesture: &Gesture,
    ) -> bool {
        if !s.samples() {
            return false;
        }
        let sound = SOUNDS[s.sound as usize];
        let slot = if sound == Sound::House {
            Sound::Grand as usize
        } else {
            s.sound as usize
        };
        let Some(ins) = bank.get(slot) else {
            return false;
        };
        let fixed = sound.is_kit() || matches!(sound, Sound::Tambourine | Sound::Shaker);
        let vel = (e.velocity * 127. + 44. * (s.touch - 0.5)).clamp(1., 127.) as u32;
        let Some(zone) = ins.choose(e.pitch, vel, e.seed.wrapping_add(self.take), fixed) else {
            return false;
        };
        self.take = self.take.wrapping_add(1);
        if fixed && matches!(e.pitch, 42 | 44 | 46) {
            for v in &mut self.voices {
                if v.key == 46 {
                    v.off(true);
                }
            }
        }
        let max_gate = zone.length as f32 * RATE / 44100.;
        let step = (44100. / 48000.)
            * 2_f64.powf((e.pitch as f64 - zone.key as f64 - zone.cents as f64 * 0.01) / 12.);
        let position = 1. + skip as f64 * step;
        let length = if fixed { max_gate as u32 } else { e.length };
        let (amount, decay) = match sound {
            Sound::Acoustic => match e.pitch {
                36 => (1.14, 0.12),
                38 => (1.025, 0.15),
                42 | 44 => (0.36, 0.14),
                46 => (0.27, 0.14),
                49 | 51 | 53 => (0.36, 0.2),
                37 => (0.59, 0.2),
                _ => (0.72, 0.15),
            },
            Sound::Tambourine => (0.43, 0.1),
            Sound::Shaker => (0.64, 0.13),
            Sound::Grand => (0.68, 0.53),
            Sound::House => (0.64, 0.20),
            Sound::Electric | Sound::Pick => (0.71, 0.14),
            Sound::Upright => (0.88, 0.17),
            Sound::Nylon | Sound::Steel => (0.55, 0.28),
            Sound::Pizzicato => (0.74, 0.22),
            Sound::Harp | Sound::Vibraphone => (0.50, 0.65),
            Sound::Strings => (0.68, 0.5),
            Sound::Viola | Sound::Cello => (0.54, 0.5),
            _ => (0.52, 0.34),
        };
        let sec = decay * 2_f32.powf((s.release - 0.5) * 3.9);
        let rise = if skip > 0 {
            0.003
        } else {
            0.00008 + 0.003 * s.attack.powi(3) + 0.4 * (2. * s.attack - 1.).max(0.).powi(3)
        };
        let cutoff = (0.55 + e.velocity * 0.33 + (s.touch - 0.5) * 0.63).clamp(0.06, 0.995);
        let gain = amount * e.velocity.powf(1.23) * (0.76 + 0.48 * s.touch);
        let p = Playing {
            zone,
            gesture: *gesture,
            slot,
            key: e.pitch,
            position,
            step,
            gain: Self::placement(sound, e.pitch).map(|w| w * gain),
            duration: length.saturating_sub(skip).max(1),
            envelope: 0.,
            attack: 1. - (-1. / (RATE * rise)).exp(),
            release: (-7. / (RATE * sec)).exp(),
            filter: cutoff,
            z: [0.; 2],
            age: 0,
            drift: 1.,
            vibrato: if fixed || gesture.present() {
                0.
            } else {
                (s.motion - 0.5).max(0.) * 0.026
            },
            alive: true,
        };
        if self.voices.len() == VOICES {
            let idx = self
                .voices
                .iter()
                .enumerate()
                .min_by_key(|(_, v)| v.duration)
                .map_or(0, |(i, _)| i);
            self.voices[idx] = p;
        } else {
            self.voices.push(p)
        }
        true
    }
    pub fn render(&mut self, bank: &Bank, l: &mut [f32], r: &mut [f32]) {
        self.voices.retain_mut(|v| {
            v.process(bank, l, r);
            v.alive
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn mono_spot_placement_preserves_power_and_centre() {
        for key in 0..=127 {
            for sound in [
                Sound::Grand,
                Sound::Nylon,
                Sound::Acoustic,
                Sound::Pizzicato,
            ] {
                let [l, r] = Sampler::placement(sound, key);
                assert!((l * l + r * r - 2.).abs() < 1e-5);
                assert!((l + r) * 0.5 > 0.96);
            }
        }
        assert_eq!(Sampler::placement(Sound::Acoustic, 36), [1., 1.]);
        assert_eq!(Sampler::placement(Sound::Electric, 36), [1., 1.]);
        let [lo, hi] = Sampler::placement(Sound::Grand, 48);
        assert!(lo > hi);
        let [lo, hi] = Sampler::placement(Sound::Grand, 84);
        assert!(lo < hi);
    }
}
