//! Percussion played by hand, one instrument per track. The pitch chooses the
//! stroke; a key the instrument does not have plays its main one.
use crate::note::{Note, Played};
use crate::sound::Hand;
use crate::strike::{Color::*, Strike};

type Recipe = fn(&mut Strike, u32);

// The key and the level of every stroke, main one first. The keys are `hits`
// in Resources/Instruments.json, the levels measured against the tambourine
// and the drums of the original kits.
#[rustfmt::skip]
fn instrument(hand: Hand) -> (Recipe, &'static [(u32, f32)]) {
    use Hand::*;
    match hand {
        Congas => (congas, &[(63, 0.302), (64, 0.279), (62, 0.528)]),
        Bongos => (bongos, &[(60, 0.454), (61, 0.391)]),
        Timbales => (timbales, &[(65, 0.364), (66, 0.342)]),
        Cowbell => (cowbell, &[(56, 0.222)]),
        Claves => (claves, &[(75, 0.243)]),
        Woodblock => (woodblock, &[(76, 0.416), (77, 0.392)]),
        Guiro => (guiro, &[(73, 0.73), (74, 0.476)]),
        Cabasa => (cabasa, &[(69, 0.45)]),
        Maracas => (maracas, &[(82, 0.586)]),
        Agogo => (agogo, &[(67, 0.16), (68, 0.152)]),
        Triangle => (triangle, &[(81, 0.128), (80, 0.27)]),
        Castanets => (castanets, &[(85, 0.604)]),
        Clap => (clap, &[(39, 0.495)]),
        Snap => (snap, &[(31, 0.491)]),
        Sleigh => (sleigh, &[(83, 0.286)]),
        Cuica => (cuica, &[(79, 0.0834), (78, 0.0919)]),
        Surdo => (surdo, &[(87, 0.303), (86, 0.536)]),
        Cajon => (cajon, &[(90, 0.346), (91, 0.467), (92, 0.63)]),
        Djembe => (djembe, &[(93, 0.303), (94, 0.376), (95, 0.405)]),
        Darbuka => (darbuka, &[(96, 0.269), (97, 0.315), (98, 0.619)]),
        Tabla => (tabla, &[(99, 0.223), (100, 0.352), (101, 0.282)]),
        Taiko => (taiko, &[(102, 0.321), (103, 0.355), (104, 0.715)]),
    }
}

#[cfg(test)]
pub fn strokes(hand: Hand) -> impl Iterator<Item = u32> {
    instrument(hand).1.iter().map(|(key, _)| *key)
}

pub fn play(n: &Note, hand: Hand) -> Played<Strike> {
    let (recipe, strokes) = instrument(hand);
    let own = strokes.iter().find(|(key, _)| *key == n.midi);
    let (key, level) = *own.unwrap_or(&strokes[0]);
    let mut s = Strike::new(n, false);
    s.level = level;
    recipe(&mut s, key);
    s.close()
}

fn congas(s: &mut Strike, key: u32) {
    // The barrel sustains the first two modes; the palm kills everything.
    let hz = if key == 64 { 158. } else { 212. };
    if key == 62 {
        s.skin(hz * 1.04, 0.6, 0.026, 0.75);
        s.hiss(Band(1900., 0.8), 0.24, 0.0065);
        s.hiss(Band(900., 1.), 0.12, 0.012);
        s.drive = 1.4;
        s.pan = 0.1;
        return;
    }
    s.skin(hz, 0.85, if key == 64 { 0.13 } else { 0.105 }, 0.3);
    s.flex(0.035, 0.03);
    s.mode(hz * 2.02, 0.12, 0.05, 0.);
    s.hiss(Band(1350., 0.7), 0.11, 0.005);
    s.pan = if key == 64 { -0.15 } else { 0.1 };
}

fn bongos(s: &mut Strike, key: u32) {
    let low = key == 61;
    let hz = if low { 296. } else { 404. };
    s.skin(hz, 0.8, if low { 0.062 } else { 0.045 }, 0.42);
    s.flex(0.03, 0.012);
    s.hiss(Band(3000., 0.9), 0.17, 0.0035);
    s.pan = if low { -0.14 } else { 0.14 };
}

fn timbales(s: &mut Strike, key: u32) {
    let low = key == 66;
    let hz = if low { 208. } else { 287. };
    // A stick on a thin skin over a shell of steel that keeps ringing.
    s.skin(hz, 0.6, if low { 0.15 } else { 0.12 }, 0.6);
    s.flex(0.03, 0.02);
    let steel = if low { 0.86 } else { 1. };
    for (hz, level, decay) in [
        (1130., 0.14, 0.1),
        (1910., 0.13, 0.085),
        (2870., 0.1, 0.07),
        (4260., 0.07, 0.05),
    ] {
        s.mode(hz * steel, level, decay, 0.);
    }
    s.hiss(Band(4300., 0.9), 0.24, 0.0032);
    s.pan = if low { -0.14 } else { 0.14 };
}

fn cowbell(s: &mut Strike, _: u32) {
    // The mouth and the edge speak a fifth apart over a clank of steel.
    s.modes(
        0.45,
        0.075,
        &[
            (548., 0.9, 1.),
            (826., 1., 0.95),
            (1487., 0.5, 0.55),
            (2151., 0.55, 0.5),
            (3108., 0.4, 0.4),
            (4330., 0.28, 0.3),
            (5940., 0.18, 0.2),
        ],
    );
    s.hiss(Band(2700., 0.8), 0.24, 0.003);
}

fn claves(s: &mut Strike, _: u32) {
    // One bar resting on a cupped hand: almost a single partial.
    s.modes(
        0.8,
        0.021,
        &[(2460., 1., 1.), (2487., 0.25, 0.8), (6650., 0.16, 0.25)],
    );
    s.hiss(Band(3400., 1.), 0.1, 0.0012);
}

fn woodblock(s: &mut Strike, key: u32) {
    let low = key == 77;
    let hz = if low { 742. } else { 1085. };
    s.modes(
        0.7,
        if low { 0.021 } else { 0.016 },
        &[
            (hz, 1., 1.),
            (hz * 1.47, 0.35, 0.7),
            (hz * 2.42, 0.4, 0.45),
            (hz * 3.95, 0.2, 0.3),
        ],
    );
    s.hiss(Band(hz * 2.6, 0.9), 0.14, 0.0018);
    s.pan = if low { -0.12 } else { 0.12 };
}

fn guiro(s: &mut Strike, key: u32) {
    // The stick falls from tooth to tooth and the gourd answers each time.
    let long = key == 74;
    let (length, teeth) = if long { (0.17, 88.) } else { (0.034, 145.) };
    let teeth = teeth * (0.8 + 0.4 * s.motion) * (0.85 + 0.2 * s.v);
    let rise = if long { 0.05 } else { 0.012 };
    for (color, level) in [
        (Band(2750., 6.), 0.4),
        (Band(4600., 4.), 0.3),
        (Band(1150., 5.), 0.16),
        (High(6200., 0.8), 0.05),
    ] {
        let lane = s
            .hiss(color, level, length)
            .rise(rise)
            .grains(teeth, 0.12, 0.0016);
        if long {
            lane.again(0.2, level * 0.9, 0.05);
        }
    }
}

fn cabasa(s: &mut Strike, _: u32) {
    // Steel beads turn on a corrugated cylinder: a short, dense crunch.
    let beads = 1900. + 900. * s.motion;
    for (color, level) in [
        (High(7600., 0.8), 0.26),
        (Band(5200., 1.8), 0.16),
        (Band(9600., 2.2), 0.16),
    ] {
        s.hiss(color, level, 0.021)
            .rise(0.006)
            .grains(beads, 0.7, 0.0005)
            .again(0.032, level * 0.6, 0.017)
            .wide(0.18);
    }
}

fn maracas(s: &mut Strike, _: u32) {
    // The seeds gather on the way and land together on the shell.
    let late = 0.017;
    let seeds = 3300. + 1500. * s.motion;
    for (color, level) in [
        (Band(6100., 1.4), 0.3),
        (High(8800., 0.8), 0.17),
        (Band(3300., 2.), 0.07),
    ] {
        s.hiss(color, level * 0.16, 0.02)
            .rise(0.0015)
            .again(late, level, 0.0115)
            .grains(seeds, 0.9, 0.0004)
            .wide(0.15);
    }
}

fn agogo(s: &mut Strike, key: u32) {
    let low = key == 68;
    let hz = if low { 688. } else { 967. };
    s.modes(
        0.5,
        if low { 0.16 } else { 0.13 },
        &[
            (hz, 1., 1.),
            (hz * 1.004, 0.4, 1.1),
            (hz * 2.37, 0.55, 0.7),
            (hz * 3.86, 0.4, 0.45),
            (hz * 5.71, 0.25, 0.3),
        ],
    );
    s.hiss(Band(4200., 1.), 0.14, 0.002);
    s.pan = if low { -0.12 } else { 0.12 };
}

fn triangle(s: &mut Strike, key: u32) {
    // A bent steel rod has no fundamental to speak of. Pairs of close modes,
    // in and out of its plane, beat slowly.
    let time = if key == 80 { 0.032 } else { 0.95 };
    for (i, (hz, level, decay)) in [
        (1410., 0.12, 0.9),
        (2585., 0.2, 1.),
        (4030., 0.75, 1.),
        (5215., 1., 0.95),
        (6480., 0.55, 0.8),
        (8370., 0.7, 0.65),
        (10260., 0.4, 0.5),
        (12630., 0.35, 0.38),
        (15480., 0.2, 0.28),
    ]
    .into_iter()
    .enumerate()
    {
        let pan = 0.2 * (1 - 2 * (i as i32 & 1)) as f32;
        s.mode(hz, 0.2 * level, time * decay, pan);
        s.mode(hz * 1.0011 + 1.3, 0.12 * level, time * decay * 0.8, -pan);
    }
    s.hiss(High(7000., 0.8), 0.05, 0.0015);
}

fn castanets(s: &mut Strike, _: u32) {
    // The two shells close, open and close again on the thumb.
    let bounce = 0.021 - 0.006 * s.v;
    let third = 0.12 + 0.3 * s.motion;
    for (color, level) in [
        (Band(1420., 7.), 0.45),
        (Band(2780., 8.), 0.4),
        (Band(4650., 5.), 0.2),
    ] {
        s.hiss(color, level, 0.0022)
            .again(bounce, level * 0.65, 0.002)
            .again(bounce * 1.8, level * third, 0.002);
    }
    s.hiss(High(5500., 0.8), 0.06, 0.001)
        .again(bounce, 0.04, 0.001);
    s.drive = 1.6;
}

fn clap(s: &mut Strike, _: u32) {
    // Three pairs of cupped hands, each with its own cavity, and the walls.
    s.hiss(Band(880., 1.9), 0.3, 0.007)
        .again(0.014, 0.2, 0.007)
        .wide(0.25);
    s.hiss(Band(1370., 1.8), 0.05, 0.006)
        .again(0.006, 0.3, 0.007)
        .again(0.021, 0.16, 0.009)
        .wide(0.35);
    s.hiss(Band(2450., 1.4), 0.17, 0.0035)
        .again(0.006, 0.13, 0.0035)
        .again(0.014, 0.12, 0.005)
        .wide(0.4);
    s.hiss(Band(1300., 0.5), 0.03, 0.075).rise(0.009).wide(0.9);
}

fn snap(s: &mut Strike, _: u32) {
    // The finger slides, then hits the palm: one pop of a small cavity.
    s.modes(
        0.35,
        0.0055,
        &[(1720., 1., 1.), (2590., 0.8, 0.9), (3850., 0.4, 0.7)],
    );
    s.hiss(Band(2100., 2.6), 0.4, 0.0042);
    s.hiss(High(4500., 0.8), 0.08, 0.0025);
    s.hiss(Band(1900., 0.7), 0.028, 0.055).rise(0.007).wide(0.9);
    s.drive = 1.6;
}

fn sleigh(s: &mut Strike, _: u32) {
    // A strap of small bells: hundreds of taps on narrow, high resonances.
    let taps = 170. + 90. * s.motion;
    for (hz, level) in [(3150., 0.22), (4720., 0.3), (6380., 0.3), (8900., 0.22)] {
        s.hiss(Band(hz, 42.), level, 0.052)
            .rise(0.003)
            .grains(taps, 0.95, 0.0011)
            .again(0.075, level * 0.75, 0.075)
            .wide(0.7);
    }
}

fn cuica(s: &mut Strike, key: u32) {
    // A wet cloth pulls a stick tied to the skin. It slips and grips like a
    // bow, and the thumb on the head moves the pitch.
    let muted = key == 78;
    let hz = if muted { 262. } else { 438. };
    s.saw(hz);
    s.slide(
        if muted { -0.12 } else { -0.42 },
        if muted { 0.03 } else { 0.06 },
    );
    let time = if muted { 0.05 } else { 0.13 };
    s.hiss(Band(hz * 1.25, 1.3), 0.4, time).metal().rise(0.012);
    s.hiss(Band(1500., 2.4), if muted { 0.06 } else { 0.3 }, time * 0.8)
        .metal()
        .rise(0.018);
    s.hiss(Band(2900., 2.), if muted { 0.02 } else { 0.16 }, time * 0.7)
        .metal()
        .rise(0.02);
    s.hiss(Band(2300., 0.8), 0.018, time).rise(0.01);
}

fn surdo(s: &mut Strike, key: u32) {
    if key == 86 {
        s.skin(69., 0.9, 0.05, 0.4);
        s.hiss(Low(700., 0.7), 0.16, 0.012);
    } else {
        s.skin(62., 1., 0.27, 0.12);
        s.flex(0.09, 0.035);
        s.hiss(Low(380., 0.7), 0.13, 0.011).rise(0.0015);
    }
}

fn cajon(s: &mut Strike, key: u32) {
    // Air in the box, the front panel, and the wires that lean on it.
    match key {
        90 => {
            s.drum(79., 1., 0.085).fall(0.22, 0.014);
            s.modes(
                0.24,
                0.035,
                &[(168., 1., 1.), (287., 0.7, 0.8), (446., 0.4, 0.6)],
            );
            s.hiss(Low(900., 0.7), 0.12, 0.007);
            s.hiss(Band(3400., 0.6), 0.022, 0.04);
        }
        91 => {
            s.modes(
                0.5,
                0.04,
                &[
                    (186., 1., 1.2),
                    (331., 0.9, 1.),
                    (518., 0.7, 0.8),
                    (873., 0.5, 0.6),
                ],
            );
            s.hiss(Band(1700., 0.8), 0.18, 0.006);
            s.hiss(Band(3900., 0.6), 0.08, 0.045);
        }
        _ => {
            s.modes(
                0.3,
                0.022,
                &[
                    (352., 0.7, 1.2),
                    (694., 1., 1.),
                    (1260., 0.8, 0.8),
                    (2070., 0.6, 0.6),
                ],
            );
            s.hiss(Band(2900., 0.7), 0.32, 0.009);
            s.hiss(High(4300., 0.7), 0.15, 0.05)
                .again(0.011, 0.06, 0.045);
        }
    }
}

fn djembe(s: &mut Strike, key: u32) {
    match key {
        // The goblet is a Helmholtz resonator, far below the skin.
        93 => {
            s.drum(74., 1., 0.11).fall(0.14, 0.02);
            s.modes(0.12, 0.05, &[(243., 1., 1.), (388., 0.6, 0.8)]);
            s.hiss(Low(800., 0.7), 0.1, 0.008);
        }
        94 => {
            s.skin(338., 0.8, 0.075, 0.45);
            s.mode(77., 0.12, 0.06, 0.);
            s.hiss(Band(1700., 0.8), 0.12, 0.005);
        }
        _ => {
            s.modes(
                0.4,
                0.045,
                &[
                    (705., 0.7, 1.),
                    (1010., 1., 1.),
                    (1395., 0.9, 0.9),
                    (1840., 0.8, 0.8),
                    (2560., 0.6, 0.6),
                    (3420., 0.4, 0.5),
                ],
            );
            s.hiss(Band(3300., 0.7), 0.3, 0.008);
        }
    }
}

fn darbuka(s: &mut Strike, key: u32) {
    match key {
        96 => {
            s.drum(112., 1., 0.095).fall(0.12, 0.016);
            s.modes(
                0.16,
                0.05,
                &[(371., 1., 1.), (588., 0.7, 0.8), (846., 0.5, 0.6)],
            );
            s.hiss(Band(1300., 0.8), 0.09, 0.005);
        }
        97 => {
            // A finger on the metal rim: the skin rings high and clean.
            s.modes(
                0.42,
                0.07,
                &[
                    (586., 0.6, 1.),
                    (934., 1., 1.),
                    (1251., 0.9, 0.9),
                    (1637., 0.6, 0.8),
                    (2480., 0.5, 0.6),
                    (3790., 0.35, 0.4),
                ],
            );
            s.hiss(High(4800., 0.8), 0.2, 0.0025);
            s.pan = 0.1;
        }
        _ => {
            s.modes(
                0.4,
                0.016,
                &[(642., 0.8, 1.), (1330., 1., 0.9), (2190., 0.8, 0.8)],
            );
            s.hiss(Band(2500., 0.7), 0.34, 0.009);
            s.pan = 0.1;
        }
    }
}

fn tabla(s: &mut Strike, key: u32) {
    if key == 99 {
        // The heel of the hand slides on the bass drum while it still rings,
        // so the pitch climbs instead of falling.
        s.drum(142., 0.9, 0.19).fall(-0.42, 0.075);
        s.drum(285., 0.2, 0.09).fall(-0.42, 0.075);
        s.hiss(Low(1100., 0.7), 0.1, 0.006);
        s.pan = -0.14;
        return;
    }
    // The paste in the middle of the small drum makes its modes harmonic.
    let hz = 293.7;
    let (partials, decay): ([f32; 6], f32) = if key == 100 {
        ([0.16, 0.75, 1., 0.5, 0.35, 0.2], 0.075)
    } else {
        ([0.8, 1., 0.42, 0.14, 0.08, 0.04], 0.17)
    };
    for (i, level) in partials.into_iter().enumerate() {
        let k = (i + 1) as f32;
        let off = [1.005, 1., 1.002, 0.994, 1.012, 1.021][i];
        s.mode(
            hz * k * off,
            0.5 * level,
            decay * [0.8, 1., 0.95, 0.6, 0.45, 0.35][i],
            0.,
        );
    }
    s.hiss(Band(3400., 1.), if key == 100 { 0.2 } else { 0.06 }, 0.0035);
    s.pan = 0.14;
}

fn taiko(s: &mut Strike, key: u32) {
    match key {
        102 => {
            // A thick skin nailed to a carved trunk, struck by a club.
            s.skin(72., 0.9, 0.25, 0.1);
            s.flex(0.24, 0.045);
            s.modes(0.12, 0.08, &[(212., 1., 1.), (341., 0.7, 0.7)]);
            s.hiss(Low(850., 0.7), 0.24, 0.009);
            s.hiss(Low(230., 0.7), 0.07, 0.24).rise(0.02).wide(0.8);
        }
        103 => {
            s.skin(97., 0.8, 0.15, 0.85);
            s.flex(0.1, 0.03);
            s.hiss(Band(1500., 0.7), 0.16, 0.007);
            s.hiss(Low(400., 0.7), 0.04, 0.17).rise(0.02).wide(0.8);
        }
        _ => {
            // Ka: hard wood on the iron studs of the rim.
            s.modes(
                0.45,
                0.016,
                &[
                    (618., 0.7, 1.3),
                    (1105., 1., 1.),
                    (1840., 0.8, 0.8),
                    (3060., 0.5, 0.6),
                ],
            );
            s.hiss(Band(3000., 0.7), 0.24, 0.0035);
            s.hiss(Band(1400., 0.5), 0.02, 0.13).rise(0.014).wide(0.9);
        }
    }
}
