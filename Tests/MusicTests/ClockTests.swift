import Music
import Testing

@Test func inputAndOutputShareTheDownbeat() {
    // At 120 BPM the first bar takes 96,000 samples. First recorded packet
    // starts 623 frames before the first output sample, then packet sizes vary.
    let song = Session()
    let start = 90000.0
    var alignment = CountIn(song, correctionMS: 5, fallbackLatency: 900)
    var samples = 0
    var i = 0
    while !alignment.ready && i < 1000 {
        let n = [128, 960, 311, 512][i % 4]
        let stamp = start + Double(samples) / 48000
        let discarded = alignment.skip(frames: n, inputHost: stamp, outputHost: i < 3 ? nil : start + 623.0 / 48000)
        i += 1
        samples += discarded
    }
    #expect(samples == 96000 + 623 + AudioDevice.latency + 240)
    #expect(alignment.beatsLeft == 0)
    #expect(alignment.skip(frames: 2048, inputHost: start, outputHost: start) == 0)
}
@Test func countInSurvivesMissingOrMismatchedClocks() {
    let song = Session()
    var fallback = CountIn(song, correctionMS: -10, fallbackLatency: 300)
    #expect(fallback.beatsLeft == 4)
    #expect(fallback.skip(frames: 48000, inputHost: nil, outputHost: nil) == 48000)
    #expect(fallback.beatsLeft == 2)
    #expect(fallback.skip(frames: 48000, inputHost: 1030, outputHost: 110) == 47820)
    #expect(fallback.ready)
}

@Test func microphonePeaksTrackAudioIndependentlyOfPacketSize() {
    var whole = InputMeter()
    var irregular = InputMeter()
    var pcm = [Float](repeating: 0, count: 16 * 1536)
    pcm[1536] = 0.85
    pcm[2 * 1536] = -1
    pcm[4 * 1536 - 1] = -0.07
    pcm[15 * 1536] = 0.13
    let didFlush = whole.push(pcm)
    #expect(didFlush)
    #expect(whole.peaks == [1, 0.07] + [Float](repeating: 0, count: 11) + [0.13])
    for offset in stride(from: 0, to: pcm.count, by: 511) {
        _ = irregular.push(Array(pcm[offset..<min(offset + 511, pcm.count)]))
    }
    #expect(irregular.peaks == whole.peaks)
    let partial = irregular.push([1])
    #expect(!partial)
    #expect(irregular.peaks == whole.peaks)
}
