import AVFoundation
import CStudio
import Foundation

/// A mix and its stems use the same timeline, limiter compensation, edge fades
/// and exact last loop. Keep only the pre-roll overlap and the current block
/// in memory for each file, regardless of the number of passes.
private struct Timeline {
    static let block = 4096
    let device: AudioDevice
    let start, end, lastPass, overlap, fade: Int
    init(_ song: Session, _ bank: SoundBank, _ clips: [String: NativeClip], _ loops: Int, _ seamless: Bool) throws {
        _ = try song.validated()
        guard (1...64).contains(loops), song.frames * loops <= 86_400_000 else {
            throw StudioError.message("Choose an export of 30 minutes or less.")
        }
        device = AudioDevice(bank: bank)
        try device.update(song, clips: clips)
        device.setLoop(seamless || loops > 1)
        device.playing = true
        start = (seamless ? song.frames : 0) + AudioDevice.latency
        end = start + song.frames * loops + (seamless ? 0 : 144000)
        lastPass = seamless ? -1 : (loops - 1) * song.frames
        overlap = seamless ? min(1440, song.frames / 4) : 0
        fade = seamless ? 0 : 960
    }

    /// The callback also runs during warmup, with a zero-length write.
    func walk(_ render: (_ frame: Int, _ count: Int, _ skip: Int) throws -> Void) throws {
        var i = 0
        while i < end {
            try Task.checkCancellation()
            var n = min(Self.block, end - i)
            if i < lastPass { n = min(n, lastPass - i) } else if i == lastPass { device.setLoop(false) }
            try render(i, n, (start - i).clamped(0, n))
            i += n
        }
    }

    struct Channel {
        private var previous = [Float]()
        /// Rotate the end of the last pass into the samples immediately
        /// preceding the first beat. The oscillators need not be periodic.
        mutating func process(
            _ timeline: Timeline, frame: Int, count: Int, skip: Int,
            source: UnsafePointer<Float>, output: UnsafeMutablePointer<Float>
        ) {
            let join = timeline.overlap
            if join > 0, frame < timeline.start, frame + count > timeline.start - join {
                let begin = max(0, timeline.start - frame - join)
                previous.append(contentsOf: UnsafeBufferPointer(start: source + begin, count: skip - begin))
            }
            guard count > skip else { return }
            output.update(from: source + skip, count: count - skip)
            let edge = max(join, timeline.fade)
            let first = max(timeline.end - edge - frame, skip)
            guard first < count else { return }
            for i in first..<count {
                let j = frame + i - (timeline.end - edge)
                if join > 0 {
                    let x = Float(j) / Float(join - 1)
                    let weight = x * x * (3 - 2 * x)
                    output[i - skip] = output[i - skip] * (1 - weight) + previous[j] * weight
                } else {
                    output[i - skip] *= Float(edge - 1 - j) / Float(edge - 1)
                }
            }
        }
    }
}

package enum Bounce {
    package static func render(
        _ session: Session, bank: SoundBank, clips: [String: NativeClip] = [:],
        loops: Int = 1, seamless: Bool = true
    ) throws -> RenderedAudio {
        let timeline = try Timeline(session, bank, clips, loops, seamless)
        var l = [Float](repeating: 0, count: Timeline.block)
        var r = l
        var left = [Float](repeating: 0, count: timeline.end - timeline.start)
        var right = left
        var lEdge = Timeline.Channel()
        var rEdge = Timeline.Channel()
        try left.withUnsafeMutableBufferPointer { outL in
            try right.withUnsafeMutableBufferPointer { outR in
                try timeline.walk { frame, n, skip in
                    timeline.device.render(&l, &r, count: n)
                    let offset = max(0, frame - timeline.start)
                    lEdge.process(
                        timeline, frame: frame, count: n, skip: skip, source: l, output: outL.baseAddress! + offset)
                    rEdge.process(
                        timeline, frame: frame, count: n, skip: skip, source: r, output: outR.baseAddress! + offset)
                }
            }
        }
        return RenderedAudio(left: left, right: right)
    }

    /// 32-bit float keeps even a part whose peak is above 0 dBFS recoverable
    /// when phase cancellation brings the full mix back below the ceiling.
    @discardableResult
    package static func stems(
        _ song: Session, bank: SoundBank, clips: [String: NativeClip] = [:], loops: Int = 1,
        seamless: Bool = true, to directory: URL,
        progress: @Sendable (Double) -> Void = { _ in }
    ) throws -> [URL] {
        let timeline = try Timeline(song, bank, clips, loops, seamless)
        let tracks = song.tracks
        var indices = tracks.indices.filter { song.audible(tracks[$0]) }
        guard !indices.isEmpty else {
            throw StudioError.message("Unmute at least one track before exporting stems.")
        }
        guard let tap = orb_stems_create(UInt32(tracks.count)) else {
            throw StudioError.message("Cannot prepare the stems.")
        }
        defer { orb_stems_free(tap) }
        indices.append(tracks.count)
        let files = indices.map { index in
            let label = index == tracks.count ? "Shared FX" : OutputFile.title(tracks[index].name)
            return directory.appendingPathComponent(String(format: "%02d ", index + 1) + label + ".wav")
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        guard let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Timeline.block)),
            let channels = block.floatChannelData
        else { throw StudioError.message("Cannot prepare the stem buffers.") }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        let writers = try files.map {
            try AVAudioFile(forWriting: $0, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        }
        defer { for file in writers { file.close() } }
        var edges = [Timeline.Channel](repeating: Timeline.Channel(), count: indices.count * 2)
        var reported = 0
        try timeline.walk { frame, n, skip in
            try timeline.device.renderStems(tap, count: n)
            guard frame + n > timeline.start - timeline.overlap else { return }
            block.frameLength = AVAudioFrameCount(n - skip)
            for (file, index) in indices.enumerated() {
                for side in 0...1 {
                    guard let input = orb_stems_channel(tap, UInt32(index), side == 1) else {
                        throw StudioError.message("Missing a channel in the multitrack export.")
                    }
                    edges[2 * file + side]
                        .process(
                            timeline, frame: frame, count: n, skip: skip, source: input, output: channels[side])
                }
                if n > skip { try writers[file].write(from: block) }
            }
            let percent = (frame + n) * 100 / timeline.end
            if percent > reported {
                reported = percent
                progress(Double(percent) / 100)
            }
        }
        return files
    }
}
