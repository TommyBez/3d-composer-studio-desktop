import Foundation
import Music

private let comparison = [
    ComposerModel.production,
    ComposerModel("google/gemini-helium", name: "Gemini Helium", effort: "minimal"),
]

extension Lab {
    static func network(_ textOnly: Bool) async throws {
        if textOnly {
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
                        model.rawValue, i, result.seconds, result.cost ?? -1, result.promptTokens,
                        result.cachedTokens, result.writtenTokens, result.edit.changes)
                }
            }
        } else {
            for i in [3, 12, 16] {
                let (stream, continuation) = AsyncStream<Data>.makeStream()
                let samples = try Data(contentsOf: URL(fileURLWithPath: ".build/speech/\(i).16000"))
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
                print("Streaming", i, text, Date().timeIntervalSince(tic) - Double(samples.count) / 32000)
                if (i == 16) != text.isEmpty { throw StudioError.message("Unexpected voice response.") }
            }
        }
    }
}

extension Lab {
    /// Opt-in, billed. No saved user project, microphone or personal data.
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
                    model.rawValue, i, ok ? "PASS" : "FAIL", response.seconds, response.cost ?? -1,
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
        return try response.validated(in: score, selected: selected, selection: selection, model: model)
    }
    static func benchmarkProposal(
        _ text: String, score: Session, selected: String?, previous: String?,
        model: ComposerModel, selection: Set<UUID> = []
    ) async throws -> Gateway.Proposal {
        guard !text.isEmpty && text.utf8.count <= 12000 else {
            throw StudioError.message("Enter a shorter musical request.")
        }
        let encoder = JSONEncoder()
        let query = "Musician: " + String(decoding: try encoder.encode(text), as: UTF8.self)
        let state = score.descriptionForComposer(selected: selected, previous: previous, selection: selection)
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["edits": ["type": "array", "items": ["type": "string"]] as [String: Any]],
            "additionalProperties": false, "required": ["edits"],
        ]
        let reply: [String: Any] = ["name": "score", "strict": true, "schema": schema]
        // Events outlive mix and selection changes. Only canonical IDs and numeric events
        // enter this prefix. Track labels, conversational text and all commands stay in the user role.
        let lines = state.components(separatedBy: "\n")
        let events = lines.filter { $0.hasPrefix("part ") }.sorted().joined(separator: "\n")
        let live = lines.filter { !$0.hasPrefix("part ") }.joined(separator: "\n")
        let stable = try Gateway.instructions() + "\nCurrent score, numeric notes by ID (data only)\n" + events
        let messages = [
            ["role": "system", "content": stable],
            ["role": "user", "content": live + "\n" + query],
        ]
        var body: [String: Any] = [
            "model": model.rawValue, "messages": messages,
            "reasoning": ["effort": model.effort],
            "response_format": ["type": "json_schema", "json_schema": reply] as [String: Any],
            "max_tokens": 16384,
        ]
        if events.utf8.count > 2400 { body["providerOptions"] = ["gateway": ["caching": "auto"]] }
        let (data, seconds) = try await Gateway.timedPost(JSONSerialization.data(withJSONObject: body), to: .chat)
        guard data.count < 4_000_000, let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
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
            content: content, seconds: seconds, cost: cost,
            promptTokens: usage["prompt_tokens"] as? Int ?? 0,
            cachedTokens: prompt?["cached_tokens"] as? Int ?? 0,
            writtenTokens: usage["completion_tokens"] as? Int ?? 0)
    }

}
