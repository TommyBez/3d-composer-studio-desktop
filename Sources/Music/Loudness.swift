import Accelerate
import Foundation

/// Offline stereo measurement for the engine's fixed 48 kHz sample rate.
/// ITU-R BS.1770-5 Annex 1, tables 1 and 2. True peak uses a 4x
/// windowed-sinc estimate. This is a production aid, not a certified meter.
package struct Loudness: Sendable {
    package let integrated: Double?
    package let peak: Double?
    package var description: String {
        guard let integrated, let peak else { return "Below loudness gate" }
        return String(format: "%.1f LUFS · %.1f dBTP", integrated, peak)
    }

    private struct Weight {
        var pre1 = 0.0, pre2 = 0.0, sub1 = 0.0, sub2 = 0.0
        mutating func process(_ sample: Float) -> Double {
            let input = Double(sample)
            let high = 1.53512485958697 * input + pre1
            pre1 = -2.69169618940638 * input + 1.69065929318241 * high + pre2
            pre2 = 1.19839281085285 * input - 0.73248077421585 * high
            let out = high + sub1
            sub1 = -2 * high + 1.99004745483398 * out + sub2
            sub2 = high - 0.99007225036621 * out
            return out
        }
    }
    private static let interpolation: [[Float]] = (1...3)
        .map { phase in
            let taps = (0..<48)
                .map { index -> Double in
                    let x = (Double(index - 23) - Double(phase) / 4) * Double.pi
                    let window = 0.42 + 0.5 * cos(x / 24) + 0.08 * cos(2 * x / 24)
                    return sin(x) / x * window
                }
            let norm = taps.reduce(0, +)
            return taps.map { Float($0 / norm) }
        }
    fileprivate static let step = 48
    /// Retain the greater intersample peak from either channel for each
    /// millisecond. Only an explicitly targeted export needs this envelope.
    private static func maximum(_ samples: [Float], wrap: Bool, peaks: inout [Float]) throws -> Double {
        var peak = vDSP.maximumMagnitude(samples)
        let count = samples.count
        let block = step * 1024
        var source = [Float](repeating: 0, count: block + 47)
        var result = [Float](repeating: 0, count: block)
        var highest = [Float](repeating: 0, count: block)
        for start in stride(from: 0, to: count, by: block) {
            try Task.checkCancellation()
            let n = min(block, count - start)
            for i in 0..<(n + 47) {
                let j = start - 23 + i
                if j >= 0 && j < count {
                    source[i] = samples[j]
                } else {
                    source[i] = wrap ? samples[(j % count + count) % count] : 0
                }
            }
            if !peaks.isEmpty {
                for i in 0..<n { highest[i] = abs(samples[start + i]) }
            }
            for kernel in interpolation {
                vDSP_desamp(source, 1, kernel, &result, vDSP_Length(n), 48)
                peak = max(peak, vDSP.maximumMagnitude(result[..<n]))
                if !peaks.isEmpty {
                    highest.withUnsafeMutableBufferPointer { a in
                        vDSP_vmaxmg(a.baseAddress!, 1, result, 1, a.baseAddress!, 1, vDSP_Length(n))
                    }
                }
            }
            if !peaks.isEmpty {
                for j in stride(from: 0, to: n, by: step) {
                    let i = (start + j) / step
                    peaks[i] = max(peaks[i], vDSP.maximumMagnitude(highest[j..<min(n, j + step)]))
                }
            }
        }
        return Double(peak)
    }
    package init(_ audio: RenderedAudio, seamless: Bool = false) throws {
        var skip = [Float]()
        try self.init(audio, seamless: seamless, peaks: &skip)
    }
    fileprivate init(_ audio: RenderedAudio, seamless: Bool, peaks: inout [Float]) throws {
        guard audio.frames > 0, audio.left.count == audio.right.count else {
            throw StudioError.message("Choose a non-empty stereo mix.")
        }
        var l = Weight()
        var r = Weight()
        var history = [Double](repeating: 0, count: 4)
        var blocks = [Double]()
        // 400 ms windows at a 100 ms hop. Pad only a sub-400 ms clip.
        let hops = max(4, audio.frames / 4800)
        let absolute = pow(10.0, (-70 + 0.691) / 10.0)
        for j in 0..<hops {
            try Task.checkCancellation()
            var energy = 0.0
            let start = j * 4800
            for i in start..<(start + 4800) {
                let left = l.process(i < audio.frames ? audio.left[i] : 0)
                let right = r.process(i < audio.frames ? audio.right[i] : 0)
                energy += left * left + right * right
            }
            guard energy.isFinite else { throw StudioError.message("The mix contains invalid samples.") }
            history[j % 4] = energy
            if j >= 3 {
                let mean = history.reduce(0, +) / 19200
                if mean > absolute { blocks.append(mean) }
            }
        }
        if !blocks.isEmpty {
            let gate = blocks.reduce(0, +) / Double(blocks.count) * 0.1
            let audible = blocks.filter { $0 > gate }
            integrated = -0.691 + 10 * log10(audible.reduce(0, +) / Double(audible.count))
        } else {
            integrated = nil
        }
        let maxLeft = try Self.maximum(audio.left, wrap: seamless, peaks: &peaks)
        let maximum = try max(maxLeft, Self.maximum(audio.right, wrap: seamless, peaks: &peaks))
        peak = maximum > 0 ? 20 * log10(maximum) : nil
    }
}

/// A linked stereo look-ahead envelope for a delivery loudness request.
/// Work in dB at 1 ms boundaries and interpolate linear gain per sample.
/// Both ends of every interval respect its highest reconstructed peak.
private struct DeliveryGain {
    let peaks: [Float]
    let seamless: Bool
    let ceiling: Double

    func envelope(_ gain: Double) throws -> [Float] {
        let limit = Float(pow(10, (ceiling - gain) / 20))
        var reduction = [Float](repeating: 0, count: peaks.count)
        for i in peaks.indices where peaks[i] > limit {
            reduction[i] = 20 * log10(peaks[i] / limit)
        }
        // Six milliseconds of anticipation for a 3 dB excursion. A second
        // pass propagates the end of a loop back through the downbeat.
        var current: Float = 0
        for _ in 0..<(seamless ? 2 : 1) {
            for i in reduction.indices.reversed() {
                current = max(reduction[i], current - 0.5)
                reduction[i] = current
            }
        }
        try Task.checkCancellation()
        // 35 ms release time constant. Use the same envelope on both sides
        // of a loop so its join cannot introduce a stereo level jump.
        current = 0
        for _ in 0..<(seamless ? 2 : 1) {
            for i in reduction.indices {
                current = max(reduction[i], current * 0.972)
                reduction[i] = current
            }
        }
        var prior = seamless ? reduction.last! : reduction[0]
        var result = [Float](repeating: 1, count: peaks.count + 1)
        for i in reduction.indices {
            result[i] = pow(10, (Float(gain) - max(prior, reduction[i])) / 20)
            prior = reduction[i]
        }
        result[peaks.count] = seamless ? result[0] : pow(10, (Float(gain) - prior) / 20)
        return result
    }
}
extension RenderedAudio {
    /// An untouched mix never enters this path. Use plain gain if it fits.
    /// Never shave more than 6 dB off an isolated transient, or chase more
    /// than 1.25 LU lost to limiting a dense mix.
    package mutating func match(_ target: Double, seamless: Bool, ceiling: Double = -1) throws -> Loudness {
        guard (-36 ... -8).contains(target), (-6 ... -0.5).contains(ceiling) else {
            throw StudioError.message("Choose a valid loudness target.")
        }
        let step = Loudness.step
        var peaks = [Float](repeating: 0, count: (frames + step - 1) / step)
        var meter = try Loudness(self, seamless: seamless, peaks: &peaks)
        guard let level = meter.integrated, let peak = meter.peak else { return meter }
        let guardLevel = ceiling - 0.05
        let headroom = guardLevel - peak
        let requested = target - level
        if requested <= headroom {
            if abs(requested) < 0.001 { return meter }
            scale(requested)
            return try Loudness(self, seamless: seamless)
        }
        let plan = DeliveryGain(peaks: peaks, seamless: seamless, ceiling: guardLevel)
        let maximum = min(headroom + 6, requested + 1.25)
        var drive = min(requested, maximum)
        var previous: [Float]?
        // The BS.1770 gate can move after a transient changes. Correct the
        // measured result with the ratio of two envelopes, never by applying
        // another compressor or retaining another full-length copy of the mix.
        for _ in 0..<5 {
            try Task.checkCancellation()
            var next = try plan.envelope(drive)
            if frames % step != 0 {
                let last = next.count - 1
                let common = min(next[last], next[last - 1])
                next[last - 1] = common
                next[last] = common
                if seamless { next[0] = common }
            }
            for i in peaks.indices {
                if i % 1024 == 0 { try Task.checkCancellation() }
                let start = i * step
                let n = min(step, frames - start)
                let a = next[i]
                let b = (next[i + 1] - a) / Float(n)
                let old = previous?[i] ?? 1
                let slope = ((previous?[i + 1] ?? 1) - old) / Float(n)
                for j in 0..<n {
                    let multiplier = (a + Float(j) * b) / (old + Float(j) * slope)
                    left[start + j] *= multiplier
                    right[start + j] *= multiplier
                }
            }
            previous = next
            meter = try Loudness(self, seamless: seamless)
            let error = target - (meter.integrated ?? target)
            if abs(error) <= 0.035 || (drive >= maximum && error > 0) { break }
            drive = min(maximum, drive + error)
        }
        if let actual = meter.peak, actual > guardLevel + 0.001 {
            scale(guardLevel - actual)
            return try Loudness(self, seamless: seamless)
        }
        return meter
    }
    private mutating func scale(_ db: Double) {
        let multiplier = Float(pow(10, db / 20))
        vDSP.multiply(multiplier, left, result: &left)
        vDSP.multiply(multiplier, right, result: &right)
    }
}
