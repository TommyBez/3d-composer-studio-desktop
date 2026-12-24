//! The pieces of a drum kit on the General MIDI map of the studio.

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Piece {
    Kick,
    Rim,
    Snare,
    Clap,
    LowTom,
    MidTom,
    HighTom,
    Closed,
    Pedal,
    Open,
    Crash,
    Ride,
    Bell,
    Cowbell,
}
use Piece::*;

impl Piece {
    pub fn exact(key: u32) -> Option<Self> {
        Some(match key {
            36 => Kick,
            37 => Rim,
            38 => Snare,
            39 => Clap,
            41 => LowTom,
            42 => Closed,
            44 => Pedal,
            45 => MidTom,
            46 => Open,
            48 => HighTom,
            49 => Crash,
            51 => Ride,
            53 => Bell,
            56 => Cowbell,
            _ => return None,
        })
    }
    pub fn nearest(key: u32) -> Self {
        Self::exact(key).unwrap_or(match key {
            0..=35 => Kick,
            40 => Snare,
            43 | 47 | 64 | 66 => MidTom,
            50 | 60..=63 | 65 => HighTom,
            54 | 69 | 70 | 80..=83 => Closed,
            52 | 55 | 57 => Crash,
            59 => Ride,
            67 | 68 => Cowbell,
            _ => Rim,
        })
    }
}
