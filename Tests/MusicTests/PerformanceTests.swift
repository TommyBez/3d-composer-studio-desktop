import Foundation
import Testing

@testable import Music

@Test func simultaneousMixAndRecordingAreBothKept() throws {
    let source = Sessions.opening
    let take = try Performance([Float](repeating: 0.03, count: 16000), in: source, mode: .vocal)
    var live = source
    live.tracks.reverse()
    live.tracks[0].level = 0.15
    live.master = 0.5
    live.tracks.append(Track(id: take.selected, sound: "house", color: 3))
    let merged = try take.merged(from: source, into: live)
    #expect(merged.song.tracks.dropLast().elementsEqual(live.tracks))
    #expect(merged.song.master == live.master)
    #expect(merged.selected != take.selected)
    #expect(merged.song.tracks.last?.take == take.song.tracks.last?.take)
    live.resize(live.bars + 1)
    #expect(throws: StudioError.self) { try take.merged(from: source, into: live) }
}

@Test func sungPerformanceDoesNotClobberMidiOverdub() throws {
    let source = Session(tracks: [Track(id: "lead", sound: "flute", color: 3)])
    let pcm = (0..<48000).map { Float(0.2 * sin(2 * Double.pi * 220 * Double($0) / 48000)) }
    let take = try Performance(pcm, in: source, mode: .melody, selected: "lead")
    let captured = take.song.tracks[0].notes
    try #require(!captured.isEmpty && take.selected == "lead")
    var live = source
    live.tracks[0].pan = 0.21
    let merged = try take.merged(from: source, into: live)
    #expect(merged.song.tracks.count == 1)
    #expect(merged.song.tracks[0].notes == captured)
    #expect(merged.song.tracks[0].pan == 0.21)
    live.tracks[0].notes.append(Note(0, 64, 1, 100))
    let overdub = try take.merged(from: source, into: live)
    #expect(overdub.song.tracks[0] == live.tracks[0])
    #expect(overdub.song.tracks.count == 2)
    #expect(overdub.song.tracks.last?.notes == captured)
}

@Test func rhythmAndBackgroundNoiseDoNotBecomePitchedNotes() throws {
    var seed: UInt32 = 734
    let noise: [Float] = (0..<48_000)
        .map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return (Float(seed) / Float(UInt32.max) - 0.5) * 0.064
        }
    #expect(throws: StudioError.self) { try Singing.analyze(noise) }
    var pulses = [Float](repeating: 0, count: 48000)
    for i in [2500, 12000, 27000, 39000] {
        for j in 0..<700 { pulses[i + j] = noise[i + j] * 7 }
    }
    #expect(throws: StudioError.self) { try Singing.analyze(pulses) }
    #expect(try Singing.analyze(pulses, rhythm: true).count == 4)
}

@Test func thePacketSizeOfTheMicrophoneChangesNothing() throws {
    let source = (0..<19_201).map { Float(0.3 * sin(2 * Double.pi * 997 * Double($0) / 48000)) }
    /// Feeds `source` in uneven packets, some shorter than one output sample.
    func packets(_ consume: ([Float]) throws -> Void) rethrows {
        let sizes = [1, 3, 118, 1024, 211, 255, 480]
        var pos = 0
        var iteration = 0
        while pos < source.count {
            let end = min(source.count, pos + sizes[iteration % sizes.count])
            try consume(Array(source[pos..<end]))
            pos = end
            iteration += 1
        }
    }
    var whole = Decimator()
    let expected = whole.push(source)
    var uneven = Decimator()
    var actual = [Float]()
    packets { actual += uneven.push($0) }
    #expect(actual.count == expected.count)
    #expect(zip(actual, expected).allSatisfy { abs($0 - $1) < 1e-5 })

    let heard = try SpeechActivity().consume(source)
    let detector = try SpeechActivity()
    var pieces = [SpeechActivity.Packet]()
    try packets { pieces += try detector.consume($0) }
    #expect(
        heard.flatMap(\.samples) == Array(source.prefix(source.count / SpeechActivity.frame * SpeechActivity.frame))
    )
    #expect(pieces.map(\.samples) == heard.map(\.samples))
    #expect(pieces.map(\.probability) == heard.map(\.probability))
}

@Test func silenceIsNotSpeech() throws {
    let silent = try SpeechActivity().consume([Float](repeating: 0, count: 12 * SpeechActivity.frame))
    #expect(silent.count == 12 && silent.allSatisfy { $0.probability < 0.55 })
}

@Test func aVocalEffectFollowsTheVoiceAndNotTheHumBelowIt() throws {
    // A3 with vibrato and a strong second harmonic, over a hum at 88 Hz.
    var pcm = [Float](repeating: 0, count: 60000)
    var phase = 0.0
    for i in 0..<48000 {
        let t = Double(i) / 48000
        phase += 2 * Double.pi * (220 + 3 * sin(2 * Double.pi * 5 * t)) / 48000
        let harmonics = 0.13 * sin(phase) + 0.21 * sin(2 * phase) + 0.115 * sin(3 * phase) + 0.06 * sin(4 * phase)
        pcm[i] = Float(harmonics + 0.052 * sin(2 * Double.pi * 88 * t))
    }
    func sung(_ style: VocalStyle) throws -> [Phrase.Tone] {
        try Singing.analyze(Vocals.render(Recording(pcm, bpm: 120, style: style), in: Session()))
    }
    for (style, pitch) in [(VocalStyle.natural, 57), (.bright, 69), (.deep, 45)] {
        #expect(try sung(style).map { Int($0.midi.rounded()) } == [pitch], "\(style)")
    }
    let curve = try #require(try sung(.natural).first?.expression).map(\.cents)
    let held = curve.dropFirst(8).dropLast(8)
    #expect(try #require(held.max()) - #require(held.min()) >= 8, "the vibrato is lost")
}
