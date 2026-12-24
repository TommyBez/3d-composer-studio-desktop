import CoreML
import Foundation

/// Silero VAD. The network is recurrent, so its state lasts for one listening session.
package final class SpeechActivity {
    package struct Packet: Sendable {
        package let samples: [Float]
        package let probability: Float
    }

    private let network: MLModel
    private var hidden, cell: MLMultiArray
    private var input = [Float]()
    private var decimator = Decimator()
    private var context = [Float](repeating: 0, count: overlap)
    /// The network reads 32 ms at 16 kHz, after the end of the previous window.
    private static let window = 512
    private static let overlap = 64
    private static let units = 128
    package static let frame = window * Decimator.factor

    package init() throws {
        let config = MLModelConfiguration()
        config.computeUnits = .cpuOnly
        network = try MLModel(contentsOf: Assets.model("Silero"), configuration: config)
        func zeroState() throws -> MLMultiArray {
            let state = try MLMultiArray(shape: [1, NSNumber(value: Self.units)], dataType: .float32)
            state.withUnsafeMutableBufferPointer(ofType: Float.self) { a, _ in a.update(repeating: 0) }
            return state
        }
        hidden = try zeroState()
        cell = try zeroState()
    }

    package func consume(_ samples: [Float]) throws -> [Packet] {
        input.append(contentsOf: samples)
        var packets = [Packet]()
        var offset = 0
        while input.count >= offset + Self.frame {
            let pcm = Array(input[offset..<(offset + Self.frame)])
            let values = decimator.push(pcm)
            let score = try probability(values)
            packets.append(Packet(samples: pcm, probability: score))
            offset += Self.frame
        }
        if offset > 0 { input.removeFirst(offset) }
        return packets
    }

    package func probability(_ samples: [Float]) throws -> Float {
        try autoreleasepool {
            guard samples.count == Self.window else { throw StudioError.message("Incomplete speech packet.") }
            let features = try MLMultiArray(
                shape: [1, 1, NSNumber(value: Self.overlap + Self.window)], dataType: .float32)
            features.withUnsafeMutableBufferPointer(ofType: Float.self) { dest, _ in
                _ = dest.update(from: context + samples)
            }
            context = Array(samples.suffix(Self.overlap))
            let inputs = try MLDictionaryFeatureProvider(dictionary: [
                "audio": features, "hidden": hidden, "cell": cell,
            ])
            let result = try network.prediction(from: inputs)
            guard let p = result.featureValue(for: "probability")?.multiArrayValue,
                let nextH = result.featureValue(for: "nextHidden")?.multiArrayValue,
                let nextC = result.featureValue(for: "nextCell")?.multiArrayValue,
                p.count == 1 && nextH.count == Self.units && nextC.count == Self.units
            else {
                throw StudioError.message("The speech detector returned an incomplete result.")
            }
            hidden = nextH
            cell = nextC
            return p[0].floatValue
        }
    }
}
