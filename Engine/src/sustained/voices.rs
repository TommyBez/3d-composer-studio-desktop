//! Singers. The folds of the throat give a smooth source, the vowel is five
//! resonances that do not follow the melody. A high voice opens the mouth so
//! that the first of them is never below the note it sings.
use super::{
    formant, knee, mix, part, Air, Cast, Formant, Part, Vibrato, Voicing, ENSEMBLE, NONE, SOLO,
    WIND,
};
use crate::math::resonance;
use crate::note::Note;
use crate::sound::Voice;

type Vowel = [Peak; 5];
#[derive(Clone, Copy)]
struct Peak {
    hz: f32,
    bandwidth: f32,
    decibels: f32,
}
const fn peak(hz: f32, bandwidth: f32, decibels: f32) -> Peak {
    Peak {
        hz,
        bandwidth,
        decibels,
    }
}

const MEN_AH: Vowel = [
    peak(640., 90., 0.),
    peak(1070., 105., -6.),
    peak(2550., 150., -13.),
    peak(2900., 160., -14.),
    peak(3400., 200., -20.),
];
const WOMEN_AH: Vowel = [
    peak(800., 100., 0.),
    peak(1180., 120., -5.),
    peak(2850., 190., -20.),
    peak(3700., 220., -23.),
    peak(4900., 280., -34.),
];
const MEN_OOH: Vowel = [
    peak(340., 60., 0.),
    peak(680., 80., -15.),
    peak(2350., 140., -30.),
    peak(2750., 160., -29.),
    peak(3300., 200., -36.),
];
const WOMEN_OOH: Vowel = [
    peak(390., 70., 0.),
    peak(780., 95., -15.),
    peak(2700., 180., -33.),
    peak(3500., 220., -37.),
    peak(4600., 280., -46.),
];
// The third and the fourth gather into the ring that carries over a hall.
const DIVA_AH: Vowel = [
    peak(820., 110., 0.),
    peak(1220., 130., -5.),
    peak(2850., 170., -12.),
    peak(3250., 190., -13.),
    peak(4700., 300., -24.),
];

// Eight singers, one pair for each throat. Two of them lead and the others
// surround them: equal voices would cancel each other now and then.
const CHOIR: &[Part] = &[
    part(1., 0., 1., -0.5, 0.),
    part(1., 5., 1., 0.5, 0.014),
    part(1., -9., 0.6, -0.75, 0.022),
    part(1., 12., 0.6, 0.75, 0.009),
    part(1., -5., 0.45, 0., 0.035),
    part(1., -13., 0.45, 0., 0.028),
    part(1., 8., 0.45, 0., 0.045),
    part(1., 16., 0.45, 0., 0.018),
];

const SINGERS: Voicing = Voicing {
    level: ENSEMBLE,
    rise: 0.052,
    tail: 0.5,
    phase: 0.12,
    bright: (0.05, 1.),
    speak: 0.1,
    accent: (0.08, 0.1),
    hold: (0.96, 0.5),
    scoop: (-34., 0.05),
    slide: 0.09,
    sway: (3., 0.05),
    swell: 0.3,
    vibrato: Vibrato {
        speed: 5.3,
        cents: 17.,
        tremolo: 0.02,
        shimmer: 0.03,
        delay: 0.1,
        grow: 0.5,
    },
    air: Air {
        level: 0.022,
        burst: 2.5,
        fade: 0.05,
        puff: 0.8,
        pulse: 0.5,
        bands: [
            resonance(900., 0.7, 0.6),
            resonance(2100., 0.8, 0.8),
            resonance(4300., 0.8, 0.8),
            resonance(7800., 0.9, 0.4),
        ],
    },
    cast: Cast::Choir,
    parts: CHOIR,
    direct: 0.05,
    ..WIND
};

// Resonances in parallel need alternate signs, or they cancel each other in
// the valleys. The level of each one includes the slope of the source.
fn throat(n: &Note, low: &Vowel, high: &Vowel) -> [Formant; 8] {
    let x = ((n.midi as f32 - 52.) / 14.).clamp(0., 1.);
    let mut body = [NONE; 8];
    for i in 0..5 {
        let (a, b) = (low[i], high[i]);
        let hz = mix(a.hz, b.hz, x).max(n.hz * [1.02, 1.9, 0., 0., 0.][i]);
        let level = (mix(a.decibels, b.decibels, x) / 6.02).exp2() * hz / mix(a.hz, b.hz, x);
        let slope = hz / mix(low[0].hz, high[0].hz, x);
        let sign = if i % 2 == 0 { 1. } else { -1. };
        body[i] = formant(
            hz,
            hz / mix(a.bandwidth, b.bandwidth, x),
            sign * level * slope,
            0.,
        );
    }
    body
}

pub fn voicing(n: &Note, sound: Voice) -> Voicing {
    match sound {
        Voice::Aahs => Voicing {
            source: |k, f, _| [knee(f, 900., 1.4) / k, knee(f, 4200., 1.5) / k],
            body: throat(n, &MEN_AH, &WOMEN_AH),
            ..SINGERS
        },
        // Rounded lips: slower, darker, with the breath closer to the tone.
        Voice::Oohs => Voicing {
            rise: 0.058,
            speak: 0.115,
            scoop: (-26., 0.06),
            source: |k, f, _| [knee(f, 420., 2.4) / k, knee(f, 3400., 1.5) / k],
            body: throat(n, &MEN_OOH, &WOMEN_OOH),
            direct: 0.02,
            air: Air {
                level: 0.03,
                bands: [
                    resonance(420., 0.9, 0.9),
                    resonance(900., 0.9, 0.7),
                    resonance(2600., 0.8, 0.5),
                    resonance(5200., 0.8, 0.3),
                ],
                ..SINGERS.air
            },
            ..SINGERS
        },
        // One trained voice: a slow, wide vibrato that every partial carries
        // through the vowel, and a portamento from note to note.
        Voice::Diva => Voicing {
            level: SOLO,
            rise: 0.034,
            tail: 0.34,
            speak: 0.075,
            bright: (0.1, 1.1),
            accent: (0.15, 0.09),
            scoop: (-75., 0.052),
            slide: 0.105,
            sway: (5., 0.07),
            swell: 0.42,
            source: |k, f, _| [knee(f, 1200., 1.5) / k, knee(f, 5200., 1.6) / k],
            body: throat(n, &DIVA_AH, &DIVA_AH),
            direct: 0.04,
            vibrato: Vibrato {
                speed: 5.7,
                cents: 62.,
                tremolo: 0.09,
                shimmer: 0.12,
                delay: 0.09,
                grow: 0.4,
            },
            air: Air {
                level: 0.016,
                ..SINGERS.air
            },
            cast: Cast::Solo,
            parts: super::ONE,
            ..SINGERS
        },
    }
}
