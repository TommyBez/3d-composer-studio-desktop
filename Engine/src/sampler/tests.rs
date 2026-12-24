use super::*;
use crate::mixer::Score;
use crate::testing::{energy, event, peak, power, quiet, tone, Player};
use std::sync::atomic::Ordering::Relaxed;

// One second of a steady tone, to be recognised by its frequency.
fn take(key: u32, velocity: u32, hz: f32) -> (SampleZone, f32) {
    let zone = SampleZone {
        key,
        velocity,
        offset: 0,
        length: BANK_RATE as u32,
        loop_at: 0,
        cents: 0.,
    };
    (zone, hz)
}
fn bank(sound: Sound, takes: &[(SampleZone, f32)]) -> Bank {
    let (mut pcm, mut zones) = (vec![], vec![]);
    for &(zone, hz) in takes {
        let offset = pcm.len() as u32;
        zones.push(SampleZone { offset, ..zone });
        pcm.extend(tone((hz / BANK_RATE) as f64, zone.length as usize));
    }
    let mut bank = Bank::default();
    assert!(bank.insert(sound as usize, &pcm, &[], &zones));
    bank
}
fn player(bank: Bank, strip: StripSettings, events: &[ScoreEvent]) -> Player {
    let mut score = Score::default();
    assert!(score.push(strip, events.into(), [].into(), None));
    Player::new(bank, score)
}
fn play(bank: Bank, sound: Sound, events: &[ScoreEvent]) -> [Vec<f32>; 2] {
    player(bank, quiet(sound), events).play(96000)
}
fn pitch(x: &[f32]) -> f32 {
    let turns = x.windows(2).filter(|x| x[0] < 0. && x[1] >= 0.).count();
    turns as f32 * RATE / x.len() as f32
}

#[test]
fn the_nearest_recording_follows_the_key_and_the_velocity() {
    let mut sharp = take(72, 40, 1400.);
    sharp.0.cents = 30.;
    let takes = [take(60, 40, 500.), take(60, 110, 900.), sharp];
    for (key, velocity, hz, semitones) in [
        (60, 0.3, 500., 0.),
        (60, 0.9, 900., 0.),
        (62, 0.9, 900., 2.),
        (70, 0.3, 1400., -2.3),
        (71, 0.9, 1400., -1.3),
    ] {
        let notes = [event(key, 0, 48000, velocity)];
        let [x, _] = play(bank(Sound::Vibraphone, &takes), Sound::Vibraphone, &notes);
        let (heard, expected) = (pitch(&x[4800..28800]), hz * 2_f32.powf(semitones / 12.));
        assert!(
            (heard - expected).abs() < 3.,
            "{key} {velocity}: {heard} {expected}"
        );
    }
}

#[test]
fn repeated_notes_alternate_equal_recordings() {
    let takes = [take(60, 100, 500.), take(60, 100, 900.)];
    let notes = [0, 1, 2].map(|i| event(60, i * 30000, 9600, 0.8));
    let [x, _] = play(bank(Sound::Vibraphone, &takes), Sound::Vibraphone, &notes);
    let heard = [0, 30000, 60000].map(|at| pitch(&x[at + 2400..at + 9600]));
    assert!((heard[0] - heard[1]).abs() > 300., "{heard:?}");
    assert!((heard[0] - heard[2]).abs() < 20., "{heard:?}");
}

#[test]
fn a_loop_holds_the_note_without_a_seam_until_its_end() {
    let sound = Sound::Strings;
    let play = |length, loop_at| {
        // One turn every 100 samples, so 100 turns in the loop below.
        let (mut zone, hz) = take(60, 100, 441.);
        (zone.length, zone.loop_at) = (length, loop_at);
        let [x, _] = play(
            bank(sound, &[(zone, hz)]),
            sound,
            &[event(60, 0, 48000, 0.8)],
        );
        x
    };
    let (whole, looped, short) = (play(88200, 0), play(22050, 12048), play(22050, 0));
    let gap = whole.iter().zip(&looped).map(|(a, b)| (a - b).abs());
    let gap = gap.fold(0., f32::max) / peak(&whole);
    assert!(gap < 1e-4, "{gap}");
    assert!(peak(&looped[43200..48000]) > 0.5 * peak(&looped));
    assert!(peak(&short[28800..]) < 1e-4 * peak(&short));
    assert!(peak(&looped[90000..]) < 1e-4 * peak(&looped));
}

#[test]
fn a_closed_hihat_stops_the_recorded_open_one() {
    let sound = Sound::Acoustic;
    let takes = [
        take(46, 100, 500.),
        take(42, 100, 900.),
        take(36, 100, 1300.),
    ];
    // What is left of the first hit after the second.
    let left = |first, hz, second| {
        let hits = [event(first, 0, 100, 0.8), event(second, 9600, 100, 0.8)];
        let [heard, alone] = [&hits[..], &hits[..1]].map(|hits| {
            let [x, _] = play(bank(sound, &takes), sound, hits);
            power(&x[14400..24000], hz / RATE as f64)
        });
        heard / alone
    };
    assert!(left(46, 500., 42) < 1e-4);
    for kept in [left(46, 500., 36), left(36, 1300., 42)] {
        assert!((kept - 1.).abs() < 0.01, "{kept}");
    }
}

#[test]
fn a_drum_without_a_recording_is_synthesized() {
    let sound = Sound::Acoustic;
    let hit = |key, samples, bank| {
        let strip = StripSettings {
            samples,
            ..quiet(sound)
        };
        player(bank, strip, &[event(key, 0, 4800, 0.8)]).play(9600)
    };
    let kick = || bank(sound, &[take(36, 100, 500.)]);
    let model = |key| hit(key, 1, Bank::default());
    assert!(peak(&model(38)[0]) > 1e-4);
    assert!(hit(38, 1, kick()) == model(38));
    assert!(hit(36, 1, kick()) != model(36));
    assert!(hit(36, 0, kick()) == model(36));
}

#[test]
fn mono_recordings_are_seated_from_the_player_at_one_loudness() {
    let sides = |sound, key| {
        let bank = bank(sound, &[take(key, 100, 500.)]);
        play(bank, sound, &[event(key, 0, 24000, 0.8)]).map(|x| energy(&x))
    };
    for (sound, left, centre, right) in [
        (Sound::Grand, 36, 61, 86),
        (Sound::Steel, 36, 59, 82),
        (Sound::Pizzicato, 80, 59, 40),
    ] {
        let [l, c, r] = [left, centre, right].map(|key| sides(sound, key));
        assert!(l[0] > 1.2 * l[1] && r[1] > 1.2 * r[0], "{sound:?}");
        assert!((c[0] / c[1] - 1.).abs() < 0.001, "{sound:?}");
        for side in [l, r] {
            let loudness = (side[0] + side[1]) / (c[0] + c[1]);
            assert!((loudness - 1.).abs() < 0.01, "{sound:?} {loudness}");
        }
    }
    let [hihat, kick, ride] = [42, 36, 51].map(|key| sides(Sound::Acoustic, key));
    assert!(hihat[0] > hihat[1] && ride[1] > ride[0]);
    for centre in [kick, sides(Sound::Electric, 36)] {
        assert!((centre[0] / centre[1] - 1.).abs() < 0.001);
    }
}

#[test]
fn a_stereo_recording_keeps_its_sides() {
    let sound = Sound::Vibraphone;
    let (zone, _) = take(60, 100, 500.);
    let [left, right] = [500., 900.].map(|hz| tone((hz / BANK_RATE) as f64, zone.length as usize));
    let mut bank = Bank::default();
    assert!(bank.insert(sound as usize, &left, &right, &[zone]));
    let sides = play(bank, sound, &[event(60, 0, 48000, 0.8)]);
    for (x, own, other) in [(&sides[0], 500., 900.), (&sides[1], 900., 500.)] {
        let [own, other] = [own, other].map(|hz| power(&x[4800..28800], hz / RATE as f64));
        assert!(own > 1e4 * other, "{own} {other}");
    }
}

#[test]
fn a_seek_resumes_the_recording_where_it_would_be() {
    let sound = Sound::Vibraphone;
    let start = || {
        let bank = bank(sound, &[take(60, 100, 500.)]);
        player(bank, quiet(sound), &[event(62, 0, 40000, 0.8)])
    };
    let [whole, _] = start().play(36000);
    let mut player = start();
    player.controls.seek.store(20000, Relaxed);
    let [rest, _] = player.play(16000);
    let gap = whole[30000..].iter().zip(&rest[10000..]);
    let gap = gap.map(|(a, b)| (a - b).abs()).fold(0., f32::max);
    assert!(gap < 0.05 * peak(&rest), "{gap}");
}
