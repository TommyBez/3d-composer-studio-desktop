import Music
import Testing

@Test func pencilPreservesTheOtherLaneAcrossFastReverseStrokes() {
    var note = Note(0, 65, 1, 86)
    note.expression = [
        Expression(cents: 14, pressure: 90), Expression(cents: -8, pressure: 125),
        Expression(cents: 43, pressure: 110),
    ]
    var curve = ExpressionCurve(note)
    let original = curve.points
    curve.draw(.pitch, from: (1, -300), to: (0, 300))
    #expect(curve.points.first?.cents == 200)
    #expect(curve.points.last?.cents == -200)
    #expect(curve.points.map(\.pressure) == original.map(\.pressure))
    #expect(curve.points[curve.points.count / 2].pressure == 125)
    #expect(curve.points.count <= 64)
    curve.apply(.flat, to: .pitch, duration: 1)
    #expect(curve.value != nil)
    curve.apply(.flat, to: .pressure, duration: 1)
    #expect(curve.value == nil)
    curve.apply(.vibrato, to: .pitch, duration: 1)
    #expect(curve.points.contains { $0.cents > 12 } && curve.points.contains { $0.cents < -12 })
    let keep = curve.points.map(\.cents)
    curve.apply(.swell, to: .pressure, duration: 1)
    #expect(curve.points.map(\.cents) == keep)
    #expect(curve.points.contains { $0.pressure > 110 })
}

@Test func theComposerCanShapeJustTheHighlightedPassage() throws {
    let a = Note(0, 55, 1, 97)
    let b = Note(0, 60, 1, 71)
    let c = Note(5, 64, 1, 68)
    let part = Track(id: "solo", sound: "flute", color: 3, notes: [a, b, c])
    let base = Session(tracks: [part])
    let change = try ScoreEdit(
        ["gesture solo vibrato selected", "velocity solo 91 selected", "gesture solo slide 2 4 64"], in: base,
        selected: "solo", selection: [b.id])
    let result = change.session.tracks[0].notes
    #expect(result[0] == a && result[1].id == b.id && result[2].id == c.id)
    #expect(result[1].velocity == 91 && result[1].expression?.contains(where: { $0.cents > 12 }) == true)
    #expect(result[2].expression?.first?.cents == -112)
    #expect(throws: StudioError.self) { try ScoreEdit(["transpose solo 2 selected"], in: base, selected: "solo") }
    #expect(throws: StudioError.self) { try ScoreEdit(["velocity solo 72 4 0"], in: base) }
    #expect(base.descriptionForComposer(selected: "solo", previous: nil, selection: [c.id]).contains("2|4:64@68"))
    #expect(try Project.decode(Project(change.session).data()) == change.session)
}
