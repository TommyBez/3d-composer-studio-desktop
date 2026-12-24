import Foundation
import Music

/// Compare models from the *same* snapshot at each turn. The next turn
/// always starts with the reference edits and the same three sung takes.
actor SessionComparison {
    private struct Result: Codable {
        let turn: Int
        let model, effort: String
        let seconds, cost: Double
        let input, cached, output: Int
        let changes: [String]
        let failure: String?
    }
    private let live, native: Bool
    private let url: URL
    private var results: [Result]
    private let models = [
        ComposerModel("anthropic/claude-sonnet-5.6", name: "Claude Sonnet 5.6", effort: "low"),
        ComposerModel("google/gemini-helium", name: "Gemini Helium", effort: "minimal"),
        ComposerModel("openai/gpt-6.2-sol", name: "GPT-6.2 Sol", effort: "low"),
    ]

    init(live: Bool, native: Bool) throws {
        self.live = live
        self.native = native
        let name = native ? "session-messages.json" : "session-cost.json"
        let target = URL(fileURLWithPath: (live ? ".build/" : "Benchmarks/results/") + name)
        url = target
        if live && !FileManager.default.fileExists(atPath: target.path) {
            results = []
        } else {
            results = try JSONDecoder().decode([Result].self, from: Data(contentsOf: target))
        }
    }

    func measure(_ step: Int, _ instruction: String, in base: Session, selected: String?) async throws {
        let models = native ? [ComposerModel.production] : self.models
        for j in models.indices {
            let model = models[(step + j) % models.count]
            if let old = results.first(where: { $0.model == model.rawValue && $0.turn == step + 1 }) {
                let current = Self.failure(step, old.changes, base, selected)
                guard current == old.failure else {
                    throw StudioError.message("Score validation changed at turn \(step+1) for \(model.name).")
                }
                continue
            }
            guard live else { throw StudioError.message("Missing comparison data.") }
            guard results.reduce(0, { $0 + $1.cost }) < (native ? 0.28 : 0.9) else {
                throw StudioError.message("Reached the experimental spending threshold.")
            }
            let answer: Gateway.Proposal
            if native {
                answer = try await Gateway.propose(instruction, score: base, selected: selected, previous: selected)
            } else {
                answer = try await Lab.benchmarkProposal(
                    instruction, score: base, selected: selected, previous: selected, model: model)
            }
            guard let cost = answer.cost, cost >= 0 else { throw StudioError.message("Missing usage information.") }
            let failure = Self.failure(step, answer.edits, base, selected)
            results.append(
                Result(
                    turn: step + 1, model: model.rawValue, effort: model.effort, seconds: answer.seconds,
                    cost: cost,
                    input: answer.promptTokens, cached: answer.cachedTokens, output: answer.writtenTokens,
                    changes: answer.edits, failure: failure))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys, .prettyPrinted]
            try encoder.encode(results).write(to: url, options: .atomic)
            print("Test", step + 1, model.name, answer.seconds, cost, failure ?? "OK")
        }
        if step == 10 {
            for model in models {
                let data = results.filter { $0.model == model.rawValue }
                print(
                    model.name, data.filter { $0.failure == nil }.count, "of", data.count, "$",
                    data.reduce(0, { $0 + $1.cost }), "s", data.reduce(0, { $0 + $1.seconds }))
            }
        }
    }

    /// Check only mechanical requirements. A pass cannot measure musical taste.
    static func failure(_ i: Int, _ changes: [String], _ old: Session, _ focus: String?) -> String? {
        guard let edit = try? ScoreEdit(changes, in: old, selected: focus) else { return "invalid transaction" }
        let new = edit.session
        let modes: [Int: CaptureMode] = [4: .rhythm, 7: .melody, 9: .vocal]
        guard edit.actions == (modes[i].map { [Action.record($0)] } ?? []) else { return "capture or transport" }
        let extra = [0, 2, 4, 5, 6, 8].contains(i)
        let edited = [1, 3, 10].contains(i) ? focus : nil
        guard new.tracks.count == old.tracks.count + (extra ? 1 : 0),
            zip(new.tracks, old.tracks).allSatisfy({ $0.id == $1.id && ($0.id == edited || $0 == $1) }),
            new.bpm == 122, new.chords == ["Dm7", "Dm7", "Fmaj7", "G"], new.meter == old.meter,
            new.master == old.master, new.duck == old.duck, new.swing == old.swing, new.humanize == old.humanize
        else { return "harmony, tempo, or unrelated track" }
        guard let track = new.tracks.last else { return "no tracks" }
        let notes = track.notes
        let sync = notes.filter { abs($0.at.rounded() - $0.at) > 0.12 }
        let bars = (0..<4).map { b in notes.filter { Int($0.at / 4) == b } }
        switch i {
        case 0:
            let chordTones: [Set<Int>] = [[2, 5, 9, 0], [2, 5, 9, 0], [5, 9, 0, 4], [7, 11, 2]]
            guard track.instrument.family == "Synths", sync.count >= 4,
                zip(bars, chordTones)
                    .allSatisfy({ events, chord in
                        chord.isSubset(of: events.map { $0.pitch % 12 })
                            && Dictionary(grouping: events, by: \.at).values.contains { $0.count >= 3 }
                    })
            else { return "synth voicing or syncopation" }
        case 1:
            guard ["organ", "gospel"].contains(track.sound), track.rotary > 0, track.phaser > 0,
                track.notes == old.tracks.first?.notes
            else { return "organ, effects, or note preservation" }
        case 2:
            guard ["electric", "pick", "slap", "fretless"].contains(track.sound), sync.count >= 4,
                zip(bars, [2, 2, 5, 7]).allSatisfy({ events, root in events.contains { $0.pitch % 12 == root } })
            else { return "electric bass, chord roots, or syncopation" }
        case 3:
            guard track.sound == old.tracks.last?.sound,
                notes.contains(where: { $0.velocity <= 50 && $0.length <= 0.51 }),
                notes.contains(where: { $0.expression?.contains(where: { abs($0.cents) >= 40 }) == true })
            else { return "bass slide or ghost notes" }
        case 4:
            guard track.sound == "house", notes.isEmpty, edit.subject == track.id else {
                return "house piano arming"
            }
        case 5:
            guard notes.count >= 8, Set(notes.map(\.pitch)).count >= 4,
                Set(notes.map(\.at)).count >= 8, notes.filter({ $0.pitch >= 67 }).count >= notes.count / 2
            else { return "upper-register arpeggio" }
        case 6:
            let strong = notes.filter { abs($0.at.rounded() - $0.at) > 0.38 }.map(\.velocity)
            let weak = notes.filter { abs($0.at.rounded() - $0.at) < 0.12 }.map(\.velocity)
            guard track.sound == "tamb", strong.count >= 4,
                weak.isEmpty || strong.reduce(0, +) * weak.count > weak.reduce(0, +) * strong.count
            else { return "offbeat tambourine accents" }
        case 8:
            let ending = notes.filter { $0.at >= 14 }
                .map { Int($0.at.truncatingRemainder(dividingBy: 4) * 16) * 128 + $0.pitch }
            let prior = notes.filter { $0.at >= 10 && $0.at < 12 }
                .map { Int($0.at.truncatingRemainder(dividingBy: 4) * 16) * 128 + $0.pitch }
            guard ["live", "rock", "jazz"].contains(track.sound),
                notes.filter({ $0.pitch == 36 && abs($0.at - $0.at.rounded()) < 0.08 }).count >= 12,
                notes.contains(where: { $0.pitch == 38 || $0.pitch == 39 }),
                notes.contains(where: { $0.pitch == 42 || $0.pitch == 46 }),
                !ending.isEmpty, ending != prior
            else { return "acoustic disco pulse or turnaround" }
        case 10:
            guard track.take?.style == .bright, track.reverb > 0, track.reverb <= 0.45,
                changes.contains(where: { $0.hasPrefix("reverb ") })
            else { return "vocal timbre or reverb" }
        default: break
        }
        return nil
    }
}
