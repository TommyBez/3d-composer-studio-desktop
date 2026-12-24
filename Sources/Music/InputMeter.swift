import Accelerate
import Foundation

package struct InputMeter: Sendable {
    private static let frames = Session.rate * 32 / 1000
    private var remaining = Self.frames
    private var peak: Float = 0
    package private(set) var peaks = [Float](repeating: 0, count: 14)
    package init() {}

    package mutating func push(_ samples: [Float]) -> Bool {
        var offset = 0
        var changed = false
        while offset < samples.count {
            let n = min(samples.count - offset, remaining)
            peak = max(peak, vDSP.maximumMagnitude(samples[offset..<(offset + n)]))
            offset += n
            remaining -= n
            if remaining == 0 {
                peaks.removeFirst()
                peaks.append(peak)
                remaining = Self.frames
                peak = 0
                changed = true
            }
        }
        return changed
    }
}
