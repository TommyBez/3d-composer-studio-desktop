//! Oscillators, organs and electronic basses. Every envelope and slow movement
//! is a function of the time since the attack, so a note resumed in the middle
//! continues exactly where it would have been.
use crate::math::{Chunk, CHUNK};
use crate::note::{Note, Played};
use crate::sound;

mod basses;
mod key;
mod leads;
mod organs;
mod osc;
mod pads;
use key::Key;
pub use organs::Rotary;

pub(crate) struct Electronic {
    key: Key,
    model: Model,
}

struct Patch {
    // Attack and release in seconds.
    rise: f32,
    release: f32,
    // Level at middle C, and the decibels that each octave above it adds to
    // keep the loudness even.
    level: f32,
    tilt: f32,
}

macro_rules! models {
    ($($name:ident in $family:ident $patch:tt),* $(,)?) => {
        enum Model {
            $($name($family::$name)),*
        }
        impl Model {
            fn new(sound: sound::Electronic, key: &mut Key) -> (Patch, Self) {
                match sound {
                    $(sound::Electronic::$name => (Patch $patch, Self::$name($family::$name::new(key))),)*
                }
            }
            fn render(&mut self, key: &mut Key, left: &mut Chunk, right: &mut Chunk) {
                match self {
                    $(Self::$name(model) => model.render(key, left, right)),*
                }
            }
        }
    };
}
models! {
    Church in organs { rise: 0.004, release: 1.15, level: 0.044, tilt: -0.7 },
    Gospel in organs { rise: 0.0012, release: 0.09, level: 0.050, tilt: -0.1 },
    Supersaw in leads { rise: 0.004, release: 0.42, level: 0.052, tilt: 0.1 },
    Acid in leads { rise: 0.0022, release: 0.075, level: 0.272, tilt: -0.6 },
    Sync in leads { rise: 0.004, release: 0.24, level: 0.115, tilt: 0.3 },
    Hoover in leads { rise: 0.012, release: 0.5, level: 0.157, tilt: -0.3 },
    Chip in leads { rise: 0.0008, release: 0.05, level: 0.193, tilt: 0.1 },
    Theremin in leads { rise: 0.062, release: 0.3, level: 0.144, tilt: 0.1 },
    Stab in leads { rise: 0.0012, release: 0.2, level: 0.106, tilt: 0.9 },
    Synthbrass in leads { rise: 0.011, release: 0.3, level: 0.102, tilt: 0. },
    Synthstrings in pads { rise: 0.075, release: 0.95, level: 0.092, tilt: -0.4 },
    Glass in pads { rise: 0.004, release: 1.6, level: 0.069, tilt: 0.1 },
    Sweep in pads { rise: 0.11, release: 1.5, level: 0.086, tilt: 0. },
    Vox in pads { rise: 0.07, release: 0.8, level: 0.190, tilt: -2.6 },
    Reese in basses { rise: 0.006, release: 0.14, level: 0.308, tilt: -0.4 },
    Eight in basses { rise: 0.0012, release: 0.2, level: 0.223, tilt: -1.0 },
    Fmbass in basses { rise: 0.0012, release: 0.13, level: 0.599, tilt: -0.2 },
    Wobble in basses { rise: 0.004, release: 0.11, level: 0.236, tilt: -0.2 },
}

pub fn play(n: &Note, sound: sound::Electronic) -> Played<Electronic> {
    let mut key = Key::new(n);
    let (patch, model) = Model::new(sound, &mut key);
    let octaves = (n.hz / 261.6).log2();
    let gain = patch.level * n.v * (patch.tilt * octaves / 6.02).exp2();
    Played {
        model: Electronic { key, model },
        rise: patch.rise,
        tail: patch.release,
        gain,
    }
}

impl Electronic {
    pub fn render(&mut self, left: &mut Chunk, right: &mut Chunk) {
        *left = [0.; CHUNK];
        *right = [0.; CHUNK];
        self.model.render(&mut self.key, left, right);
        for i in 0..CHUNK {
            left[i] *= self.key.pressure[i];
            right[i] *= self.key.pressure[i];
        }
        self.key.chunks += 1;
    }
}

#[cfg(test)]
mod tests;
