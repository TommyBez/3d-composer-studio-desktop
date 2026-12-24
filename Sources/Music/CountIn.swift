import Foundation

/// Map the downbeat to an input sample, independently of dispatch latency.
/// All host times are seconds on the same monotonic clock. For devices with no
/// reliable host timestamps, fall back to counting frames from the first packet.
package struct CountIn: Sendable {
    private let barFrames: Int
    private let correction: Int
    private let beat: Double
    private let numerator: Int
    private var target: Double?
    package private(set) var remaining: Int
    package private(set) var ready = false

    package init(_ session: Session, correctionMS: Double, fallbackLatency: Int) {
        barFrames = Int((session.meter.bar * session.framesPerBeat).rounded())
        beat = session.framesPerBeat * session.meter.beat
        numerator = session.meter.numerator
        correction = Int((correctionMS.clamped(-250, 250) * 48).rounded())
        remaining = max(0, barFrames + fallbackLatency + correction)
    }
    package var beatsLeft: Int { min(numerator, Int(ceil(Double(remaining) / beat))) }

    package mutating func skip(frames: Int, inputHost: Double?, outputHost: Double?) -> Int {
        guard !ready else { return 0 }
        if let inputHost, inputHost.isFinite {
            if target == nil, let outputHost, outputHost.isFinite {
                // A stale device timestamp after a route change must never
                // postpone the take indefinitely or swallow the first bar.
                let anchor = outputHost + Double(barFrames + AudioDevice.latency + correction) / 48000
                if abs((anchor - inputHost) * 48000 - Double(remaining)) < 48000 {
                    target = anchor
                }
            }
            if let target {
                let delta = (target - inputHost) * 48000
                if abs(delta - Double(remaining)) < 48000 {
                    remaining = max(0, Int(delta.rounded()))
                } else {
                    self.target = nil
                }
            }
        }
        let count = min(frames, remaining)
        remaining -= count
        if remaining == 0 { ready = true }
        return count
    }
}
