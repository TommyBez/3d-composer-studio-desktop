import Foundation
import Music
import Testing

/// What Tests/Fixtures/Saved.orbita holds. The Music sources of the first commit (8fc5a9b) wrote that file:
/// never write it again with newer code. Every mix value of the session and of the lead track differs from
/// its default, so a renamed key cannot go unnoticed.
private func saved() throws -> Session {
    func id(_ n: Int) throws -> UUID { try #require(UUID(uuidString: "00000000-0000-4000-8000-00000000000\(n)")) }
    /// The defaults of the first commit, as literals: a new default must not look like a change of the format.
    func setFirstDefaults(_ track: inout Track) {
        track.samples = true
        track.mute = false
        track.solo = false
        track.level = 0.68
        track.pan = 0.5
        track.tone = 0.5
        track.reverb = 0.17
        track.delay = 0
        track.attack = 0.5
        track.release = 0.5
        track.touch = 0.5
        track.motion = 0.5
        track.rotary = 0
        track.phaser = 0
        track.low = 0
        track.high = 0
        track.width = 1
        track.drive = 0
    }
    var bent = Note(0.5, 62, 1.25, 97)
    bent.id = try id(1)
    bent.expression = [
        Expression(cents: -35, pressure: 80), Expression(cents: 120, pressure: 131),
        Expression(cents: 0, pressure: 100),
    ]
    var plain = Note(2, 69, 0.75, 41)
    plain.id = try id(2)
    var lead = Track(id: "lead", sound: "flute", color: 9, name: "Solo", notes: [bent, plain])
    lead.samples = false
    lead.solo = true
    lead.level = 0.61
    lead.pan = 0.31
    lead.tone = 0.72
    lead.reverb = 0.33
    lead.delay = 0.14
    lead.attack = 0.45
    lead.release = 0.56
    lead.touch = 0.67
    lead.motion = 0.78
    lead.rotary = 0.19
    lead.phaser = 0.21
    lead.low = -4.5
    lead.high = 3.5
    lead.width = 1.4
    lead.drive = 0.07
    var voice = Track(id: "vox", sound: "piano", color: 14, name: "Voice")
    setFirstDefaults(&voice)
    voice.mute = true
    var take = Recording([0, 0.5, -0.25, 0.125], bpm: 96, style: .choir, start: 1.5)
    take.id = try id(3)
    take.trimDB = -3.5
    take.peaks = [0.5, 0.25]
    voice.take = take
    var original = Track(id: "vox2", sound: "piano", color: 15, name: "Untrimmed")
    setFirstDefaults(&original)
    take = Recording([0.75], bpm: 110, style: .original, start: 0)
    take.id = try id(4)
    take.peaks = [0.75]
    original.take = take
    var song = Session(
        title: "Città", bpm: 97.5, meter: Meter(7, 8), chords: ["Dm9", "G13"], tracks: [lead, voice, original])
    song.swing = 0.22
    song.humanize = 0.37
    song.duck = 0.48
    song.master = 0.59
    song.swingGrid = 8
    return song
}

@Test func aProjectOfTheFirstReleaseOpensUnchanged() throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Fixtures/Saved.orbita")
    let (project, imported) = try Project.open(file)
    #expect(!imported)
    #expect(project.recoveryModified == true)
    #expect(try project.session == saved())
}
