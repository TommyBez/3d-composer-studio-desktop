//! The voices of one strip and the stages that they share.
use crate::math::{pole, powers, Chunk, CHUNK};
use crate::note::{Note, Played};
use crate::sound::Model;
use crate::sustained::{bowed, brass, flutes, reeds, voices};
use crate::{
    amp, board, electronic, flute, hands, kits, original, plucked, strike, struck, sustained, synth,
};

const POLYPHONY: usize = 48;
const SLOT_BYTES: usize = 10_256;

// Every kind of voice. They all fit in the slots of one preallocated slab:
// boxing them would allocate on the audio thread at every note-on.
macro_rules! drivers {
    ($($name:ident($model:ty)),* $(,)?) => {
        #[expect(
            clippy::large_enum_variant,
            reason = "constant-size slots keep the render loop allocation-free"
        )]
        enum Driver {
            $($name($model)),*
        }
        impl Driver {
            fn render(&mut self, left: &mut Chunk, right: &mut Chunk) {
                match self {
                    $(Self::$name(model) => model.render(left, right)),*
                }
            }
        }
        $(impl From<Played<$model>> for Played<Driver> {
            fn from(p: Played<$model>) -> Self {
                Self {
                    model: Driver::$name(p.model),
                    rise: p.rise,
                    tail: p.tail,
                    gain: p.gain,
                }
            }
        })*
    };
}
drivers! {
    Struck(struck::Struck),
    Synth(synth::Synth),
    Flute(flute::Flute),
    Original(original::Original),
    Strike(strike::Strike),
    Plucked(plucked::Plucked),
    Sustained(sustained::Sustained),
    Electronic(electronic::Electronic),
}
const _: () = assert!(size_of::<Driver>() <= SLOT_BYTES);

struct Voice {
    driver: Driver,
    midi: u32,
    remaining: u32,
    duration: u32,
    left: Chunk,
    right: Chunk,
    // Starts with its value just before the chunk.
    envelope: [f32; CHUNK + 1],
    cursor: usize,
    attack_pole: f32,
    release: Chunk,
    gain: f32,
}
impl Voice {
    fn new(n: Note) -> Self {
        use Model::*;
        let played: Played<Driver> = match n.sound.traits().model {
            Struck(sound) => struck::play(&n, sound).into(),
            Synth(sound) => synth::play(&n, sound).into(),
            Flute(_) => flute::play(&n).into(),
            Original(sound) => match kits::added(&n, sound) {
                Some(played) => played.into(),
                None => original::play(&n, sound).into(),
            },
            Guitar(sound) => plucked::play(&n, |d| plucked::guitars(&n, sound, d)).into(),
            Plucked(sound) => plucked::play(&n, |d| plucked::plucked(&n, sound, d)).into(),
            Keyboard(sound) => plucked::play(&n, |d| plucked::keyboards(&n, sound, d)).into(),
            Bass(sound) => plucked::play(&n, |d| plucked::basses(&n, sound, d)).into(),
            Bar(sound) => plucked::play(&n, |d| plucked::bars(&n, sound, d)).into(),
            Bowed(sound) => sustained::play(&n, bowed::voicing(sound)).into(),
            Brass(sound) => sustained::play(&n, brass::voicing(sound)).into(),
            Pipe(sound) => sustained::play(&n, flutes::voicing(&n, sound)).into(),
            Reed(sound) => sustained::play(&n, reeds::voicing(sound)).into(),
            Voice(sound) => sustained::play(&n, voices::voicing(&n, sound)).into(),
            Electronic(sound) => electronic::play(&n, sound).into(),
            Kit(kit) => kits::play(&n, kit).into(),
            Hand(sound) => hands::play(&n, sound).into(),
        };
        let duration = (n.gate * n.rate).round() as u32;
        // The middle position is the instrument's own attack. Beyond it,
        // smooth even a percussion transient into a bowed onset.
        let rise = if n.elapsed > 0.0 {
            0.003
        } else {
            played.rise * 2.0_f32.powf(3.0 * (n.attack - 0.5))
                + ((n.attack - 0.5).max(0.0) * 2.0).powi(3) * 0.46
        };
        let tail = played.tail * n.length;
        Self {
            driver: played.model,
            midi: n.midi,
            duration,
            remaining: duration + (tail * n.rate).ceil() as u32,
            left: [0.; CHUNK],
            right: [0.; CHUNK],
            envelope: [0.; CHUNK + 1],
            cursor: CHUNK,
            attack_pole: pole(rise.max(0.00005), n.rate),
            release: powers(pole(tail * 0.154, n.rate)),
            gain: played.gain * n.sound.traits().trim,
        }
    }

    fn shape(&mut self) {
        let attack = 1.0 - self.attack_pole;
        let mut env = self.envelope[self.cursor];
        let ahead = &mut self.envelope[self.cursor + 1..];
        let held = (self.duration as usize).min(ahead.len());
        let (hold, fade) = ahead.split_at_mut(held);
        for i in 0..held {
            let next = env + attack * (1.0 - env);
            if next == env {
                hold[i..].fill(env);
                break;
            }
            env = next;
            hold[i] = env;
        }
        self.duration -= held as u32;
        for (slot, power) in fade.iter_mut().zip(&self.release) {
            *slot = env * power;
        }
    }

    // Closing the hi-hat cuts an open one short, even inside a chunk. So does
    // the hand that stops a triangle or a surdo.
    fn choke(&mut self, rate: f32) {
        self.duration = 0;
        self.release = powers(pole(0.004, rate));
        self.remaining = self.remaining.min((0.031 * rate) as u32);
        self.shape();
    }

    fn process(&mut self, left: &mut [f32], right: &mut [f32]) {
        let count = (self.remaining as usize).min(left.len());
        let mut done = 0;
        while done < count {
            if self.cursor == CHUNK {
                self.driver.render(&mut self.left, &mut self.right);
                self.envelope[0] = self.envelope[CHUNK];
                self.cursor = 0;
                self.shape();
            }
            let size = (CHUNK - self.cursor).min(count - done);
            let from = self.cursor..self.cursor + size;
            let env = &self.envelope[self.cursor + 1..][..size];
            for (bus, chunk) in [(&mut *left, &self.left), (&mut *right, &self.right)] {
                let bus = &mut bus[done..done + size];
                for ((out, x), env) in bus.iter_mut().zip(&chunk[from.clone()]).zip(env) {
                    *out += x * (env * self.gain);
                }
            }
            self.cursor += size;
            done += size;
        }
        self.remaining -= count as u32;
    }
}

pub struct Engine {
    rate: f32,
    board: board::Board,
    amp: amp::Amp,
    rotary: electronic::Rotary,
    voices: Vec<Voice>,
}
impl Engine {
    pub fn new(rate: f32) -> Self {
        Self {
            rate,
            board: board::Board::new(rate),
            amp: amp::Amp::new(rate),
            rotary: electronic::Rotary::new(rate),
            voices: Vec::with_capacity(POLYPHONY),
        }
    }
    // In place: the audio thread must not allocate.
    pub fn reset(&mut self) {
        self.voices.clear();
        self.board.reset();
        self.amp.reset();
        self.rotary.reset();
    }
    pub fn idle(&self) -> bool {
        self.voices.is_empty()
    }
    pub fn release(&mut self, key: Option<u32>) {
        for voice in &mut self.voices {
            if key.is_none_or(|key| key == voice.midi) {
                voice.choke(self.rate);
            }
        }
    }
    pub fn add(&mut self, n: Note) {
        if let Some(open) = n.sound.damps(n.midi) {
            self.release(Some(open));
        }
        self.board.select(n.sound, n.length);
        self.amp.select(&n);
        self.rotary.select(&n);
        let voice = Voice::new(n);
        if self.voices.len() == POLYPHONY {
            let victim = self
                .voices
                .iter()
                .enumerate()
                .min_by_key(|(_, v)| v.remaining)
                .unwrap()
                .0;
            self.voices[victim] = voice;
        } else {
            self.voices.push(voice);
        }
    }
    pub fn render(&mut self, left: &mut [f32], right: &mut [f32]) {
        left.fill(0.);
        right.fill(0.);
        for voice in &mut self.voices {
            voice.process(left, right);
        }
        self.board.render(left, right);
        self.amp.render(left, right);
        self.rotary.render(left, right);
        self.voices.retain(|v| v.remaining > 0);
    }
}

#[cfg(test)]
mod tests;
