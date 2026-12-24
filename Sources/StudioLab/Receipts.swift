import Foundation
import Music

struct ComposerModel: Sendable {
    let id, name, effort: String

    static let production = ComposerModel(id: Gateway.composerID, name: "Claude Sonnet 5.6", effort: Gateway.effort)
    static let helium = ComposerModel(id: "google/gemini-helium", name: "Gemini Helium", effort: "minimal")
    static let sol = ComposerModel(id: "openai/gpt-6.2-sol", name: "GPT-6.2 Sol", effort: "low")
}

/// Recorded results store these keys beside the answer.
struct Usage: Codable, Sendable {
    let seconds: Double
    let cost: Double?
    let input, cached, output: Int
}

struct Composition: Sendable {
    let edit: ScoreEdit
    let usage: Usage
}

extension Gateway {
    static func timed(_ request: () async throws -> Data) async throws -> (Data, Double) {
        let start = ContinuousClock.now
        let data = try await request()
        return (data, (ContinuousClock.now - start) / .seconds(1))
    }

    /// An answer before validation, so that a rejected one still has its receipt. Apply its edits only
    /// through ScoreEdit.
    struct Proposal: Sendable {
        let edits: [String]
        let usage: Usage
        init(content: String, usage: Usage) throws {
            edits = try Gateway.decodeEdits(content)
            self.usage = usage
        }
        func validated(in score: Session, selected: String?, selection: Set<UUID> = []) throws -> Composition {
            Composition(
                edit: try ScoreEdit(edits, in: score, selected: selected, selection: selection), usage: usage)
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
            content: text,
            usage: Usage(
                seconds: seconds, cost: cost, input: total, cached: read,
                output: usage["output_tokens"] as? Int ?? 0))
    }

    static func propose(
        _ text: String, score: Session, selected: String?, previous: String?,
        selection: Set<UUID> = []
    ) async throws -> Proposal {
        let body = try messageBody(text, score: score, selected: selected, previous: previous, selection: selection)
        let (data, seconds) = try await timed { try await post(body) }
        return try proposal(from: data, seconds: seconds)
    }
}
