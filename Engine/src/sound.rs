//! Every instrument of the studio, declared once, by the model that plays it.
//! The number is the id that crosses the C ABI and `index` in
//! Resources/Instruments.json, which saved projects depend on: a new sound
//! takes the next one.

#[derive(Clone, Copy)]
pub struct Traits {
    pub model: Model,
    /// Gives way to the kick drum more than the other parts.
    pub bass: bool,
    /// Slides from the previous note of a connected phrase.
    pub legato: bool,
    /// How much of the common wooden body answers.
    pub body: f32,
    /// Relative level offsets from short and held notes at several
    /// velocities. Keep sustained chords softer than a single-note lead.
    pub trim: f32,
    /// The keys that stop the stroke of another key, or their own.
    damps: &'static [(u32, u32)],
}

// One enum for each model, so that a sound its model does not describe is a
// compile error. A repeated or skipped id is one too.
macro_rules! sounds {
    ($($model:ident {
        $($name:ident = $index:literal $id:literal $({ $($field:ident: $value:expr),* })?;)*
    })*) => {
        #[derive(Clone, Copy, Debug, PartialEq)]
        #[repr(u32)]
        pub enum Sound {
            $($($name = $index,)*)*
        }
        $(
            #[allow(clippy::enum_variant_names, reason = "the flute is alone in its model")]
            #[derive(Clone, Copy, PartialEq)]
            pub enum $model {
                $($name),*
            }
        )*
        #[derive(Clone, Copy)]
        pub enum Model {
            $($model($model)),*
        }
        const COUNT: usize = [$($(Sound::$name,)*)*].len();
        pub const SOUNDS: [Sound; COUNT] = {
            let mut all = [Sound::Grand; COUNT];
            $($(all[$index] = Sound::$name;)*)*
            all
        };
        static TRAITS: [Traits; COUNT] = {
            let mut all = [plain(Model::Struck(Struck::Grand)); COUNT];
            $($(all[$index] = Traits {
                $($($field: $value,)*)?
                ..plain(Model::$model($model::$name))
            };)*)*
            all
        };
        #[cfg(test)]
        const IDS: [&str; COUNT] = {
            let mut all = [""; COUNT];
            $($(all[$index] = $id;)*)*
            all
        };
    };
}
const fn plain(model: Model) -> Traits {
    Traits {
        model,
        bass: false,
        legato: false,
        body: 0.,
        trim: 1.,
        damps: &[],
    }
}
sounds! {
    Struck {
        Grand = 0 "piano" { body: 0.39 };
        House = 1 "house" { body: 0.16 };
        Tine = 2 "rhodes" { trim: 1.07 };
        Electric = 3 "electric" { bass: true };
        Pluck = 4 "pluck";
        Bell = 5 "bell" { trim: 1.68 };
    }
    Synth {
        Organ = 6 "organ" { trim: 1.58 };
        Poly = 7 "synth" { trim: 1.49 };
        Pad = 8 "pad" { trim: 1.18 };
        Strings = 9 "strings";
        Lead = 10 "saw" { legato: true };
        Pulse = 11 "square";
        Analog = 13 "analog" { bass: true, legato: true, trim: 0.62 };
        Sub = 14 "sub" { bass: true, trim: 0.68 };
    }
    Flute {
        Flute = 12 "flute" { legato: true };
    }
    Original {
        Acoustic = 15 "live";
        Machine = 16 "machine" { trim: 0.70 };
        Tambourine = 17 "tamb";
        Shaker = 18 "shaker";
    }
    Guitar {
        Nylon = 19 "nylon" { body: 0.1 };
        Steel = 20 "steel" { body: 0.1 };
        Twelve = 21 "twelve" { body: 0.1 };
        Clean = 22 "clean";
        Muted = 23 "muted";
        Crunch = 24 "crunch";
        Distortion = 25 "distortion";
    }
    Plucked {
        Banjo = 26 "banjo" { body: 0.12 };
        Mandolin = 27 "mandolin" { body: 0.1 };
        Ukulele = 28 "ukulele" { body: 0.12 };
        Harp = 29 "harp" { body: 0.14 };
        Sitar = 30 "sitar" { body: 0.1 };
        Koto = 31 "koto" { body: 0.1 };
        Oud = 32 "oud" { body: 0.1 };
        Dulcimer = 33 "dulcimer" { body: 0.14 };
        Pizzicato = 34 "pizzicato" { body: 0.12 };
    }
    Keyboard {
        Harpsichord = 35 "harpsichord" { body: 0.14 };
        Clavinet = 36 "clavinet" { trim: 1.07 };
        Honkytonk = 37 "honkytonk" { body: 0.2, trim: 1.07 };
        Wurlitzer = 38 "wurlitzer" { trim: 1.07 };
        Digital = 39 "digital";
        Toy = 40 "toy" { body: 0.12 };
    }
    Bass {
        Upright = 41 "upright" { bass: true, body: 0.1 };
        Pick = 42 "pick" { bass: true };
        Fretless = 43 "fretless" { bass: true, trim: 0.85 };
        Slap = 44 "slap" { bass: true, trim: 0.68 };
    }
    Bar {
        Kalimba = 45 "kalimba";
        Marimba = 46 "marimba";
        Vibraphone = 47 "vibraphone";
        Xylophone = 48 "xylophone";
        Glockenspiel = 49 "glockenspiel";
        Celesta = 50 "celesta" { body: 0.12 };
        Musicbox = 51 "musicbox";
        Tubular = 52 "tubular";
        Steeldrum = 53 "steeldrum";
        Timpani = 54 "timpani";
    }
    Bowed {
        Violin = 55 "violin";
        Viola = 56 "viola";
        Cello = 57 "cello";
        Contrabass = 58 "contrabass";
        Fiddle = 59 "fiddle";
        Erhu = 60 "erhu";
    }
    Brass {
        Trumpet = 61 "trumpet";
        Mutedtrumpet = 62 "mutedtrumpet";
        Flugelhorn = 63 "flugelhorn";
        Trombone = 64 "trombone";
        Horn = 65 "horn";
        Tuba = 66 "tuba";
        Brass = 67 "brass" { trim: 1.49 };
    }
    Pipe {
        Piccolo = 68 "piccolo";
        Recorder = 69 "recorder";
        Panflute = 70 "panflute";
        Shakuhachi = 71 "shakuhachi";
        Whistle = 72 "whistle";
        Ocarina = 73 "ocarina";
    }
    Reed {
        Clarinet = 74 "clarinet";
        Oboe = 75 "oboe";
        Englishhorn = 76 "englishhorn";
        Bassoon = 77 "bassoon";
        Soprano = 78 "soprano";
        Alto = 79 "alto";
        Tenor = 80 "tenor";
        Baritone = 81 "baritone";
        Duduk = 82 "duduk";
        Bagpipe = 83 "bagpipe";
        Harmonica = 84 "harmonica";
        Melodica = 85 "melodica" { trim: 1.32 };
        Accordion = 86 "accordion" { trim: 1.42 };
        Bandoneon = 87 "bandoneon" { trim: 1.42 };
    }
    Voice {
        Aahs = 88 "aahs" { trim: 1.32 };
        Oohs = 89 "oohs" { trim: 1.49 };
        Diva = 90 "diva";
    }
    Electronic {
        Church = 91 "church" { trim: 1.58 };
        Gospel = 92 "gospel" { trim: 1.58 };
        Supersaw = 93 "supersaw" { trim: 1.18 };
        Acid = 94 "acid" { legato: true };
        Sync = 95 "sync";
        Hoover = 96 "hoover";
        Chip = 97 "chip";
        Theremin = 98 "theremin" { legato: true };
        Stab = 99 "stab" { trim: 1.18 };
        Synthbrass = 100 "synthbrass" { trim: 1.18 };
        Synthstrings = 101 "synthstrings" { trim: 1.18 };
        Glass = 102 "glass" { trim: 1.18 };
        Sweep = 103 "sweep" { trim: 1.18 };
        Vox = 104 "vox" { trim: 1.18 };
        Reese = 105 "reese" { bass: true, trim: 0.62 };
        Eight = 106 "eight" { bass: true, trim: 0.62 };
        Fmbass = 107 "fmbass" { bass: true, trim: 0.62 };
        Wobble = 108 "wobble" { bass: true, trim: 0.62 };
    }
    Kit {
        Tr808 = 109 "tr808" { trim: 0.76 };
        Tr909 = 110 "tr909" { trim: 0.70 };
        Linn = 111 "linn" { trim: 0.70 };
        Electro = 112 "electro" { trim: 0.70 };
        Trapkit = 113 "trapkit" { trim: 0.70 };
        Dusty = 114 "dusty" { trim: 0.70 };
        Rock = 115 "rock" { trim: 1.17 };
        Brushes = 116 "brushes" { trim: 1.17 };
        Jazz = 117 "jazz";
        Orchestral = 118 "orchestral";
        Industrial = 119 "industrial" { trim: 0.76 };
    }
    Hand {
        Congas = 120 "congas" { damps: &[(62, 63)] };
        Bongos = 121 "bongos";
        Timbales = 122 "timbales";
        Cowbell = 123 "cowbell";
        Claves = 124 "claves";
        Woodblock = 125 "woodblock";
        Guiro = 126 "guiro";
        Cabasa = 127 "cabasa";
        Maracas = 128 "maracas";
        Agogo = 129 "agogo";
        Triangle = 130 "triangle" { damps: &[(80, 81)] };
        Castanets = 131 "castanets";
        Clap = 132 "clap";
        Snap = 133 "snap";
        Sleigh = 134 "sleigh";
        Cuica = 135 "cuica" { damps: &[(78, 79), (79, 79)] };
        Surdo = 136 "surdo" { damps: &[(86, 87)] };
        Cajon = 137 "cajon";
        Djembe = 138 "djembe";
        Darbuka = 139 "darbuka";
        Tabla = 140 "tabla" { damps: &[(99, 99)] };
        Taiko = 141 "taiko";
    }
}

impl Sound {
    pub fn from_id(id: u32) -> Option<Self> {
        SOUNDS.get(id as usize).copied()
    }
    pub fn traits(self) -> &'static Traits {
        &TRAITS[self as usize]
    }
    pub fn is_kit(self) -> bool {
        matches!(
            self.traits().model,
            Model::Original(Original::Acoustic | Original::Machine) | Model::Kit(_)
        )
    }
    pub fn pitched(self) -> bool {
        use Model::*;
        !matches!(self.traits().model, Original(_) | Kit(_) | Hand(_))
    }
    // The open stroke that a key cuts short on the same object.
    pub fn damps(self, key: u32) -> Option<u32> {
        const HIHAT: &[(u32, u32)] = &[(42, 46), (44, 46), (46, 46)];
        let damps = if self.is_kit() {
            HIHAT
        } else {
            self.traits().damps
        };
        let stopped = damps.iter().find(|(by, _)| *by == key);
        stopped.map(|(_, open)| *open)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::hands::strokes;
    use crate::piece::Piece;
    use crate::testing::{catalogue, drums};

    #[test]
    fn the_catalogue_describes_the_same_instruments() {
        let items = catalogue();
        assert_eq!(items.len(), SOUNDS.len());
        for (i, item) in items.iter().enumerate() {
            let sound = SOUNDS[i];
            assert_eq!(item.id, IDS[i]);
            assert_eq!(item.sound, sound);
            assert_eq!(sound as usize, i);
            assert_eq!(item.family == "Drum kits", sound.is_kit(), "{sound:?}");
            assert_eq!(item.family == "Basses", sound.traits().bass, "{sound:?}");
            assert_eq!(item.range.is_some(), sound.pitched(), "{sound:?}");
            if let Model::Hand(hand) = sound.traits().model {
                assert!(item.hits.iter().copied().eq(strokes(hand)), "{sound:?}");
            }
        }
        let hits = (0..128).filter(|key| Piece::exact(*key).is_some());
        assert_eq!(drums(), hits.collect::<Vec<_>>());
    }
}
