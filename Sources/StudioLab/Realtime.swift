import AVFoundation
import LabSupport
import Music

// The engine's one render thread is the sole writer until stop(). All slots are
// reserved before it starts. Only the lab records timing data.
private final class RenderLog: @unchecked Sendable {
    struct Entry {
        let start, end: UInt64
        let frames: UInt32
        let sample: Double?
    }
    let entries = UnsafeMutableBufferPointer<Entry>.allocate(capacity: 65_536)
    private(set) var count = 0

    func record(_ start: UInt64, _ end: UInt64, _ frames: UInt32, _ stamp: AudioTimeStamp) {
        guard count < entries.count else { return }
        (entries.baseAddress! + count)
            .initialize(
                to: Entry(
                    start: start, end: end, frames: frames,
                    sample: stamp.mFlags.contains(.sampleTimeValid) ? stamp.mSampleTime : nil))
        count += 1
    }
    deinit {
        entries.baseAddress?.deinitialize(count: count)
        entries.deallocate()
    }
    func summary(_ tracks: Int) throws {
        guard count >= 64, count < entries.count else { throw StudioError.message("Incomplete audio capture.") }
        let all = entries.prefix(count)
        let costs = all.map { AVAudioTime.seconds(forHostTime: $0.end - $0.start) * 1000 }
        let ratios = zip(costs, all).map { $0 / (1000 * Session.seconds(frames: Int($1.frames))) }
        let missed = ratios.filter { $0 > 1 }.count
        let frameSizes = Set(all.map(\.frames)).sorted()
        let gaps = zip(all, all.dropFirst())
            .compactMap { a, b -> Double? in
                guard let start = a.sample, let next = b.sample else { return nil }
                return next - start - Double(a.frames)
            }
        let timing = Percentiles(costs)
        print(
            "Tracks", tracks, "blocks", count, "sizes", frameSizes,
            "p50_ms", timing[50], "p99_ms", timing[99], "worst_ms", timing.max,
            "above_period", missed, "pairs_with_sample_time", gaps.count,
            "discontinuities", gaps.filter { abs($0) >= 1 }.count)
    }
}

extension Lab {
    @MainActor static func realtime() async throws {
        let bank = try SoundBank()
        for density in [8, 64] {
            let device = AudioDevice(bank: bank)
            let song = Sessions.opening.stacked(to: density)
            try device.update(song)
            let log = RenderLog()
            let audio = AVAudioEngine()
            let format = AVAudioFormat.studio(channels: 2)
            let node = AVAudioSourceNode(format: format) { @Sendable _, stamp, frames, buffer in
                let start = mach_absolute_time()
                let result = device.supply(stamp, frames: frames, into: buffer)
                log.record(start, mach_absolute_time(), frames, stamp.pointee)
                return result
            }
            audio.attach(node)
            audio.connect(node, to: audio.mainMixerNode, format: format)
            audio.mainMixerNode.outputVolume = 0
            let rate = audio.outputNode.outputFormat(forBus: 0).sampleRate
            audio.prepare()
            device.playing = true
            try audio.start()
            defer { audio.stop() }
            try await Task.sleep(for: .seconds(Session.seconds(frames: song.frames) + 0.25))
            audio.stop()
            let peaks = device.masterPeaks()
            let peak = max(peaks.left, peaks.right)
            guard peak > 0 else { throw StudioError.message("The source was silent.") }
            print("Device rate", rate, "pre-mute peak", peak)
            try log.summary(density)
        }
    }
}
