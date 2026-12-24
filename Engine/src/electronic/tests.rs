use super::osc::{chopped, pulses, saws, synced};
use crate::abi::ExpressionPoint;
use crate::gesture::Gesture;
use crate::math::hertz;
use crate::note::Note;
use crate::simd::F4;
use crate::sound::{Model, Sound};
use crate::testing::{energy, mono, peak, perform, power, registers, stereo, Tuner};

const RATES: [f32; 3] = [44100., 48000., 96000.];

fn mine() -> impl Iterator<Item = (Sound, [u32; 3])> {
    registers(|m| matches!(m, Model::Electronic(_)))
}
fn note(sound: Sound, midi: u32, gate: f32, rate: f32) -> Note {
    Note::new(sound, midi, 1., gate, 714, rate)
}

const WINDOW: usize = 4096;

#[test]
fn every_control_stays_finite_and_below_full_scale() {
    for (sound, keys) in mine() {
        for rate in RATES {
            for midi in keys {
                for (touch, motion) in [(0., 0.), (0., 1.), (1., 0.), (1., 1.)] {
                    let note = Note {
                        touch,
                        motion,
                        ..note(sound, midi, 0.4, rate)
                    };
                    let [l, r] = stereo(note, 0.6);
                    let peak = peak(&l).max(peak(&r));
                    let energy = energy(&l) / rate;
                    assert!(l.iter().chain(&r).all(|x| x.is_finite()));
                    assert!(
                        peak < 1. && energy > 1e-5,
                        "{sound:?} {midi} {peak} {energy}"
                    );
                }
            }
        }
    }
}

#[test]
fn the_highest_notes_survive_the_rate_of_a_headset() {
    for (sound, _) in mine() {
        for rate in [8000., 16000., 24000.] {
            for midi in [108, 114, 119] {
                let [l, r] = stereo(note(sound, midi, 0.1, rate), 0.2);
                let peak = peak(&l).max(peak(&r));
                assert!(peak < 1., "{sound:?} {midi} {rate} {peak}");
            }
        }
    }
}

#[test]
fn notes_are_in_tune_at_every_register_and_rate() {
    for (sound, keys) in mine() {
        for rate in [44100., 96000.] {
            for midi in keys {
                // Detuned voices beat: their pitch is the mean of a few notes.
                // Eight cycles of the note cancel the octaves on both sides.
                let hz = hertz(midi);
                let mut tuner = Tuner::new(hz, rate, 8. / hz, 1. / 120.);
                for seed in 1..=6 {
                    let note = Note {
                        seed: seed * 7919,
                        motion: 0.2,
                        ..note(sound, midi, 2.1, rate)
                    };
                    let span = (0.7 * rate) as usize..(1.7 * rate) as usize + tuner.window;
                    tuner.hear(&mono(note, 2.1)[span]);
                }
                let cents = tuner.cents();
                assert!(cents.abs() < 6., "{sound:?} {midi} {rate} {cents}");
            }
        }
    }
}

#[test]
fn touch_and_motion_change_every_sound() {
    for (sound, [_, midi, _]) in mine() {
        let render = |touch, motion| {
            let note = Note {
                touch,
                motion,
                ..note(sound, midi, 0.31, 44100.)
            };
            stereo(note, 0.5).concat()
        };
        for (control, a, b) in [
            ("touch", render(0., 0.5), render(1., 0.5)),
            ("motion", render(0.5, 0.), render(0.5, 1.)),
        ] {
            let change: f32 = a.iter().zip(&b).map(|(a, b)| (a - b) * (a - b)).sum();
            let residual = 10. * (change / (energy(&a) + energy(&b))).log10();
            assert!(residual > -30., "{sound:?} {control} {residual}");
        }
    }
}

#[test]
fn blocks_of_any_size_give_the_same_samples() {
    let points = [(0, 90), (40, 60)].map(|(cents, pressure)| ExpressionPoint { cents, pressure });
    for (sound, [_, midi, _]) in mine() {
        let [a, b] = [1, 501].map(|block| {
            let note = Note {
                gesture: Gesture::new(&points, 0., 0.2, 48000.),
                glide: 2.,
                ..note(sound, midi, 0.2, 48000.)
            };
            perform([note], 0., 0.3, block)
        });
        assert!(a == b, "{sound:?}");
    }
}

#[test]
fn a_resumed_note_is_as_loud_as_the_whole_one() {
    for (sound, [_, midi, _]) in mine() {
        let [whole, _] = stereo(note(sound, midi, 1.8, 44100.), 1.8);
        let rest = Note {
            elapsed: 0.9,
            ..note(sound, midi, 0.9, 44100.)
        };
        let [rest, _] = stereo(rest, 0.9);
        let level = |x: &[f32]| 10. * energy(x).log10();
        let from = 44100;
        let gap = level(&whole[from..]) - level(&rest[from - 39690..]);
        assert!(gap.abs() < 2., "{sound:?} {gap}");
    }
}

#[test]
fn a_connected_note_starts_from_the_previous_pitch() {
    for sound in [Sound::Acid, Sound::Eight, Sound::Theremin] {
        let tied = Note {
            glide: 4.,
            ..note(sound, 60, 1., 48000.)
        };
        let [x, _] = stereo(tied, 0.5);
        let heard = |from: usize, midi| power(&x[from..from + 2400], hertz(midi) as f64 / 48000.);
        assert!(heard(0, 62) > heard(0, 60), "{sound:?}");
        assert!(heard(20000, 60) > 100. * heard(20000, 64), "{sound:?}");
    }
}

type Wave = fn(F4, F4) -> F4;

#[test]
fn oscillators_do_not_fold_back() {
    // An exact number of cycles in the window leaves the harmonics apart from
    // everything that a jump between two samples would scatter around them.
    let cycle = 257. / WINDOW as f64;
    let dx = F4::splat(cycle as f32);
    let waves: [(&str, Wave); 4] = [
        ("saw", saws),
        ("pulse", |p, dx| pulses(p, dx, F4::splat(0.25))),
        ("chopped", |p, dx| chopped(p, dx, F4::splat(0.41))),
        ("sync", |p, dx| synced(p, dx, F4::splat(2.7))),
    ];
    for (name, wave) in waves {
        let x: Vec<f32> = (0..WINDOW)
            .map(|i| wave(F4::splat((i as f64 * cycle).fract() as f32), dx).first())
            .collect();
        let first = power(&x, cycle);
        for bin in (5..1100).filter(|bin| bin % 257 > 4 && bin % 257 < 253) {
            let stray = 10. * (power(&x, bin as f64 / WINDOW as f64) / first).log10();
            assert!(stray < -48., "{name} {bin} {stray}");
        }
    }
}
