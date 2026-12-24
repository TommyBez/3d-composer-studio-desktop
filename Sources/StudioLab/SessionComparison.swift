import Music

actor SessionComparison {
    private struct Answer: Codable {
        let turn: Int
        let model, effort: String
        let changes: [String]
        let failure: String?
    }
    private let native: Bool
    private let models: [ComposerModel]
    private var ledger: Ledger<Receipt<Answer>>

    init(live: Bool, native: Bool) throws {
        self.native = native
        models = native ? [.production] : [.production, .helium, .sol]
        let name = native ? "session-messages.json" : "session-cost.json"
        ledger = try Ledger(
            live: live, trace: ".build/" + name, recorded: "Benchmarks/results/" + name, budget: native ? 0.28 : 0.9
        )
    }

    func measure(_ step: Int, _ instruction: String, in base: Session, selected: String?) async throws {
        let turn = Turn.all[step]
        for j in models.indices {
            let model = models[(step + j) % models.count]
            if let old = ledger.entries.map(\.answer)
                .first(where: { $0.model == model.id && $0.turn == step + 1 })
            {
                guard turn.failure(old.changes, base, selected) == old.failure else {
                    throw StudioError.message("Score validation changed at turn \(step+1) for \(model.name).")
                }
                continue
            }
            try ledger.authorize("turn \(step + 1) with \(model.name)")
            let answer: Gateway.Proposal
            if native {
                answer = try await Gateway.propose(instruction, score: base, selected: selected, previous: selected)
            } else {
                answer = try await Lab.benchmarkProposal(
                    instruction, score: base, selected: selected, previous: selected, model: model)
            }
            guard let cost = answer.usage.cost, cost >= 0 else {
                throw StudioError.message("Missing usage information.")
            }
            let failure = turn.failure(answer.edits, base, selected)
            try ledger.append(
                Receipt(
                    Answer(
                        turn: step + 1, model: model.id, effort: model.effort, changes: answer.edits,
                        failure: failure), answer.usage))
            print("Test", step + 1, model.name, answer.usage.seconds, cost, failure ?? "OK")
        }
        guard step == Turn.all.indices.last else { return }
        for model in models {
            let data = ledger.entries.filter { $0.answer.model == model.id }
            print(
                model.name, data.filter { $0.answer.failure == nil }.count, "of", data.count, "$",
                data.reduce(0, { $0 + $1.cost }), "s", data.reduce(0, { $0 + $1.usage.seconds }))
        }
    }
}
