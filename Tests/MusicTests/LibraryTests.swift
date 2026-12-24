import AVFoundation
import Foundation
import Testing

@testable import Music

@Test func everyStartingPointIsEditableAndPortable() throws {
    let projects = Example.all
    // A lower bound, so that a new one needs no edit here and a lost one is noticed.
    #expect(projects.count >= 86)
    #expect(Set(projects.map(\.id)).count == projects.count)
    for project in projects {
        var song = try project.song.validated()
        try #require(!song.tracks.isEmpty, Comment(rawValue: project.name))
        #expect(song.tracks.contains { !$0.notes.isEmpty })
        song.tracks[0].level = 0.123
        let serialized = try Project(song).data()
        #expect(try Project.decode(serialized) == song)
        let midi = try MIDI.decode(MIDI.encode(song))
        let name = Comment(rawValue: project.name)
        #expect(midi.meter == song.meter, name)
        #expect(midi.bpm == song.bpm, name)
        #expect(midi.chords == song.chords, name)
        #expect(midi.tracks.map(\.sound) == song.tracks.map(\.sound), name)
        for (written, read) in zip(song.tracks, midi.tracks) {
            func onsets(_ track: Track) -> [Int] { track.notes.map { Int(($0.at * 960).rounded()) }.sorted() }
            #expect(onsets(read) == onsets(written), name)
        }
    }
}
@Test func everySampledInstrumentHasItsWholeBank() throws {
    struct Region: Decodable {
        let length, offset, loop: Int
    }
    struct Bank: Decodable {
        let sound: String
        let regions: [Region]
    }
    let banks = try JSONDecoder().decode([Bank].self, from: Data(contentsOf: Assets.url("Studio/Bank.json")))
    let recordings = try FileManager.default
        .contentsOfDirectory(at: Assets.url("Studio"), includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "flac" }
    let sounds = banks.map(\.sound).sorted()
    #expect(sounds == recordings.map { $0.deletingPathExtension().lastPathComponent }.sorted())
    #expect(sounds == Set(Catalog.instruments.compactMap(\.samples)).sorted())
    for bank in banks {
        var end = 0
        for r in bank.regions {
            #expect(r.offset == end)
            #expect(r.length > 0 && (0..<r.length).contains(r.loop))
            end += r.length
        }
        // The regions fill the recording, so a lost one leaves a gap.
        let recording = try AVAudioFile(forReading: Assets.url("Studio/\(bank.sound).flac"))
        #expect(recording.length == end, Comment(rawValue: bank.sound))
    }
}
@Test func theCatalogueIsInTheOrderOfItsIndices() {
    #expect(Catalog.instruments.map(\.index) == Array(Catalog.instruments.indices))
    #expect(Catalog.instruments.allSatisfy { $0.pitched == $0.percussionKeys.isEmpty })
}
