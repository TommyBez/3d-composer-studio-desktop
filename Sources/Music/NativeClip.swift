import CStudio

package final class NativeClip: @unchecked Sendable {
    /// Longer than any take, because a slower tempo stretches it.
    static let maxFrames = Int(ORB_CLIP_FRAMES)
    let raw: OpaquePointer
    package init(samples: [Float], right: [Float]? = nil, start: Int = 0) throws {
        guard !samples.isEmpty, samples.count <= Self.maxFrames, start >= 0,
            right == nil || right?.count == samples.count
        else { throw StudioError.message("Invalid audio clip.") }
        let count = UInt32(samples.count)
        let offset = UInt32(clamping: start)
        let ptr = (right ?? [])
            .withUnsafeBufferPointer { channel in
                orb_clip_create(samples, channel.isEmpty ? nil : channel.baseAddress, count, offset)
            }
        guard let ptr else { throw StudioError.message("Cannot prepare audio clip.") }
        raw = ptr
    }
    deinit { orb_clip_free(raw) }
}
