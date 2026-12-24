import Foundation
import Music

extension Lab {
    struct QualityRecord: Codable {
        let id, model: String
        let edits: [String]
        let seconds, cost: Double
        let input, cached, output: Int
        let passed: Bool
    }

    /// The same 14 musical requests as compose.mjs, now using the complete
    /// production client with actual session metadata and note serialization.
    static func quality(live: Bool) async throws {
        let url = URL(fileURLWithPath: live ? ".build/quality.json" : "Benchmarks/results/quality.json")
        let requests = URL(fileURLWithPath: "Benchmarks/requests.json")
        let examples = try JSONDecoder().decode([String: [[String]]].self, from: Data(contentsOf: requests))
        let all = (examples["requests"] ?? []) + (examples["advanced"] ?? [])
        guard all.count == 14 else { throw StudioError.message("Expected fourteen comparison cases.") }
        var entries = [QualityRecord]()
        if !live || FileManager.default.fileExists(atPath: url.path) {
            entries = try JSONDecoder().decode([QualityRecord].self, from: Data(contentsOf: url))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys, .prettyPrinted]
        for request in all {
            let id = request[0]
            let initial = try fixture(id)
            let selected = initial.index("b") == nil ? nil : "b"
            let previous = selected == nil ? nil : id == "exact" ? "c" : "a"
            func passes(_ changes: [String]) -> Bool {
                guard let edit = try? ScoreEdit(changes, in: initial, selected: selected) else { return false }
                return conforms(id, initial: initial, result: edit)
            }
            if let entry = entries.first(where: { $0.id == id }) {
                guard passes(entry.edits) == entry.passed else { throw StudioError.message("Regression in \(id).") }
                continue
            }
            guard live else { throw StudioError.message("Missing results for \(id).") }
            guard entries.reduce(0, { $0 + $1.cost }) < 0.24 else {
                throw StudioError.message("Spent the validation budget.")
            }
            let response = try await Gateway.propose(
                request[2], score: initial, selected: selected, previous: previous)
            guard let cost = response.cost else { throw StudioError.message("No Gateway receipt.") }
            let entry = QualityRecord(
                id: id, model: ComposerModel.production.rawValue, edits: response.edits,
                seconds: response.seconds, cost: cost, input: response.promptTokens, cached: response.cachedTokens,
                output: response.writtenTokens, passed: passes(response.edits))
            entries.append(entry)
            try encoder.encode(entries).write(to: url, options: .atomic)
            print(id, entry.passed, entry.seconds, cost)
        }
        print(
            "Production checks", entries.filter(\.passed).count, "of", entries.count, "$",
            entries.reduce(0, { $0 + $1.cost }))
    }
}
