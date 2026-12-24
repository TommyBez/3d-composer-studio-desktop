//! The first two kits, and the tambourine and the shaker that go with them.
use crate::jingles::{self, Jingles, Metal};
use crate::math::{
    pole, saturate, sine, step, Bank, Chunk, Filter, Modes, Noise, Stereo, INAUDIBLE,
};
use crate::note::{Note, Played};
use crate::piece::Piece::{self, *};
use crate::simd::F4;
use crate::sound;

pub(crate) struct Original {
    shell: Modes,
    jingles: Option<Jingles>,
    // Band, high, side and snare-wire filters of the same stick noise.
    colors: Bank,
    damping: Filter,
    snare: bool,
    rng: Noise,
    sweep: f32,
    sweep_pole: f32,
    phase: f32,
    delta: f32,
    pressure: f32,
    head_pole: f32,
    grain: f32,
    grain_pole: f32,
    edge: f32,
    edge_pole: f32,
    width: f32,
    metallic: bool,
    pan: f32,
    second_hit: u32,
    roll: f32,
}

struct Hit {
    // Attack and release in seconds.
    attack: f32,
    tail: f32,
    gain: f32,
    // The noise of the stick: a body and a sharp edge, their seconds, and
    // the hertz of its band and high-pass filters.
    grain: f32,
    grain_length: f32,
    edge: f32,
    edge_length: f32,
    filter: f32,
    highpass: f32,
    width: f32,
    pan: f32,
    // The head: its level, its pitch, how far above it starts, and the
    // seconds of the fall and of the ring.
    pressure: f32,
    delta: f32,
    sweep: f32,
    glide: f32,
    head: f32,
    // Seconds before the noise strikes again, and how hard.
    second_hit: f32,
    roll: f32,
    metallic: bool,
    metal: Option<Metal>,
}
const PLAIN: Hit = Hit {
    attack: 0.,
    tail: 0.,
    gain: 0.,
    grain: 0.,
    grain_length: 0.,
    edge: 0.,
    edge_length: 0.,
    filter: 0.,
    highpass: 0.,
    width: 0.11,
    pan: 0.,
    pressure: 0.,
    delta: 0.,
    sweep: 0.,
    glide: 0.021,
    head: 0.05,
    second_hit: 0.,
    roll: 0.,
    metallic: false,
    metal: None,
};

pub fn play(n: &Note, sound: sound::Original) -> Played<Original> {
    let machine = sound == sound::Original::Machine;
    let piece = Piece::exact(n.midi);
    let mut rng = Noise(n.seed);
    let variation = if machine {
        // Component drift is much smaller than the variation of a
        // stick strike. Keep the oscillator's final tuning and timing.
        Noise(n.seed.rotate_left(9) | 1).next() * n.motion * 0.29
    } else {
        rng.next() * n.motion
    };
    let mut stroke = Stroke {
        machine,
        v: n.v,
        variation,
        tone: 0.73 + 0.54 * n.touch + if machine { 0.32 * variation } else { 0. },
        rng,
        shell: Modes::new(n.rate, n.elapsed),
    };
    let hit = match piece {
        Some(Kick) => stroke.kick(),
        Some(Snare) => stroke.snare(),
        Some(Rim) => stroke.rim(),
        Some(LowTom) => stroke.tom(1., 1., 0.29),
        Some(MidTom) => stroke.tom(1.27 + 0.018 * variation, 0.86, 0.04),
        Some(HighTom) => stroke.tom(1.61 + 0.022 * variation, 0.73, -0.2),
        None if n.midi == 54 => stroke.tambourine(),
        None if n.midi == 70 => stroke.shaker(),
        _ => stroke.plates(piece),
    };
    let Stroke {
        tone,
        rng,
        mut shell,
        ..
    } = stroke;
    shell.arrange();
    let model = Original {
        shell,
        jingles: hit
            .metal
            .filter(|_| !machine)
            .map(|metal| Jingles::new(metal, n.rate, n.seed, n.touch, n.v)),
        snare: piece == Some(Snare),
        colors: Bank::new([
            Filter::new(hit.filter * tone, 1.15, n.rate),
            Filter::new(hit.highpass * tone, 0.71, n.rate),
            Filter::new(hit.highpass * tone * 1.25, 0.69, n.rate),
            Filter::new(1210. * tone, 1.17, n.rate),
        ]),
        damping: Filter::new(5480. * tone, 0.83, n.rate),
        rng,
        sweep: hit.sweep * if machine { 1. + 0.41 * variation } else { 1. } / n.rate,
        delta: hit.delta / n.rate,
        sweep_pole: pole(hit.glide, n.rate),
        phase: 0.0,
        pressure: hit.pressure,
        head_pole: pole(hit.head * n.length.sqrt(), n.rate),
        grain: hit.grain * (0.66 + 0.34 * n.v),
        grain_pole: pole(hit.grain_length * n.length, n.rate),
        edge: hit.edge * tone,
        edge_pole: pole(hit.edge_length, n.rate),
        width: hit.width,
        metallic: hit.metallic,
        pan: hit.pan,
        second_hit: (n.rate * hit.second_hit) as u32,
        roll: hit.roll,
    };
    Played {
        model,
        rise: hit.attack,
        tail: hit.tail,
        gain: hit.gain * n.v,
    }
}

struct Stroke {
    machine: bool,
    v: f32,
    variation: f32,
    tone: f32,
    rng: Noise,
    shell: Modes,
}
impl Stroke {
    fn kick(&mut self) -> Hit {
        let (v, variation) = (self.v, self.variation);
        let shell = &mut self.shell;
        shell.add(90. + 3. * variation, 0.27, 0.028, 0.0, 0.11);
        shell.add(154. + 5. * variation, 0.355, 0.019, 0.0, 0.05);
        shell.add(226., 0.088, 0.015, 0.0, 0.05);
        shell.add(1760. * self.tone, 0.109 * v, 0.0043, 0.0, 0.00);
        let kick = Hit {
            attack: 0.00052,
            tail: 0.27,
            grain: 0.36,
            grain_length: 0.017,
            edge: 0.32 * v,
            edge_length: 0.0043,
            filter: 1850.,
            highpass: 3640.,
            ..PLAIN
        };
        if self.machine {
            Hit {
                gain: 0.6,
                pressure: 1.08,
                delta: 44.5,
                sweep: 125.,
                glide: 0.021,
                head: 0.125,
                ..kick
            }
        } else {
            Hit {
                gain: 0.531,
                pressure: 0.787,
                delta: 47.3 + variation * 1.52,
                sweep: 113. + 66. * v,
                glide: 0.0098,
                head: 0.05,
                ..kick
            }
        }
    }

    fn snare(&mut self) -> Hit {
        let (v, variation) = (self.v, self.variation);
        // A quiet tap barely moves the centre of the head.
        // More of a ghost stroke is wire and shell, while a
        // backbeat has enough pressure to flex both heads.
        let centre = if self.machine {
            1.
        } else {
            (v / 0.85).min(1.).powf(0.52)
        };
        // Two coupled heads and the characteristic rerattle of wires.
        for (freq, amp, tau) in [
            (224., 0.581, 0.012),
            (285., 0.15, 0.015),
            (329., 0.241, 0.018),
            (411., 0.125, 0.015),
            (491., 0.169, 0.012),
            (731., 0.307, 0.0115),
            (935., 0.21, 0.012),
            (1094., 0.311, 0.011),
            (1472., 0.242, 0.011),
            (2194., 0.174, 0.007),
        ] {
            self.shell.add(
                freq * (1. + variation * 0.047),
                amp * centre * (1. + 0.19 * variation),
                tau * (0.78 + 0.22 * centre),
                0.03 * self.rng.next(),
                0.05 * self.rng.next(),
            );
        }
        let snare = Hit {
            attack: 0.00039,
            tail: 0.23,
            gain: 0.590,
            grain: 0.477,
            grain_length: 0.034,
            edge: 0.419,
            edge_length: 0.0076,
            filter: 4610.,
            highpass: 6080.,
            sweep: 34. + v * 19.,
            metal: Some(jingles::WIRES),
            ..PLAIN
        };
        if self.machine {
            Hit {
                width: 0.23,
                pressure: 1.52,
                delta: 184.,
                glide: 0.0058,
                head: 0.056,
                second_hit: 0.013,
                roll: 0.82,
                ..snare
            }
        } else {
            Hit {
                width: 0.29 + 0.06 * variation,
                pressure: (1.29 + 0.14 * variation) * centre,
                delta: 152.0 + variation * 3.7,
                glide: 0.0105,
                head: 0.0171,
                second_hit: 0.0093 + 0.0023 * variation,
                roll: 0.615 * v,
                ..snare
            }
        }
    }

    fn rim(&mut self) -> Hit {
        for (hz, amp) in [
            (423., 0.49),
            (660., 0.5),
            (1180., 0.59),
            (1850., 0.39),
            (2930., 0.37),
        ] {
            let hz = hz * (1. + self.variation * 0.034);
            self.shell.add(hz, amp, 0.029, -0.05, 0.05);
        }
        Hit {
            attack: 0.00032,
            tail: 0.17,
            gain: 0.29,
            grain: 0.65,
            grain_length: 0.012,
            edge: 0.83,
            edge_length: 0.0035,
            filter: 1120.,
            highpass: 2450.,
            ..PLAIN
        }
    }

    fn tom(&mut self, size: f32, ring: f32, pan: f32) -> Hit {
        for (hz, amp) in [(154., 0.34), (201., 0.32), (316., 0.25), (410., 0.13)] {
            self.shell.add(hz * size, amp, 0.106 * ring, -0.07, 0.03);
        }
        Hit {
            attack: 0.001,
            tail: 0.46 * ring,
            gain: 0.464,
            grain: 0.49,
            grain_length: 0.027,
            edge: 0.56,
            edge_length: 0.008,
            filter: 1750.,
            highpass: 3140.,
            pan,
            pressure: 1.0,
            delta: 104. * size,
            sweep: 51. * size,
            glide: 0.043,
            head: 0.117 * ring,
            ..PLAIN
        }
    }

    fn tambourine(&mut self) -> Hit {
        // Each pair of jingles has a slightly different strike
        // position. The counterstroke is delayed and decorrelated.
        let rng = &mut self.rng;
        for i in 0..15 {
            let f = (2740. + i as f32 * 592. + rng.next() * 125.) * self.tone;
            let p = rng.next() * 0.49;
            self.shell
                .add(f, 0.041, 0.041 + 0.018 * rng.next(), p, rng.next());
            self.shell.add(f * 1.016, 0.031, 0.029, -p, rng.next());
        }
        Hit {
            attack: 0.0097,
            tail: 0.30,
            gain: 0.169,
            grain: 0.52,
            grain_length: 0.034,
            edge: 0.28,
            edge_length: 0.018,
            filter: 10160.,
            highpass: 6830.,
            width: 0.52,
            pan: self.variation * 0.19,
            second_hit: 0.029 + 0.022 * self.variation,
            roll: 0.51,
            metal: Some(jingles::TAMBOURINE),
            ..PLAIN
        }
    }

    fn shaker(&mut self) -> Hit {
        Hit {
            attack: 0.0081,
            tail: 0.20,
            gain: 0.18,
            grain: 0.44,
            grain_length: 0.031,
            edge: 0.21,
            edge_length: 0.021,
            filter: 6920.,
            highpass: 4650.,
            width: 0.52,
            pan: self.variation * 0.19,
            second_hit: 0.027 + 0.022 * self.variation,
            roll: 0.48,
            metal: Some(jingles::SHAKER),
            ..PLAIN
        }
    }

    fn plates(&mut self, piece: Option<Piece>) -> Hit {
        let sustain = match piece {
            Some(Crash) => 0.54,
            Some(Open) => 0.128,
            Some(Pedal) => 0.046,
            _ => 0.032 + 0.009 * self.v,
        };
        // Close but non-harmonic modal pairs beat against each other.
        let brightness = 0.99 + 0.016 * self.variation;
        let rng = &mut self.rng;
        for freq in [
            1953., 3025., 3350., 4134., 4710., 5685., 6639., 7320., 9030., 10340., 10660., 13750.,
        ] {
            let f = freq * brightness;
            let amp = if f < 4500. { 0.031 } else { 0.053 };
            let decay = sustain * (0.72 + 0.23 * rng.next());
            let pos = rng.next() * 0.51;
            self.shell.add(f, amp, decay, pos, rng.next());
            self.shell
                .add(f * 1.024, amp, decay * 1.31, -pos, rng.next());
        }
        let closed = Hit {
            attack: 0.00067,
            tail: if self.machine { 0.071 } else { 0.407 },
            gain: 0.144,
            grain: 0.488,
            grain_length: sustain * 0.86,
            edge: 0.353,
            edge_length: 0.014,
            filter: 13270.,
            highpass: 9770.,
            width: 0.39,
            pan: -0.21,
            metallic: true,
            ..PLAIN
        };
        let metal = Some(jingles::CYMBAL);
        match piece {
            Some(Crash) => Hit {
                tail: 1.65,
                gain: 0.231,
                width: 0.83,
                pan: 0.17,
                metal,
                ..closed
            },
            Some(Open) => Hit {
                tail: 0.41,
                gain: 0.136,
                metal,
                ..closed
            },
            // The foot closes the plates without the snap of a stick.
            Some(Pedal) => Hit {
                edge: 0.12,
                filter: 6900.,
                highpass: 5100.,
                metal,
                ..closed
            },
            Some(Closed) => Hit { metal, ..closed },
            _ => closed,
        }
    }
}

impl Original {
    pub fn render(&mut self, left: &mut Chunk, right: &mut Chunk) {
        self.shell.render(left, right);
        if let Some(jingles) = self.jingles.as_mut() {
            jingles.render(left, right);
            if jingles.is_silent() {
                self.jingles = None;
            }
        }
        // A long gate outlives most strikes: only the head, or nothing at all,
        // is left once the noise is below -140 dB.
        if self.second_hit > 0 || self.grain + self.edge > INAUDIBLE {
            for (l, r) in left.iter_mut().zip(right.iter_mut()) {
                let (center, side) = self.hiss();
                *l += center - side;
                *r += center + side;
            }
        }
        if self.pressure > 0.00001 {
            for (l, r) in left.iter_mut().zip(right.iter_mut()) {
                if self.pressure <= 0.00001 {
                    break;
                }
                let head = sine(step(&mut self.phase, self.delta + self.sweep)) * self.pressure;
                *l += head;
                *r += head;
                self.pressure *= self.head_pole;
                self.sweep *= self.sweep_pole;
            }
        }
        for (side, gain) in [(left, 1.0 - self.pan), (right, 1.0 + self.pan)] {
            for x in side {
                *x = saturate(*x) * gain;
            }
        }
    }

    #[inline]
    fn hiss(&mut self) -> Stereo {
        if self.second_hit > 0 {
            self.second_hit -= 1;
            if self.second_hit == 0 {
                self.grain += self.roll * 0.314;
                self.edge += self.roll * 0.45;
            }
        }
        let noise = self.rng.next();
        let other = self.rng.next();
        let (_, bands, highs) = self.colors.tick(F4::new([noise, noise, other, noise]));
        let (band, high) = (bands.first(), highs.second());
        let stereo = highs.third() * self.width;
        let hiss = if self.metallic {
            0.38 * high + 0.95 * band
        } else {
            0.85 * band + 0.34 * high
        };
        let mut center = self.grain * hiss + self.edge * high;
        if self.snare {
            let transient = bands.fourth() * (1.33 * self.edge + 0.23 * self.grain);
            center = self.damping.tick(center + transient).0;
        }
        let side = (self.grain + self.edge) * stereo;
        self.grain *= self.grain_pole;
        self.edge *= self.edge_pole;
        (center, side)
    }
}
