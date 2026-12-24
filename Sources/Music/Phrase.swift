import Accelerate
import CStudio
import Foundation

/// Notes from a monophonic performance. A brief slide stays inside a note as a
/// bend. A held change of pitch or an articulated syllable starts a new one.
package enum Phrase {
    package struct Tone: Sendable {
        package var start, end, midi, level: Double
        package var expression: [Expression]?
    }
    private static let minimum = 4  // 64 ms
    private static let voiced = 0.7
    private struct Segment {
        var frames: Range<Int>
        var center: Double
    }

    private static func split(_ run: Range<Int>, pitch: [Double], level: [Double]) -> [Segment] {
        let n = run.count
        guard n >= minimum else { return [] }
        let sung = pitch[run]
        let floorPitch = Int(floor(sung.min()! * 3))
        let top = Int(ceil(sung.max()! * 3))
        let states = top - floorPitch + 1
        let hypotheses = (floorPitch...top).map { Double($0) / 3 }
        var cost = [Double](repeating: 0, count: states)
        var recent = cost
        var rows = [Double](repeating: 0, count: states * minimum)
        var position = [Int](repeating: 0, count: states)
        var best = [Double](repeating: 0, count: n + 1)
        var cuts = [Int](repeating: 0, count: n + 1)
        for t in 0..<n {
            let frame = run.lowerBound + t
            let row = (t % minimum) * states
            let begin = t + 1 - minimum
            var restart = Double.infinity
            if begin >= minimum {
                let b = run.lowerBound + begin
                let low = min(level[b - 4], level[b - 3], level[b - 2])
                let after = (level[b] + level[b + 1] + level[b + 2]) / 3
                let rise = (after - low - 3).clamped(0, 12) / 12
                // A deep, brief dip in level articulates the same pitch again.
                var fee = 4.8 - 3 * rise
                if b >= 6 && min(after, max(level[b - 6], level[b - 5])) - low > 22 { fee = -0.02 }
                restart = best[begin] + fee
            }
            var value = Double.infinity
            for j in 0..<states {
                let delta = pitch[frame] - hypotheses[j]
                let loss = min(1.5, delta * delta)
                recent[j] += loss - rows[row + j]
                rows[row + j] = loss
                cost[j] += loss
                if restart + recent[j] < cost[j] {
                    cost[j] = restart + recent[j]
                    position[j] = begin
                }
                if cost[j] < value {
                    value = cost[j]
                    cuts[t + 1] = position[j]
                }
            }
            best[t + 1] = value
        }
        var segments = [Segment]()
        var end = n
        while end > 0 {
            let start = cuts[end]
            let frames = (start + run.lowerBound)..<(end + run.lowerBound)
            let sorted = pitch[frames].sorted()
            let center = (sorted[(frames.count - 1) / 2] + sorted[frames.count / 2]) * 0.5
            segments.append(Segment(frames: frames, center: center))
            end = start
        }
        return segments.reversed()
    }

    /// The voice network misses a whistle or a sine, which lack the harmonics it expects.
    /// WORLD hears them, but it also hears a pitch in noise, so the cycles must repeat.
    private static func observations(_ pcm: [Float]) throws -> [VocalPitch.Frame] {
        let frames = try VocalPitch.track(pcm)
        var consecutive = 0
        for observation in frames {
            consecutive = observation.confidence >= voiced ? consecutive + 1 : 0
            if consecutive >= minimum { return frames }
        }
        let hz = try WorldPitch.track(pcm)
        return frames.indices.map { frame in
            let sample = frame * VocalPitch.hop
            let f = hz[min(hz.count - 1, (sample + WorldPitch.hop / 2) / WorldPitch.hop)]
            let unvoiced = VocalPitch.Frame(hz: frames[frame].hz, confidence: 0)
            guard (ORB_SUNG_MIN...ORB_SUNG_MAX).contains(f) else { return unvoiced }
            let lag = Int((Double(Session.rate) / f).rounded())
            let a = max(0, sample - VocalPitch.hop)
            let b = min(pcm.count - lag, sample + VocalPitch.hop)
            guard b - a > lag else { return unvoiced }
            let block = pcm[a..<b]
            let delayed = pcm[(a + lag)..<(b + lag)]
            let power = vDSP.sumOfSquares(block) + vDSP.sumOfSquares(delayed)
            let correlation = 2 * vDSP.dot(block, delayed)
            guard power > Float(b - a) * 2e-6, correlation > power * 0.94 else { return unvoiced }
            return VocalPitch.Frame(hz: f, confidence: 1)
        }
    }

    static func tones(_ pcm: [Float], peak: Double) throws -> [Tone] {
        let observations = try observations(pcm)
        let pitch = observations.map { 69 + 12 * log2($0.hz / 440) }
        guard pitch.allSatisfy({ $0.isFinite && (0...127).contains($0) }) else {
            throw StudioError.message("Could not measure the sung pitch.")
        }
        let energy = observations.indices.map { index -> Double in
            let sample = index * VocalPitch.hop
            let a = max(0, sample - VocalPitch.hop)
            let b = min(pcm.count, sample + VocalPitch.hop)
            return Double(vDSP.rootMeanSquare(pcm[a..<b]))
        }
        let level = energy.map { 20 * log10($0 + 1e-7) }
        var cursor = 0
        var result = [Tone]()
        while cursor < observations.count {
            try Task.checkCancellation()
            let first = cursor
            while cursor < observations.count && observations[cursor].confidence >= voiced { cursor += 1 }
            for note in split(first..<cursor, pitch: pitch, level: level) {
                let start = note.frames.lowerBound
                let end = note.frames.upperBound
                let maxLevel = max(energy[note.frames].max() ?? 0, 1e-6)
                let count = min(Expression.maxPoints, note.frames.count)
                var curve = [Expression]()
                for k in 0..<count {
                    let i = start + (note.frames.count - 1) * k / (count - 1)
                    let a = max(start, i - 1)
                    let b = min(end - 1, i + 1)
                    let center = note.center
                    func bend(_ j: Int) -> Double {
                        let amount = pitch[j] - center
                        return abs(amount) > 2.0 ? 0 : amount
                    }
                    let cents = 100 * (0.2 * bend(a) + 0.6 * bend(i) + 0.2 * bend(b))
                    let pressure = 50 + 63 * sqrt(energy[i] / maxLevel)
                    curve.append(
                        Expression(
                            cents: Int16(cents.rounded().clamped(-180, 180)), pressure: Int16(pressure.rounded())))
                }
                result.append(
                    Tone(
                        start: Double(start) * VocalPitch.step, end: Double(end) * VocalPitch.step - 0.006,
                        midi: note.center, level: min(1, maxLevel / peak), expression: curve))
            }
            cursor += 1
        }
        return result
    }
}
