use super::*;
use crate::abi::SampleZone;
use crate::master::latency;
use crate::math::hertz;
use crate::testing::{dry, energy, event, peak, power, quiet, tone, Player, Tuner};

const LATENCY: usize = latency(RATE);

fn score(parts: &[(StripSettings, &[ScoreEvent])]) -> Score {
    let mut score = Score::default();
    for (id, &(strip, events)) in (1..).zip(parts) {
        let strip = StripSettings {
            identity: id,
            ..strip
        };
        assert!(score.push(strip, events.into(), [].into(), None));
    }
    score
}
fn recording(strip: StripSettings, left: Vec<f32>) -> Score {
    let right = Some(vec![0.; left.len()].into());
    let clip = Clip {
        left: left.into(),
        right,
        start: 0,
    };
    let mut score = Score::default();
    assert!(score.push(strip, [].into(), [].into(), Some(clip.into())));
    score
}
fn play(score: Score, frames: usize) -> [Vec<f32>; 2] {
    Player::new(Bank::default(), score).play(frames)
}

#[test]
fn a_kick_pushes_the_other_parts_down_and_the_bass_most() {
    const KICK: usize = 24000;
    // The level left right after the kick and one second later.
    let left = |sound, key, drum, kit| {
        let [with, without] = [0.8, 0.].map(|duck| {
            let kit = StripSettings {
                level: kit,
                ..dry(Sound::Tr808)
            };
            let note = [event(key, 0, 90000, 0.8)];
            let hit = [event(drum, KICK as u32, 4800, 1.)];
            let mut score = score(&[(quiet(sound), &note), (kit, &hit)]);
            score.info.duck = duck;
            play(score, 80000)[0].clone()
        });
        let level = |x: &[f32], at: usize| energy(&x[LATENCY + at..][..960]).sqrt();
        assert!(level(&without, KICK) > 1e-5);
        assert_eq!(with[..KICK], without[..KICK]);
        [KICK, KICK + 48000].map(|at| level(&with, at) / level(&without, at))
    };
    let kick = 36;
    let [organ, later] = left(Sound::Organ, 57, kick, 1e-5);
    let [bass, _] = left(Sound::Sub, 36, kick, 1e-5);
    assert!(organ < 0.85 && bass < organ - 0.1, "{organ} {bass}");
    assert!(later > 0.99, "{later}");
    for [level, _] in [
        left(Sound::Organ, 57, 38, 1e-5),  // a snare
        left(Sound::Organ, 57, kick, 0.),  // a muted kit
        left(Sound::Rock, 49, kick, 1e-5), // a cymbal of another kit
    ] {
        assert!(level > 0.99, "{level}");
    }
}

#[test]
fn a_new_tempo_keeps_the_place_in_the_music() {
    let at = |bpm: f32, length| {
        let mut score = Score::default();
        (score.info.bpm, score.info.length) = (bpm, length);
        Box::new(score)
    };
    let mut player = Player::new(Bank::default(), *at(120., 96000));
    player.play(24000);
    for (next, position) in [
        (at(60., 192000), 48000),
        (at(240., 48000), 12000),
        (at(240., 40000), 12000),
        (at(240., 10000), 2000),
    ] {
        player.render.exchange(next);
        player.play(0);
        assert_eq!(player.controls.position.load(Relaxed), position);
    }
}

#[test]
fn one_note_too_many_replaces_the_one_that_ends_first() {
    let zone = SampleZone {
        key: 60,
        velocity: 100,
        offset: 0,
        length: 48000,
        loop_at: 0,
        cents: 0.,
    };
    let pcm = tone(0.01, 48000);
    for sound in [Sound::Vibraphone, Sound::Tine] {
        let chord = |keys: std::ops::Range<u32>, short: bool| {
            let mut bank = Bank::default();
            assert!(bank.insert(Sound::Vibraphone as usize, &pcm, &[], &[zone]));
            let notes: Vec<_> = keys
                .filter(|&key| short || key != 60)
                .map(|key| event(key, 0, if key == 60 { 12000 } else { 40000 }, 0.8))
                .collect();
            let strip = StripSettings {
                level: 0.001,
                ..dry(sound)
            };
            let [x, _] = Player::new(bank, score(&[(strip, &notes)])).play(9600);
            x
        };
        let short_note = |keys: std::ops::Range<u32>| {
            let (all, others) = (chord(keys.clone(), true), chord(keys, false));
            let gap: Vec<_> = all.iter().zip(&others).map(|(a, b)| a - b).collect();
            peak(&gap) / peak(&others)
        };
        // Key 60 is the first to end. It sounds among 48 notes, not among 49.
        assert!(short_note(40..88) > 0.01, "{sound:?}");
        assert!(short_note(40..89) < 1e-4, "{sound:?}");
    }
}

#[test]
fn only_a_connected_near_note_of_a_legato_sound_slides() {
    // The start of the second note, without the end of the first, compared
    // with the same note alone. In cents.
    let slide = |sound, gap: u32, interval: u32| {
        let first = event(60, 0, 24000 - gap, 0.8);
        let second = event(60 + interval, 24000, 24000, 0.8);
        let start = |notes: &[ScoreEvent]| {
            let [x, _] = play(score(&[(quiet(sound), notes)]), 28000);
            x[24000 + LATENCY..].to_vec()
        };
        let (both, before) = (start(&[first, second]), start(&[first]));
        let after: Vec<_> = both.iter().zip(before).map(|(a, b)| a - b).collect();
        let [tied, free] = [after, start(&[second])].map(|x| {
            let mut tuner = Tuner::new(hertz(60 + interval), RATE, 0.02, 0.002);
            tuner.hear(&x[..1920]);
            tuner.cents()
        });
        tied - free
    };
    let tied = slide(Sound::Lead, 0, 5);
    assert!(tied < -30., "{tied}");
    for (sound, gap, interval) in [
        (Sound::Lead, 2000, 5),
        (Sound::Lead, 0, 8),
        (Sound::Pulse, 0, 5),
    ] {
        let free = slide(sound, gap, interval);
        assert!(free.abs() < 3., "{sound:?} {gap} {interval}: {free}");
    }
}

#[test]
fn the_metronome_marks_every_beat_and_the_first_of_the_bar() {
    for (denominator, beat) in [(4, 24000), (8, 12000)] {
        let mut score = Score::default();
        (score.info.numerator, score.info.denominator) = (3, denominator);
        score.info.length = 4 * beat as u32;
        let mut player = Player::new(Bank::default(), score);
        player.controls.click.store(true, Relaxed);
        let [x, _] = player.play(4 * beat);
        let accents = [0, 1, 2, 3].map(|i| {
            let click = &x[i * beat + LATENCY..][..960];
            assert!(peak(click) > 0.001);
            assert!(peak(&x[i * beat + LATENCY + 1800..][..beat - 1800 - LATENCY]) < 1e-6);
            power(click, 1610. / RATE as f64) > power(click, 1060. / RATE as f64)
        });
        assert_eq!(accents, [true, false, false, true]);
    }
}

#[test]
fn a_song_that_does_not_loop_stops_after_its_tail() {
    let run = |looping| {
        let mut score = score(&[(dry(Sound::Tine), &[event(60, 0, 23000, 0.8)])]);
        score.parts[0].strip.reverb = 0.8;
        score.info.length = 24000;
        let mut player = Player::new(Bank::default(), score);
        player.controls.looping.store(looping, Relaxed);
        player.play(24000);
        let [next, _] = player.play(TAIL_FRAMES as usize);
        let playing = player.controls.playing.load(Relaxed);
        let [end, _] = player.play(4800);
        (playing, peak(&next[..4800]), peak(&end))
    };
    let (playing, tail, end) = run(false);
    assert!(!playing && tail > 0.001 && end == 0., "{tail} {end}");
    let (playing, _, end) = run(true);
    assert!(playing && end > 0.001);
}

#[test]
fn the_echo_repeats_after_three_quarters_of_a_beat_and_changes_side() {
    for (bpm, time) in [(120., 18000), (90., 24000)] {
        let strip = StripSettings {
            delay: 1.,
            ..quiet(Sound::Grand)
        };
        let mut score = recording(strip, vec![1.; 1]);
        score.info.bpm = bpm;
        let [left, right] = play(score, 60000);
        let loudest = |x: &[f32], from: usize| {
            let near = &x[from..from + 9000];
            let at = (0..9000).max_by(|&a, &b| near[a].abs().total_cmp(&near[b].abs()));
            from + at.unwrap() - LATENCY
        };
        assert_eq!(loudest(&left, time - 4000), time);
        assert_eq!(loudest(&right, 2 * time - 4000), 2 * time);
        assert!(peak(&left[LATENCY + 4000..time]) < 1e-3 * peak(&left[time..]));
    }
}

#[test]
fn a_strip_places_and_equalizes_its_sound() {
    let sides = |hz: f32, change: fn(&mut StripSettings)| {
        let mut strip = quiet(Sound::Grand);
        change(&mut strip);
        let pcm = tone((hz / RATE) as f64, 24000);
        play(recording(strip, pcm), 24000).map(|x| energy(&x[9600..]).sqrt())
    };
    let level = |hz, change| sides(hz, change)[0];
    let (low, high) = (level(40., |_| ()), level(9000., |_| ()));
    let boost = |hz, change, plain| level(hz, change) / plain;
    // Six decibels.
    assert!((boost(40., |s| s.low = 6., low) - 2.).abs() < 0.15);
    assert!((boost(9000., |s| s.low = 6., high) - 1.).abs() < 0.05);
    assert!(boost(9000., |s| s.high = 6., high) > 1.5);
    assert!((boost(40., |s| s.high = 6., low) - 1.).abs() < 0.05);
    // The recording has only a left side.
    let [left, right] = sides(400., |_| ());
    assert!(right < 1e-6 * left);
    let [left, right] = sides(400., |s| s.width = 0.);
    assert!((left / right - 1.).abs() < 1e-3);
    let [left, right] = sides(400., |s| (s.width, s.pan) = (0., 1.));
    assert!(left < 1e-6 * right);
}
