import Foundation
import Music

extension Lab {
    /// Dry monophonic signal with changing vowel formants, breath and vibrato.
    /// No microphone, voice dataset or network connection is involved.
    static func phrase(_ score: Session, pitches: [Int], steps: [Double]) -> [Float] {
        let span = score.framesPerBeat
        let offsets = steps.map { Int(($0 * span).rounded()) }
        var audio = [Float](repeating: 0, count: score.frames)
        var rnd: UInt32 = 1281
        for (i, key) in pitches.enumerated() {
            let at = offsets[i]
            let gap = (i + 1 < pitches.count ? offsets[i + 1] : score.frames) - at
            let length = max(0, gap - min(3500, gap / 5))
            let f = 440 * pow(2, Double(key - 69) / 12)
            let formant: [Double] =
                i % 3 == 0 ? [750.0, 1260, 2540] : i % 3 == 1 ? [460.0, 900, 2360] : [530.0, 1670, 2380]
            let harmonics = (1...24)
                .map { h -> Double in
                    let hz = f * Double(h)
                    let gain: Double = formant.enumerated()
                        .map { j, center -> Double in
                            let width: Double = j == 0 ? 112.0 : 238
                            return (1.0 / Double(j + 1)) * exp(-pow((hz - center) / width, 2.0))
                        }
                        .reduce(0.0, +)
                    return (0.25 + 2.6 * gain) / Double(h)
                }
            var phase = 0.0
            for k in 0..<length {
                let t = Double(k) / 48000
                let bend = 0.23 * sin(2 * Double.pi * t * 5.2) * min(1, t * 6) - 0.44 * exp(-t * 40)
                phase += 2 * Double.pi * f * pow(2, bend / 12) / 48000
                var sample = 0.0
                for j in harmonics.indices { sample += harmonics[j] * sin(phase * Double(j + 1)) }
                rnd = rnd &* 1_664_525 &+ 1_013_904_223
                let breath = (Double(rnd) / Double(UInt32.max) - 0.5) * (0.05 + 0.12 * exp(-t * 80))
                let envelope = min(1, t * 44, Double(length - k) / 1650)
                audio[at + k] = Float((sample + breath) * envelope * 0.27 * (0.75 + 0.25 * sin(t * 9.0)))
            }
        }
        return audio
    }

    static func voice() throws {
        var song = Session(title: "Vocal lab", bpm: 120, chords: ["Dm7", "G13"])
        let expected = [57, 60, 60, 62, 59, 57, 55, 59]
        let positions: [Double] = [0, 1.5, 2, 2.75, 4, 5, 5.75, 7]
        let samples = phrase(song, pitches: expected, steps: positions)
        let url = output.appendingPathComponent("Vowels.wav")
        try RenderedAudio(left: samples, right: samples).write(to: url)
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
        guard expected == melody.map(\.pitch), positions == melody.map(\.at), source.count == song.frames else {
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
            let clip = try NativeClip(take, in: song)
            let elapsed = Date().timeIntervalSince(t)
            let mix = try Bounce.render(song, bank: bank, clips: [vocal.id: clip])
            try mix.write(to: output.appendingPathComponent("Voice \(style.rawValue).wav"))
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
            let stretched = try Singing.render(take, in: song)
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
                .write(to: output.appendingPathComponent("Stretch \(Int(tempo)).wav"))
        }
        song.bpm = 120
        song.tracks = [Track(id: "lead", sound: "saw", color: 2, notes: melody)]
        for sound in ["saw", "violin", "flute"] {
            song.tracks[0].sound = sound
            let mix = try Bounce.render(song, bank: bank)
            try mix.write(to: output.appendingPathComponent("Sung \(sound).wav"))
        }
        // Exercise the non-native file rate importer with a 44.1 kHz bank asset.
        let imported = try AudioInput.read(Assets.url("Studio/tamb.flac"))
        print("44.1 kHz to 48 kHz", imported.count, "samples")
        try MIDI.encode(song, performed: true).write(to: output.appendingPathComponent("Sung.mid"))
    }
}
