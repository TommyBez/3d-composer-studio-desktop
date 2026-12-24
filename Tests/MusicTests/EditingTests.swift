import Music
import Testing

@Test func cachedAndFreshEventsRenderIdentically() throws {
    let bank = try SoundBank(loadSamples: false)
    let session = Sessions.opening
    func compare(_ next: Session) throws {
        let baseline = AudioDevice(bank: bank)
        let cached = AudioDevice(bank: bank)
        try baseline.update(next)
        try cached.update(session)
        try cached.update(next)
        var a = [Float](repeating: 0, count: 32768)
        var b = a
        var c = a
        var d = a
        cached.playing = true
        baseline.playing = true
        cached.render(&a, &b, count: a.count)
        baseline.render(&c, &d, count: c.count)
        #expect(a == c)
        #expect(b == d)
        #expect(a.contains { abs($0) > 0.01 })
    }
    var next = session
    next.tracks[0].level = 0.28
    next.tracks[3].solo = true
    next.tracks[3].pan = 0.15
    try compare(next)
    next.tracks[3].notes[0].pitch += 2
    try compare(next)
    next.swing = 0.9
    next.humanize = 0.59
    try compare(next)
    next.tracks.swapAt(0, 3)
    next.bpm = 135
    try compare(next)
}

@Test func cachedValidationStillRejectsInvalidDeltas() throws {
    let baseline = try Sessions.opening.validated()
    var next = baseline
    next.tracks[1].level = Double.nan
    #expect(throws: StudioError.self) { try next.validated(against: baseline) }
    next = baseline
    next.tracks[0].notes.append(next.tracks[0].notes[0])
    #expect(throws: StudioError.self) { try next.validated(against: baseline) }
    next = baseline
    next.chords = ["C"]
    #expect(throws: StudioError.self) { try next.validated(against: baseline) }
}
