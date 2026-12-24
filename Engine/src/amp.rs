//! The amplifier and speaker shared by all the voices of an electric guitar.
//! Distortion must act on the sum of the strings, never on one at a time:
//! a power chord is made of the tones that its notes create together.
use crate::math::{pole, saturate, sine, step, Bank, Filter};
use crate::note::Note;
use crate::simd::F4;
use crate::sound::Sound;
use std::f32::consts::TAU;

// Two chains of all-pass sections whose sum rejects the upper half of the band
// by 70 dB. The same filter goes up and down between two rates.
struct Halfband {
    state: [[f32; 3]; 2],
    last: f32,
}
impl Halfband {
    const POLES: [[f32; 2]; 2] = [[0.079866426, 0.5453536], [0.28382935, 0.8344119]];
    fn new() -> Self {
        Self {
            state: [[0.; 3]; 2],
            last: 0.,
        }
    }
    #[inline(always)]
    fn chain(&mut self, side: usize, mut x: f32) -> f32 {
        let state = &mut self.state[side];
        for (i, a) in Self::POLES[side].iter().enumerate() {
            let y = state[i] + a * (x - state[i + 1]);
            state[i] = x;
            x = y;
        }
        state[2] = x;
        x
    }
    #[inline(always)]
    fn up(&mut self, x: f32) -> [f32; 2] {
        [self.chain(0, x), self.chain(1, x)]
    }
    #[inline(always)]
    fn down(&mut self, x: [f32; 2]) -> f32 {
        let late = self.chain(1, x[0]);
        let out = 0.5 * (self.chain(0, x[1]) + self.last);
        self.last = late;
        out
    }
}

#[derive(Clone, Copy)]
enum Channel {
    Clean,
    // The gain between the two tubes, and the level under which the hiss and
    // the last remains of a note close down.
    Tubes { second: f32, floor: f32 },
}

#[derive(Clone, Copy)]
struct Voicing {
    channel: Channel,
    drive: f32,
    bias: f32,
    level: f32,
    accent: f32,
    // What reaches the first tube: bass, middle and treble around a centre.
    tone: [f32; 3],
    center: f32,
    // Resonance of the box, scoop, presence and top of the speaker.
    box_level: f32,
    scoop: f32,
    presence: f32,
    top: f32,
    chorus: f32,
}

pub struct Amp {
    sound: Option<Sound>,
    voicing: Voicing,
    rate: f32,
    drive: f32,
    volume: f32,
    target: [f32; 2],
    change: f32,
    depth: f32,
    follow: f32,
    attack: f32,
    recover: f32,
    input: Filter,
    tone: Filter,
    up: [Halfband; 2],
    down: [Halfband; 2],
    coupling: [f32; 2],
    coupling_change: f32,
    plate: f32,
    plate_change: f32,
    cone: Filter,
    middle: Filter,
    top: [Bank; 2],
    line: Box<[f32]>,
    cursor: usize,
    swing: f32,
    quiet: u32,
}

const LINE: usize = 4096;

impl Amp {
    pub fn new(rate: f32) -> Self {
        let flat = Filter::new(1000., 0.7, rate);
        let bank = || Bank::new([flat; 4]);
        let mut amp = Self {
            sound: None,
            voicing: CLEAN,
            rate,
            drive: 0.,
            volume: 0.,
            target: [0.; 2],
            change: 1. - pole(0.012, rate),
            depth: 0.,
            follow: 0.,
            attack: 1. - pole(0.0008, rate),
            recover: 1. - pole(0.03, rate),
            input: flat,
            tone: flat,
            up: [Halfband::new(), Halfband::new()],
            down: [Halfband::new(), Halfband::new()],
            coupling: [0.; 2],
            coupling_change: 1. - (-TAU * 24. / (4. * rate)).exp(),
            plate: 0.,
            plate_change: 1. - (-TAU * 7200. / (4. * rate)).exp(),
            cone: flat,
            middle: flat,
            top: [bank(), bank()],
            line: vec![0.; LINE].into_boxed_slice(),
            cursor: 0,
            swing: 0.,
            quiet: u32::MAX,
        };
        amp.clear();
        amp
    }

    pub fn reset(&mut self) {
        self.sound = None;
        self.quiet = u32::MAX;
        self.cursor = 0;
        self.swing = 0.;
    }
    pub fn select(&mut self, n: &Note) {
        let Some(voicing) = voicing(n.sound) else {
            self.sound = None;
            return;
        };
        if self.sound != Some(n.sound) {
            self.sound = Some(n.sound);
            self.voicing = voicing;
            self.clear();
            self.quiet = u32::MAX;
        }
        // The touch of the player is also the hand on the gain knob.
        // The tubes level every stroke: the volume gives back some of it. A
        // clean channel gets louder with its gain, and has to be turned down.
        let gain = (3.2 * (n.touch - 0.5)).exp2();
        let level = voicing.level * (1. + voicing.accent * (n.v - 0.8));
        self.target = [
            voicing.drive * gain,
            match voicing.channel {
                Channel::Clean => level / gain,
                Channel::Tubes { .. } => level,
            },
        ];
        self.depth = n.motion;
        if self.quiet == u32::MAX {
            [self.drive, self.volume] = self.target;
        }
    }

    fn clear(&mut self) {
        let v = &self.voicing;
        let filter = |hz: f32, q: f32| Filter::new(hz, q, self.rate);
        self.input = filter(82., 0.7);
        self.tone = filter(v.center, 0.55);
        self.cone = filter(104., 1.25);
        self.middle = filter(470., 0.8);
        // Two microphones hear a slightly different cone.
        let (near, far) = (v.top, v.top * 0.91);
        self.top = [
            Bank::new([
                filter(near, 0.58),
                filter(far, 0.58),
                filter(2650., 1.1),
                filter(2350., 1.1),
            ]),
            Bank::new([
                filter(near, 1.25),
                filter(far, 1.25),
                filter(near, 1.25),
                filter(far, 1.25),
            ]),
        ];
        self.up = [Halfband::new(), Halfband::new()];
        self.down = [Halfband::new(), Halfband::new()];
        self.coupling = [0.; 2];
        self.plate = 0.;
        self.follow = 0.;
        self.line.fill(0.);
    }

    pub fn render(&mut self, left: &mut [f32], right: &mut [f32]) {
        if self.sound.is_none() {
            return;
        }
        let channel = self.voicing.channel;
        for (l, r) in left.iter_mut().zip(right) {
            let x = 0.5 * (*l + *r);
            if x != 0. {
                self.quiet = 0;
            } else if self.quiet as f32 > 0.3 * self.rate {
                // Counted in samples, so that it falls on the same one
                // whatever the size of the blocks.
                if self.quiet != u32::MAX {
                    self.clear();
                    self.quiet = u32::MAX;
                }
                continue;
            } else {
                self.quiet += 1;
            }
            self.drive += self.change * (self.target[0] - self.drive);
            self.volume += self.change * (self.target[1] - self.volume);
            let played = match channel {
                Channel::Clean => self.warm(x),
                Channel::Tubes { second, floor } => self.tubes(x, second, floor),
            };
            (*l, *r) = self.speaker(played);
        }
    }

    // What the preamplifier receives: no rumble, and the middle of the guitar
    // in front, so that the bass does not turn to mud when it is clipped.
    #[inline(always)]
    fn front(&mut self, x: f32) -> f32 {
        // Too small to be heard, enough to keep the filters out of the
        // slow range of the processor while they fall silent.
        let (_, _, x) = self.input.tick(x + 1e-20);
        let (low, band, high) = self.tone.tick(x);
        let [bass, middle, treble] = self.voicing.tone;
        bass * low + middle * band + treble * high
    }

    // An amplifier that is barely asked to work.
    #[inline(always)]
    fn warm(&mut self, x: f32) -> f32 {
        let x = self.front(x) * self.drive;
        let bias = self.voicing.bias;
        let y = saturate(x + bias) - saturate(bias);
        self.coupling[0] += 4. * self.coupling_change * (y - self.coupling[0]);
        (y - self.coupling[0]) * self.volume
    }

    // Two tubes in series at four times the rate. The first one clips a side
    // of the wave more than the other, the capacitor after it recentres what
    // is left, and the second one squares it.
    #[inline(always)]
    fn tubes(&mut self, x: f32, second: f32, floor: f32) -> f32 {
        let size = x.abs();
        let speed = if size > self.follow {
            self.attack
        } else {
            self.recover
        };
        self.follow += speed * (size - self.follow);
        let open = (self.follow / floor).powi(2);
        let gate = open / (1. + open);
        let x = self.front(x) * self.drive;
        let bias = self.voicing.bias;
        let rest = [saturate(bias), saturate(-0.6 * bias)];
        let mut pairs = self.up[0].up(x);
        for x in &mut pairs {
            let mut four = self.up[1].up(*x);
            for x in &mut four {
                let y = saturate(*x + bias) - rest[0];
                self.coupling[0] += self.coupling_change * (y - self.coupling[0]);
                self.plate += self.plate_change * (y - self.coupling[0] - self.plate);
                *x = saturate(second * self.plate - 0.6 * bias) - rest[1];
            }
            *x = self.down[1].down(four);
        }
        let y = self.down[0].down(pairs);
        self.coupling[1] += 4. * self.coupling_change * (y - self.coupling[1]);
        (y - self.coupling[1]) * gate * self.volume
    }

    // A paper cone in a wooden box: nothing under its resonance, a hollow
    // middle, a bite, and a steep end to the treble.
    #[inline(always)]
    fn speaker(&mut self, x: f32) -> (f32, f32) {
        let v = self.voicing;
        let (_, bump, x) = self.cone.tick(x);
        let x = x + v.box_level * bump;
        let (_, hollow, _) = self.middle.tick(x);
        let x = x - v.scoop * hollow;
        let (low, band, _) = self.top[0].tick(F4::splat(x));
        let edge = v.presence;
        let bright = F4::new([
            low.first() + edge * band.third(),
            low.second() + edge * band.fourth(),
            0.,
            0.,
        ]);
        let out = self.top[1].tick(bright).0;
        let (near, far) = (out.first(), out.second());
        self.line[self.cursor] = 0.5 * (near + far);
        // Reflections of the room, or the two moving taps of a chorus.
        let swing = step(&mut self.swing, 0.62 / self.rate);
        let sweep = 0.0021 * v.chorus * self.depth;
        let a = self.tap(0.0083 + sweep * sine(swing));
        let b = self.tap(0.0127 - sweep * sine(swing + 0.25));
        self.cursor = (self.cursor + 1) % LINE;
        let wet = (0.12 + 0.34 * v.chorus) * (0.3 + 1.4 * self.depth);
        let dry = 1. - 0.3 * wet;
        (dry * near + wet * a, dry * far + wet * b)
    }

    #[inline(always)]
    fn tap(&self, seconds: f32) -> f32 {
        let at = (seconds * self.rate).min(LINE as f32 - 2.);
        let whole = at as usize;
        let part = at - whole as f32;
        let read = |back: usize| self.line[(self.cursor + LINE - back) % LINE];
        read(whole) + part * (read(whole + 1) - read(whole))
    }
}

const CLEAN: Voicing = Voicing {
    channel: Channel::Clean,
    drive: 1.2,
    bias: 0.1,
    level: 0.9,
    accent: 0.,
    tone: [0.85, 1., 1.1],
    center: 700.,
    box_level: 0.3,
    scoop: 0.3,
    presence: 0.6,
    top: 6400.,
    chorus: 1.,
};
fn voicing(sound: Sound) -> Option<Voicing> {
    Some(match sound {
        Sound::Distortion => Voicing {
            channel: Channel::Tubes {
                second: 5.2,
                floor: 0.0026,
            },
            drive: 62.,
            bias: 0.32,
            level: 0.0515,
            accent: 0.75,
            tone: [0.42, 1.6, 1.],
            center: 820.,
            box_level: 0.75,
            scoop: 0.5,
            presence: 0.75,
            top: 4700.,
            chorus: 0.,
        },
        Sound::Crunch => Voicing {
            channel: Channel::Tubes {
                second: 1.7,
                floor: 0.0012,
            },
            drive: 10.5,
            bias: 0.42,
            level: 0.0665,
            accent: 0.45,
            tone: [0.6, 1.3, 1.05],
            center: 700.,
            box_level: 0.55,
            scoop: 0.22,
            presence: 0.7,
            top: 4900.,
            chorus: 0.,
        },
        Sound::Muted => Voicing {
            channel: Channel::Clean,
            drive: 1.5,
            bias: 0.12,
            level: 0.9,
            accent: 0.,
            tone: [0.8, 1., 1.],
            center: 700.,
            box_level: 0.35,
            scoop: 0.15,
            presence: 0.5,
            top: 5200.,
            chorus: 0.,
        },
        Sound::Clean => CLEAN,
        _ => return None,
    })
}

#[cfg(test)]
mod tests {
    use crate::note::Note;
    use crate::sound::Sound;
    use crate::testing::{perform, power};

    fn play(sound: Sound, keys: &[u32], gate: f32, seconds: f32) -> Vec<f32> {
        let notes = keys.iter().map(|&key| Note {
            motion: 0.,
            ..Note::new(sound, key, 0.9, gate, 191, 48000.)
        });
        let [left, _] = perform(notes, 0., seconds, 128);
        left
    }

    #[test]
    fn the_strings_of_a_chord_distort_together() {
        // The sum of a fifth contains tones that neither note has alone.
        let sum = (82.407 + 123.471) / 48000.;
        let heard = |keys: &[u32]| {
            let x = play(Sound::Distortion, keys, 2., 0.8);
            power(&x[9600..33600], sum).sqrt()
        };
        let chord = heard(&[40, 47]);
        let (root, fifth) = (heard(&[40]), heard(&[47]));
        assert!(chord > 8. * root.max(fifth), "{chord} {root} {fifth}");
    }

    #[test]
    fn the_amplifier_is_silent_without_strings_and_after_them() {
        for sound in [Sound::Clean, Sound::Muted, Sound::Crunch, Sound::Distortion] {
            let x = play(sound, &[52], 0.4, 3.);
            assert!(x[96000..].iter().all(|x| *x == 0.), "{sound:?}");
        }
    }
}
