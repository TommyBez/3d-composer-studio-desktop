import Foundation
import LabSupport
import Music

protocol Billed: Codable {
    var cost: Double { get }
}

struct Receipt<Answer: Codable>: Billed {
    let answer: Answer
    let usage: Usage
    var cost: Double { usage.cost ?? 0 }

    init(_ answer: Answer, _ usage: Usage) {
        self.answer = answer
        self.usage = usage
    }
    init(from decoder: any Decoder) throws {
        answer = try Answer(from: decoder)
        usage = try Usage(from: decoder)
    }
    func encode(to encoder: any Encoder) throws {
        try answer.encode(to: encoder)
        try usage.encode(to: encoder)
    }
}

/// The results of a paid run. Every entry is saved before the next request, so an
/// interrupted run resumes without paying twice. A replay reads the recorded file only.
struct Ledger<Entry: Billed> {
    private(set) var entries: [Entry]
    private let url: URL
    private let live: Bool
    private let budget: Double

    init(live: Bool, trace: String, recorded: String, budget: Double = .infinity) throws {
        self.live = live
        self.budget = budget
        url = URL(fileURLWithPath: live ? trace : recorded)
        if live && !FileManager.default.fileExists(atPath: url.path) {
            entries = []
        } else {
            entries = try readJSON(url.path)
        }
    }
    var spent: Double { entries.reduce(0) { $0 + $1.cost } }

    /// Call before each paid request.
    func authorize(_ request: String) throws {
        guard live else { throw StudioError.message("Missing recorded results for \(request).") }
        guard spent < budget else { throw StudioError.message("Reached the spending limit of $\(budget).") }
    }
    mutating func append(_ entry: Entry) throws {
        entries.append(entry)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(entries).write(to: url, options: .atomic)
    }
}
