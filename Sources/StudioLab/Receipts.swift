import Foundation
import Music

// This file is linked only into the command-line benchmark executable.
struct ComposerModel: Sendable {
    let rawValue: String
    let name: String
    let effort: String

    init(_ id: String, name: String, effort: String) {
        self.rawValue = id
        self.name = name
        self.effort = effort
    }
    static let production = ComposerModel(Gateway.composerID, name: "Claude Sonnet 5.6", effort: Gateway.effort)
}

struct Composition: Sendable {
    let edit: ScoreEdit
    let seconds: Double
    let cost: Double?
    let promptTokens, cachedTokens, writtenTokens: Int
    let model: ComposerModel
}

extension Gateway {
    static func timedPost(_ body: Data, to endpoint: Endpoint) async throws -> (Data, Double) {
        let start = ContinuousClock.now
        let data = try await post(body, to: endpoint)
        return (data, (ContinuousClock.now - start) / .seconds(1))
    }

    /// Keep a receipt even for a response rejected by the score validator.
    /// No commands in a proposal may be applied without going through ScoreEdit.
    struct Proposal: Sendable {
        let edits: [String]
        let seconds: Double
        let cost: Double?
        let promptTokens, cachedTokens, writtenTokens: Int
        init(
            content: String, seconds: Double, cost: Double?, promptTokens: Int, cachedTokens: Int,
            writtenTokens: Int
        ) throws {
            edits = try Gateway.decodeEdits(content)
            self.seconds = seconds
            self.cost = cost
            self.promptTokens = promptTokens
            self.cachedTokens = cachedTokens
            self.writtenTokens = writtenTokens
        }
        func validated(in score: Session, selected: String?, selection: Set<UUID> = [], model: ComposerModel) throws
            -> Composition
        {
            let edit = try ScoreEdit(edits, in: score, selected: selected, selection: selection)
            return Composition(
                edit: edit, seconds: seconds, cost: cost, promptTokens: promptTokens,
                cachedTokens: cachedTokens, writtenTokens: writtenTokens, model: model)
        }
    }

    static func proposal(from data: Data, seconds: Double) throws -> Proposal {
        let text = try responseText(data)
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let usage = obj["usage"] as? [String: Any] ?? [:]
        let read = usage["cache_read_input_tokens"] as? Int ?? 0
        let created = usage["cache_creation_input_tokens"] as? Int ?? 0
        let total = read + created + (usage["input_tokens"] as? Int ?? 0)
        let metadata = obj["provider_metadata"] as? [String: Any]
        let gateway = metadata?["gateway"] as? [String: Any]
        let cost = gateway?["gatewayCost"] as? Double ?? Double(gateway?["gatewayCost"] as? String ?? "")
        return try Proposal(
            content: text, seconds: seconds, cost: cost, promptTokens: total, cachedTokens: read,
            writtenTokens: usage["output_tokens"] as? Int ?? 0)
    }

    static func propose(
        _ text: String, score: Session, selected: String?, previous: String?,
        selection: Set<UUID> = []
    ) async throws -> Proposal {
        let body = try messageBody(text, score: score, selected: selected, previous: previous, selection: selection)
        let (data, seconds) = try await timedPost(body, to: .messages)
        return try proposal(from: data, seconds: seconds)
    }
}
