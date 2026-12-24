import Accelerate
import CoreML
import Foundation

/// Token-and-duration transducer. Keep an instance on a dedicated actor, off the audio and UI threads.
/// NVIDIA Parakeet TDT v3, 25 languages. See fetch_speech.py for exact model revision.
final class LocalSpeech {
    let mel, encoder, decoder, joint: MLModel
    let vocabulary: [String]
    static let capacity = 240000

    init(folder: URL) throws {
        func model(_ name: String, _ compute: MLComputeUnits) throws -> MLModel {
            let config = MLModelConfiguration()
            config.computeUnits = compute
            return try MLModel(contentsOf: folder.appendingPathComponent(name + ".mlmodelc"), configuration: config)
        }
        let dictionary = try JSONDecoder()
            .decode(
                [String: String].self,
                from: Data(contentsOf: folder.appendingPathComponent("parakeet_v3_vocab.json")))
        guard dictionary.count == 8192 else { throw SpeechLabError.message("Incomplete speech vocabulary.") }
        vocabulary = (0..<dictionary.count).map { dictionary[String($0)] ?? "" }
        mel = try model("Melspectrogram_15s", .cpuOnly)
        encoder = try model("ParakeetEncoder_15s", .cpuAndNeuralEngine)
        decoder = try model("Decoder", .cpuOnly)
        joint = try model("JointDecisionv3", .cpuOnly)
    }

    /// Input is 16 kHz mono. Very long prompts are cut at low-energy word gaps.
    func transcribe(_ mono: [Float]) throws -> String {
        var offset = 0
        var words = [String]()
        while mono.count - offset > 1600 {
            var end = min(mono.count, offset + Self.capacity)
            if end < mono.count {
                var best: Float = .infinity
                for pos in stride(from: end - 800, through: end - 56000, by: -800) {
                    var peak: Float = 0
                    for x in mono[pos - 800..<pos + 800] { peak = max(peak, abs(x)) }
                    if peak < best {
                        best = peak
                        end = pos
                    }
                }
            }
            let segment = try autoreleasepool { try predict(mono[offset..<end]) }
            if !segment.isEmpty { words.append(segment) }
            offset = end
        }
        return words.joined(separator: " ")
    }

    private func predict(_ samples: ArraySlice<Float>) throws -> String {
        func array(_ dims: [NSNumber], _ type: MLMultiArrayDataType = .float32) throws -> MLMultiArray {
            let a = try MLMultiArray(shape: dims, dataType: type)
            a.withUnsafeMutableBytes { p, _ in _ = p.initializeMemory(as: UInt8.self, repeating: 0) }
            return a
        }
        func scalar(_ value: Int, token: Bool = false) throws -> MLMultiArray {
            let result = try array(token ? [1, 1] : [1], .int32)
            result[0] = NSNumber(value: value)
            return result
        }
        let pcm = try array([1, NSNumber(value: Self.capacity)])
        pcm.withUnsafeMutableBufferPointer(ofType: Float.self) { target, _ in
            _ = target.initialize(from: samples)
        }
        let features = try mel.run(["audio_signal": pcm, "audio_length": scalar(samples.count)])
        let bins = try features.output("melspectrogram")
        let n = try features.output("melspectrogram_length")
        let padded = try array([1, 128, 1501])
        guard bins.count == padded.count else {
            throw SpeechLabError.message("Unexpected dimensions in speech frontend.")
        }
        bins.transfer(to: padded)
        let encoded = try encoder.run(["audio_signal": padded, "length": n])
        let out = try encoded.output("encoder_output")
        let frames = min(188, try encoded.output("encoder_output_length")[0].intValue)
        let step = try array([1, 1024, 1])
        let length = try scalar(1)
        var hidden = try array([2, 1, 640])
        var cell = try array([2, 1, 640])
        func advance(_ token: Int) throws -> MLMultiArray {
            let features = try decoder.run([
                "targets": scalar(token, token: true), "target_length": length, "h_in": hidden, "c_in": cell,
            ])
            hidden = try features.output("h_out")
            cell = try features.output("c_out")
            return try features.output("decoder")
        }
        let blank = vocabulary.count
        var state = try advance(blank)
        var t = 0
        var bursts = 0
        var pieces = ""
        while t < frames {
            let (id, dt) = try autoreleasepool { () throws -> (Int, Int) in
                out.withUnsafeBufferPointer(ofType: Float.self) { values in
                    step.withUnsafeMutableBufferPointer(ofType: Float.self) { dest, _ in
                        let base = t * out.strides[1].intValue
                        _ = dest.update(from: values[base..<(base + 1024)])
                    }
                }
                let prediction = try joint.run(["encoder_step": step, "decoder_step": state])
                return (
                    try prediction.output("token_id")[0].intValue, try prediction.output("duration")[0].intValue
                )
            }
            if id != blank, vocabulary.indices.contains(id) {
                let piece = vocabulary[id]
                if !piece.hasPrefix("<") { pieces.append(piece) }
                state = try advance(id)
                bursts += 1
            }
            if dt > 0 || id == blank || bursts >= 8 {
                t += max(1, dt)
                bursts = 0
            }
        }
        return pieces.replacingOccurrences(of: "▁", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension MLModel {
    fileprivate func run(_ values: [String: MLMultiArray]) throws -> MLFeatureProvider {
        try prediction(from: MLDictionaryFeatureProvider(dictionary: values))
    }
}
extension MLFeatureProvider {
    fileprivate func output(_ key: String) throws -> MLMultiArray {
        guard let a = featureValue(for: key)?.multiArrayValue else {
            throw SpeechLabError.message("Missing speech output \(key).")
        }
        return a
    }
}

private enum SpeechLabError: Error { case message(String) }
