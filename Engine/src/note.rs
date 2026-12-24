//! What a model is asked to play, and what it answers.
use crate::gesture::Gesture;
use crate::math::hertz;
use crate::sound::Sound;

pub struct Note {
    pub gesture: Gesture,
    pub sound: Sound,
    pub midi: u32,
    pub hz: f32,
    pub v: f32,
    pub rate: f32,
    pub elapsed: f32,
    pub gate: f32,
    pub glide: f32,
    pub seed: u32,
    pub attack: f32,
    pub touch: f32,
    pub motion: f32,
    pub length: f32,
}
impl Note {
    // The gate is in seconds.
    pub fn new(sound: Sound, midi: u32, velocity: f32, gate: f32, seed: u32, rate: f32) -> Self {
        Self {
            gesture: Gesture::default(),
            sound,
            midi,
            hz: hertz(midi),
            v: velocity.clamp(0., 1.),
            rate,
            elapsed: 0.,
            gate: gate.max(0.002),
            glide: 0.,
            seed: seed | 1,
            attack: 0.5,
            touch: 0.5,
            motion: 0.5,
            length: 1.,
        }
    }
    pub fn energy(&self) -> f32 {
        (self.touch * 0.68 + 0.32 * self.v).clamp(0.01, 1.)
    }
}

/// A model ready to sound, its attack and release in seconds and its level.
pub struct Played<M> {
    pub model: M,
    pub rise: f32,
    pub tail: f32,
    pub gain: f32,
}
