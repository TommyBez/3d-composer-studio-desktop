use crate::abi::ExpressionPoint;
use crate::gesture::Gesture;
use crate::note::Note;
use crate::sound::{Model, Sound};
use crate::testing::{energy, mono, peak, registers, Tuner};

fn mine() -> impl Iterator<Item = (Sound, [u32; 3])> {
    use Model::*;
    registers(|m| matches!(m, Bowed(_) | Brass(_) | Pipe(_) | Reed(_) | Voice(_)))
}

fn note(sound: Sound, midi: u32, rate: f32) -> Note {
    Note::new(sound, midi, 0.8, 1.5, 40503 * midi + 1, rate)
}

fn rms(x: &[f32]) -> f32 {
    (energy(x) / x.len() as f32).sqrt()
}

// The window is long enough to leave the vibrato and the noise out.
fn heard(x: &[f32], hz: f32, rate: f32) -> Tuner {
    let mut tuner = Tuner::new(hz, rate, 0.06, 0.004);
    tuner.hear(x);
    tuner
}

#[test]
fn every_instrument_is_in_tune_over_its_range() {
    for rate in [44100., 48000.] {
        for (sound, pitches) in mine() {
            for midi in pitches {
                let mut n = note(sound, midi, rate);
                n.motion = 0.;
                let hz = n.hz;
                let x = mono(n, 1.5);
                let held = &x[(0.4 * rate) as usize..];
                // A low reed hides its fundamental: follow the strongest.
                let partials = [1., 2., 3.].map(|k| heard(held, k * hz, rate));
                let best = partials
                    .iter()
                    .max_by(|a, b| a.strength().total_cmp(&b.strength()));
                let off = best.unwrap().cents();
                assert!(off.abs() < 6., "{sound:?} {midi} {rate}: {off} cents");
            }
        }
    }
}

#[test]
fn levels_are_even_without_clipping_and_end_in_silence() {
    for (sound, pitches) in mine() {
        let mut levels = [0.; 3];
        for (level, midi) in levels.iter_mut().zip(pitches) {
            let x = mono(note(sound, midi, 48000.), 1.5);
            *level = rms(&x[14400..]);
            let mut forte = note(sound, midi, 48000.);
            (forte.v, forte.gate) = (1., 0.4);
            let x = mono(forte, 1.6);
            let peak = peak(&x);
            assert!(
                (0.05..0.95).contains(&peak),
                "{sound:?} {midi}: peak {peak}"
            );
            assert_eq!(rms(&x[62400..]), 0., "{sound:?} {midi} does not end");
        }
        let [low, high] = [f32::min, f32::max].map(|f| levels.into_iter().reduce(f).unwrap());
        assert!(high / low < 2., "{sound:?}: {levels:?}");
        assert!((0.022..0.11).contains(&low), "{sound:?}: {levels:?}");
    }
}

// The same loudness with more partials: the slope between neighbouring
// samples follows the centroid of the spectrum.
#[test]
fn pressure_brightens_the_brass_more_than_the_ocarina() {
    let growth = |sound, midi| {
        let brightness = [0.3, 1.].map(|v| {
            let mut n = note(sound, midi, 48000.);
            (n.v, n.motion) = (v, 0.);
            let x = mono(n, 1.4);
            let slope: Vec<_> = x.windows(2).map(|x| x[1] - x[0]).collect();
            rms(&slope[14400..]) / rms(&x[14400..])
        });
        brightness[1] / brightness[0]
    };
    assert!(growth(Sound::Trumpet, 62) > 1.4);
    assert!(growth(Sound::Trombone, 50) > 1.4);
    assert!(growth(Sound::Ocarina, 72) < 1.15);
}

#[test]
fn connected_notes_slide_from_the_previous_pitch() {
    for sound in [Sound::Erhu, Sound::Trombone, Sound::Diva] {
        let mut n = note(sound, 69, 48000.);
        (n.glide, n.motion) = (-2., 0.);
        let hz = n.hz;
        let x = mono(n, 1.);
        let start = heard(&x[..3400], hz, 48000.).cents();
        let end = heard(&x[14400..], hz, 48000.).cents();
        assert!(start < -60. && end.abs() < 8., "{sound:?} {start} {end}");
    }
}

#[test]
fn a_sung_gesture_leads_pitch_and_pressure() {
    for sound in [Sound::Violin, Sound::Tenor, Sound::Diva] {
        let mut n = note(sound, 64, 48000.);
        let points =
            [(0, 20), (100, 120)].map(|(cents, pressure)| ExpressionPoint { cents, pressure });
        n.gesture = Gesture::new(&points, 0., n.gate, n.rate);
        let hz = n.hz;
        let x = mono(n, 1.5);
        let end = heard(&x[60000..], hz, 48000.).cents();
        assert!((80. ..105.).contains(&end), "{sound:?} {end}");
        assert!(rms(&x[60000..]) > 2.5 * rms(&x[4800..12000]), "{sound:?}");
    }
}
