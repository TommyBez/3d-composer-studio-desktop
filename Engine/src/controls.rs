//! What the host asks of the render thread, and what it reads back.
use crate::abi::METERS;
use crate::sound::{Sound, SOUNDS};
use std::sync::atomic::{AtomicBool, AtomicU32, AtomicU64};

/// The keys of a MIDI keyboard.
pub const KEYS: usize = 128;

pub struct Controls {
    pub playing: AtomicBool,
    pub looping: AtomicBool,
    pub click: AtomicBool,
    pub position: AtomicU32,
    pub seek: AtomicU32,
    pub transport_host: AtomicU64,
    pub meters: [AtomicU32; METERS],
    // One packed KeyEvent per key, 0 when there is none.
    pub notes: [AtomicU32; KEYS],
}
impl Default for Controls {
    fn default() -> Self {
        Self {
            playing: false.into(),
            looping: true.into(),
            click: false.into(),
            position: 0.into(),
            seek: u32::MAX.into(),
            transport_host: 0.into(),
            meters: [const { AtomicU32::new(0) }; METERS],
            notes: [const { AtomicU32::new(0) }; KEYS],
        }
    }
}
/// What a live key did since the last callback.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum KeyEvent {
    Off,
    On {
        sound: Sound,
        velocity: u32,
        samples: bool,
    },
}
const _: () = assert!(SOUNDS.len() <= 256);
impl KeyEvent {
    pub fn pack(self) -> u32 {
        match self {
            Self::Off => 1,
            Self::On {
                sound,
                velocity,
                samples,
            } => (1 << 24) | ((samples as u32) << 16) | ((sound as u32) << 8) | velocity,
        }
    }
    pub fn unpack(word: u32) -> Option<Self> {
        match word {
            0 => None,
            1 => Some(Self::Off),
            _ => Some(Self::On {
                sound: Sound::from_id((word >> 8) & 255)?,
                velocity: word & 255,
                samples: word & (1 << 16) != 0,
            }),
        }
    }
}
