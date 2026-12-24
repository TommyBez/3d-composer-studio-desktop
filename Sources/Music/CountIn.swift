import Foundation

/// Finds the input sample of the downbeat. Host times are seconds on the same
/// monotonic clock. A device can lack them, then frames are counted from the first packet.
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
        correction = Int((correctionMS.clamped(-250, 250) * (Double(Session.rate) / 1000)).rounded())
        remaining = max(0, barFrames + fallbackLatency + correction)
    }
    package var beatsLeft: Int { min(numerator, Int(ceil(Double(remaining) / beat))) }

    package mutating func skip(frames: Int, inputHost: Double?, outputHost: Double?) -> Int {
        guard !ready else { return 0 }
        let rate = Double(Session.rate)
        if let inputHost, inputHost.isFinite {
            if target == nil, let outputHost, outputHost.isFinite {
                // After a route change a device can report a stale timestamp.
                let anchor = outputHost + Session.seconds(frames: barFrames + AudioDevice.latency + correction)
                if abs((anchor - inputHost) * rate - Double(remaining)) < rate {
                    target = anchor
                }
            }
            if let target {
                let delta = (target - inputHost) * rate
                if abs(delta - Double(remaining)) < rate {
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
