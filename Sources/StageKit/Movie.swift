@preconcurrency import AVFoundation
import Foundation
import Music

package enum Movie {
    private static let failed = StudioError.message("Could not encode the movie. Check available disk space.")
    private static let rate = CMTimeScale(48000)

    private static func pcmDescription() throws -> CMAudioFormatDescription {
        var asbd = AudioStreamBasicDescription(
            mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8,
            mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        var format: CMAudioFormatDescription?
        guard
            CMAudioFormatDescriptionCreate(
                allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
                magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr,
            let format
        else { throw failed }
        return format
    }

    private static func block(_ audio: RenderedAudio, _ position: Int, count: Int, format: CMAudioFormatDescription)
        throws -> CMSampleBuffer
    {
        var data: CMBlockBuffer?
        guard
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: count * 8,
                blockAllocator: kCFAllocatorDefault, customBlockSource: nil, offsetToData: 0, dataLength: count * 8,
                flags: 0,
                blockBufferOut: &data) == noErr, let data
        else { throw failed }
        var stereo = [Float](repeating: 0, count: count * 2)
        for i in 0..<count {
            stereo[i * 2] = audio.left[position + i]
            stereo[i * 2 + 1] = audio.right[position + i]
        }
        let status = stereo.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(
                with: bytes.baseAddress!, blockBuffer: data, offsetIntoDestination: 0, dataLength: count * 8)
        }
        guard status == noErr else { throw failed }
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: rate),
            presentationTimeStamp: CMTime(value: Int64(position), timescale: rate), decodeTimeStamp: .invalid)
        var size = 8
        var sample: CMSampleBuffer?
        guard
            CMSampleBufferCreateReady(
                allocator: kCFAllocatorDefault, dataBuffer: data, formatDescription: format,
                sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample) == noErr, let sample
        else { throw failed }
        return sample
    }

    /// Offline render. Both media streams use the same timeline; frame time is
    /// independent of display refresh, window visibility or GPU throughput.
    package static func render(
        score: Session, audio: RenderedAudio, lens: Lens, to url: URL, width: Int = 1920, fps: Int = 30,
        progress: @escaping @Sendable (Double) -> Void = { _ in }
    ) async throws {
        guard [1280, 1920, 3840].contains(width), [24, 30, 60].contains(fps), audio.frames > 0 else { throw failed }
        let height = width * 9 / 16
        let renderer = try Renderer()
        renderer.scene.update(score)
        var texCache: CVMetalTextureCache?
        guard
            CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, renderer.device, nil, &texCache)
                == kCVReturnSuccess,
            let texCache
        else { throw failed }
        let output = try AVAssetWriter(outputURL: url, fileType: .mp4)
        output.shouldOptimizeForNetworkUse = true
        let options: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: Int(Double(width * height * fps) * 0.245),
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoExpectedSourceFrameRateKey: fps, AVVideoMaxKeyFrameIntervalKey: fps * 2,
            ] as [String: Any],
        ]
        let movie = AVAssetWriterInput(mediaType: .video, outputSettings: options)
        let ad = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: movie,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height, kCVPixelBufferMetalCompatibilityKey as String: true,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ])
        let fmt = try pcmDescription()
        let sound = AVAssetWriterInput(
            mediaType: .audio,
            outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: 320000,
            ],
            sourceFormatHint: fmt)
        guard output.canAdd(movie), output.canAdd(sound) else { throw failed }
        output.add(movie)
        output.add(sound)
        guard output.startWriting() else { throw output.error ?? failed }
        output.startSession(atSourceTime: .zero)
        defer { if output.status == .writing { output.cancelWriting() } }
        guard let pool = ad.pixelBufferPool else { throw failed }
        let frameCount = Int(ceil(audio.duration * Double(fps)))
        var frame = 0
        var pos = 0
        var idle = 0
        while frame < frameCount || pos < audio.frames {
            try Task.checkCancellation()
            guard output.status == .writing else { throw output.error ?? failed }
            var wrote = false
            if pos < audio.frames && sound.isReadyForMoreMediaData {
                let count = min(2048, audio.frames - pos)
                try autoreleasepool {
                    guard try sound.append(block(audio, pos, count: count, format: fmt)) else {
                        throw output.error ?? failed
                    }
                }
                pos += count
                wrote = true
                if pos == audio.frames { sound.markAsFinished() }
            }
            if frame < frameCount && movie.isReadyForMoreMediaData {
                let time = Double(frame) / Double(fps)
                try autoreleasepool {
                    var current: CVPixelBuffer?
                    guard
                        CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &current) == kCVReturnSuccess,
                        let current
                    else { throw failed }
                    var metal: CVMetalTexture?
                    let attrs =
                        [kCVMetalTextureUsage as String: MTLTextureUsage.renderTarget.rawValue] as CFDictionary
                    guard
                        CVMetalTextureCacheCreateTextureFromImage(
                            kCFAllocatorDefault, texCache, current, attrs, .bgra8Unorm, width, height, 0, &metal)
                            == kCVReturnSuccess,
                        let metal, let texture = CVMetalTextureGetTexture(metal)
                    else { throw failed }
                    // Only ambient drift wraps on a sinusoid. Musical geometry
                    // and attack lights always use the exact sample clock.
                    let cycle = audio.duration / (2 * Double.pi)
                    let drift = sin(time / cycle) * cycle
                    try renderer.render(
                        into: texture, beat: time * score.bpm / 60, time: drift, lens: lens, wait: true)
                    let tick = CMTime(value: Int64(frame), timescale: CMTimeScale(fps))
                    guard ad.append(current, withPresentationTime: tick) else { throw output.error ?? failed }
                }
                frame += 1
                wrote = true
                if frame % 5 == 1 { progress(Double(frame) / Double(frameCount)) }
                if frame == frameCount { movie.markAsFinished() }
            }
            if !wrote {
                idle += 1
                if idle > 8000 { throw output.error ?? failed }
                try await Task.sleep(for: .milliseconds(2))
            } else {
                idle = 0
            }
        }
        output.endSession(atSourceTime: CMTime(value: Int64(audio.frames), timescale: rate))
        await output.finishWriting()
        guard output.status == .completed else { throw output.error ?? failed }
        progress(1)
    }
}
