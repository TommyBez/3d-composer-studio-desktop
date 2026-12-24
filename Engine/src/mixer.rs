//! Fixed 48 kHz rate keeps project timing identical across devices and exports.
//! All event, mix, loop and preview timing is computed by the audio clock.
use crate::bridge::Controls;
use crate::effects::{Bus, Returns, StripFX};
use crate::sampler::{Bank, Sampler};
use crate::stems::Stems;
use crate::{master::Master, Engine, Gesture, Note, Sound, BLOCK, SOUNDS};
use std::sync::atomic::Ordering::{AcqRel, Acquire, Relaxed, Release};
use std::sync::Arc;
pub const RATE: f32 = 48000.;
pub const SLOTS: usize = 64;

#[repr(C)]
#[derive(Clone, Copy, Debug)]
pub struct Strip {
    pub identity: u32,
    pub sound: u32,
    pub flags: u32,
    pub level: f32,
    pub pan: f32,
    pub tone: f32,
    pub reverb: f32,
    pub delay: f32,
    pub attack: f32,
    pub release: f32,
    pub touch: f32,
    pub motion: f32,
    pub rotary: f32,
    pub phaser: f32,
    pub low: f32,
    pub high: f32,
    pub width: f32,
    pub drive: f32,
}
impl Default for Strip {
    fn default() -> Self {
        Self {
            identity: 0,
            sound: 0,
            flags: 1,
            level: 0.72,
            pan: 0.5,
            tone: 0.5,
            reverb: 0.14,
            delay: 0.,
            attack: 0.5,
            release: 0.5,
            touch: 0.5,
            motion: 0.5,
            rotary: 0.,
            phaser: 0.,
            low: 0.,
            high: 0.,
            width: 1.,
            drive: 0.,
        }
    }
}
impl Strip {
    pub fn samples(&self) -> bool {
        self.flags & 1 != 0
    }
}
#[derive(Clone, Copy, Debug)]
#[repr(C)]
pub struct Event {
    pub frame: u32,
    pub length: u32,
    pub pitch: u32,
    pub seed: u32,
    pub velocity: f32,
    pub point_start: u32,
    pub point_count: u32,
}
#[derive(Clone, Copy)]
#[repr(C)]
pub struct Settings {
    pub length: u32,
    pub numerator: u32,
    pub denominator: u32,
    pub bpm: f32,
    pub master: f32,
    pub duck: f32,
}
pub struct Clip {
    pub left: Box<[f32]>,
    pub right: Option<Box<[f32]>>,
    pub start: u32,
}
#[derive(Clone)]
pub struct Part {
    pub strip: Strip,
    pub events: Arc<[Event]>,
    pub points: Arc<[[i16; 2]]>,
    pub clip: Option<Arc<Clip>>,
}
#[derive(Clone)]
pub struct Score {
    pub info: Settings,
    pub parts: Vec<Part>,
}
impl Default for Score {
    fn default() -> Self {
        Self {
            info: Settings {
                length: 96000,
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
/// One contiguous region of the score. All tracks use the same timeline
/// even when a host callback straddles the loop boundary.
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
    sound: u32,
    pcm: bool,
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
            sound: 0,
            pcm: false,
            initialized: false,
            last_gate: 0,
            last_pitch: 0,
            awake: 0,
        }
    }
    fn clear(&mut self) {
        self.synth.voices.clear();
        self.synth.amp.reset();
        self.synth.board.reset();
        self.synth.rotary.reset();
        self.sampler.reset();
        self.effects.reset();
        self.last_gate = 0;
        self.awake = 0;
        self.initialized = false;
    }
    fn release(&mut self, key: Option<u32>) {
        for v in self.synth.voices.iter_mut() {
            if key.is_none() || key == Some(v.midi) {
                v.choke(RATE);
            }
        }
        self.sampler.stop(key);
    }
    fn trigger(&mut self, bank: &Bank, s: &Strip, e: Event, skip: u32, points: &[[i16; 2]]) {
        // Copy only the active curve into the preallocated voice. A later score
        // change can retire its source immediately without invalidating the voice.
        let mut gesture = Gesture::default();
        if e.point_count > 1 {
            let at = e.point_start as usize;
            for &[cents, pressure] in &points[at..at + e.point_count as usize] {
                gesture.push(cents as f32, pressure as f32);
            }
            gesture.start(
                skip as f32 / RATE,
                e.length.saturating_sub(skip) as f32 / RATE,
                RATE,
            );
        }
        if self.sampler.start(bank, s, e, skip, &gesture) {
            return;
        }
        let sound = SOUNDS[s.sound as usize];
        let hz = 440. * ((e.pitch as f32 - 69.) / 12.).exp2();
        let elapsed = skip as f32 / RATE;
        let gate = (e.length.saturating_sub(skip) as f32 / RATE).max(0.002);
        let legato = matches!(
            sound,
            Sound::Analog | Sound::Lead | Sound::Flute | Sound::Theremin | Sound::Acid
        ) && self.last_gate > 0
            && self.last_gate.abs_diff(e.frame) < 1000
            && self.last_pitch.abs_diff(e.pitch) <= 7;
        let glide = if legato {
            self.last_pitch as f32 - e.pitch as f32
        } else {
            0.
        };
        let n = Note {
            gesture,
            sound,
            midi: e.pitch,
            hz,
            v: e.velocity.clamp(0., 1.),
            rate: RATE,
            gate,
            elapsed,
            glide,
            seed: e.seed | 1,
            touch: s.touch,
            motion: s.motion,
            length: 2_f32.powf((s.release - 0.5) * 2.8),
        };
        self.synth.add(n, s.attack);
        self.awake = self
            .awake
            .max(e.length.saturating_sub(skip).saturating_add(96000));
        self.last_gate = e.frame + e.length;
        self.last_pitch = e.pitch;
    }
    fn render(&mut self, bank: &Bank, left: &mut [f32], right: &mut [f32]) {
        let n = left.len();
        if n == 0 {
            return;
        }
        if !self.synth.voices.is_empty() || self.awake > 0 {
            self.synth.render(n);
            self.awake = self.awake.saturating_sub(n as u32);
            left.copy_from_slice(&self.synth.output[..n]);
            right.copy_from_slice(&self.synth.output[n..n * 2]);
        } else {
            left.fill(0.);
            right.fill(0.);
        }
        self.sampler.render(bank, left, right);
    }
    fn play(&mut self, bank: &Bank, part: &Part, segment: Segment, bus: &mut Bus) -> f32 {
        let Segment {
            at,
            n,
            resume,
            duck,
        } = segment;
        let s = &part.strip;
        let replaced = !self.initialized
            || s.identity != self.identity
            || self.sound != s.sound
            || self.pcm != s.samples();
        if replaced {
            if s.identity != self.identity && self.initialized {
                self.clear();
            } else {
                self.release(None);
            }
            self.identity = s.identity;
            self.sound = s.sound;
            self.pcm = s.samples();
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
            if (resume || replaced) && at > 0 && !SOUNDS[s.sound as usize].is_kit() {
                for &e in part.events[..first].iter().rev().take(96) {
                    if e.frame + e.length > at {
                        self.trigger(bank, s, e, at - e.frame, &part.points)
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
                self.trigger(bank, s, e, 0, &part.points);
                start = offset;
            }
            self.render(bank, &mut l[start..n], &mut r[start..n]);
        }
        let pump = if s.flags & 2 != 0 {
            0.
        } else if s.flags & 4 != 0 {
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
    slots: [usize; SLOTS],
    last_output: [f32; 2],
    edge: [f32; 2],
    remaining: u32,
    audition: Channel,
    returns: Returns,
    master: Master,
    position: u32,
    running: bool,
    kick: f32,
    pulse_age: u32,
    pulse_freq: f32,
    pressed: [bool; 128],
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
            channels: (0..SLOTS).map(|_| Channel::new()).collect(),
            slots: std::array::from_fn(|i| i),
            last_output: [0.; 2],
            edge: [0.; 2],
            remaining: 0,
            audition: Channel::new(),
            returns: Returns::new(),
            master: Master::new(RATE),
            position: 0,
            running: false,
            kick: 0.,
            pulse_age: u32::MAX,
            pulse_freq: 0.,
            pressed: [false; 128],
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
        // Match every surviving channel before assigning a free slot to a
        // new part. This leaves long notes and rotating cabinets undisturbed.
        if self.last_count > 0 {
            let mut ids = [usize::MAX; SLOTS];
            let mut used = [false; SLOTS];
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
            let event = key.swap(0, Relaxed);
            if event == 0 {
                continue;
            }
            if self.pressed[index] || event == 1 {
                self.audition.release(Some(index as u32));
                self.pressed[index] = false;
            }
            if event > 1 {
                let s = Strip {
                    sound: (event >> 8) & 255,
                    flags: (event >> 16) & 1,
                    ..Strip::default()
                };
                self.audition.trigger(
                    &self.bank,
                    &s,
                    Event {
                        frame: 0,
                        pitch: index as u32,
                        seed: 17081 + index as u32,
                        length: RATE as u32 * 15,
                        velocity: (event & 255) as f32 / 127.,
                        point_start: 0,
                        point_count: 0,
                    },
                    0,
                    &[],
                );
                self.pressed[index] = true;
                self.preview = RATE as u32 * 18;
            }
        }
        if self.preview > 0 && !self.pressed.contains(&true) {
            self.preview = self.preview.min(144000);
        }
    }
    fn pump(&mut self, bus: &mut Bus, at: u32, n: usize) {
        if self.score.info.duck == 0. {
            return;
        }
        for p in &self.score.parts {
            if p.strip.flags & 2 == 0 || p.strip.level == 0. {
                continue;
            }
            let i = p.events.partition_point(|e| e.frame < at);
            for e in &p.events[i..] {
                let index = (e.frame - at) as usize;
                if index >= n {
                    break;
                }
                if e.pitch == 36 {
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
                let x = crate::math::sine(t * self.pulse_freq) * (-116. * t).exp() * 0.22;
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
            self.remaining = 144;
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
        let mut peaks = [0_f32; SLOTS + 2];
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
                let segment = Segment {
                    at: self.position,
                    n,
                    resume: self.after_seek,
                    duck: info.duck,
                };
                for (j, p) in self.score.parts.iter().enumerate() {
                    let v = self.channels[self.slots[j]].play(&self.bank, p, segment, &mut bus);
                    peaks[j] = peaks[j].max(v);
                    if let Some(tap) = stems.as_deref_mut() {
                        tap.record(j, &bus.dry[..n]);
                    }
                }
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
                        self.tail = RATE as u32 * 3;
                    }
                }
            } else if self.tail > 0 {
                for (j, p) in self.score.parts.iter().enumerate() {
                    let ch = &mut self.channels[self.slots[j]];
                    let (mut l, mut r) = ([0.; BLOCK], [0.; BLOCK]);
                    ch.render(&self.bank, &mut l[..n], &mut r[..n]);
                    ch.effects.mix(&p.strip, &l[..n], &r[..n], &mut bus, 0.);
                    if let Some(tap) = stems.as_deref_mut() {
                        tap.record(j, &bus.dry[..n]);
                    }
                }
                self.tail = self.tail.saturating_sub(n as u32);
            }
            if self.preview > 0 {
                let (mut l, mut r) = ([0.; BLOCK], [0.; BLOCK]);
                self.audition.render(&self.bank, &mut l[..n], &mut r[..n]);
                self.audition
                    .effects
                    .mix(&Strip::default(), &l[..n], &r[..n], &mut bus, 0.);
                self.preview = self.preview.saturating_sub(n as u32);
            }
            self.returns.mix(
                &bus,
                n,
                info.bpm,
                info.master,
                &mut self.master.buffer,
                stems.as_deref_mut().map(|t| &mut t.bus_gain),
            );
            self.master
                .render(n, stems.as_deref_mut().map(|t| &mut t.protection));
            for i in 0..n {
                self.fade = (self.fade + 0.002).min(1.);
                if let Some(tap) = stems.as_deref_mut() {
                    tap.protection[i] *= self.fade;
                }
                let l = self.master.buffer[i] * self.fade;
                let r = self.master.buffer[i + n] * self.fade;
                left[done + i] = l;
                right[done + i] = r;
                peaks[SLOTS] = peaks[SLOTS].max(l.abs());
                peaks[SLOTS + 1] = peaks[SLOTS + 1].max(r.abs());
            }
            if let Some(tap) = stems.as_deref_mut() {
                tap.finish(done, &left[done..done + n], &right[done..done + n]);
            }
            done += n;
        }
        // Continue a discontinuous edge for up to 3 ms, including when
        // transport stops between two short hardware callbacks.
        for (l, r) in left
            .iter_mut()
            .zip(right.iter_mut())
            .take(self.remaining as usize)
        {
            let x = (self.remaining - 1) as f32 / 143.;
            let weight = x * x * (3. - 2. * x);
            *l += self.edge[0] * weight;
            *r += self.edge[1] * weight;
            self.remaining -= 1;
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
