import Foundation
import LabSupport
import Music

private let comparison = [ComposerModel.production, .helium]

extension Lab {
    static func cloud() async throws {
        for model in comparison {
            var score = Sessions.opening
            let prompts = [
                "Porta il tempo a 122 e abbassa di dieci punti il livello del basso.",
                "Mute just the flute. Keep the notes.",
                "Sostituisci il pianoforte elettrico con un organo e aggiungi un Leslie.",
            ]
            for (i, p) in prompts.enumerated() {
                let result = try await benchmarkCompose(p, score: score, selected: "keys", model: model)
                let next = result.edit.session
                let success: Bool
                switch i {
                case 0: success = next.bpm == 122 && abs(next.tracks[1].level - 0.6) < 0.0001
                case 1: success = next.tracks[6].mute && next.tracks.filter(\.mute).count == 1
                default: success = next.tracks[0].sound == "organ" && next.tracks[0].rotary > 0
                }
                guard success, score.tracks.map(\.notes) == next.tracks.map(\.notes) else {
                    throw StudioError.message("The edit changed the wrong feature.")
                }
                score = next
                print(
                    model.id, i, result.usage.seconds, result.usage.cost ?? -1, result.usage.input,
                    result.usage.cached, result.usage.output, result.edit.changes)
            }
        }
    }

    /// Clean speech, speech over music, and music alone.
    static func stream() async throws {
        struct Phrase: Decodable { let phrase: String }
        let phrases: [Phrase] = try readJSON("Benchmarks/speech.json")
        for i in [3, 12, 16] {
            let (text, tail) = try await spoken(Data(contentsOf: URL(fileURLWithPath: ".build/speech/\(i).16000")))
            print("Streaming", i, text, tail)
            guard phrases[i].phrase.isEmpty == text.isEmpty else {
                throw StudioError.message("Unexpected voice response.")
            }
        }
    }
}

extension Lab {
    static func testGestures() async throws {
        let flute = Track(
            id: "lead", sound: "flute", color: 3, notes: [Note(0, 67, 0.8), Note(1, 69, 2), Note(5, 72, 1)])
        let bass = Track(
            id: "low", sound: "electric", color: 4, notes: [Note(0, 38, 1), Note(4, 38, 1), Note(5, 41, 0.75)])
        let base = Session(chords: ["Dm7", "Dm7"], tracks: [flute, bass])
        let target = flute.notes[1]
        for model in comparison {
            var score = base
            let prompts = [
                "Aggiungi il vibrato e porta la velocity a 92 soltanto sulla nota selezionata del flauto. Lascia tutto il resto invariato.",
                "Add a slide into the bass note on beat two of bar two, and keep every other note exactly as played.",
            ]
            for (i, prompt) in prompts.enumerated() {
                let response = try await benchmarkCompose(
                    prompt, score: score, selected: i == 0 ? flute.id : bass.id, model: model,
                    selection: i == 0 ? [target.id] : [])
                let reference = try ScoreEdit(
                    i == 0
                        ? ["gesture lead vibrato selected", "velocity lead 92 selected"]
                        : ["gesture low slide 2 4"],
                    in: score, selected: flute.id, selection: [target.id])
                let ok = response.edit.session == reference.session
                print(
                    model.id, i, ok ? "PASS" : "FAIL", response.usage.seconds, response.usage.cost ?? -1,
                    response.edit.changes)
                guard ok else { throw StudioError.message("The response did not preserve the requested scope.") }
                score = response.edit.session
            }
        }
    }
}

/// Reproduce the original Chat Completions comparison. The app always
/// uses its own Messages client, independently of this lab target.
extension Lab {
    static func benchmarkCompose(
        _ text: String, score: Session, selected: String?, model: ComposerModel, selection: Set<UUID> = []
    ) async throws -> Composition {
        let response = try await benchmarkProposal(
            text, score: score, selected: selected, previous: nil, model: model, selection: selection)
        return try response.validated(in: score, selected: selected, selection: selection)
    }
    static func benchmarkProposal(
        _ text: String, score: Session, selected: String?, previous: String?,
        model: ComposerModel, selection: Set<UUID> = []
    ) async throws -> Gateway.Proposal {
        let body = try chatBody(
            text, score: score, selected: selected, previous: previous, model: model, selection: selection)
        let (data, seconds) = try await Gateway.timed { try await Gateway.send(body, to: "chat/completions") }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choice = (obj["choices"] as? [[String: Any]])?.first,
            let message = choice["message"] as? [String: Any], let content = message["content"] as? String
        else {
            throw StudioError.message("The composer returned no score. Your project is unchanged.")
        }
        guard choice["finish_reason"] as? String != "length" else {
            throw StudioError.message(
                "This piece exceeded the response limit. Try composing one section at a time.")
        }
        let usage = obj["usage"] as? [String: Any] ?? [:]
        let prompt = usage["prompt_tokens_details"] as? [String: Any]
        let cost = usage["cost"] as? Double ?? Double(usage["cost"] as? String ?? "")
        return try Gateway.Proposal(
            content: content,
            usage: Usage(
                seconds: seconds, cost: cost, input: usage["prompt_tokens"] as? Int ?? 0,
                cached: prompt?["cached_tokens"] as? Int ?? 0, output: usage["completion_tokens"] as? Int ?? 0))
    }

    /// Restate the app's own Messages request for Chat Completions, so every model reads the same context.
    static func chatBody(
        _ text: String, score: Session, selected: String?, previous: String?,
        model: ComposerModel, selection: Set<UUID> = []
    ) throws -> Data {
        let context = score.composerContext(selected: selected, previous: previous, selection: selection)
        // Events outlive mix and selection changes. Only canonical IDs and numeric events
        // enter this prefix, sorted by ID. Everything else stays in the user role.
        let events = context.parts.sorted().joined(separator: "\n")
        var body: [String: Any] = [
            "model": model.id,
            "messages": [
                ["role": "system", "content": try Gateway.instructions() + events],
                ["role": "user", "content": try Gateway.userMessage(text, about: context.state)],
            ],
            "reasoning": ["effort": model.effort],
            "response_format": [
                "type": "json_schema", "json_schema": ["name": "score", "strict": true, "schema": Gateway.schema],
            ] as [String: Any],
            "max_tokens": Gateway.maxTokens,
        ]
        if events.utf8.count > 2400 { body["providerOptions"] = ["gateway": ["caching": "auto"]] }
        return try JSONSerialization.data(withJSONObject: body)
    }

    /// Print what the app would send for each comparison case. compose.mjs puts its own models in.
    static func printRequests() throws {
        let wording = try BenchmarkCase.requests()
        var requests = [String: Any]()
        for test in BenchmarkCase.all {
            requests[test.id] = try JSONSerialization.jsonObject(
                with: chatBody(
                    wording[test.id]!, score: test.setup.session(), selected: test.setup.selected,
                    previous: test.setup.previous, model: .production))
        }
        let data = try JSONSerialization.data(
            withJSONObject: ["catalog": Gateway.catalog, "requests": requests], options: .sortedKeys)
        print(String(decoding: data, as: UTF8.self))
    }
}
