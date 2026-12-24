import Foundation
import Music

extension Lab {
    /// An eight-bar studio session with a real sung pickup and a harmony
    /// answer. The audio source lives beside the benchmarks, outside the app.
    static func backlit() throws {
        let chords = ["Am9", "Dm9", "Fmaj9", "G13", "Am9", "Cmaj9", "Dm9", "E7b9"]
        var song = Session(title: "Backlit", bpm: 124, chords: chords)
        song.swing = 0.15
        song.humanize = 0.44
        song.duck = 0.46
        song.master = 0.92
        var kit = Track(id: "kit", sound: "tr909", color: 2, name: "Four on the floor")
        kit.level = 0.78
        kit.reverb = 0.045
        kit.drive = 0.075
        kit.high = 1.35
        var bass = Track(id: "bass", sound: "electric", color: 1, name: "Finger bass")
        bass.level = 0.76
        bass.drive = 0.06
        bass.tone = 0.57
        bass.motion = 0.64
        var keys = Track(id: "keys", sound: "house", color: 0, name: "Club piano")
        keys.level = 0.65
        keys.pan = 0.42
        keys.tone = 0.68
        keys.low = -2.7
        keys.width = 1.2
        keys.reverb = 0.22
        keys.delay = 0.13
        var rhythm = Track(id: "chops", sound: "steel", color: 3, name: "Upstrokes")
        rhythm.level = 0.655
        rhythm.pan = 0.74
        rhythm.tone = 0.81
        rhythm.low = -6
        rhythm.phaser = 0.36
        rhythm.reverb = 0.175
        var air = Track(id: "air", sound: "strings", color: 4, name: "Divisi")
        air.width = 0.83
        air.pan = 0.6
        air.level = 0.55
        air.reverb = 0.34
        var lead = Track(id: "answer", sound: "vibraphone", color: 6, name: "Vibes")
        lead.level = 0.75
        lead.pan = 0.39
        lead.delay = 0.37
        lead.reverb = 0.27
        var shaker = Track(id: "shake", sound: "shaker", color: 5, name: "Shaker")
        shaker.level = 0.69
        shaker.low = -7
        shaker.pan = 0.22
        shaker.reverb = 0.14
        let hands = [
            [55, 60, 64, 71], [53, 60, 64, 69], [57, 60, 64, 67], [53, 59, 64, 69],
            [55, 60, 64, 71], [55, 59, 62, 64], [53, 60, 64, 69], [56, 59, 62, 65],
        ]
        let roots = [33, 38, 41, 31, 33, 36, 38, 40]
        for (i, pitches) in hands.enumerated() {
            let at = Double(i * 4)
            let turnaround = i == 7
            let sung = i == 0 || i == 4
            let r = roots[i]
            let f = r > 38 ? r - 5 : r + 7
            for b in 0..<4 {
                let t = at + Double(b)
                if !turnaround || b < 3 { kit.notes.append(Note(t, 36, 0.42, [119, 105, 114, 106][b])) }
                if b % 2 == 1 {
                    kit.notes.append(Note(t + 0.013, 39, 0.21, 100))
                    if i >= 2 { kit.notes.append(Note(t - 0.007, 38, 0.18, i == 7 ? 84 : 58)) }
                }
                if turnaround && b == 3 { continue }
                kit.notes.append(Note(t, 42, 0.07, b % 2 == 0 ? 56 : 41))
                let open = b == 1 || (b == 3 && i % 2 == 0)
                kit.notes.append(Note(t + 0.505, open ? 46 : 42, 0.22, open ? 81 : 93))
                if i % 2 == 1 { kit.notes.append(Note(t + 0.761, 42, 0.09, 49)) }
                if i > 0 {
                    for (j, velocity) in [46, 67, 86, 57].enumerated() {
                        shaker.notes.append(Note(t + Double(j) * 0.25, 70, 0.09, velocity))
                    }
                }
            }
            if [0, 4].contains(i) { kit.notes.append(Note(at, 49, 0.85, i == 0 ? 56 : 78)) }
            if i == 3 {
                kit.notes += [Note(15.27, 38, 0.12, 45), Note(15.515, 38, 0.2, 70), Note(15.761, 38, 0.22, 91)]
            }
            if turnaround {
                kit.notes += [Note(31.3, 48, 0.21, 88), Note(31.52, 45, 0.22, 98), Note(31.75, 41, 0.23, 109)]
            }
            let line: [(Double, Int, Double, Int)] =
                i % 2 == 0
                ? [
                    (0, r, 0.69, 112), (0.75, r + 12, 0.38, 91), (1.45, r, 0.09, 40), (1.62, f, 0.35, 100),
                    (2.02, r, 0.4, 87), (2.51, r + 12, 0.72, 109), (3.51, f, 0.31, 90),
                ]
                : [
                    (0, r, 1.22, 106), (1.51, f, 0.36, 95), (2, r + 12, 0.43, 93), (2.76, r, 0.22, 101),
                    (3, r, 0.38, 98), (3.49, roots[(i + 1) % 8] - 1, 0.43, 81),
                ]
            for (offset, pitch, length, velocity) in line where !turnaround || offset < 3.1 {
                var note = Note(at + offset, pitch, length, velocity)
                if offset == 2.51 {
                    note.expression = [-170, -11, 0, 0, 0, 4, -6, -9, -18]
                        .map { Expression(cents: $0, pressure: 100) }
                }
                bass.notes.append(note)
            }
            let stabs: [(Double, Double, Int)] =
                i % 2 == 0
                ? [(0, 0.62, 77), (0.765, 0.28, 62), (1.52, 0.38, 88), (2.505, 0.46, 81), (3.27, 0.48, 69)]
                : [(0, 0.8, 87), (1.25, 0.3, 66), (2, 0.32, 77), (2.74, 0.44, 88), (3.51, 0.33, 65)]
            for (when, gate, force) in stabs where !turnaround || when < 3 {
                for (j, pitch) in pitches.enumerated() {
                    let velocity = force + (j == 3 ? 5 : -4) - (sung ? 9 : 0)
                    keys.notes.append(Note(at + when + 0.006 * Double(j), pitch, gate, velocity))
                }
            }
            if !sung || i == 4 {
                for stroke in [0.51, 1.77, 2.52, 3.54] where !turnaround || stroke < 3 {
                    for (j, pitch) in pitches.suffix(3).reversed().enumerated() {
                        rhythm.notes.append(Note(at + stroke + Double(j) * 0.009, pitch, 0.14, [78, 72, 65][j]))
                    }
                }
            }
            if i > 1 {
                for (j, pitch) in [pitches[1], pitches[3], pitches[2] + 12].enumerated() {
                    let delay = Double(j) * 0.014
                    air.notes.append(Note(at + delay, pitch, (turnaround ? 3.03 : 3.98) - delay, [49, 54, 59][j]))
                }
            }
        }
        let answer: [(Double, Int, Double, Int)] = [
            (3.5, 76, 0.38, 80), (4, 77, 0.9, 92), (5, 76, 0.38, 73), (5.5, 72, 0.65, 95),
            (6.28, 69, 0.21, 64), (6.75, 67, 0.55, 87), (7.5, 69, 1.16, 97),
            (9, 72, 0.38, 79), (9.5, 76, 0.7, 94), (10.75, 79, 0.61, 78), (11.5, 76, 0.24, 74),
            (12, 74, 0.9, 87), (13.5, 71, 0.37, 68), (14, 69, 0.67, 92),
            (19.5, 76, 0.4, 84), (20, 79, 0.87, 94), (21, 76, 0.33, 80), (21.5, 74, 0.37, 93),
            (22.26, 72, 0.25, 69), (22.75, 71, 0.44, 79), (23.5, 72, 1.1, 97),
            (25, 74, 0.41, 80), (25.5, 77, 0.62, 87), (27, 81, 0.41, 86), (27.5, 77, 0.42, 72),
            (28, 76, 0.88, 94), (29.51, 74, 0.35, 79), (30, 68, 0.76, 92),
        ]
        lead.notes = answer.map { Note($0.0, $0.1, $0.2, $0.3) }
        let dry = try AudioInput.read(URL(fileURLWithPath: "Benchmarks/Fixtures/Backlit.flac"))
        var hook = Track(id: "hook", sound: "piano", color: 7, name: "Hook")
        hook.level = 0.77
        hook.reverb = 0.32
        hook.delay = 0.335
        hook.high = 1.6
        hook.take = Recording(dry, bpm: 124, style: .original)
        hook.take?.trimDB = -6.5
        var refrain = hook
        refrain.id = "refrain"
        refrain.name = "Harmony"
        refrain.take = Recording(dry, bpm: 124, style: .choir, start: 16)
        refrain.take?.trimDB = -6
        refrain.width = 1.2
        song.tracks = [keys, bass, kit, rhythm, air, shaker, lead, hook, refrain]
        for i in song.tracks.indices { song.tracks[i].notes.sort(by: Note.order) }
        _ = try song.validated()
        let url = output.appendingPathComponent(song.title)
        let project = url.appendingPathExtension("orbita")
        try Project(song).write(to: project)
        let saved = try Project.read(from: project)
        guard saved == song else { throw StudioError.message("Vocal session changed on reopen.") }
        let bank = try SoundBank()
        var clips = [String: NativeClip]()
        for part in saved.tracks {
            if let take = part.take { clips[part.id] = try NativeClip(take, in: saved) }
        }
        let mix = try Bounce.render(saved, bank: bank, clips: clips)
        try mix.write(to: url.appendingPathExtension("wav"))
        try MIDI.encode(saved, performed: true).write(to: url.appendingPathExtension("mid"))
        print(saved.title, saved.bpm, saved.tracks.count, "tracks", mix.duration)
    }
}
