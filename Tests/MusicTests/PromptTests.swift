import Foundation
import Music
import Testing

// Composer.txt is written by hand. These tests compare it with the parser and the model.

private func prompt() throws -> String { try String(contentsOf: Assets.url("Composer.txt"), encoding: .utf8) }

/// The words of a list such as "vibrato|slide" that follows `label`.
private func list(after label: String, in text: String) throws -> Set<String> {
    let start = try #require(text.range(of: label)).upperBound
    return Set(text[start...].prefix { $0.isLetter || $0 == "|" }.split(separator: "|").map(String.init))
}

private let base: Session = {
    var take = Track(id: "voice", sound: "piano", color: 1)
    take.take = Recording([Float](repeating: 0, count: Session.rate), bpm: 120)
    return Session(
        chords: ["C", "F", "G", "C"],
        tracks: [
            Track(id: "lead", sound: "saw", color: 0, notes: [Note(0, 60, 1, 90), Note(9, 64, 1, 80)]), take,
        ])
}()

@Test func everyExampleInThePromptPlays() throws {
    let examples = try prompt().split(separator: "\n").filter { $0.hasPrefix("[") }
    #expect(!examples.isEmpty)
    for line in examples {
        let edits = try JSONDecoder().decode([String].self, from: Data(line.utf8))
        #expect(try ScoreEdit(edits, in: base).session != base)
    }
}

@Test func everyCommandInThePromptIsAccepted() throws {
    let text = try prompt()
    let examples = [
        "bpm 90", "meter 3/4", "chords Dm7 Dm7 Fmaj7 G/B", "key D", "title New name", "play", "pause", "stop",
        "undo", "redo", "rewind",
        "stopListening", "track lead2 flute", "mute lead", "unmute lead", "solo lead", "unsolo",
        "remove lead", "transpose lead 5", "gesture lead vibrato selected", "gesture lead slide 3 4",
        "gesture lead slide 3 4 E4", "velocity lead 70", "part lead 0:C4:4@80 | 0:*:2@70 2:R:2@70",
        "add lead 2| 0:60:2.5@80", "clear lead 1 2", "record melody", "hum bass", "vocal voice deep",
    ]
    let numbers =
        Session.mix.map { "\($0.name) 40" }
        + Track.mix.map { "\($0.name) lead \($0.unit == .percent ? "40" : "-3.5")" }
    for edit in examples + numbers {
        let command = try #require(edit.split(separator: " ").first)
        #expect(text.contains(try Regex("\\b\(command)\\b")), "\(command) is missing from the prompt")
        #expect(throws: Never.self, "\(edit)") {
            try ScoreEdit([edit], in: base, selected: "lead", selection: [base.tracks[0].notes[0].id])
        }
    }
}

@Test func theRangesAndNamesInThePromptMatchTheModel() throws {
    let text = try prompt()
    let tempo = Session.tempoRange
    #expect(text.contains("bpm N (\(Int(tempo.lowerBound))..\(Int(tempo.upperBound)))"))
    #expect(text.contains("meter N/D (\(Meter.choices.map(\.label).joined(separator: " ")))"))
    #expect(text.contains("one per bar, 1..\(Session.maxBars),"))
    let percent = Track.mix.filter { $0.range == 0...1 }.map(\.name)
    #expect(text.contains(" ID N (one parameter per string, range 0..100,"))
    #expect(try list(after: "Existing track identifiers are given in the score.\n", in: text) == Set(percent))
    #expect(Session.mix.allSatisfy { $0.range == 0...1 && text.contains("\($0.name) N") })
    #expect(Track.mix[\.low].range == -12...12 && Track.mix[\.high].range == -12...12)
    #expect(text.contains("low ID DB and high ID DB set bass and treble EQ (-12..12)"))
    #expect(Track.mix[\.width].range == 0...2 && text.contains("width ID N sets stereo width (0..200,"))
    #expect(try list(after: "gesture ID ", in: text) == Set(ExpressionCurve.Shape.allCases.map(\.rawValue)))
    #expect(try list(after: "vocal ID ", in: text) == Set(VocalStyle.allCases.map(\.rawValue)))
    for mode in CaptureMode.allCases where mode != .command {
        #expect(text.contains("record \(mode.rawValue)"))
        #expect(text.contains("hum \(mode.rawValue)") == (mode != .vocal))
    }
    let kit = try #require(Catalog.byID["live"])
    let keys = try #require(text.range(of: "Drum kit keys: ")).upperBound
    #expect(text[keys...].matches(of: /\d+/).compactMap { Int($0.output) } == kit.percussionKeys.sorted())
}
