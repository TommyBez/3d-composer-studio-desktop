import Foundation
import Testing

@testable import Music

@Test func everyStartingPointIsEditableAndPortable() throws {
    #expect(Sessions.miniatures.map(\.title) == ["Soglia sospesa", "Seven Small Steps", "Sunday Letters"])
    #expect(Starter.all.count == 82)
    let projects = Example.all
    #expect(projects.count == 86)
    #expect(Set(projects.map(\.id)).count == projects.count)
    for project in projects {
        var song = try project.song.validated()
        try #require(!song.tracks.isEmpty, Comment(rawValue: project.name))
        #expect(song.tracks.contains { !$0.notes.isEmpty })
        song.tracks[0].level = 0.123
        let serialized = try Project(song).data()
        #expect(try Project.decode(serialized) == song)
        let midi = try MIDI.decode(MIDI.encode(song))
        #expect(midi.meter == song.meter)
        #expect(midi.chords == song.chords, Comment(rawValue: project.name))
        #expect(midi.tracks.map(\.sound) == song.tracks.map(\.sound), Comment(rawValue: project.name))
        #expect(midi.tracks.map(\.notes.count) == song.tracks.map(\.notes.count), Comment(rawValue: project.name))
    }
}
@Test func everySamplerSwitchHasARealBank() throws {
    struct Region: Decodable {
        let length, offset, loop: Int
    }
    struct Bank: Decodable {
        let sound: String
        let regions: [Region]
    }
    let entries = try JSONDecoder().decode([Bank].self, from: Data(contentsOf: Assets.url("Studio/Bank.json")))
    #expect(Set(Catalog.instruments.map(\.index)) == Set(0..<142))
    // The bright house variation uses the same grand piano samples.
    #expect(Set(entries.map(\.sound)).union(["house"]) == Catalog.acoustic)
    #expect(entries.map(\.regions.count).reduce(0, +) == 557)
    for bank in entries {
        let bytes = try Data(contentsOf: Assets.url("Studio/\(bank.sound).flac"), options: .mappedIfSafe)
        #expect(bytes.prefix(4) == Data("fLaC".utf8))
        try #require(!bank.regions.isEmpty)
        var end = 0
        for r in bank.regions {
            #expect(r.offset == end)
            #expect(r.length > 0 && (0..<r.length).contains(r.loop))
            end += r.length
        }
    }
}
