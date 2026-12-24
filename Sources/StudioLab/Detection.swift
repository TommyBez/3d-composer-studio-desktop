import Accelerate
import Foundation
import Music

extension Lab {
    /// Regression baseline, previously used by the app. It listens for a
    /// rise in RMS and therefore sees loudspeaker playback as ongoing sound.
    private static func energyBaseline(_ x: [Float]) -> Int {
        var noise: Float = 0.0016
        var waiting = 0
        var active = 0
        var silence = 0
        var heard = 0
        var open = 0
        for offset in stride(from: 0, to: x.count, by: 960) {
            let frame = x[offset..<min(offset + 960, x.count)]
            let level = vDSP.rootMeanSquare(frame)
            let voice = level > max(0.0045, noise * 2.35)
            if heard == 0 {
                waiting += frame.count
                if !voice || waiting < 3600 {
                    noise += min(0.18, Float(frame.count) / 12000) * (min(level, 0.02) - noise)
                }
                active = voice ? active + frame.count : max(0, active - frame.count)
                if active < 2304 { continue }
                open += 1
                heard = active + min(12000, waiting - active)
            } else {
                heard += frame.count
            }
            silence = voice ? 0 : silence + frame.count
            if silence >= 30_720 || heard >= 48_000 * 30 {
                heard = 0
                active = 0
                waiting = 0
                silence = 0
            }
        }
        return open
    }

    /// Simulate unaligned hardware buffers. Compare all streamed samples to
    /// the captured phrase, including the first syllable, and save local
    /// float test data for the independent ONNX parity check.
    static func detection() throws {
        let dir = URL(fileURLWithPath: ".build/detection")
        let reference = try String(contentsOf: dir.appendingPathComponent("boundaries.tsv"), encoding: .utf8)
        let times = reference.split(separator: "\n").map { $0.split(separator: "\t").compactMap { Double($0) } }
        var successful = true
        for name in ["quiet", "music15", "music6", "music0", "instrumental", "vowels"] {
            let samples = try Data(contentsOf: dir.appendingPathComponent(name + ".f32"))
                .withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            let expected = name.hasPrefix("music") || name == "quiet" ? times : []
            let start = ContinuousClock.now
            let model = try SpeechActivity()
            let load = (ContinuousClock.now - start) / .milliseconds(1)
            var gate = SpeechGate()
            var scores = [Float]()
            var timings = [Double]()
            var stream = [Float]()
            var offset = 0
            var index = 0
            var position = 0
            var spans = [(start: Double, end: Double)]()
            let sizes = [480, 1024, 211, 256, 512, 1952, 863]
            while offset < samples.count {
                let limit = min(samples.count, offset + sizes[index % sizes.count])
                let x = Array(samples[offset..<limit])
                let tic = ContinuousClock.now
                let packets = try model.consume(x)
                if !packets.isEmpty { timings.append((ContinuousClock.now - tic) / .milliseconds(1)) }
                for p in packets {
                    position += p.samples.count
                    scores.append(p.probability)
                    let packet = gate.process(p.samples, probability: p.probability, continuous: true)
                    stream += packet.data
                    if packet.finished {
                        let pcm = gate.finish()
                        guard stream == pcm else {
                            throw StudioError.message("Command packets differ from capture.")
                        }
                        stream.removeAll()
                        spans.append((Double(position - pcm.count) / 48000, Double(position) / 48000))
                    }
                }
                offset = limit
                index += 1
            }
            if name == "music6" {
                var history = SpeechActivity.initialHistory
                let input = SpeechActivity.decimate(Array(samples.prefix(position)), history: &history)
                try input.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent("native.pcm")) }
                try scores.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent("native.dat")) }
            }
            let valid = zip(expected, spans)
                .filter { label, s in
                    s.start <= label[0] + 0.01 && s.start > label[0] - 0.65 && s.end >= label[1] - 0.01
                        && s.end < label[1] + 1.2
                }
                .count
            let tails = zip(expected, spans).map { ($1.end - $0[1]) * 1000 }.sorted()
            let tail = tails.isEmpty ? 0 : (tails[(tails.count - 1) / 2] + tails[tails.count / 2]) / 2
            let old = energyBaseline(samples)
            let p99 = timings.sorted()[Int(Double(timings.count - 1) * 0.99)]
            print(
                name, "rms starts", old, "silero", spans.count, "complete", valid, "expected", expected.count,
                String(format: "end median %.1f ms p99 compute %.3f ms load %.1f ms", tail, p99, load))
            if valid != expected.count || spans.count != expected.count || gate.speaking { successful = false }
        }
        guard successful else { throw StudioError.message("Some microphone commands were incomplete.") }
    }
}
