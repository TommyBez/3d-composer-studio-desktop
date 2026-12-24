import Foundation
import LabSupport
import Music

/// Written by Benchmarks/detection.py prepare.
private struct DetectionSet: Decodable {
    struct Fixture: Decodable {
        let name: String
        /// Whether the commands are in this file. Without them the gate must stay closed.
        let speech: Bool
        /// Keep the native input and scores of this fixture for detection.py parity.
        let parity: Bool
    }
    /// Start and end of each spoken command, in seconds.
    let commands: [[Double]]
    let fixtures: [Fixture]
}

private struct GateTrace {
    var gate = SpeechGate()
    var stream = [Float]()
    var position = 0
    var spans = [(start: Double, end: Double)]()

    mutating func process(_ samples: [Float], probability: Float) throws {
        position += samples.count
        let packet = gate.process(samples, probability: probability, continuous: true)
        stream += packet.data
        guard packet.finished else { return }
        let pcm = gate.finish()
        guard stream == pcm else { throw StudioError.message("Command packets differ from capture.") }
        stream.removeAll()
        spans.append((Session.seconds(frames: position - pcm.count), Session.seconds(frames: position)))
    }

    func score(_ expected: [[Double]]) -> (complete: Int, medianTail: Double) {
        let pairs = zip(expected, spans)
        let complete = pairs.filter { label, s in
            s.start <= label[0] + 0.01 && s.start > label[0] - 0.65 && s.end >= label[1] - 0.01
                && s.end < label[1] + 1.2
        }
        let tails = pairs.map { ($1.end - $0[1]) * 1000 }.sorted()
        return (
            complete.count, tails.isEmpty ? 0 : (tails[(tails.count - 1) / 2] + tails[tails.count / 2]) / 2
        )
    }
}

extension Lab {
    static func detection() throws {
        let dir = URL(fileURLWithPath: ".build/detection")
        func floats(_ name: String) throws -> [Float] {
            try Data(contentsOf: dir.appendingPathComponent(name))
                .withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
        }
        let set: DetectionSet = try readJSON(dir.appendingPathComponent("fixtures.json").path)
        var successful = true
        for fixture in set.fixtures {
            let samples = try floats(fixture.name + ".f32")
            let expected = fixture.speech ? set.commands : []
            let start = ContinuousClock.now
            let model = try SpeechActivity()
            let load = (ContinuousClock.now - start) / .milliseconds(1)
            var trace = GateTrace()
            var scores = [Float]()
            var timings = [Double]()
            var offset = 0
            var index = 0
            let bufferSizes = [480, 1024, 211, 256, 512, 1952, 863]
            while offset < samples.count {
                let limit = min(samples.count, offset + bufferSizes[index % bufferSizes.count])
                let x = Array(samples[offset..<limit])
                let tic = ContinuousClock.now
                let packets = try model.consume(x)
                if !packets.isEmpty { timings.append((ContinuousClock.now - tic) / .milliseconds(1)) }
                for p in packets {
                    scores.append(p.probability)
                    try trace.process(p.samples, probability: p.probability)
                }
                offset = limit
                index += 1
            }
            if fixture.parity {
                var decimator = Decimator()
                let input = decimator.push(Array(samples.prefix(trace.position)))
                try input.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent("native.pcm")) }
                try scores.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent("native.dat")) }
            }
            let (complete, tail) = trace.score(expected)
            print(
                fixture.name, "silero", trace.spans.count, "complete", complete, "expected", expected.count,
                String(
                    format: "end median %.1f ms p99 compute %.3f ms load %.1f ms", tail, Percentiles(timings)[99],
                    load))
            if complete != expected.count || trace.spans.count != expected.count || trace.gate.speaking {
                successful = false
            }
            // Run the same gate on the original ONNX model, once detection.py reference has scored the fixture.
            let reference = fixture.name + ".scores"
            if FileManager.default.fileExists(atPath: dir.appendingPathComponent(reference).path) {
                var trace = GateTrace()
                for (i, probability) in try floats(reference).enumerated() {
                    let frame = (i * SpeechActivity.frame..<(i + 1) * SpeechActivity.frame)
                        .clamped(to: samples.indices)
                    try trace.process(Array(samples[frame]), probability: probability)
                }
                let (complete, tail) = trace.score(expected)
                print(
                    fixture.name, "onnx", trace.spans.count, "complete", complete, "expected", expected.count,
                    String(format: "end median %.1f ms", tail))
            }
        }
        guard successful else { throw StudioError.message("Some microphone commands were incomplete.") }
    }
}
