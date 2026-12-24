import Music

extension Lab {
    private struct Answer: Codable {
        let id, model: String
        let edits: [String]
        let passed: Bool
    }

    static func quality(live: Bool) async throws {
        let requests = try BenchmarkCase.requests()
        var ledger = try Ledger<Receipt<Answer>>(
            live: live, trace: ".build/quality.json", recorded: "Benchmarks/results/quality.json", budget: 0.24)
        for test in BenchmarkCase.all {
            let initial = try test.setup.session()
            let selected = test.setup.selected
            func passes(_ changes: [String]) -> Bool {
                guard let edit = try? ScoreEdit(changes, in: initial, selected: selected) else { return false }
                return test.passes(initial, edit)
            }
            if let entry = ledger.entries.first(where: { $0.answer.id == test.id })?.answer {
                guard passes(entry.edits) == entry.passed else {
                    throw StudioError.message("Regression in \(test.id).")
                }
                continue
            }
            try ledger.authorize(test.id)
            let response = try await Gateway.propose(
                requests[test.id]!, score: initial, selected: selected, previous: test.setup.previous)
            guard let cost = response.usage.cost else { throw StudioError.message("No Gateway receipt.") }
            let answer = Answer(
                id: test.id, model: ComposerModel.production.id, edits: response.edits,
                passed: passes(response.edits))
            try ledger.append(Receipt(answer, response.usage))
            print(test.id, answer.passed, response.usage.seconds, cost)
        }
        print(
            "Production checks", ledger.entries.filter(\.answer.passed).count, "of", ledger.entries.count, "$",
            ledger.spent)
    }
}
