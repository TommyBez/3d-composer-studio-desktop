package enum Sessions {
    package static var opening: Session { Assets.require("Night Drive", nightDrive) }

    package static let miniatures: [Session] = {
        let scripts: [[String]] = Assets.decode("Miniatures.json")
        return Assets.require("Miniatures.json") { try scripts.map { try ScoreEdit($0, in: Session()).session } }
    }()

    private static func nightDrive() throws -> Session {
        let chords = ["Dm9", "Dm9", "Fmaj9", "G13", "Dm9", "Am9", "Bbmaj9", "A7b9"]
        var s = Session(title: "Night Drive", bpm: 118, chords: chords)
        s.swing = 0.145
        s.duck = 0.34
        s.humanize = 0.46
        s.master = 0.94
        let hands = [
            [53, 60, 64, 69], [57, 60, 64, 65], [57, 60, 64, 67], [53, 59, 64, 69],
            [53, 60, 64, 69], [55, 60, 64, 71], [53, 57, 60, 62], [55, 58, 61, 64],
        ]
        var keys = Track(id: "keys", sound: "rhodes", color: 0, name: "Electric Piano")
        keys.level = 0.76
        keys.pan = 0.34
        keys.reverb = 0.22
        keys.phaser = 0.23
        keys.tone = 0.78
        keys.low = -2
        keys.high = 2
        var strings = Track(id: "strings", sound: "strings", color: 4, name: "Silk Strings")
        strings.level = 0.64
        strings.attack = 0.74
        strings.release = 0.67
        strings.width = 1.15
        strings.pan = 0.64
        strings.reverb = 0.4
        strings.high = -1.5
        var guitar = Track(id: "guitar", sound: "nylon", color: 3, name: "Nylon Guitar")
        guitar.level = 0.58
        guitar.pan = 0.76
        guitar.reverb = 0.21
        guitar.tone = 0.77
        guitar.low = -3
        guitar.high = 2
        var tamb = Track(id: "perc", sound: "tamb", color: 7, name: "Tambourine")
        tamb.level = 0.62
        tamb.pan = 0.28
        tamb.reverb = 0.13
        var drums = Track(id: "kit", sound: "live", color: 2, name: "Studio Kit")
        drums.level = 0.82
        drums.reverb = 0.115
        drums.drive = 0.046
        drums.high = 2.8
        for (i, pitches) in hands.enumerated() {
            let time = Double(i * 4)
            let times: [(Double, Double, Int)] =
                i % 2 == 0
                ? [(0, 2.4, 86), (3, 2, 68), (6, 2.7, 92), (10, 1.35, 76), (12.5, 2.25, 85)]
                : [(0, 3.8, 84), (5.5, 1.6, 72), (8, 3.2, 90), (12, 1, 73), (14, 1.7, 87)]
            for (tick, len, vel) in times where i != 7 || tick < 12 {
                for (j, pitch) in pitches.enumerated() {
                    let delta = Double(j) * (tick == 0 ? 0.011 : 0.004)
                    keys.notes.append(Note(time + tick / 4 + delta, pitch, len / 4, vel - (3 - j) * 3))
                }
            }
            for (j, tick) in [2, 6, 9, 10, 14].enumerated() where i != 7 || tick < 10 {
                if (i % 2 == 0 && j == 1) || (i == 3 && j > 2) { continue }
                for (k, pitch) in pitches.suffix(3).enumerated() {
                    let lift = j == 2 ? 0 : k * 2
                    guitar.notes.append(
                        Note(
                            time + Double(tick) / 4 + Double(k) * 0.008, pitch,
                            j == 2 ? 0.10 : 0.178, [84, 92, 44, 82, 89][j] + lift))
                }
            }
            if [0, 2, 3, 4, 5, 6, 7].contains(i) {
                for (j, p) in [pitches[1], pitches[3], pitches[2] + 12].enumerated() {
                    let start = [2, 5, 7].contains(i) ? 0.0 : 1.5
                    strings.notes.append(
                        Note(time + start + 0.016 * Double(j), p, 3.96 - start, [57, 63, 53][j] + i))
                }
            }
            for j in 0..<4 {
                let t = time + Double(j)
                if i != 7 || j != 3 {
                    drums.notes.append(Note(t, 36, 0.42, [117, 96, 109, 99][j]))
                }
                if j % 2 != 0 { drums.notes.append(Note(t + 0.011, 38, 0.38, i == 7 && j == 3 ? 87 : 103)) }
                drums.notes.append(Note(t, 42, 0.095, j % 2 == 0 ? 60 : 48))
                if i != 7 || j < 2 {
                    let open = (j == 1 && i % 2 == 0) || (j == 3 && i % 2 == 1)
                    drums.notes.append(Note(t + 0.5, open ? 46 : 42, open ? 0.38 : 0.16, open ? 82 : 89))
                    if j % 2 == 0 { drums.notes.append(Note(t + 0.75, 42, 0.08, 37)) }
                    tamb.notes.append(Note(t + 0.5, 54, 0.25, j % 2 == 0 ? 70 : 83))
                    if j == 3 { tamb.notes.append(Note(t + 0.75, 54, 0.1, 43)) }
                }
            }
            if i % 2 == 1 {
                drums.notes.append(Note(time + 1.75, 38, 0.16, 36))
                drums.notes.append(Note(time + 2.75, 36, 0.25, 78))
            }
            if [0, 4].contains(i) { drums.notes.append(Note(time, 49, 1.5, i == 0 ? 64 : 77)) }
            if i == 3 { drums.notes += [Note(15.52, 38, 0.18, 62), Note(15.76, 38, 0.15, 78)] }
            if i == 7 {
                drums.notes += [
                    Note(30.75, 48, 0.24, 74), Note(31.3333, 45, 0.21, 86), Note(31.6667, 41, 0.28, 93),
                ]
            }
        }
        let written = try ScoreEdit(
            [
                "track bass electric", "level bass 70", "tone bass 61",
                "part bass 1| 0:D2:2.6@108 3:D3:1.6@86 6:A2:2@98 8:C3:1.4@84 10:D3:3.1@104 14:A2:1.5@81 2| 0:D2:4.7@106 6:F2:1.6@88 8:A2:1.2@94 10:C3:2.8@96 13:A2:1@62 14:E2:1.7@87 3| 0:F2:2.7@109 3:F3:1.4@80 6:C3:2@98 8:E3:1.4@85 10:C3:2.8@102 14:F#2:1.7@87 4| 0:G2:4.7@105 5:D3:1.1@70 6:G3:1.5@89 8:F3:2@94 11:D3:1.6@82 14:C#2:1.5@90 5=1 6| 0:A1:3.2@107 4:E2:1.3@78 6:A2:1.8@92 8:C3:1.3@88 10:B2:1.8@89 12:A2:2.8@92 7| 0:Bb1:3@110 3:F2:1.7@86 6:Bb2:2@95 8:A2:1.4@78 10:F2:2.3@98 14:Bb1:1.4@90 8| 0:A1:4.8@112 6:E2:1.6@89 8:G2:1.5@88 10:A2:2.6@105 14:C#2:1.8@91",
                "track arp bell", "level arp 77", "delay arp 45", "pan arp 24", "reverb arp 36",
                "part arp 1| 0:D5:1.5@70 2:A5:1@61 4:C6:1@66 6:E6:1.7@82 9:A5:1@53 11:E6:1.4@68 14:C6:1@57 2| 0:A5:1.4@72 3:F5:1@57 6:C6:1.4@75 10:E6:1.8@68 14:G5:1@56 3| 0:F5:1.6@69 2:C6:1@62 4:E6:1@68 6:G6:1.5@78 9:C6:1@57 11:A5:1.5@66 14:G5:1@53 4| 0:B5:1.4@69 3:G5:1@54 6:D6:1.5@74 10:A5:1@59 12:F5:1@61 14:E5:1@55 5=1 6| 0:A5:1.4@69 3:E6:1.3@64 6:B5:1.5@75 10:G5:1.2@67 14:C6:1@49 7| 0:Bb5:1.3@72 2:F5:1@59 4:A5:1.6@71 7:D6:2@77 10:C6:1@57 14:F5:1.2@66 8| 0:A5:1.5@72 3:Bb5:1@60 6:G5:1.5@80 10:E5:1.5@72",
                "track top flute", "level top 73", "delay top 27", "reverb top 34", "pan top 56",
                "part top 1| 2:A4:5@86 8:C5:1.7@74 10:D5:4.8@92 2| 0:E5:2.6@90 3:D5:2.6@81 6:C5:2@73 8:A4:4@78 14:G4:1.8@65 3| 0:A4:5.5@80 6:C5:1.9@78 8:E5:4.7@93 13:G5:2.8@81 4| 0:F5:4.7@82 6:E5:1.7@76 8:D5:3.5@83 5| 2:A4:4.8@88 8:C5:1.8@77 10:D5:3.8@94 14:F5:2@86 6| 0:E5:4@86 4:C5:1.9@74 6:B4:4.3@79 12:A4:2.5@63 7| 0:F4:3@75 4:A4:1.9@68 6:Bb4:5.5@84 12:D5:3.8@85 8| 0:C#5:6.5@91 7:Bb4:2.9@77 10:A4:3.8@70",
            ], in: s)
        let a = written.session.tracks
        var bass = a[0]
        var arp = a[1]
        var lead = a[2]
        bass.name = "Finger Bass"
        bass.color = 1
        bass.motion = 0.56
        bass.drive = 0.022
        arp.name = "Crystal Arp"
        arp.color = 5
        lead.name = "Solo Flute"
        lead.color = 6
        s.tracks = [keys, bass, drums, guitar, strings, arp, lead, tamb]
        for j in s.tracks.indices { s.tracks[j].notes.sort(by: Note.order) }
        return try s.validated()
    }
}

package struct Starter: Decodable, Sendable {
    private struct Layer: Decodable, Sendable {
        let id, instrument: String
        let level, pan, reverb, delay, tone: Double
        let rotary, phaser: Double?
        let notes: [[Double]]
    }
    package let name, group: String
    package let chords: [String]
    package let bpm, swing: Double
    package let grid: Int
    private let tracks: [Layer]
    package static let all: [Starter] = Assets.decode("Starters.json")
    package var song: Session {
        var session = Session(title: name, bpm: bpm, chords: chords)
        session.swing = swing
        session.swingGrid = grid
        for (i, t) in tracks.enumerated() {
            var strip = Track(
                id: t.id, sound: t.instrument, color: i,
                notes: t.notes.map {
                    Note($0[0], Int($0[1]), $0[2], Int($0[3]).clamped(1, 127))
                })
            strip.level = t.level
            strip.pan = 0.5 + t.pan * 0.5
            strip.reverb = t.reverb
            strip.delay = t.delay
            strip.tone = t.tone
            strip.rotary = t.rotary ?? 0
            strip.phaser = t.phaser ?? 0
            session.tracks.append(strip)
        }
        return session
    }
}

package struct Example: Identifiable, Sendable {
    package var id: String { group + "/" + name }
    package let group, name: String
    package let song: Session
    package static let featured = "Featured"

    package static let all: [Example] = {
        let written = [Sessions.opening] + Sessions.miniatures
        return written.map { Example(group: featured, name: $0.title, song: $0) }
            + Starter.all.map { Example(group: $0.group, name: $0.name, song: $0.song) }
    }()
}
