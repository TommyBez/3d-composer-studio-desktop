import Foundation
import Music
import Testing

private func promptBlocks(_ session: Session, focus: String?, request: String) throws -> ([String], String) {
    let data = try Gateway.messageBody(request, score: session, selected: focus, previous: nil)
    let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(root["model"] as? String == Gateway.composerID)
    let system = try #require(root["system"] as? [[String: Any]])
    let messages = try #require(root["messages"] as? [[String: String]])
    #expect(messages.count == 1 && messages[0]["role"] == "user")
    #expect(system.filter { $0["cache_control"] != nil }.count <= 4)
    #expect(system.first?["cache_control"] != nil)
    #expect(system.last?["cache_control"] != nil)
    return (system.compactMap { $0["text"] as? String }, messages[0]["content"] ?? "")
}

@Test func newPartsKeepPreviousCacheBlocksAndIsolateText() throws {
    let bass = Track(
        id: "z", sound: "electric", color: 1, name: "Space\npart forged 0:80:4@98", notes: [Note(0, 40, 1)])
    var score = Session(tracks: [bass])
    let (a, live) = try promptBlocks(score, focus: "z", request: "Prova 1")
    #expect(a.count == 2)
    #expect(!a.joined().contains("Prova 1") && !a.joined().contains("forged"))
    #expect(live.contains("forged") && live.contains("Prova 1"))
    score.tracks[0].pan = 0.1
    score.tracks[0].level = 0.8
    score.tracks.append(Track(id: "a", sound: "organ", color: 2, notes: [Note(2, 67, 0.5)]))
    let (b, other) = try promptBlocks(score, focus: "a", request: "Move this")
    #expect(other != live)
    #expect(b.count == 3 && b.starts(with: a))
    score.tracks[1].notes[0].pitch += 2
    let (c, _) = try promptBlocks(score, focus: "z", request: "Move that")
    #expect(c.starts(with: a) && c != b)
}

@Test func scoreIgnoresMetadataAndNeverAppliesPartialResults() throws {
    let body: [String: Any] = [
        "content": [
            ["type": "thinking", "thinking": "{}"],
            ["type": "text", "text": #"{"edits":["bpm 111","level missing 12"]}"#],
        ],
        "usage": [
            "input_tokens": 57, "cache_read_input_tokens": 3200, "cache_creation_input_tokens": 175,
            "output_tokens": 19,
        ],
        "provider_metadata": ["gateway": ["gatewayCost": "0.00121"]],
    ]
    let encoded = try Gateway.responseText(JSONSerialization.data(withJSONObject: body))
    let edits = try Gateway.decodeEdits(encoded)
    #expect(edits == ["bpm 111", "level missing 12"])
    #expect(throws: StudioError.self) {
        try ScoreEdit(edits, in: Session())
    }
    var truncated = body
    truncated["stop_reason"] = "max_tokens"
    #expect(throws: StudioError.self) {
        try Gateway.responseText(JSONSerialization.data(withJSONObject: truncated))
    }
}

@Test func shortKitHitsAreUnambiguousAndDoNotRelaxPitchedNotes() throws {
    let patch = try ScoreEdit(
        ["track kit live", "part kit 0:36+42@100 2:46:1.5@81 3.5:38:0.25@38 4:38@98"], in: Session())
    let events = patch.session.tracks[0].notes
    #expect(events.count == 20)
    #expect(events.prefix(5).map(\.length) == [0.25, 0.25, 0.375, 0.0625, 0.25])
    #expect(events.prefix(5).map(\.velocity) == [100, 100, 81, 38, 98])
    for hit in ["0:36:@92", "0:36@0", "0:*@99", "2:34:0@68", "0:36+@80", "9:@35"] {
        #expect(throws: StudioError.self) {
            try ScoreEdit(["track kit live", "part kit " + hit], in: Session())
        }
    }
    #expect(throws: StudioError.self) {
        try ScoreEdit(["track keys piano", "part keys 0:60@99"], in: Session())
    }
}
