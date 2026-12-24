import Accelerate
import CoreML
import Foundation

enum VoiceFilter {
    static let taps: [Float] = {
        // A 193-tap Blackman window suppresses high-frequency playback
        // leaking into speech through aliasing during 3:1 decimation.
        let cutoff = 0.157
        var f = [Double]()
        for j in -96...96 {
            let x = Double(j) * Double.pi
            let sinc = j == 0 ? 2 * cutoff : sin(2 * cutoff * x) / x
            let blackman = 0.42 + 0.5 * cos(x / 96) + 0.08 * cos(2 * x / 96)
            f.append(sinc * blackman)
        }
        let total = f.reduce(0, +)
        return f.map { Float($0 / total) }
    }()
}

/// One recurrent Silero VAD state per listening session. Consumed on the
/// serial capture queue. Never created for vocal, rhythm or melodic takes.
package final class SpeechActivity {
    package struct Packet: Sendable {
        package let samples: [Float]
        package let probability: Float
    }

    private let network: MLModel
    private var hidden, cell: MLMultiArray
    private var input = [Float]()
    private var history = SpeechActivity.initialHistory
    package static var initialHistory: [Float] { [Float](repeating: 0, count: VoiceFilter.taps.count - 1) }
    private var context = [Float](repeating: 0, count: 64)
    package static let frame = 1536  // 32 ms at the capture rate

    package init() throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        network = try MLModel(contentsOf: Assets.model("Silero"), configuration: config)
        func zeroState() throws -> MLMultiArray {
            let state = try MLMultiArray(shape: [1, 128], dataType: .float32)
            state.withUnsafeMutableBufferPointer(ofType: Float.self) { a, _ in a.update(repeating: 0) }
            return state
        }
        hidden = try zeroState()
        cell = try zeroState()
    }

    /// The speech stream and the detector share the same 48 to 16 kHz
    /// antialias filter. Carry its history across arbitrarily sized packets.
    package static func decimate(_ pcm: [Float], history: inout [Float]) -> [Float] {
        let kernel = VoiceFilter.taps
        let window = history + pcm
        let n = max(0, (window.count - kernel.count + 3) / 3)
        guard n > 0 else {
            history = window
            return []
        }
        var out = [Float](repeating: 0, count: n)
        vDSP_desamp(window, 3, kernel, &out, vDSP_Length(n), vDSP_Length(kernel.count))
        history = Array(window.dropFirst(n * 3))
        return out
    }

    package func consume(_ samples: [Float]) throws -> [Packet] {
        input.append(contentsOf: samples)
        var packets = [Packet]()
        var offset = 0
        while input.count >= offset + Self.frame {
            let pcm = Array(input[offset..<(offset + Self.frame)])
            let values = Self.decimate(pcm, history: &history)
            let score = try probability(values)
            packets.append(Packet(samples: pcm, probability: score))
            offset += Self.frame
        }
        if offset > 0 { input.removeFirst(offset) }
        return packets
    }

    package func probability(_ samples: [Float]) throws -> Float {
        try autoreleasepool {
            guard samples.count == 512 else { throw StudioError.message("Incomplete speech packet.") }
            let features = try MLMultiArray(shape: [1, 1, 576], dataType: .float32)
            features.withUnsafeMutableBufferPointer(ofType: Float.self) { dest, _ in
                _ = dest.update(from: context + samples)
            }
            context = Array(samples.suffix(64))
            let inputs = try MLDictionaryFeatureProvider(dictionary: [
                "audio": features, "hidden": hidden, "cell": cell,
            ])
            let result = try network.prediction(from: inputs)
            guard let p = result.featureValue(for: "probability")?.multiArrayValue,
                let nextH = result.featureValue(for: "nextHidden")?.multiArrayValue,
                let nextC = result.featureValue(for: "nextCell")?.multiArrayValue,
                p.count == 1 && nextH.count == 128 && nextC.count == 128
            else {
                throw StudioError.message("The speech detector returned an incomplete result.")
            }
            hidden = nextH
            cell = nextC
            return p[0].floatValue
        }
    }
}
