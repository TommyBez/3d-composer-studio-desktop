import Foundation
import LabSupport
import Music

extension Lab {
    static func voice() throws {
        var song = Vowels.song
        let expected = Vowels.pitches
        let samples = Vowels.samples
        let url = Evidence.folder.appendingPathComponent("Vowels.wav")
        try RenderedAudio(left: samples, right: samples).write(to: url)
        // The app's window validation cannot link the lab, so it reads the expected notes here.
        try JSONEncoder().encode(Vowels.Notes()).write(to: Evidence.folder.appendingPathComponent("Vowels.json"))
        let source = try AudioInput.read(url)
        let timing = Date()
        let analysis = try Singing.analyze(source)
        let melody = try Singing.notes(analysis, in: song, mode: .melody)
        let bass = try Singing.notes(analysis, in: song, mode: .bass)
        let rhythm = try Singing.notes(Singing.analyze(source, rhythm: true), in: song, mode: .rhythm)
        print(
            "Analysis", Date().timeIntervalSince(timing), "seconds • melody", melody.map(\.pitch), "at",
            melody.map(\.at),
            "bass", bass.map(\.pitch), "strikes",
            Set(rhythm.filter { $0.at.truncatingRemainder(dividingBy: 0.25) < 0.001 }.map(\.at)).count)
        guard expected == melody.map(\.pitch), Vowels.steps == melody.map(\.at), source.count == song.frames else {
            throw StudioError.message("Check melody, syllables or timing")
        }
        let bank = try SoundBank()
        var vocal = Track(id: "voice", sound: "piano", color: 3)
        vocal.level = 0.89
        vocal.reverb = 0.0
        for style in VocalStyle.allCases {
            let take = Recording(source, bpm: 120, style: style)
            vocal.take = take
            song.tracks = [vocal]
            let t = Date()
            let clips = try song.prepareClips()
            let elapsed = Date().timeIntervalSince(t)
            let mix = try Bounce.render(song, bank: bank, clips: clips)
            try mix.write(to: Evidence.folder.appendingPathComponent("Voice \(style.rawValue).wav"))
            let peak = max(mix.left.map(abs).max()!, mix.right.map(abs).max()!)
            let width = zip(mix.left, mix.right).map { abs($0 - $1) }.max()!
            let detected = try Singing.analyze(mix.left)
            let measured = detected.map { Int($0.midi.rounded()) }
            if style != .choir {
                let shift = style == .bright ? 12 : style == .deep ? -12 : 0
                guard measured == expected.map({ $0 + shift }) else {
                    throw StudioError.message("The vocal effect changed the melody.")
                }
            }
            print("Voice", style.rawValue, elapsed, "s • pitches", measured, "peak", peak, "side peak", width)
            guard peak < 1, peak > 0.02, mix.frames == source.count, source == take.samples,
                try Project.decode(Project(song).data()) == song
            else { throw StudioError.message("Failed to render a take.") }
            if style == .choir || style == .deep || style == .bright {
                guard width > 0.002 else { throw StudioError.message("Expected stereo doubles.") }
            }
        }
        for tempo in [93.0, 146.0] {
            song.bpm = tempo
            let take = Recording(source, bpm: 120)
            let stretched = try Vocals.render(take, in: song)
            let detected = try Singing.analyze(stretched)
            let pitches = detected.map { Int($0.midi.rounded()) }
            if pitches != expected {
                print(
                    detected.map {
                        [Int($0.midi.rounded()), Int(1000 * $0.start), Int(1000 * $0.end), Int(100 * $0.level)]
                    })
            }
            print("Stretch", tempo, stretched.count, "of", song.frames, "pitches", pitches)
            guard stretched.count == song.frames, pitches == expected else {
                throw StudioError.message("Invalid time-stretched output.")
            }
            try RenderedAudio(left: stretched, right: stretched)
                .write(to: Evidence.folder.appendingPathComponent("Stretch \(Int(tempo)).wav"))
        }
        song.bpm = 120
        song.tracks = [Track(id: "lead", sound: "saw", color: 2, notes: melody)]
        for sound in ["saw", "violin", "flute"] {
            song.tracks[0].sound = sound
            let mix = try Bounce.render(song, bank: bank)
            try mix.write(to: Evidence.folder.appendingPathComponent("Sung \(sound).wav"))
        }
        let imported = try AudioInput.read(Assets.url("Studio/tamb.flac"))
        print("44.1 kHz to 48 kHz", imported.count, "samples")
        try MIDI.encode(song, performed: true).write(to: Evidence.folder.appendingPathComponent("Sung.mid"))
    }
}
