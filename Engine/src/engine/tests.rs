use crate::note::Note;
use crate::sound::Sound;
use crate::testing::{catalogue, energy, mono, peak, stereo};

#[test]
fn patches_have_attack_energy_and_reach_silence() {
    for rate in [44100., 48000.] {
        for item in catalogue() {
            let sound = item.sound;
            for pitch in item.keys() {
                // Cymbals and large drums ring for up to five seconds.
                let [l, r] = stereo(Note::new(sound, pitch, 0.8, 0.34, 714, rate), 5.8);
                let energy = energy(&l) + energy(&r);
                let top = peak(&l).max(peak(&r));
                assert!(
                    energy > 0.1 && top <= 1.5,
                    "{sound:?} {pitch} energy {energy} peak {top}"
                );
                assert!(energy.is_finite());
                let end = l.len() - 128;
                let rest = peak(&l[end..]).max(peak(&r[end..]));
                assert!(rest < 1e-6, "{sound:?} {pitch} still sounds: {rest}");
            }
        }
    }
}

#[test]
fn resuming_skips_the_percussive_attack() {
    let render = |elapsed| {
        let note = Note::new(Sound::House, 63, 0.94, 0.4, 785, 44100.);
        energy(&mono(Note { elapsed, ..note }, 0.0726))
    };
    assert!(render(1.0) < render(0.) * 0.25);
}
