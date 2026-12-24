import AVFoundation
import Foundation

package enum AudioInput {
    private final class Packet: @unchecked Sendable {
        var buffer: AVAudioPCMBuffer?
        init(_ value: AVAudioPCMBuffer) { buffer = value }
        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioPCMBuffer? {
            guard let value = buffer else {
                status.pointee = .endOfStream
                return nil
            }
            status.pointee = .haveData
            buffer = nil
            return value
        }
    }

    package static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let input = file.processingFormat
        let out = AVAudioFormat.studio(channels: 1)
        let seconds = Double(file.length) / input.sampleRate
        guard (0.05...Double(Recording.maxSeconds)).contains(seconds), input.channelCount <= 8,
            file.length * Int64(input.channelCount) < 112_000_000,
            let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(file.length)),
            let dest = AVAudioPCMBuffer(
                pcmFormat: out, frameCapacity: AVAudioFrameCount(ceil(seconds * out.sampleRate)) + 256),
            let converter = AVAudioConverter(from: input, to: out)
        else {
            throw StudioError.message(
                "Choose an audio file between 50 ms and \(Recording.maxSeconds / 60) minutes long.")
        }
        try file.read(into: source)
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.downmix = true
        let packet = Packet(source)
        var error: NSError?
        let status = converter.convert(to: dest, error: &error) { _, flag in packet.next(flag) }
        if let error { throw error }
        guard status != .error, dest.frameLength > 0, let data = dest.floatChannelData else {
            throw StudioError.message("No readable audio in this file.")
        }
        let pcm = Array(UnsafeBufferPointer(start: data[0], count: min(Recording.maxFrames, Int(dest.frameLength))))
        guard pcm.allSatisfy(Recording.amplitude.contains) else {
            throw StudioError.message("Invalid samples in the audio file.")
        }
        return pcm
    }
}
