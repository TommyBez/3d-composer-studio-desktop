import Foundation
import LabSupport
import Music

extension Lab {
    struct Step: Billed {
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
    static func compareSessions(live: Bool, native: Bool) async throws {
        try await rehearsal(live: false, comparison: SessionComparison(live: live, native: native))
    }

    /// Only synthetic spoken instructions are streamed here. All vowels stay local.
    static func rehearsal(live: Bool, comparison: SessionComparison? = nil) async throws {
        struct Spoken: Decodable { let prompt: String }
        let dir = URL(fileURLWithPath: ".build/rehearsal")
        var ledger = try Ledger<Step>(
            live: live, trace: dir.appendingPathComponent("trace.json").path,
            recorded: "Benchmarks/results/rehearsal.json")
        let script: [Spoken] = try readJSON("Benchmarks/rehearsal.json")
        let prompts = live ? script.map(\.prompt) : ledger.entries.map(\.prompt)
        guard prompts.count == Turn.all.count else {
            throw StudioError.message("Missing rehearsal prompts or trace.")
        }
        var score = Session(title: "After Hours")
        var focus: String?
        let bank = try SoundBank()
        let clock = AudioDevice(bank: bank)
        let player = await Playback(clock)
        try await player.start(silent: true)
        try clock.update(score)
        var previousFrame = 0
        for (i, (turn, prompt)) in zip(Turn.all, prompts).enumerated() {
            if i >= ledger.entries.count {
                let pcm = try Data(contentsOf: dir.appendingPathComponent("\(i).pcm"))
                let (transcript, tail) = try await spoken(pcm)
                guard !transcript.isEmpty else { throw StudioError.message("Expected speech for step \(i+1).") }
                let candidate = try await Gateway.propose(
                    transcript, score: score, selected: focus, previous: focus)
                let answer = try candidate.validated(in: score, selected: focus)
                try ledger.append(
                    Step(
                        prompt: prompt, transcript: transcript, edits: answer.edit.changes, transcribeTail: tail,
                        compose: answer.usage.seconds, cost: answer.usage.cost ?? -1, cached: answer.usage.cached,
                        tokens: answer.usage.input))
            }
            let step = ledger.entries[i]
            try await comparison?.measure(i, step.transcript, in: score, selected: focus)
            let edit = try ScoreEdit(step.edits, in: score, selected: focus)
            print(
                "Step", i + 1, step.transcript, step.edits.map { String($0.prefix(32)) },
                String(format: "%.2fs, $%.5f", step.compose, step.cost))
            let before = score
            score = edit.session
            focus = edit.subject
            if let sung = turn.sings {
                guard edit.actions.contains(.record(sung.mode)) else {
                    throw StudioError.message("Expected capture of \(sung.mode.rawValue).")
                }
                let dry = Vowels.phrase(in: score, pitches: sung.pitches, steps: sung.steps)
                let take = try Performance(dry, in: score, mode: sung.mode, selected: focus)
                score = take.song
                focus = take.selected
                if sung.mode == .melody {
                    guard let n = score.index(focus), score.tracks[n].notes.map(\.pitch) == sung.pitches else {
                        throw StudioError.message("Lead melody did not match.")
                    }
                }
            }
            guard turn.accepts(score, before) else {
                throw StudioError.message("Check step \(i+1) against the original request.")
            }
            try clock.update(score, clips: score.prepareClips())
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
        _ = try publish(score, bank: bank)
        print("Rehearsal complete • score cost", ledger.spent)
    }
}
