import Foundation
import Music

extension Lab {
    struct Step: Codable {
        let prompt, transcript: String
        let edits: [String]
        let transcribeTail, compose, cost: Double
        let cached, tokens: Int
    }
    static func spoken(_ samples: Data) async throws -> (String, Double) {
        let (stream, continuation) = AsyncStream<Data>.makeStream()
        let tic = Date()
        async let speech = Gateway.transcribe(stream)
        for pos in stride(from: 0, to: samples.count, by: 1600) {
            let end = min(samples.count, pos + 1600)
            let target = Double(end) / 32000
            try await Task.sleep(for: .seconds(max(0, target - Date().timeIntervalSince(tic))))
            continuation.yield(samples.subdata(in: pos..<end))
        }
        continuation.finish()
        let text = try await speech
        return (text, Date().timeIntervalSince(tic) - Double(samples.count) / 32000)
    }
    /// Run the app's speech, composition, score, singing and audio APIs. Only
    /// synthetic spoken instructions are streamed here. All vowels stay local.
    static func rehearsal(live: Bool, comparison: SessionComparison? = nil) async throws {
        let dir = URL(fileURLWithPath: ".build/rehearsal")
        let path =
            live
            ? dir.appendingPathComponent("trace.json") : URL(fileURLWithPath: "Benchmarks/results/rehearsal.json")
        let existing = try? JSONDecoder().decode([Step].self, from: Data(contentsOf: path))
        var log = existing ?? []
        let prompts =
            try live
            ? JSONDecoder()
                .decode([[String]].self, from: Data(contentsOf: dir.appendingPathComponent("prompts.json")))
                .map { $0[1] } : log.map(\.prompt)
        guard prompts.count == 11 else { throw StudioError.message("Missing rehearsal prompts or trace.") }
        var score = Session(title: "After Hours")
        var focus: String?
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let bank = try SoundBank()
        let clock = AudioDevice(bank: bank)
        let player = await Playback(clock)
        try await player.start(silent: true)
        try clock.update(score)
        var clips = [String: NativeClip]()
        var previousFrame = 0
        for (i, prompt) in prompts.enumerated() {
            if i >= log.count {
                guard live else { throw StudioError.message("Rehearsal trace is incomplete.") }
                let pcm = try Data(contentsOf: dir.appendingPathComponent("\(i).pcm"))
                let (transcript, tail) = try await spoken(pcm)
                guard !transcript.isEmpty else { throw StudioError.message("Expected speech for step \(i+1).") }
                let candidate = try await Gateway.propose(
                    transcript, score: score, selected: focus, previous: focus)
                let answer = try candidate.validated(in: score, selected: focus, model: .production)
                let step = Step(
                    prompt: prompt, transcript: transcript, edits: answer.edit.changes, transcribeTail: tail,
                    compose: answer.seconds, cost: answer.cost ?? -1, cached: answer.cachedTokens,
                    tokens: answer.promptTokens)
                log.append(step)
                try encoder.encode(log).write(to: path, options: .atomic)
            }
            let step = log[i]
            try await comparison?.measure(i, step.transcript, in: score, selected: focus)
            let edit = try ScoreEdit(step.edits, in: score, selected: focus)
            print(
                "Step", i + 1, step.transcript, step.edits.map { String($0.prefix(32)) },
                String(format: "%.2fs, $%.5f", step.compose, step.cost))
            let before = score
            score = edit.session
            focus = edit.subject
            let capture: [Int: CaptureMode] = [4: .rhythm, 7: .melody, 9: .vocal]
            if let expected = capture[i] {
                guard edit.actions.contains(.record(expected)) else {
                    throw StudioError.message("Expected capture of \(expected.rawValue).")
                }
                let keys: [Int]
                let onsets: [Double]
                switch expected {
                case .rhythm:
                    onsets = [
                        0, 0.75, 1.5, 2.25, 3, 3.75, 4.5, 5.25, 6, 6.75, 7.5, 8, 8.75, 9.5, 10.25, 11, 11.75, 12.5,
                        13.25, 14.5, 15, 15.5,
                    ]
                    keys = Array(repeating: 57, count: onsets.count)
                case .melody:
                    keys = [69, 72, 74, 72, 69, 65, 67, 69, 67, 65, 64, 69, 67, 62, 64, 65, 67]
                    onsets = [
                        0.25, 1.25, 1.5, 2.5, 3.25, 4.25, 5, 6.25, 7.5, 8.5, 9.25, 9.75, 11.25, 12.5, 13.25, 14.25,
                        15.5,
                    ]
                default:
                    keys = [53, 57, 60, 62, 60, 57, 55, 53, 52, 55, 57, 59]
                    onsets = [0, 1.5, 2, 3.25, 4.5, 6.25, 7.25, 8, 9.5, 11, 12.25, 14.5]
                }
                let dry = phrase(score, pitches: keys, steps: onsets)
                let take = try Performance(dry, in: score, mode: expected, selected: focus)
                score = take.song
                focus = take.selected
                if expected == .melody {
                    guard let n = score.index(focus), score.tracks[n].notes.map(\.pitch) == keys else {
                        throw StudioError.message("Lead melody did not match.")
                    }
                }
            }
            let ok: Bool
            switch i {
            case 0:
                ok =
                    score.chords == ["Dm7", "Dm7", "Fmaj7", "G"] && score.bpm == 122 && score.tracks.count == 1
                    && !score.tracks[0].notes.isEmpty
            case 1:
                ok =
                    score.tracks[0].notes == before.tracks[0].notes && score.tracks[0].rotary > 0
                    && score.tracks[0].phaser > 0
            case 2: ok = score.tracks.last?.instrument.family == "Basses"
            case 3: ok = score.tracks[0] == before.tracks[0] && score.tracks[1] != before.tracks[1]
            case 4: ok = score.tracks.last?.sound == "house" && (score.tracks.last?.notes.count ?? 0) >= 50
            case 5: ok = score.tracks.count == before.tracks.count + 1 && (score.tracks.last?.notes.count ?? 0) >= 8
            case 6: ok = score.tracks.last?.sound == "tamb"
            case 7: ok = score.tracks.last?.notes.first?.expression != nil
            case 8: ok = score.tracks.last?.instrument.isKit == true
            case 9: ok = score.tracks.last?.isAudio == true
            default: ok = score.tracks.last?.take?.style == .bright
            }
            guard ok else { throw StudioError.message("Check step \(i+1) against the original request.") }
            for t in score.tracks {
                if let take = t.take { clips[t.id] = try NativeClip(take, in: score) }
            }
            try clock.update(score, clips: clips)
            if i == 0 { clock.playing = true }
            try await Task.sleep(for: .milliseconds(100))
            guard clock.playing, clock.frame != previousFrame else {
                throw StudioError.message("The audio clock stopped.")
            }
            previousFrame = clock.frame
            print(
                "  →", score.bpm, score.tracks.map(\.sound), score.tracks.map(\.notes.count), "live frame",
                previousFrame)
        }
        await player.stop()
        try Project(score).write(to: output.appendingPathComponent("After Hours.orbita"))
        try MIDI.encode(score, performed: true).write(to: output.appendingPathComponent("After Hours.mid"))
        try Bounce.render(score, bank: bank, clips: clips)
            .write(to: output.appendingPathComponent("After Hours.wav"))
        print("Rehearsal complete • score cost", log.reduce(0) { $0 + $1.cost })
    }
}
