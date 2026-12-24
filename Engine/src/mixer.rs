//! All event, mix, loop and preview timing is computed by the audio clock.
use crate::abi::{
    ExpressionPoint, ScoreEvent, ScoreSettings, StripSettings, MASTER_METER, METERS, RATE,
    TAIL_FRAMES, TRACKS,
};
use crate::controls::{Controls, KeyEvent, KEYS};
use crate::effects::{Bus, Returns, StripFX};
use crate::engine::Engine;
use crate::gesture::Gesture;
use crate::master::Master;
use crate::math::{self, BLOCK};
use crate::note::Note;
use crate::piece::Piece;
use crate::sampler::{Bank, Sampler};
use crate::sound::Sound;
use crate::stems::Stems;
use std::sync::atomic::Ordering::{AcqRel, Acquire, Relaxed, Release};
use std::sync::Arc;
// The shared stages of a strip run on after its last note.
const AWAKE: u32 = 2 * RATE as u32;
/// How long a live key sounds when nobody lets it go.
const HELD: u32 = 15 * RATE as u32;
/// The fade of the last output after a jump of the transport, 3 ms.
const EDGE: u32 = 144;

pub struct Clip {
    pub left: Box<[f32]>,
    pub right: Option<Box<[f32]>>,
    pub start: u32,
}
#[derive(Clone)]
pub struct Part {
    pub strip: StripSettings,
    sound: Sound,
    pub events: Arc<[ScoreEvent]>,
    pub points: Arc<[ExpressionPoint]>,
    clip: Option<Arc<Clip>>,
}
#[derive(Clone)]
pub struct Score {
    pub info: ScoreSettings,
    pub parts: Vec<Part>,
}
impl Default for Score {
    fn default() -> Self {
        Self {
            info: ScoreSettings {
                length: 2 * RATE as u32,
                numerator: 4,
                denominator: 4,
                bpm: 120.,
                master: 0.75,
                duck: 0.,
            },
            parts: vec![],
        }
    }
}
impl Score {
    pub fn push(
        &mut self,
        strip: StripSettings,
        events: Arc<[ScoreEvent]>,
        points: Arc<[ExpressionPoint]>,
        clip: Option<Arc<Clip>>,
    ) -> bool {
        let Some(sound) = Sound::from_id(strip.sound) else {
            return false;
        };
        if self.parts.len() >= TRACKS {
            return false;
        }
        self.parts.push(Part {
            strip,
            sound,
            events,
            points,
            clip,
        });
        true
    }
}
#[derive(Clone, Copy)]
struct Segment {
    at: u32,
    n: usize,
    resume: bool,
    duck: f32,
}
struct Channel {
    synth: Engine,
    sampler: Sampler,
    effects: StripFX,
    identity: u32,
    sound: Sound,
    samples: bool,
    initialized: bool,
    last_gate: u32,
    last_pitch: u32,
    awake: u32,
}
impl Channel {
    fn new() -> Self {
        Self {
            synth: Engine::new(RATE),
            sampler: Sampler::new(),
            effects: StripFX::new(),
            identity: 0,
            sound: Sound::Grand,
            samples: false,
            initialized: false,
            last_gate: 0,
            last_pitch: 0,
            awake: 0,
        }
    }
    fn clear(&mut self) {
        self.synth.reset();
        self.sampler.reset();
        self.effects.reset();
        self.last_gate = 0;
        self.awake = 0;
        self.initialized = false;
    }
    fn release(&mut self, key: Option<u32>) {
        self.synth.release(key);
        self.sampler.stop(key);
    }
    fn trigger(
        &mut self,
        bank: &Bank,
        sound: Sound,
        s: &StripSettings,
        e: ScoreEvent,
        skip: u32,
        points: &[ExpressionPoint],
    ) {
        let left = e.length.saturating_sub(skip);
        let (elapsed, gate) = (skip as f32 / RATE, left as f32 / RATE);
        let first = e.point_start as usize;
        let curve = &points[first..first + e.point_count as usize];
        let gesture = Gesture::new(curve, elapsed, gate, RATE);
        if self.sampler.start(bank, sound, s, e, skip, &gesture) {
            return;
        }
        let legato = sound.traits().legato
            && self.last_gate > 0
            && self.last_gate.abs_diff(e.frame) < 1000
            && self.last_pitch.abs_diff(e.pitch) <= 7;
        self.synth.add(Note {
            gesture,
            elapsed,
            glide: if legato {
                self.last_pitch as f32 - e.pitch as f32
            } else {
                0.
            },
            attack: s.attack,
            touch: s.touch,
            motion: s.motion,
            length: 2_f32.powf((s.release - 0.5) * 2.8),
            ..Note::new(sound, e.pitch, e.velocity, gate, e.seed, RATE)
        });
        self.awake = self.awake.max(left.saturating_add(AWAKE));
        self.last_gate = e.frame + e.length;
        self.last_pitch = e.pitch;
    }
    fn render(&mut self, bank: &Bank, left: &mut [f32], right: &mut [f32]) {
        let n = left.len();
        if n == 0 {
            return;
        }
        if self.synth.idle() && self.awake == 0 {
            left.fill(0.);
            right.fill(0.);
        } else {
            self.synth.render(left, right);
            self.awake = self.awake.saturating_sub(n as u32);
        }
        self.sampler.render(bank, left, right);
    }
    fn ring(&mut self, bank: &Bank, strip: &StripSettings, n: usize, bus: &mut Bus) {
        let (mut l, mut r) = ([0.; BLOCK], [0.; BLOCK]);
        self.render(bank, &mut l[..n], &mut r[..n]);
        self.effects.mix(strip, &l[..n], &r[..n], bus, 0.);
    }
    fn play(&mut self, bank: &Bank, part: &Part, segment: Segment, bus: &mut Bus) -> f32 {
        let Segment {
            at,
            n,
            resume,
            duck,
        } = segment;
        let (s, sound) = (&part.strip, part.sound);
        let samples = s.samples != 0;
        let replaced = !self.initialized
            || s.identity != self.identity
            || self.sound != sound
            || self.samples != samples;
        if replaced {
            if s.identity != self.identity && self.initialized {
                self.clear();
            } else {
                self.release(None);
            }
            self.identity = s.identity;
            self.sound = sound;
            self.samples = samples;
            self.initialized = true;
        }
        let (mut l, mut r) = ([0.; BLOCK], [0.; BLOCK]);
        if let Some(clip) = &part.clip {
            let source = at.saturating_sub(clip.start) as usize;
            let offset = clip.start.saturating_sub(at) as usize;
            if offset < n && source < clip.left.len() {
                let read = (n - offset).min(clip.left.len() - source);
                let right = clip.right.as_deref().unwrap_or(&clip.left);
                l[offset..offset + read].copy_from_slice(&clip.left[source..source + read]);
                r[offset..offset + read].copy_from_slice(&right[source..source + read]);
            }
        } else {
            let first = part.events.partition_point(|e| e.frame < at);
            if (resume || replaced) && at > 0 && !sound.is_kit() {
                for &e in part.events[..first].iter().rev().take(96) {
                    if e.frame + e.length > at {
                        self.trigger(bank, sound, s, e, at - e.frame, &part.points)
                    }
                }
            }
            let mut start = 0;
            for &e in &part.events[first..] {
                let offset = (e.frame - at) as usize;
                if offset >= n {
                    break;
                }
                self.render(bank, &mut l[start..offset], &mut r[start..offset]);
                self.trigger(bank, sound, s, e, 0, &part.points);
                start = offset;
            }
            self.render(bank, &mut l[start..n], &mut r[start..n]);
        }
        let pump = if sound.is_kit() {
            0.
        } else if sound.traits().bass {
            duck
        } else {
            duck * 0.52
        };
        self.effects.mix(s, &l[..n], &r[..n], bus, pump)
    }
}
pub struct Render {
    pub score: Box<Score>,
    bank: Arc<Bank>,
    channels: Vec<Channel>,
    // Reorder only slot numbers, never the active synth and effect buffers.
    slots: [usize; TRACKS],
    last_output: [f32; 2],
    edge: [f32; 2],
    edge_left: u32,
    audition: Channel,
    returns: Returns,
    master: Master,
    position: u32,
    running: bool,
    kick: f32,
    pulse_age: u32,
    pulse_freq: f32,
    pressed: [bool; KEYS],
    preview: u32,
    tail: u32,
    fade: f32,
    after_seek: bool,
    last_count: usize,
}
impl Render {
    pub fn new(bank: Arc<Bank>) -> Self {
        Self {
            score: Box::default(),
            bank,
            channels: (0..TRACKS).map(|_| Channel::new()).collect(),
            slots: std::array::from_fn(|i| i),
            last_output: [0.; 2],
            edge: [0.; 2],
            edge_left: 0,
            audition: Channel::new(),
            returns: Returns::new(),
            master: Master::new(RATE),
            position: 0,
            running: false,
            kick: 0.,
            pulse_age: u32::MAX,
            pulse_freq: 0.,
            pressed: [false; KEYS],
            preview: 0,
            tail: 0,
            fade: 0.,
            after_seek: false,
            last_count: 0,
        }
    }
    pub fn exchange(&mut self, next: Box<Score>) -> Box<Score> {
        let prev = self.score.info;
        if prev.bpm != next.info.bpm {
            self.position =
                (self.position as f64 * (prev.bpm / next.info.bpm) as f64).round() as u32;
        }
        self.position %= next.info.length;
        if self.last_count > 0 {
            let mut ids = [usize::MAX; TRACKS];
            let mut used = [false; TRACKS];
            for (i, p) in next.parts.iter().enumerate() {
                let current = self.slots[i];
                let matches = |&j: &usize| {
                    let c = &self.channels[j];
                    !used[j] && c.initialized && c.identity == p.strip.identity
                };
                if matches(&current) {
                    ids[i] = current;
                    used[current] = true;
                } else if let Some(q) = self.slots[..self.last_count].iter().copied().find(matches)
                {
                    ids[i] = q;
                    used[q] = true;
                }
            }
            // Prioritize returning unused live channels to the front of the
            // free list so the normal cleanup pass clears a removed part.
            let mut free = self.slots.iter().copied().filter(|&j| !used[j]);
            for index in &mut ids {
                if *index == usize::MAX {
                    *index = free.next().unwrap();
                }
            }
            self.slots = ids;
        }
        std::mem::replace(&mut self.score, next)
    }
    fn keys(&mut self, ctrl: &Controls) {
        for (index, key) in ctrl.notes.iter().enumerate() {
            let Some(event) = KeyEvent::unpack(key.swap(0, Relaxed)) else {
                continue;
            };
            if self.pressed[index] || event == KeyEvent::Off {
                self.audition.release(Some(index as u32));
                self.pressed[index] = false;
            }
            if let KeyEvent::On {
                sound,
                velocity,
                samples,
            } = event
            {
                self.audition.trigger(
                    &self.bank,
                    sound,
                    &StripSettings {
                        samples: samples as u32,
                        ..StripSettings::default()
                    },
                    ScoreEvent {
                        frame: 0,
                        pitch: index as u32,
                        seed: 17081 + index as u32,
                        length: HELD,
                        velocity: velocity as f32 / 127.,
                        point_start: 0,
                        point_count: 0,
                    },
                    0,
                    &[],
                );
                self.pressed[index] = true;
                self.preview = HELD + TAIL_FRAMES;
            }
        }
        if self.preview > 0 && !self.pressed.contains(&true) {
            self.preview = self.preview.min(TAIL_FRAMES);
        }
    }
    fn pump(&mut self, bus: &mut Bus, at: u32, n: usize) {
        if self.score.info.duck == 0. {
            return;
        }
        for p in &self.score.parts {
            if !p.sound.is_kit() || p.strip.level == 0. {
                continue;
            }
            let i = p.events.partition_point(|e| e.frame < at);
            for e in &p.events[i..] {
                let index = (e.frame - at) as usize;
                if index >= n {
                    break;
                }
                if Piece::exact(e.pitch) == Some(Piece::Kick) {
                    bus.reduction[index] = 1. - e.velocity * 0.74;
                }
            }
        }
        for g in &mut bus.reduction[..n] {
            self.kick = self.kick.max(1. - *g);
            *g = 1. - self.kick;
            self.kick *= 0.99976;
        }
    }
    fn click(&mut self, bus: &mut Bus, at: u32, n: usize) {
        let s = self.score.info;
        let beat = 60. * RATE as f64 * 4. / (s.bpm as f64 * s.denominator as f64);
        let first = ((at as f64 - 0.499999) / beat).ceil().max(0.) as u32;
        let next = (first as f64 * beat).round() as u32;
        for i in 0..n {
            if at + i as u32 == next {
                self.pulse_age = 0;
                self.pulse_freq = if first.is_multiple_of(s.numerator) {
                    1610.
                } else {
                    1060.
                };
            }
            if self.pulse_age < 1800 {
                let t = self.pulse_age as f32 / RATE;
                let x = math::sine(t * self.pulse_freq) * (-116. * t).exp() * 0.22;
                bus.dry[i][0] += x;
                bus.dry[i][1] += x;
                self.pulse_age += 1;
            }
        }
    }
    pub fn process(
        &mut self,
        ctrl: &Controls,
        left: &mut [f32],
        right: &mut [f32],
        host: u64,
        mut stems: Option<&mut Stems>,
    ) {
        if let Some(tap) = stems.as_deref_mut() {
            tap.begin(left.len());
        }
        let seek = ctrl.seek.swap(u32::MAX, AcqRel);
        let playing = ctrl.playing.load(Acquire);
        if seek != u32::MAX {
            self.position = seek % self.score.info.length;
        }
        if seek != u32::MAX || playing != self.running {
            ctrl.transport_host
                .store(if playing { host } else { 0 }, Release);
            for &slot in &self.slots[..self.last_count] {
                self.channels[slot].clear();
            }
            self.edge = self.last_output;
            self.edge_left = EDGE;
            self.running = playing;
            self.after_seek = true;
            self.fade = 0.;
            self.kick = 0.;
            self.pulse_age = u32::MAX;
            if seek != u32::MAX || !playing {
                self.returns.clear();
                self.master.clear();
            }
            if !playing {
                self.tail = 0
            }
        }
        self.keys(ctrl);
        let mut done = 0;
        let mut peaks = [0_f32; METERS];
        while done < left.len() {
            let info = self.score.info;
            let mut n = BLOCK.min(left.len() - done);
            if self.running {
                n = n.min((info.length - self.position) as usize);
            }
            if !self.running && self.preview == 0 && self.tail == 0 {
                left[done..].fill(0.);
                right[done..].fill(0.);
                break;
            }
            let mut bus = Bus::default();
            if self.running {
                self.pump(&mut bus, self.position, n);
                if ctrl.click.load(Relaxed) {
                    self.click(&mut bus, self.position, n);
                }
            }
            let segment = self.running.then_some(Segment {
                at: self.position,
                n,
                resume: self.after_seek,
                duck: info.duck,
            });
            if self.running || self.tail > 0 {
                for (j, p) in self.score.parts.iter().enumerate() {
                    let channel = &mut self.channels[self.slots[j]];
                    if let Some(segment) = segment {
                        let peak = channel.play(&self.bank, p, segment, &mut bus);
                        peaks[j] = peaks[j].max(peak);
                    } else {
                        channel.ring(&self.bank, &p.strip, n, &mut bus);
                    }
                    if let Some(tap) = stems.as_deref_mut() {
                        tap.record(j, &bus.dry[..n]);
                    }
                }
            }
            if self.running {
                for j in self.score.parts.len()..self.last_count {
                    self.channels[self.slots[j]].clear();
                }
                self.last_count = self.score.parts.len();
                self.after_seek = false;
                self.position += n as u32;
                if self.position >= info.length {
                    self.position = 0;
                    if !ctrl.looping.load(Relaxed) {
                        ctrl.playing.store(false, Release);
                        self.running = false;
                        self.tail = TAIL_FRAMES;
                    }
                }
            } else {
                self.tail = self.tail.saturating_sub(n as u32);
            }
            if self.preview > 0 {
                self.audition
                    .ring(&self.bank, &StripSettings::default(), n, &mut bus);
                self.preview = self.preview.saturating_sub(n as u32);
            }
            let (bus_gain, mut protection) = stems.as_deref_mut().map(Stems::gains).unzip();
            self.returns.mix(
                &bus,
                n,
                info.bpm,
                info.master,
                &mut self.master.buffer,
                bus_gain,
            );
            self.master.render(n, protection.as_deref_mut());
            for i in 0..n {
                self.fade = (self.fade + 0.002).min(1.);
                if let Some(curve) = &mut protection {
                    curve[i] *= self.fade;
                }
                let l = self.master.buffer[i] * self.fade;
                let r = self.master.buffer[i + n] * self.fade;
                left[done + i] = l;
                right[done + i] = r;
                for (peak, x) in peaks[MASTER_METER..].iter_mut().zip([l, r]) {
                    *peak = peak.max(x.abs());
                }
            }
            if let Some(tap) = stems.as_deref_mut() {
                tap.finish(done, &left[done..done + n], &right[done..done + n]);
            }
            done += n;
        }
        for (l, r) in left
            .iter_mut()
            .zip(right.iter_mut())
            .take(self.edge_left as usize)
        {
            let weight = math::ease((self.edge_left - 1) as f32 / (EDGE - 1) as f32);
            *l += self.edge[0] * weight;
            *r += self.edge[1] * weight;
            self.edge_left -= 1;
        }
        if let (Some(&l), Some(&r)) = (left.last(), right.last()) {
            self.last_output = [l, r];
        }
        ctrl.position.store(self.position, Release);
        for (slot, v) in ctrl.meters.iter().zip(peaks) {
            slot.fetch_max(v.to_bits(), Relaxed);
        }
    }
}

#[cfg(test)]
mod tests;
