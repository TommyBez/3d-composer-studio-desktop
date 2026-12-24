//! Pianos, bells and basses: modes excited by a hammer, a pick or a finger.
use crate::math::{cents, pole, saturate, sine, sweep, Chunk, Filter, Modes, Noise, CHUNK};
use crate::note::{Note, Played};
use crate::sound;

pub(crate) struct Struck {
    modes: Modes,
    contact: Option<Contact>,
    noise: Noise,
    felt: Filter,
    body: Filter,
    hammer: f32,
    hammer_pole: f32,
    snap: f32,
    drive: f32,
    ring: f32,
    phase: f32,
    speed: f32,
    tremolo: f32,
    bend: f32,
    bend_pole: f32,
    tension: f32,
    tension_pole: f32,
    mute_at: u32,
    damper: f32,
    finger: f32,
}

// A second set of modes that only sounds just after the stroke.
struct Contact {
    modes: Modes,
    at: f32,
    step: f32,
    window: fn(f32) -> f32,
}
impl Contact {
    fn new(n: &Note, mut modes: Modes, seconds: f32, window: fn(f32) -> f32) -> Self {
        modes.arrange();
        Self {
            modes,
            at: n.elapsed / seconds,
            step: 1. / (n.rate * seconds),
            window,
        }
    }
    fn render(&mut self, left: &mut Chunk, right: &mut Chunk) {
        if self.at >= 1. {
            return;
        }
        let (mut l, mut r) = ([0.; CHUNK], [0.; CHUNK]);
        self.modes.render(&mut l, &mut r);
        let mut window = [0.; CHUNK];
        for x in &mut window {
            if self.at >= 1. {
                break;
            }
            *x = (self.window)(self.at);
            self.at += self.step;
        }
        for i in 0..CHUNK {
            left[i] += l[i] * window[i] * window[i];
            right[i] += r[i] * window[i] * window[i];
        }
    }
}

struct Patch {
    // Attack and release in seconds.
    rise: f32,
    fall: f32,
    gain: f32,
    // The noise of the hammer: its level and seconds, how much of it rings in
    // the body, the hertz of its felt and what sounds above them.
    hammer: f32,
    impact: f32,
    ring: f32,
    felt: f32,
    snap: f32,
    drive: f32,
    // The noise of the damper, or of the finger, that ends the note.
    damper: f32,
    tremolo: f32,
    // How far the pitch starts from its own, for the pull and the stretch.
    bend: f32,
    tension: f32,
    contact: Option<Contact>,
}
const PLAIN: Patch = Patch {
    rise: 0.,
    fall: 0.,
    gain: 0.,
    hammer: 0.,
    impact: 0.,
    ring: 0.,
    felt: 0.,
    snap: 0.,
    drive: 0.,
    damper: 0.,
    tremolo: 0.,
    bend: 0.,
    tension: 0.,
    contact: None,
};

pub fn play(n: &Note, sound: sound::Struck) -> Played<Struck> {
    use sound::Struck::*;
    let mut modes = Modes::new(n.rate, n.elapsed);
    let mut noise = Noise(n.seed);
    let v = n.v;
    let bite = (n.touch * 0.9 + v * 0.55).clamp(0.08, 1.3);
    let random = noise.next();
    let short = ((0.177 - n.gate - n.elapsed) / 0.105).clamp(0., 1.);
    let muted = short * (1. - v * 0.52) + (0.60 - v).max(0.) * 0.68;
    let finger = random * n.motion;
    let hz = n.hz;
    // The felt of a hammer gets harder with the stroke.
    let felt = 1460.0 + 2370.0 * bite;
    let patch = match sound {
        Grand | House => {
            let mut soundboard = Modes::new(n.rate, n.elapsed);
            crate::piano::excite(n, &mut modes, &mut soundboard, bite, &mut noise);
            let contact = Some(Contact::new(n, soundboard, 0.51, |t| 1.0 - t * t));
            if sound == House {
                Patch {
                    rise: 0.0012,
                    fall: 0.391,
                    gain: 0.067,
                    hammer: 1.14 * bite,
                    impact: 0.012,
                    ring: 0.049,
                    drive: 0.125,
                    felt,
                    snap: 0.254,
                    damper: 0.016,
                    contact,
                    ..PLAIN
                }
            } else {
                // Dampers mute the middle register most quickly. The
                // heaviest bass strings and the undamped top ring on.
                let low = ((60. - n.midi as f32) / 23.).clamp(0., 1.);
                let undamped = ((n.midi as f32 - 79.) / 12.).clamp(0., 1.);
                Patch {
                    rise: 0.0026,
                    fall: 0.61 + low * 0.45 + undamped * 1.1,
                    gain: 0.154 + 0.038 * low,
                    hammer: 0.434 * bite,
                    impact: 0.012,
                    ring: 0.078,
                    drive: 0.082,
                    felt,
                    snap: 0.254,
                    damper: 0.016,
                    contact,
                    ..PLAIN
                }
            }
        }
        Electric => {
            // Pick position and the bridge pickup alter the same standing
            // waves. Finger damping shortens high modes much more rapidly.
            let p = 0.223 + finger * 0.038 + (1.0 - n.touch) * 0.042;
            let pickup = 0.151 + 0.024 * (hz / 100.0).ln() + finger * 0.012;
            // The higher frets shorten the sounding length. The pickup
            // moves closer to an antinode of the fundamental.
            let high = ((n.midi as f32 - 40.) / 13.).clamp(0., 1.);
            let partials = [
                0.742 + 0.38 * high,
                1.17 - 0.64 * high,
                0.279 - 0.098 * high,
                0.581 - 0.265 * high,
                0.118,
                0.058,
                0.036,
                0.028,
                0.026,
                0.026,
                0.022,
                0.018,
                0.017,
                0.013,
            ];
            for (i, weight) in partials.iter().enumerate() {
                let h = (i + 1) as f32;
                let position = (sine(0.5 * h * p) * sine(0.5 * h * pickup)).abs();
                let freq = hz * h * (1.0 + 0.000087 * h * h).sqrt();
                let amp = (0.24 + position) * weight;
                let duration = if i < 2 {
                    0.98 + 0.03 * i as f32
                } else if i == 2 {
                    0.241
                } else if i == 3 {
                    0.147
                } else {
                    0.146 / (1. + 0.27 * h)
                };
                let color = match i {
                    0 => 1. + finger * 0.082 - muted * 0.26,
                    1 => 1. - muted * 0.09,
                    2..=3 => (0.31 + 0.74 * bite) * (1. + 0.17 * finger),
                    _ => (0.58 + 1.6 * bite) * (1. + 0.42 * finger),
                };
                let age = duration * (0.78 + 0.48 * n.touch) * (1. - muted * 0.65);
                modes.add(freq, amp * color, age, 0.0, 0.06 * random - h * 0.044);
                modes.add(freq * 1.015, amp * 0.225 * v, 0.023, 0.0, -0.04 * h);
            }
            modes.add(680. + random * 55., 0.065 * bite, 0.012, 0.0, 0.1);
            // Secondary contact of the string with the next fret. The burst
            // follows the finger by a few ms and excites high, damped modes.
            let mut fret = Modes::new(n.rate, n.elapsed);
            for j in 0..15 {
                let k = (420. / hz).ceil() + j as f32;
                let f = k * hz * (1.0 + noise.next() * 0.03);
                let contact = (0.69 + 0.58 * finger) * (1. - 0.44 * muted);
                let amount =
                    (0.172 + 0.102 * noise.next()) * bite * contact / (1. + (f / 1220.).powi(3));
                fret.add(f, amount, 0.102, 0., noise.next());
            }
            let drop = if random < -0.5 {
                -0.098
            } else {
                0.067 + random * 0.074
            };
            Patch {
                rise: 0.0116 + 0.0059 * finger,
                fall: 0.135 - 0.085 * muted,
                gain: (0.307 - 0.053 * high) * (1. - 0.046 * finger),
                hammer: 0.327 * bite,
                impact: 0.015,
                ring: 0.052,
                drive: 0.29,
                felt: 860.0,
                damper: 0.044,
                bend: if n.elapsed == 0.0 {
                    drop * (n.motion * 1.35 + 0.15)
                } else {
                    0.0
                },
                tension: -0.016 * n.motion,
                contact: Some(Contact::new(n, fret, 0.050 + finger * 0.018, |t| {
                    sine(t * 0.5)
                })),
                ..PLAIN
            }
        }
        Tine => {
            // A stretched bell transient, a soft fundamental, and a
            // velocity-dependent bark through the virtual pickup.
            for (mult, amp, tau) in [
                (1.0, 0.84, 1.69),
                (2.0, 0.51, 0.84),
                (3.001, 0.19, 0.52),
                (4.013, 0.049, 0.21),
                (5.01, 0.095, 0.36),
                (6.19, 0.227, 0.12),
                (6.256, 0.107, 0.17),
                (9.287, 0.057, 0.067),
                (14.6, 0.056, 0.044),
            ] {
                let level = if mult == 1.0 { amp } else { amp * bite.powi(2) };
                let start = noise.next() * 0.13;
                modes.add(hz * mult, level, tau, -0.23, start);
                modes.add(
                    hz * mult * cents(6.6 * n.motion),
                    level * 0.57,
                    tau * 1.18,
                    0.46,
                    start - 0.049,
                );
            }
            Patch {
                rise: 0.0022,
                fall: 0.314,
                gain: 0.087,
                hammer: 0.072,
                impact: 0.012,
                ring: 0.044,
                drive: 0.49,
                felt,
                tremolo: 0.25 * n.motion,
                ..PLAIN
            }
        }
        Bell => {
            // A slightly asymmetric body splits each of the two lowest
            // modes. Control their beating without moving the main pitch.
            let split = (n.motion - 0.5) * 0.008;
            for (ratio, amp, time) in [
                (1., 0.791, 0.266),
                (1.004 + split, 0.158, 0.372),
                (2.002, 0.426, 0.218),
                (2.010 + 2. * split, 0.118, 0.167),
                (2.72, 0.109, 0.119),
                (2.996, 0.139, 0.155),
                (4.008, 0.132, 0.124),
                (5.425, 0.216, 0.053),
                (5.482, 0.164, 0.057),
                (8.941, 0.114, 0.051),
                (9.235, 0.096, 0.048),
            ] {
                let pan = noise.next() * (0.18 + 0.5 * n.motion);
                modes.add(
                    hz * ratio,
                    amp * if ratio > 1.5 { bite } else { 1. },
                    time,
                    pan,
                    random * 0.1,
                );
            }
            Patch {
                rise: 0.0026,
                fall: 0.468,
                gain: 0.084,
                hammer: 0.062,
                impact: 0.008,
                ring: 0.0,
                drive: 0.064,
                felt,
                ..PLAIN
            }
        }
        Pluck => {
            let position = 0.195 + finger * 0.058;
            for h in 1..=20 {
                let k = h as f32;
                let amp = sine(k * position * 0.5) * (1.0 + 0.2 * noise.next()) / k.powf(1.13);
                let tau = 0.53 / (1.0 + 0.38 * k);
                modes.add(
                    hz * k * (1. + 0.000048 * k * k),
                    amp * bite.powf(k.sqrt() - 1.),
                    tau,
                    finger * 0.16,
                    0.03 * k,
                );
            }
            Patch {
                rise: 0.0019,
                fall: 0.237,
                gain: 0.211,
                hammer: 0.147,
                impact: 0.014,
                ring: 0.03,
                drive: 0.17,
                felt,
                tension: 0.015 * bite * n.motion * (-n.elapsed / 0.104).exp(),
                ..PLAIN
            }
        }
    };
    modes.arrange();
    let model = Struck {
        modes,
        contact: patch.contact,
        noise,
        felt: Filter::new(patch.felt, 0.95, n.rate),
        body: Filter::new((hz * 1.78).clamp(125., 670.), 2.3, n.rate),
        hammer: patch.hammer * (-n.elapsed / patch.impact).exp(),
        hammer_pole: pole(patch.impact, n.rate),
        snap: patch.snap,
        drive: patch.drive,
        ring: patch.ring,
        phase: random,
        speed: 4.29 / n.rate,
        tremolo: patch.tremolo,
        bend: patch.bend,
        bend_pole: pole(if patch.bend < 0.0 { 0.027 } else { 0.013 }, n.rate),
        tension: patch.tension,
        tension_pole: pole(0.104, n.rate),
        mute_at: if patch.damper > 0. {
            (n.gate * n.rate) as u32
        } else {
            0
        },
        damper: patch.damper,
        finger: 0.0,
    };
    Played {
        model,
        rise: patch.rise,
        tail: patch.fall,
        gain: patch.gain * v * (0.66 + 0.4 * v),
    }
}

impl Struck {
    pub fn render(&mut self, left: &mut Chunk, right: &mut Chunk) {
        if self.tension.abs() + self.bend.abs() > 0.00006 {
            let mut bend = [0.; CHUNK];
            for ratio in &mut bend {
                if self.tension.abs() + self.bend.abs() <= 0.00006 {
                    break;
                }
                *ratio = self.bend + self.tension;
                self.bend *= self.bend_pole;
                self.tension *= self.tension_pole;
            }
            self.modes.render_bent(&bend, left, right);
        } else {
            self.modes.render(left, right);
        }
        if let Some(contact) = &mut self.contact {
            contact.render(left, right);
        }
        if self.mute_at > 0 || self.finger > 0.00001 || self.hammer > 0.000025 {
            for (l, r) in left.iter_mut().zip(right.iter_mut()) {
                let tick = self.touch();
                *l += tick;
                *r += tick;
            }
        }
        let level = 1. / self.drive;
        for side in [&mut *left, &mut *right] {
            for x in side {
                *x = saturate(*x * self.drive) * level;
            }
        }
        if self.tremolo > 0.0 {
            let mut phases = [self.speed; CHUNK];
            sweep(&mut self.phase, &mut phases);
            for i in 0..CHUNK {
                let pan = sine(phases[i]) * self.tremolo;
                left[i] *= 1.0 - pan;
                right[i] *= 1.0 + pan;
            }
        }
    }

    #[inline]
    fn touch(&mut self) -> f32 {
        let mut out = 0.;
        if self.mute_at > 0 {
            self.mute_at -= 1;
            if self.mute_at == 0 {
                self.finger = self.damper;
            }
        }
        if self.finger > 0.00001 {
            let contact = self.noise.next() * self.finger;
            out += self.body.tick(contact).1 * 0.8 + self.felt.tick(contact).1;
            self.finger *= self.hammer_pole;
        }
        if self.hammer > 0.000025 {
            let contact = self.noise.next() * self.hammer;
            let (_, felt, snap) = self.felt.tick(contact);
            out += felt + self.ring * self.body.tick(contact).0 + snap * self.snap;
            self.hammer *= self.hammer_pole;
        }
        out
    }
}
