import Accelerate
import Foundation

/// Turn a continuous, monophonic performance into editable notes. A brief
/// slide should live inside a note as a bend. A held change of pitch or a
/// clearly articulated syllable should establish a new note instead.
enum Phrase {
    private static let hop = 0.016
    private static let minimum = 4  // 64 ms of voiced evidence
    struct Segment {
        var frames: Range<Int>
        var center: Double
    }

    /// The best ending at each time is the cheaper of extending an
    /// existing note or starting a new one with at least 'minimum' frames.
    /// Keep a running sum per pitch hypothesis and only four rows of losses.
    /// Memory is linear in the phrase length, even for sustained notes.
    private static func split(_ run: Range<Int>, pitch: [Double], level: [Double]) -> [Segment] {
        let n = run.count
        guard n >= minimum else { return [] }
        let voiced = pitch[run]
        let floorPitch = Int(floor(voiced.min()! * 3))
        let top = Int(ceil(voiced.max()! * 3))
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
                // A fresh attack lowers the cost of a new note. A deep,
                // bounded dip in energy can rearticulate the same pitch.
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
            // Use the unquantized center, never the DP lattice, for tuning.
            let sorted = pitch[frames].sorted()
            let center = (sorted[(frames.count - 1) / 2] + sorted[frames.count / 2]) * 0.5
            segments.append(Segment(frames: frames, center: center))
            end = start
        }
        return segments.reversed()
    }

    /// A whistle or sine-like synthesizer can lack the harmonic structure
    /// expected by a voice network. Only when it finds no usable sung note,
    /// check for strongly periodic cycles against an independent DIO estimate.
    /// A low confidence guess alone must never turn room noise into MIDI.
    private static func observations(_ pcm: [Float]) throws -> [VocalPitch.Frame] {
        let frames = try VocalPitch.track(pcm)
        var consecutive = 0
        for observation in frames {
            consecutive = observation.confidence >= 0.7 ? consecutive + 1 : 0
            if consecutive >= minimum { return frames }
        }
        let hz = try Singing.pitch(pcm)
        return frames.indices.map { frame in
            let sample = frame * 768
            let f = hz[min(hz.count - 1, (sample + 120) / 240)]
            let unvoiced = VocalPitch.Frame(hz: frames[frame].hz, confidence: 0)
            guard (62...1200).contains(f) else { return unvoiced }
            let lag = Int((48000 / f).rounded())
            let a = max(0, sample - 768)
            let b = min(pcm.count - lag, sample + 768)
            guard b - a > lag else { return unvoiced }
            let block = pcm[a..<b]
            let delayed = pcm[(a + lag)..<(b + lag)]
            let power = vDSP.sumOfSquares(block) + vDSP.sumOfSquares(delayed)
            let correlation = 2 * vDSP.dot(block, delayed)
            guard power > Float(b - a) * 2e-6, correlation > power * 0.94 else { return unvoiced }
            return VocalPitch.Frame(hz: f, confidence: 1)
        }
    }

    static func tones(_ pcm: [Float], peak: Double) throws -> [Singing.Tone] {
        let observations = try observations(pcm)
        let pitch = observations.map { 69 + 12 * log2($0.hz / 440) }
        guard pitch.allSatisfy({ $0.isFinite && (0...127).contains($0) }) else {
            throw StudioError.message("Could not measure the sung pitch.")
        }
        let energy = observations.indices.map { index -> Double in
            let sample = index * 768
            let a = max(0, sample - 768)
            let b = min(pcm.count, sample + 768)
            return Double(vDSP.rootMeanSquare(pcm[a..<b]))
        }
        let level = energy.map { 20 * log10($0 + 1e-7) }
        var cursor = 0
        var result = [Singing.Tone]()
        while cursor < observations.count {
            try Task.checkCancellation()
            let first = cursor
            while cursor < observations.count && observations[cursor].confidence >= 0.7 { cursor += 1 }
            for note in split(first..<cursor, pitch: pitch, level: level) {
                let start = note.frames.lowerBound
                let end = note.frames.upperBound
                let maxLevel = max(energy[note.frames].max() ?? 0, 1e-6)
                let count = min(64, note.frames.count)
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
                    // Smooth frame jitter without flattening the vibrato.
                    let cents = 100 * (0.2 * bend(a) + 0.6 * bend(i) + 0.2 * bend(b))
                    let pressure = 50 + 63 * sqrt(energy[i] / maxLevel)
                    curve.append(
                        Expression(
                            cents: Int16(cents.rounded().clamped(-180, 180)), pressure: Int16(pressure.rounded())))
                }
                result.append(
                    Singing.Tone(
                        start: Double(start) * hop, end: Double(end) * hop - 0.006, midi: note.center,
                        level: min(1, maxLevel / peak), expression: curve))
            }
            cursor += 1
        }
        return result
    }
}
