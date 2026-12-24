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

@Test func variableMicrophonePacketsRetainASRContinuity() throws {
    let source = (0..<19_201).map { Float(sin(2 * Double.pi * 997 * Double($0) / 48000)) }
    var a = SpeechActivity.initialHistory
    let expected = SpeechActivity.decimate(source, history: &a)
    var b = SpeechActivity.initialHistory
    var actual = [Float]()
    let sizes = [1, 3, 118, 1024, 211, 255, 480]
    var pos = 0
    var iteration = 0
    while pos < source.count {
        let end = min(source.count, pos + sizes[iteration % sizes.count])
        actual += SpeechActivity.decimate(Array(source[pos..<end]), history: &b)
        pos = end
        iteration += 1
    }
    #expect(actual.count == expected.count && a == b)
    #expect(zip(actual, expected).allSatisfy { abs($0 - $1) < 1e-5 })
    let model = try SpeechActivity()
    let silent = try model.consume([Float](repeating: 0, count: 12 * SpeechActivity.frame + 200))
    #expect(silent.count == 12 && silent.allSatisfy { $0.probability < 0.55 })
    let remainder = try model.consume([Float](repeating: 0, count: SpeechActivity.frame - 200))
    #expect(remainder.count == 1 && remainder.first?.samples.count == SpeechActivity.frame)
}

@Test func vocalEffectFollowsTheMelodyThroughLowFrequencyInterference() throws {
    // Harmonic voice at A3 with a moving fundamental, a lower hum, and a
    // short silent tail. Measure the actual 5 ms contour used by the shifter.
    var pcm = [Float](repeating: 0, count: 60000)
    var phase = 0.0
    for i in 0..<48000 {
        let t = Double(i) / 48000
        phase += 2 * Double.pi * (220 + 3 * sin(2 * Double.pi * 5 * t)) / 48000
        let harmonics = 0.13 * sin(phase) + 0.21 * sin(2 * phase) + 0.115 * sin(3 * phase) + 0.06 * sin(4 * phase)
        pcm[i] = Float(harmonics + 0.052 * sin(2 * Double.pi * 88 * t))
    }
    let hz = try Singing.contour(pcm)
    #expect(hz.count == 251)
    let middle = hz[12..<188]
    #expect(middle.filter { (210...230).contains($0) }.count >= 169)
    #expect(middle.contains { $0 > 222 })
    #expect(middle.contains { $0 > 0 && $0 < 218 })
    #expect(hz.suffix(24).allSatisfy { $0 == 0 })
}
