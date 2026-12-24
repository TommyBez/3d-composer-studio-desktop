import AVFoundation
import Foundation

package struct RenderedAudio: Sendable {
    package init(left: [Float], right: [Float]) {
        self.left = left
        self.right = right
    }
    package var left, right: [Float]
    package var frames: Int { left.count }
    package var duration: Double { Session.seconds(frames: frames) }
    package func write(to url: URL) throws {
        let format = AVAudioFormat.studio(channels: 2)
        let settings = AVAudioFormat.pcmSettings(channels: 2, bits: 24, float: false)
        let file = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw StudioError.message("Out of memory while writing audio.")
        }
        for i in stride(from: 0, to: frames, by: 8192) {
            try Task.checkCancellation()
            let n = min(frames - i, 8192)
            buffer.frameLength = AVAudioFrameCount(n)
            left.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress! + i, count: n) }
            right.withUnsafeBufferPointer {
                buffer.floatChannelData![1].update(from: $0.baseAddress! + i, count: n)
            }
            try file.write(from: buffer)
        }
    }
}
