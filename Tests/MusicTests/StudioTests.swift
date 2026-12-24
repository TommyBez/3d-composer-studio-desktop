import Foundation
import Testing

@testable import Music

@Test func roundTripProject() throws {
    var song = Sessions.opening
    var voice = Track(id: "vox", sound: "piano", color: 14)
    voice.take = Recording([0, 0.1, -0.23, 0.32], bpm: song.bpm, style: .bright, start: 1)
    song.tracks.append(voice)
    song.tracks[0].notes[0].expression = [
        Expression(cents: -200, pressure: 0), Expression(cents: 200, pressure: 140),
    ]
    let bytes = try Project(song).data()
    #expect(try Project.decode(bytes) == song)
    #expect(throws: (any Error).self) { try Project.decode(bytes.dropLast()) }
    let vocal = try #require(song.index("vox"))
    song.tracks[vocal].take?.source = [Float.nan].withUnsafeBytes { Data($0) }
    let invalid = try Project(song).data()
    #expect(throws: StudioError.self) { try Project.decode(invalid) }
}
@Test func bundleDeclaresTheProjectFormat() throws {
    let url = Assets.folder.deletingLastPathComponent().appendingPathComponent("Bundle/Info.plist")
    let info = try #require(
        try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil) as? [String: Any])
    let documents = try #require(info["CFBundleDocumentTypes"] as? [[String: Any]])
    let exported = try #require(info["UTExportedTypeDeclarations"] as? [[String: Any]])
    #expect(documents.contains { $0["LSItemContentTypes"] as? [String] == [Project.identifier] })
    let tags = try #require(
        exported.first { $0["UTTypeIdentifier"] as? String == Project.identifier }?["UTTypeTagSpecification"]
            as? [String: Any])
    #expect(tags["public.filename-extension"] as? [String] == [Project.fileExtension])
}
/// A format 0 file of one track, 96 ticks to the beat.
private func midi(_ events: [UInt8], headerSize: [UInt8] = [0, 0, 0, 6]) -> Data {
    var file = Data("MThd".utf8)
    file += headerSize + [0, 0, 0, 1, 0, 96]
    file += Data("MTrk".utf8)
    file += [0, 0, 0, UInt8(events.count)]
    return file + events
}
@Test func aMalformedMIDIHeaderIsRefused() throws {
    let events: [UInt8] = [0, 0x90, 60, 90, 96, 60, 0, 0, 0xff, 0x2f, 0]
    #expect(try MIDI.decode(midi(events)).tracks.count == 1)
    #expect(throws: StudioError.self) { try MIDI.decode(midi(events, headerSize: [255, 255, 255, 255])) }
}
@Test func readsRunningStatus() throws {
    let events: [UInt8] = [0, 0x90, 60, 90, 0, 64, 100, 96, 60, 0, 0, 64, 0, 0, 0xff, 0x2f, 0]
    let s = try MIDI.decode(midi(events))
    #expect(s.tracks.count == 1)
    #expect(s.tracks[0].notes.map(\.pitch) == [60, 64])
    #expect(s.tracks[0].notes.map(\.length) == [1, 1])
}
@Test func scoreBoundaries() throws {
    let s = Session()
    let score = try ScoreEdit(
        [
            "meter 7/8", "chords Dm7 G13 Dm7 A7b9", "track keys piano",
            "part keys 1| 0:*:5@87 6:D4:2@66 2=1 3-4=1-2",
        ], in: s)
    #expect(score.session.beats == 14)
    #expect(score.session.tracks[0].notes.contains { $0.at == 12 && $0.pitch == 62 })
    #expect(throws: StudioError.self) {
        try ScoreEdit(["bpm 144", "remove keys", "chords unknown"], in: score.session)
    }
    #expect(throws: StudioError.self) { try ScoreEdit(["meter 9/0"], in: s) }
    #expect(throws: StudioError.self) { try ScoreEdit(["bpm nan"], in: s) }
    #expect(throws: StudioError.self) { try ScoreEdit(["track e piano", "part e 0:R:1@65", "undo"], in: s) }
    #expect(score.session.bpm == 120)
    #expect(score.session.tracks.count == 1)
}
@Test func sungControl() throws {
    var pcm = [Float](repeating: 0, count: 96000)
    let melody = [57, 61, 61, 64]
    for (j, key) in melody.enumerated() {
        let f = 440 * pow(2, Double(key - 69) / 12)
        for i in 0..<19199 {
            let x = 2 * Double.pi * f * Double(i) / 48000
            let env = min(1, Double(i) / 500, Double(19199 - i) / 780)
            pcm[j * 24000 + i] = Float((sin(x) + 0.4 * sin(2 * x) + 0.2 * sin(3 * x)) * env * 0.26)
        }
    }
    let tones = try Singing.analyze(pcm)
    let notes = try Singing.notes(tones, in: Session(), mode: .melody)
    #expect(notes.map(\.pitch) == melody)
    #expect(notes.map(\.at) == [0, 1, 2, 3])
    #expect(try Singing.analyze(pcm, rhythm: true).count == 4)
    #expect(throws: StudioError.self) { try Singing.analyze([Float](repeating: 0, count: 48000)) }
    let bright = Recording(pcm, bpm: 120, style: .bright)
    let higher = try Vocals.render(bright, in: Session())
    let measured = try Singing.analyze(higher)
    #expect(higher.count == pcm.count)
    #expect(measured.map { Int($0.midi.rounded()) } == [69, 73, 73, 76])
    #expect(bright.samples == pcm)
    let recording = try Performance(pcm, in: Session(), mode: .vocal)
    #expect(recording.song.tracks[0].take?.samples == pcm)
    #expect((recording.song.tracks[0].take?.trimDB ?? 1) < 0)
    var slower = recording.song
    slower.bpm = 81
    let extracted = try Performance(pcm, in: slower, mode: .melody, offset: 1.5, sourceTempo: 120)
    #expect(extracted.song.tracks.count == 2)
    #expect(extracted.song.tracks.first == slower.tracks.first)
    #expect(extracted.song.tracks[1].notes.map(\.at) == [1.5, 2.5, 3.5, 4.5])
    #expect(extracted.song.tracks[1].notes.map(\.pitch) == melody)
}
@Test func soundChangeRetainsNotes() throws {
    let original = Sessions.opening
    let edit = try ScoreEdit(
        ["track keys organ", "rotary keys 76", "phaser keys 42", "mute top", "bpm 124"], in: original)
    #expect(original.tracks.map(\.notes) == edit.session.tracks.map(\.notes))
    let tracks = edit.session.tracks
    #expect(tracks.first { $0.id == "keys" }?.sound == "organ")
    #expect(tracks.first { $0.id == "keys" }?.rotary == 0.76)
    #expect(tracks.filter(\.mute).map(\.id) == ["top"])
    #expect(edit.session.bpm == 124)
}

@Test func preservesVibratoAndDynamics() throws {
    var pcm = [Float](repeating: 0, count: 48000)
    var phase = 0.0
    for i in pcm.indices {
        let t = Double(i) / 48000
        let frequency = 220 * pow(2, 0.28 * sin(2 * Double.pi * t * 5.2) / 12)
        phase += 2 * Double.pi * frequency / 48000
        let env = 0.15 + 0.12 * sin(2 * Double.pi * t)
        pcm[i] = Float(sin(phase) * env * min(1, t * 100, (1 - t) * 100))
    }
    let tones = try Singing.analyze(pcm)
    var song = Session()
    song.humanize = 0
    let notes = try Singing.notes(tones, in: song, mode: .melody)
    #expect(notes.count == 1)
    let n = try #require(notes.first)
    let curve = try #require(n.expression)
    #expect(n.pitch == 57)
    #expect(curve.count >= 42 && curve.count <= 64)
    #expect(curve.contains { $0.cents > 18 })
    #expect(curve.contains { $0.cents < -18 })
    #expect(curve.contains { $0.pressure < 80 })
    #expect(curve.contains { $0.pressure > 108 })
    #expect(n.copied(at: 2).expression == curve)
    song.tracks = [Track(id: "lead", sound: "saw", color: 3, notes: notes)]
    let human = try MIDI.decode(MIDI.encode(song, performed: true))
    let imported = try #require(human.tracks[0].notes[0].expression)
    #expect(imported.map(\.cents) == curve.map(\.cents))
    #expect(zip(imported, curve).allSatisfy { abs($0.pressure - $1.pressure) <= 1 })
    let score = try MIDI.decode(MIDI.encode(song, performed: false))
    #expect(score.tracks[0].notes.first?.expression == nil)
    song.tracks[0].notes.append(Note(0, 64, 1))
    let poly = try MIDI.decode(MIDI.encode(song, performed: true))
    #expect(poly.tracks[0].notes.allSatisfy { $0.expression == nil })
    song.tracks[0].notes[0].expression = Array(repeating: Expression(cents: 0, pressure: 100), count: 65)
    #expect(throws: StudioError.self) { try song.validated() }
}

@Test func sustainDoesNotSwallowTheRepeat() throws {
    let events: [UInt8] = [
        0, 0xb0, 64, 127, 0, 0x90, 60, 90, 48, 60, 0, 48, 60, 96, 24, 60, 0, 72, 0xb0, 64, 0, 0, 0xff, 0x2f, 0,
    ]
    let s = try MIDI.decode(midi(events))
    #expect(s.tracks.count == 1)
    #expect(s.tracks[0].notes.map(\.at) == [0, 1])
    #expect(s.tracks[0].notes.map(\.length) == [1, 1])
}

@Test func renderedExpressionChangesAudio() throws {
    let bank = try SoundBank(loadSamples: false)
    var song = Session()
    song.chords = ["C"]
    song.tracks = [Track(id: "lead", sound: "saw", color: 3, notes: [Note(0, 56, 1, 101)])]
    let stable = try Bounce.render(song, bank: bank)
    song.tracks[0].notes[0].expression = [
        Expression(cents: 0, pressure: 100), Expression(cents: 150, pressure: 35),
    ]
    let expressive = try Bounce.render(song, bank: bank)
    let difference = zip(stable.left, expressive.left).map { abs($0 - $1) }.max() ?? 0
    #expect(difference > 0.02)
    #expect(stable.frames == 96000)
    #expect(expressive.left.allSatisfy { $0.isFinite })
}

@Test func stereoClipStartsOnTimeAndDoesNotBleedAcrossTheLoop() throws {
    let bank = try SoundBank(loadSamples: false)
    var song = Session()
    song.chords = ["C"]
    var voice = Track(id: "vox", sound: "piano", color: 1)
    let pcm = (0..<12000).map { Float(sin(Double($0) * 0.041) * 0.3) }
    voice.take = Recording(pcm, bpm: 120, start: 0.333)
    voice.reverb = 0
    song.tracks = [voice]
    let at = Int((0.333 * song.framesPerBeat).rounded())
    let clip = try NativeClip(samples: pcm, right: [Float](repeating: 0, count: pcm.count), start: at)
    let mix = try Bounce.render(song, bank: bank, clips: ["vox": clip], seamless: false)
    #expect(mix.left[..<(at - 2)].allSatisfy { abs($0) < 0.00001 })
    #expect(mix.left[at..<(at + 100)].contains { abs($0) > 0.01 })
    #expect(mix.right.allSatisfy { abs($0) < 0.00001 })
    #expect(mix.frames == song.frames + Bounce.tail(seamless: false))
}

@Test func spokenPhrasesKeepTheirOwnPreroll() throws {
    var gate = SpeechGate()
    var chunks = [Float]()
    var opened = 0
    var segments = [[Float]]()
    for (level, packets) in [(0.0007, 33), (0.06, 20), (0.0, 12), (0.05, 18), (0, 40), (0.04, 18), (0, 40)] {
        let input = [Float](repeating: Float(level), count: 960)
        for _ in 0..<packets {
            let frame = gate.process(input, probability: level > 0.004 ? 1 : 0, continuous: true)
            if frame.opening { opened += 1 }
            chunks += frame.data
            if frame.finished {
                let speech = gate.finish()
                let identical = chunks == speech
                #expect(identical)
                segments.append(speech)
                chunks = []
            }
        }
    }
    #expect(opened == 2)
    #expect(segments.count == 2)
    #expect(segments.first?.contains(Float(0.06)) == true)
    #expect(segments.first?.contains(Float(0.05)) == true)
    #expect(segments.last?.contains(Float(0.04)) == true)
    #expect(segments.last?.contains(Float(0.05)) == false)
    #expect(!gate.speaking)
    let trailing = gate.finish()
    #expect(trailing.isEmpty)
}

@Test func backgroundSilenceNeverStartsVoice() {
    var gate = SpeechGate()
    let silent = [Float](repeating: 0, count: 480)
    var timeout = false
    var sent = false
    for _ in 0..<1200 {
        let packet = gate.process(silent, probability: 0, continuous: false)
        timeout = timeout || packet.timedOut
        sent = sent || !packet.data.isEmpty
    }
    #expect(timeout)
    #expect(!sent)
    let trailing = gate.finish()
    #expect(trailing.isEmpty)
}

@Test func aNewRhythmDoesNotReplaceExistingHarmony() throws {
    var song = Sessions.opening
    var pcm = [Float](repeating: 0, count: 96000)
    for i in [0, 24000, 36000, 72000] {
        for j in 0..<4600 { pcm[i + j] = Float(sin(Double(j) * 0.073) * 0.12) }
    }
    let take = try Performance(pcm, in: song, mode: .rhythm, selected: "keys")
    #expect(take.song.tracks.count == song.tracks.count + 1)
    #expect(take.song.tracks.first == song.tracks.first)
    #expect(take.song.tracks.last?.sound == "house")
    song.tracks.append(Track(id: "base", sound: "piano", color: 4))
    let selected = try Performance(pcm, in: song, mode: .rhythm, selected: "base")
    #expect(selected.selected == "base")
    #expect(selected.song.tracks.count == song.tracks.count)
    #expect(selected.song.tracks.last?.notes.isEmpty == false)
}

@Test func manualAndModelEditsDoNotClobberOneAnother() throws {
    let base = Sessions.opening
    let id = base.tracks[0].id
    let proposal = try ScoreEdit(["mute \(id)", "master 60"], in: base)
    var current = base
    current.tracks[1].pan = 0.13
    current.swing = 0.55
    let next = try proposal.rebased(from: base, onto: current, selected: nil).session
    #expect(next.tracks[0].mute && next.tracks[1].pan == 0.13)
    #expect(next.master == 0.6 && next.swing == 0.55)
    current.master = 0.71
    #expect(throws: StudioError.self) { try proposal.rebased(from: base, onto: current, selected: nil) }
    current = base
    current.tracks[0].level = 0.675
    #expect(throws: StudioError.self) { try proposal.rebased(from: base, onto: current, selected: nil) }
    #expect(throws: StudioError.self) { try ScoreEdit(["record melody", "hum vocal"], in: base) }
}

@Test func aRepeatedBroadEditDoesNotTouchAPartChangedMeanwhile() throws {
    var base = Sessions.opening
    base.tracks[0].solo = true
    let proposal = try ScoreEdit(["unsolo"], in: base)
    var current = base
    current.tracks[1].solo = true
    #expect(throws: StudioError.self) { try proposal.rebased(from: base, onto: current, selected: nil) }
}

@Test func everyMixControlIsInItsTable() {
    let track = Mirror(reflecting: Track(id: "a", sound: "grand", color: 0, name: "A"))
    #expect(track.children.count { $0.value is Double } == Track.mix.count)
    let elsewhere: Set = ["chords", "meter", "tracks"]
    let settings = Mirror(reflecting: Session()).children.compactMap(\.label).filter { !elsewhere.contains($0) }
    #expect(settings.count == Session.settings.count)
}

@Test func onlyWhatAVocalSoundsLikeRendersItAgain() {
    let song = Session()
    var take = Recording([0.1, 0.2], bpm: 120, style: .natural)
    let first = VocalRequest(take, in: song)
    var next = song
    next.chords[1] = "F"
    #expect(first == VocalRequest(take, in: next))
    take.trimDB = 3
    #expect(first == VocalRequest(take, in: song))
    take.source = Recording([0.1, 0.3], bpm: 120).source
    #expect(first != VocalRequest(take, in: song))
    take.style = .choir
    #expect(VocalRequest(take, in: song) != VocalRequest(take, in: next))
    next = song
    next.bpm = 100
    #expect(first != VocalRequest(take, in: next))
}
