//! What the tests share: the catalogue of the app, a player for one instrument
//! and one for a whole score, and the meters of pitch and level.
use crate::abi::{ScoreEvent, StripSettings};
use crate::controls::Controls;
use crate::engine::Engine;
use crate::mixer::{Render, Score};
use crate::note::Note;
use crate::sampler::Bank;
use crate::sound::{Model, Sound};
use std::f64::consts::TAU;
use std::sync::atomic::Ordering::Relaxed;

const INSTRUMENTS: &str = include_str!("../../Resources/Instruments.json");

pub struct Item {
    pub id: &'static str,
    pub sound: Sound,
    pub family: &'static str,
    pub range: Option<[u32; 2]>,
    pub hits: Vec<u32>,
}
impl Item {
    fn registers(&self) -> Option<[u32; 3]> {
        self.range.map(|[low, high]| [low, (low + high) / 2, high])
    }
    pub fn keys(&self) -> Vec<u32> {
        if self.sound.is_kit() {
            drums()
        } else {
            self.registers().map_or(self.hits.clone(), Vec::from)
        }
    }
}

fn field(text: &'static str, name: &str, end: char) -> Option<&'static str> {
    let (_, rest) = text.split_once(&format!("\"{name}\": "))?;
    rest.split(end).next()
}
fn numbers(list: &str) -> Vec<u32> {
    let digits = list.split(|c: char| !c.is_ascii_digit());
    digits.filter_map(|n| n.parse().ok()).collect()
}
// The file is written with one field per line and an index for each item.
pub fn catalogue() -> Vec<Item> {
    let items = INSTRUMENTS.split("\"kit\"").next().unwrap();
    let items = items.split("\"id\": \"").skip(1);
    items
        .map(|text| Item {
            id: text.split('"').next().unwrap(),
            sound: Sound::from_id(field(text, "index", ',').unwrap().parse().unwrap()).unwrap(),
            family: field(text, "family", ',').unwrap().trim_matches('"'),
            range: field(text, "range", ']').map(|x| numbers(x).try_into().unwrap()),
            hits: field(text, "hits", ']').map_or(vec![], numbers),
        })
        .collect()
}
pub fn drums() -> Vec<u32> {
    let (_, kit) = INSTRUMENTS.split_once("\"kit\"").unwrap();
    let keys = kit.split("\"key\": ").skip(1);
    let mut keys: Vec<u32> = keys
        .map(|text| text.split(',').next().unwrap().parse().unwrap())
        .collect();
    keys.sort_unstable(); // the file has the order of the piano roll
    keys
}
pub fn registers(mine: fn(Model) -> bool) -> impl Iterator<Item = (Sound, [u32; 3])> {
    catalogue().into_iter().filter_map(move |item| {
        mine(item.sound.traits().model).then(|| (item.sound, item.registers().unwrap()))
    })
}

// Both sides of an engine that starts one note every `step` seconds, rendered
// in blocks of the given size.
pub fn perform(
    notes: impl IntoIterator<Item = Note>,
    step: f32,
    seconds: f32,
    block: usize,
) -> [Vec<f32>; 2] {
    let mut notes = notes.into_iter().peekable();
    let rate = notes.peek().unwrap().rate;
    let mut engine = Engine::new(rate);
    let count = (seconds * rate) as usize;
    let mut out = [vec![0.; count], vec![0.; count]];
    let [left, right] = &mut out;
    let mut started = 0;
    let blocks = left.chunks_mut(block).zip(right.chunks_mut(block));
    for (i, (l, r)) in blocks.enumerate() {
        while (i * block) as f32 >= started as f32 * step * rate {
            let Some(n) = notes.next() else { break };
            engine.add(n);
            started += 1;
        }
        engine.render(l, r);
    }
    out
}
pub fn stereo(n: Note, seconds: f32) -> [Vec<f32>; 2] {
    perform([n], 0., seconds, 128)
}
pub fn mix([left, right]: [Vec<f32>; 2]) -> Vec<f32> {
    left.iter()
        .zip(&right)
        .map(|(l, r)| 0.5 * (l + r))
        .collect()
}
pub fn mono(n: Note, seconds: f32) -> Vec<f32> {
    mix(stereo(n, seconds))
}

/// The transport and the mixer, without the exchange between two threads.
pub struct Player {
    pub controls: Controls,
    pub render: Render,
}
impl Player {
    pub fn new(bank: Bank, score: Score) -> Self {
        let mut render = Render::new(bank.into());
        render.exchange(score.into());
        let controls = Controls::default();
        controls.playing.store(true, Relaxed);
        Self { controls, render }
    }
    pub fn play(&mut self, frames: usize) -> [Vec<f32>; 2] {
        let mut out = [vec![0.; frames], vec![0.; frames]];
        let [left, right] = &mut out;
        self.render.process(&self.controls, left, right, 0, None);
        out
    }
}
pub fn event(pitch: u32, frame: u32, length: u32, velocity: f32) -> ScoreEvent {
    ScoreEvent {
        frame,
        length,
        pitch,
        seed: 1,
        velocity,
        point_start: 0,
        point_count: 0,
    }
}
/// A strip that sends nothing to the shared room.
pub fn dry(sound: Sound) -> StripSettings {
    StripSettings {
        sound: sound as u32,
        reverb: 0.,
        ..StripSettings::default()
    }
}
/// So quiet that the common compressor and limiter leave it alone, which makes
/// the output the sum of its parts.
pub fn quiet(sound: Sound) -> StripSettings {
    StripSettings {
        level: 0.02,
        ..dry(sound)
    }
}
/// A sine, with its frequency in cycles per sample.
pub fn tone(cycles: f64, length: usize) -> Vec<f32> {
    let turn = |i| TAU * (i as f64 * cycles).fract();
    (0..length).map(|i| 0.5 * turn(i).sin() as f32).collect()
}

pub fn energy(x: &[f32]) -> f32 {
    x.iter().map(|x| x * x).sum()
}
pub fn peak(x: &[f32]) -> f32 {
    x.iter().fold(0., |top, x| top.max(x.abs()))
}

// The signal turned down by a frequency, given in cycles per sample.
fn demodulated(x: &[f32], cycles: f64) -> impl Iterator<Item = [f64; 2]> + '_ {
    x.iter().enumerate().map(move |(i, x)| {
        let (s, c) = (TAU * (i as f64 * cycles).fract()).sin_cos();
        [*x as f64 * c, -*x as f64 * s]
    })
}
pub fn power(x: &[f32], cycles: f64) -> f32 {
    let mut sum = [0.; 2];
    for (i, y) in demodulated(x, cycles).enumerate() {
        let at = TAU * i as f64 / x.len() as f64;
        let window = 0.42 - 0.5 * at.cos() + 0.08 * (2. * at).cos();
        sum[0] += y[0] * window;
        sum[1] += y[1] * window;
    }
    (sum[0] * sum[0] + sum[1] * sum[1]) as f32
}

/// Follows the rotation of a partial against a steady reference. The window
/// chooses what else is left out: noise, vibrato, neighbouring partials.
pub struct Tuner {
    pub hz: f32,
    pub rate: f32,
    pub window: usize,
    pub hop: usize,
    // The mean turn between two hops, weighted by its power.
    turn: [f64; 2],
}
impl Tuner {
    pub fn new(hz: f32, rate: f32, window: f32, hop: f32) -> Self {
        Self {
            hz,
            rate,
            window: (window * rate) as usize,
            hop: (hop * rate) as usize,
            turn: [0.; 2],
        }
    }
    pub fn hear(&mut self, x: &[f32]) {
        let slow: Vec<_> = demodulated(x, self.hz as f64 / self.rate as f64).collect();
        let step = TAU / self.window as f64;
        let hann: Vec<_> = (0..self.window)
            .map(|i| 0.5 - 0.5 * (i as f64 * step).cos())
            .collect();
        let phasors: Vec<_> = (0..=x.len() - self.window)
            .step_by(self.hop)
            .map(|at| {
                let part = slow[at..].iter().zip(&hann);
                part.fold([0.; 2], |sum, (y, w)| {
                    [sum[0] + y[0] * w, sum[1] + y[1] * w]
                })
            })
            .collect();
        for pair in phasors.windows(2) {
            let (a, b) = (pair[0], pair[1]);
            self.turn[0] += a[0] * b[0] + a[1] * b[1];
            self.turn[1] += a[0] * b[1] - a[1] * b[0];
        }
    }
    pub fn strength(&self) -> f64 {
        self.turn[0].hypot(self.turn[1])
    }
    pub fn cents(&self) -> f32 {
        let drift = self.turn[1].atan2(self.turn[0]) / TAU * self.rate as f64 / self.hop as f64;
        1200. * (1. + drift as f32 / self.hz).log2()
    }
}
