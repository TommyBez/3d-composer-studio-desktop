//! The values and structures of Sources/CStudio/include/Studio.h. A test reads
//! the header, so neither side can change alone.

/// A fixed rate keeps project timing identical across devices and exports.
pub const RATE: f32 = 48000.;
/// The rate of the recorded instruments.
pub const BANK_RATE: f32 = 44100.;
pub const TRACKS: usize = 64;
pub const MASTER_METER: usize = TRACKS;
pub const METERS: usize = MASTER_METER + 2;
pub const STEM_FRAMES: usize = 4096;
pub const TRACK_NOTES: usize = 32768;
pub const POINTS: usize = 64;
pub const BEND_CENTS: f32 = 200.;
pub const PRESSURE_PERCENT: f32 = 140.;
pub const CLIP_FRAMES: usize = 115_200_000;
pub const TAIL_FRAMES: u32 = 3 * RATE as u32;
pub const TEMPO_MIN: f32 = 30.;
pub const TEMPO_MAX: f32 = 260.;

macro_rules! shared {
    ($(struct $name:ident { $($field:ident: $kind:ident),* $(,)? })*) => {
        $(
            #[derive(Clone, Copy)]
            #[repr(C)]
            pub struct $name {
                $(pub $field: $kind),*
            }
        )*
        #[cfg(test)]
        const STRUCTS: &[(&str, &[(&str, &str)])] = &[
            $((stringify!($name), &[$((stringify!($kind), stringify!($field))),*])),*
        ];
    };
}
shared! {
    struct SampleZone {
        key: u32,
        velocity: u32,
        offset: u32,
        length: u32,
        loop_at: u32,
        cents: f32,
    }
    struct ScoreEvent {
        frame: u32,
        length: u32,
        pitch: u32,
        seed: u32,
        velocity: f32,
        point_start: u32,
        point_count: u32,
    }
    struct ExpressionPoint {
        cents: i16,
        pressure: i16,
    }
    struct StripSettings {
        identity: u32,
        sound: u32,
        samples: u32,
        level: f32,
        pan: f32,
        tone: f32,
        reverb: f32,
        delay: f32,
        attack: f32,
        release: f32,
        touch: f32,
        motion: f32,
        rotary: f32,
        phaser: f32,
        low: f32,
        high: f32,
        width: f32,
        drive: f32,
    }
    struct ScoreSettings {
        length: u32,
        numerator: u32,
        denominator: u32,
        bpm: f32,
        master: f32,
        duck: f32,
    }
}
impl Default for StripSettings {
    fn default() -> Self {
        Self {
            identity: 0,
            sound: 0,
            samples: 1,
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

#[cfg(test)]
mod tests {
    use super::*;
    const HEADER: &str = include_str!("../../Sources/CStudio/include/Studio.h");

    #[test]
    fn limits_equal_those_of_the_header() {
        let defined: Vec<(&str, f64)> = HEADER
            .lines()
            .filter_map(|line| line.strip_prefix("#define ")?.split_once(' '))
            .map(|(name, value)| (name, value.parse().unwrap()))
            .collect();
        let expected = [
            ("ORB_RATE", RATE as f64),
            ("ORB_BANK_RATE", BANK_RATE as f64),
            ("ORB_TRACKS", TRACKS as f64),
            ("ORB_MASTER_METER", MASTER_METER as f64),
            ("ORB_METERS", METERS as f64),
            ("ORB_STEM_FRAMES", STEM_FRAMES as f64),
            ("ORB_TRACK_NOTES", TRACK_NOTES as f64),
            ("ORB_POINTS", POINTS as f64),
            ("ORB_BEND_CENTS", BEND_CENTS as f64),
            ("ORB_PRESSURE_PERCENT", PRESSURE_PERCENT as f64),
            ("ORB_CLIP_FRAMES", CLIP_FRAMES as f64),
            ("ORB_TAIL_FRAMES", TAIL_FRAMES as f64),
            ("ORB_TEMPO_MIN", TEMPO_MIN as f64),
            ("ORB_TEMPO_MAX", TEMPO_MAX as f64),
        ];
        assert_eq!(defined, expected);
    }

    #[test]
    fn structures_have_the_fields_of_the_header() {
        let mut declared = vec![];
        for block in HEADER.split("typedef struct {").skip(1) {
            let (body, rest) = block.split_once('}').unwrap();
            let mut fields = vec![];
            for line in body.split(';').map(str::trim).filter(|x| !x.is_empty()) {
                let (kind, names) = line.split_once(' ').unwrap();
                let kind = match kind {
                    "uint32_t" => "u32",
                    "int16_t" => "i16",
                    "float" => "f32",
                    _ => panic!("{kind}"),
                };
                fields.extend(names.split(',').map(|name| (kind, name.trim())));
            }
            declared.push((rest.split(';').next().unwrap().trim(), fields));
        }
        let ours: Vec<_> = STRUCTS.iter().map(|(n, f)| (*n, f.to_vec())).collect();
        assert_eq!(declared, ours);
    }
}
