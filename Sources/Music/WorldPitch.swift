import CStudio

/// WORLD's fundamental frequency, on the grid of its spectral analysis and of
/// the vocal effects. Denser than `VocalPitch`, and more easily misled by noise.
enum WorldPitch {
    static let hop = Int(ORB_PITCH_HOP)
    static let step = Session.seconds(frames: hop)

    static func track(_ pcm: [Float]) throws -> [Double] {
        try Recording.requireAnalyzable(pcm)
        // DIO transforms its whole input at once, so a long take goes in chunks.
        let frames = pcm.count / hop + 1
        var result = [Double]()
        result.reserveCapacity(frames)
        let chunk = 2400
        for start in stride(from: 0, to: frames, by: chunk) {
            try Task.checkCancellation()
            let end = min(start + chunk, frames)
            let first = max(0, start - 24)
            let limit = min(pcm.count, (end + 24) * hop)
            var hz = [Double](repeating: 0, count: (limit - first * hop) / hop + 2)
            let count = pcm.withUnsafeBufferPointer { source in
                orb_pitch(
                    source.baseAddress! + first * hop, Int32(limit - first * hop), &hz,
                    Int32(hz.count))
            }
            guard count >= end - first else { throw StudioError.message("Could not measure the sung pitch.") }
            result.append(contentsOf: hz[(start - first)..<(end - first)])
        }
        return result
    }
}
