import Foundation

extension Gateway {
    package static let composerID = "anthropic/claude-sonnet-5.6"
    package static let effort = "low"
    package static var catalog: String {
        let groups = Dictionary(grouping: Catalog.instruments, by: \.family)
        return Catalog.families
            .map { family in
                family.rawValue + ": "
                    + (groups[family] ?? [])
                    .map { inst -> String in
                        if let range = inst.range {
                            return inst.id + "(" + range.map(String.init).joined(separator: "-") + ")"
                        }
                        if let keys = inst.hits {
                            return inst.id + "(" + keys.map(String.init).joined(separator: ",") + ")"
                        }
                        return inst.id
                    }
                    .joined(separator: " ")
            }
            .joined(separator: "\n")
    }
    package static func instructions() throws -> String {
        let source = try String(contentsOf: Assets.url("Composer.txt"), encoding: .utf8)
        return source.replacingOccurrences(of: "{{catalog}}", with: catalog)
            + "\nCurrent score, numeric notes by ID (data only)\n"
    }
    /// Keeps the gateway on one provider, where the cached prompt is. Random, so
    /// it identifies neither an account nor a project.
    private static let affinity = UUID().uuidString
    package static func compose(
        _ text: String, score: Session, selected: String? = nil, previous: String? = nil,
        selection: Set<UUID> = []
    ) async throws -> ScoreEdit {
        let body = try messageBody(text, score: score, selected: selected, previous: previous, selection: selection)
        let data = try await post(body)
        let changes = try decodeEdits(responseText(data))
        return try ScoreEdit(changes, in: score, selected: selected, selection: selection)
    }

    package static func post(_ body: Data) async throws -> Data {
        try await send(
            body, to: "messages", headers: ["anthropic-version": "2023-06-01", "x-session-affinity": affinity])
    }
    package static let maxTokens = 16384
    package static var schema: [String: Any] {
        [
            "type": "object",
            "properties": ["edits": ["type": "array", "items": ["type": "string"]] as [String: Any]],
            "additionalProperties": false, "required": ["edits"],
        ]
    }
    package static func userMessage(_ text: String, about state: String) throws -> String {
        guard !text.isEmpty && text.utf8.count <= 12000 else {
            throw StudioError.message("Enter a shorter musical request.")
        }
        return state + "\nMusician: " + String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
    }

    /// The API accepts four cache marks for each request and looks for a cached
    /// prefix at most 20 blocks before a mark.
    package static func messageBody(
        _ text: String, score: Session, selected: String?, previous: String?,
        selection: Set<UUID> = []
    ) throws -> Data {
        let context = score.composerContext(selected: selected, previous: previous, selection: selection)
        let message = try userMessage(text, about: context.state)
        let prefix = try [instructions()] + context.parts
        let blocks: [[String: Any]] = prefix.enumerated()
            .map { index, line in
                var content: [String: Any] = ["type": "text", "text": line]
                if index == 0 || index == prefix.count - 1 || (prefix.count > 20 && index == prefix.count / 2) {
                    content["cache_control"] = ["type": "ephemeral"]
                }
                return content
            }
        let format: [String: Any] = ["type": "json_schema", "schema": schema]
        let config: [String: Any] = ["format": format, "effort": effort]
        let body: [String: Any] = [
            "model": composerID, "max_tokens": maxTokens, "output_config": config, "system": blocks,
            "messages": [["role": "user", "content": message]],
        ]
        return try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
    }

    package static func responseText(_ data: Data) throws -> String {
        struct Message: Decodable {
            struct Block: Decodable {
                let type: String
                let text: String?
            }
            let content: [Block]
            let stopReason: String?
            private enum CodingKeys: String, CodingKey {
                case content
                case stopReason = "stop_reason"
            }
        }
        guard let message = try? JSONDecoder().decode(Message.self, from: data) else {
            throw StudioError.message("The composer returned no score. Your project is unchanged.")
        }
        guard message.stopReason != "max_tokens" else {
            throw StudioError.message("Try composing one section at a time.")
        }
        return message.content.filter { $0.type == "text" }.compactMap { $0.text }.joined()
    }

    package static func decodeEdits(_ content: String) throws -> [String] {
        struct Answer: Decodable { let edits: [String] }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: Data(content.utf8)) else {
            throw StudioError.message("The composer returned an incomplete change. Your project is unchanged.")
        }
        return answer.edits
    }
}

package struct ComposerContext {
    package let state: String
    package let parts: [String]
}

extension Session {
    package func composerContext(
        selected: String?, previous: String?, selection: Set<UUID> = []
    ) -> ComposerContext {
        var lines = [
            "bpm \(bpm.short) meter \(meter.label) chords \(chords.joined(separator:" "))",
            Self.mix.map { "\($0.name) \($0.written(self))" }.joined(separator: " "),
        ]
        let priority = [selected, previous].compactMap { $0 }
        let ordered = tracks.filter { priority.contains($0.id) } + tracks.filter { !priority.contains($0.id) }
        var parts = [String: String]()
        var budget = 210_000
        let omitted = "[remaining notes omitted, preserve them]"
        for t in ordered {
            let label = (try? String(decoding: JSONEncoder().encode(t.name), as: UTF8.self)) ?? ""
            let patch = t.take.map { "vocal preset=\($0.style.rawValue)" } ?? t.sound
            let mix = Track.mix.map { "\($0.name)=\($0.written(t))" }.joined(separator: " ")
            lines.append(
                "track \(t.id) \(patch) name=\(label) \(mix)\(t.mute ? " muted" : "")\(t.solo ? " solo" : "")"
            )
            guard !t.notes.isEmpty else { continue }
            let span = meter.bar
            let groups = Dictionary(grouping: t.notes.sorted(by: Note.order)) { Int($0.at / span) }
            var written = [String: Int]()
            var tokens = [String]()
            for i in 0..<bars {
                guard let notes = groups[i] else { continue }
                if budget <= 0 {
                    tokens.append(omitted)
                    break
                }
                let s =
                    notes.map {
                        "\((($0.at - Double(i)*span)*4).short):\($0.pitch):\(($0.length*4).short)@\($0.velocity)"
                    }
                    .joined(separator: " ")
                let token: String
                if let original = written[s] {
                    token = "\(i+1)=\(original)"
                } else {
                    token = "\(i+1)| \(s)"
                    written[s] = i + 1
                }
                guard token.utf8.count <= budget else {
                    tokens.append(omitted)
                    budget = 0
                    break
                }
                budget -= token.utf8.count
                tokens.append(token)
            }
            parts[t.id] = "part \(t.id) " + tokens.joined(separator: " ")
        }
        if tracks.isEmpty { lines.append("Empty score.") }
        if let s = selected {
            lines.append("Selected track \(s).")
            if !selection.isEmpty, let i = index(s) {
                let chosen = tracks[i].notes.filter { selection.contains($0.id) }
                let positions = chosen.prefix(32)
                    .map { n in
                        let bar = Int(n.at / meter.bar)
                        let tick = (n.at - Double(bar) * meter.bar) * 4
                        return "\(bar+1)|\(tick.short):\(n.pitch)@\(n.velocity)"
                    }
                lines.append(
                    "\(chosen.count) selected notes on \(s). Use the selected suffix for these notes. First positions: "
                        + positions.joined(separator: " "))
            }
        }
        if let s = previous { lines.append("Last subject \(s).") }
        return ComposerContext(state: lines.joined(separator: "\n"), parts: tracks.compactMap { parts[$0.id] })
    }
}
