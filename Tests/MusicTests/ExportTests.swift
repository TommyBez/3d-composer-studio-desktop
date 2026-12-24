import Foundation
import Music
import Testing

@Test func referenceToneAndRelativeGate() throws {
    // BS.1770 cancels the K-curve gain at 997 Hz. A full-scale sine gives
    // approximately -3.01 LKFS in one channel and 0 in a stereo pair.
    let tone = (0..<96000).map { Float(0.1 * sin(2 * Double.pi * 997 * Double($0) / 48000)) }
    let empty = [Float](repeating: 0, count: tone.count)
    let quiet = try Loudness(RenderedAudio(left: empty, right: empty))
    #expect(quiet.integrated == nil && quiet.peak == nil)
    let mono = try Loudness(RenderedAudio(left: tone, right: empty))
    #expect(abs(try #require(mono.integrated) + 23.01) < 0.05)
    #expect(abs(try #require(mono.peak) + 20) < 0.05)
    var stereo = RenderedAudio(left: tone, right: tone)
    let pair = try Loudness(stereo)
    #expect(abs(try #require(pair.integrated) + 20) < 0.05)
    let boost = try stereo.match(-16, seamless: true)
    #expect(abs(try #require(boost.integrated) + 16) < 0.01)
    #expect(stereo.left == stereo.right)
    let quietTail = tone.map { $0 * 0.02 }
    let gated = try Loudness(RenderedAudio(left: tone + quietTail, right: tone + quietTail))
    #expect(abs(try #require(gated.integrated) + 20) < 0.5)
}
@Test func matchingLoudnessProtectsInterSamplePeaks() throws {
    var signal = [Float](repeating: 0.0001, count: 48000)
    for i in 12000..<12120 { signal[i] = Float(0.96 * sin(.pi * 0.5 * Double(i) + Double.pi / 4)) }
    var audio = RenderedAudio(left: signal, right: signal)
    let before = try Loudness(audio)
    #expect(try #require(before.peak) > -0.5)
    #expect(try #require(before.integrated) < -15)
    let after = try audio.match(-14, seamless: false, ceiling: -1)
    #expect(abs(try #require(after.peak) + 1.05) < 0.01)
    #expect(try #require(after.integrated) < -14)
}
@Test func seamlessBounceWrapsFromTheActualPreviousSample() throws {
    let bank = try SoundBank(loadSamples: false)
    var song = Session(bpm: 146, chords: ["Dm7"])
    var t = Track(id: "a", sound: "saw", color: 4, notes: [Note(0.01, 62, 4, 99)])
    t.phaser = 0.7
    t.delay = 0.63
    song.tracks = [t]
    let audio = try Bounce.render(song, bank: bank)
    #expect(audio.frames == song.frames)
    let player = AudioDevice(bank: bank)
    try player.update(song)
    player.playing = true
    var l = [Float](repeating: 0, count: song.frames + AudioDevice.latency + 1)
    var r = l
    player.render(&l, &r, count: song.frames + AudioDevice.latency + 1)
    let start = song.frames + AudioDevice.latency
    #expect(abs(audio.left[0] - l[start]) < 0.00001)
    #expect(abs(audio.left[start - AudioDevice.latency - 1] - l[start - 1]) < 0.00001)
}

@Test func deliveryLevelPreservesStereoAndLoopBoundaries() throws {
    let count = 96_013
    var mono = (0..<count).map { Float(0.19 * cos(2 * Double.pi * 1994 * Double($0) / Double(count))) }
    for i in mono.indices {
        let d = min(i, count - i)
        if d < 240 { mono[i] *= Float(1 + 3.45 * pow(cos(Double.pi * Double(d) / 480), 2)) }
    }
    var stereo = RenderedAudio(left: mono, right: mono.map { $0 * -0.5 })
    let meter = try stereo.match(-14, seamless: true, ceiling: -1)
    #expect(abs(try #require(meter.integrated) + 14) < 0.06)
    #expect(try #require(meter.peak) <= -1)
    #expect(zip(stereo.left, stereo.right).allSatisfy { abs($0 + 2 * $1) < 1e-6 })
    #expect(abs(stereo.left[0] / mono[0] - stereo.left[count - 1] / mono[count - 1]) < 1e-6)
    #expect(abs(stereo.left[0]) > 0.85)
}

@Test func deliveryLeavesSilenceUnchangedAndRejectsBadTargets() throws {
    let empty = [Float](repeating: 0, count: 37)
    var silent = RenderedAudio(left: empty, right: empty)
    #expect(try silent.match(-14, seamless: true).integrated == nil)
    #expect(silent.left == empty && silent.right == empty)
    #expect(throws: StudioError.self) { try silent.match(.nan, seamless: false) }
    #expect(throws: StudioError.self) { try silent.match(-18, seamless: false, ceiling: 0) }
}
