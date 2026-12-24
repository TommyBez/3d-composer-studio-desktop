import Accelerate
import CStudio
import CoreML
import Foundation
import Synchronization

/// Native inference for the SwiftF0 0.3.0 pitch tracker by Lars Nieradzik.
/// Three log-frequency projections, one 16 ms hop, one monophonic pitch.
package enum VocalPitch {
    package struct Frame: Sendable {
        package var hz: Double
        package var confidence: Double
    }
    private static let frame = 256  // 16 ms at 16 kHz
    static let hop = frame * Decimator.factor
    static let step = Session.seconds(frames: hop)
    private static let failure = StudioError.message("The pitch detector could not analyze this recording.")
    private static let current = Mutex<Model?>(nil)
    package static func track(_ pcm: [Float]) throws -> [Frame] {
        try infer16k(resample(pcm))
    }
    package static func resample(_ pcm: [Float]) throws -> [Float] {
        try Recording.requireAnalyzable(pcm)
        let outCount = (pcm.count + Decimator.factor - 1) / Decimator.factor
        var signal = [Float](repeating: 0, count: outCount)
        let filter = Decimator.taps
        let radius = filter.count / 2
        let block = 32_768
        var local = [Float](repeating: 0, count: block * Decimator.factor + 2 * radius)
        for i in stride(from: 0, to: outCount, by: block) {
            try Task.checkCancellation()
            let n = min(block, outCount - i)
            let first = i * Decimator.factor - radius
            let end = first + n * Decimator.factor + 2 * radius
            let lower = max(0, first)
            let upper = min(end, pcm.count)
            local.withUnsafeMutableBufferPointer { dest in
                let base = dest.baseAddress!
                if first < 0 { base.update(repeating: 0, count: -first) }
                pcm.withUnsafeBufferPointer { src in
                    base.advanced(by: lower - first).update(from: src.baseAddress! + lower, count: upper - lower)
                }
                if upper < end { base.advanced(by: upper - first).update(repeating: 0, count: end - upper) }
                signal.withUnsafeMutableBufferPointer { output in
                    vDSP_desamp(
                        base, Decimator.factor, filter, output.baseAddress! + i, vDSP_Length(n),
                        vDSP_Length(filter.count))
                }
            }
        }
        return signal
    }

    package static func infer16k(_ signal: [Float]) throws -> [Frame] {
        guard signal.count >= frame && signal.count <= Recording.maxFrames / Decimator.factor else { throw failure }
        let n = signal.count / frame
        var result = [Frame]()
        result.reserveCapacity(n)
        // The network sees seven neighboring hops. Each window carries eight more on both sides.
        let margin = 8
        let step = 512 - 2 * margin
        for first in stride(from: 0, to: n, by: step) {
            try Task.checkCancellation()
            let end = min(n, first + step)
            let region = max(0, first - margin)..<min(n, end + margin)
            let readings = try autoreleasepool {
                try current.withLock { value in
                    if value == nil { value = try Model() }
                    guard let model = value else { throw failure }
                    return try model.run(signal, region)
                }
            }
            result.append(contentsOf: readings[(first - region.lowerBound)..<(end - region.lowerBound)])
        }
        return result
    }

    private struct Reader {
        var data: Data
        var cursor = 0
        mutating func next<T: BitwiseCopyable>(_ n: Int, _ type: T.Type) throws -> [T] {
            let width = MemoryLayout<T>.size
            guard n >= 0, n <= 4096, data.count - cursor >= n * width else { throw failure }
            defer { cursor += n * width }
            return data.withUnsafeBytes { bytes in
                (0..<n).map { bytes.loadUnaligned(fromByteOffset: cursor + $0 * width, as: type) }
            }
        }
    }

    private final class FilterBank {
        let window: [Float]
        let index: [UInt32]
        let weight: [Float]
        let scale: vDSP_Length
        let setup: FFTSetup
        init(_ reader: inout Reader, windowSize: Int) throws {
            let shape = try reader.next(2, UInt32.self)
            guard shape[0] == windowSize && (1...4096).contains(shape[1]) else { throw failure }
            window = try reader.next(windowSize, Float.self)
            index = try reader.next(Int(shape[1]), UInt32.self)
            weight = try reader.next(Int(shape[1]), Float.self)
            guard index.allSatisfy({ Int($0) < 128 * (windowSize / 2 + 1) }) else { throw failure }
            scale = vDSP_Length(windowSize.trailingZeroBitCount)
            guard let plan = vDSP_create_fftsetup(scale, FFTRadix(kFFTRadix2)) else { throw failure }
            setup = plan
        }
        deinit { vDSP_destroy_fftsetup(setup) }
        func project(_ signal: [Float], range: Range<Int>, into out: UnsafeMutablePointer<Float>) {
            let size = window.count
            let half = size / 2
            var real = [Float](repeating: 0, count: size)
            var imag = real
            var magnitude = real
            var bands = [Float](repeating: 0, count: 128)
            var count = Int32(bands.count)
            for (j, position) in range.enumerated() {
                let origin = position * VocalPitch.frame - half
                let a = max(0, origin)
                let b = min(signal.count, origin + size)
                real.withUnsafeMutableBufferPointer { rp in
                    imag.withUnsafeMutableBufferPointer { ip in
                        let r = rp.baseAddress!
                        let im = ip.baseAddress!
                        im.update(repeating: 0, count: size)
                        if origin < 0 { r.update(repeating: 0, count: -origin) }
                        if b < origin + size {
                            r.advanced(by: b - origin).update(repeating: 0, count: size - b + origin)
                        }
                        signal.withUnsafeBufferPointer { source in
                            window.withUnsafeBufferPointer { taper in
                                vDSP_vmul(
                                    source.baseAddress! + a, 1, taper.baseAddress! + (a - origin), 1,
                                    r + (a - origin), 1, vDSP_Length(b - a))
                            }
                        }
                        var complex = DSPSplitComplex(realp: r, imagp: im)
                        vDSP_fft_zip(setup, &complex, 1, scale, FFTDirection(FFT_FORWARD))
                        vDSP_zvabs(&complex, 1, &magnitude, 1, vDSP_Length(half + 1))
                    }
                }
                bands.withUnsafeMutableBufferPointer { buffer in
                    buffer.update(repeating: 1e-8)
                    for k in index.indices {
                        let bin = Int(index[k])
                        buffer[bin & 127] += weight[k] * magnitude[bin >> 7]
                    }
                    vvlogf(buffer.baseAddress!, buffer.baseAddress!, &count)
                }
                for k in bands.indices { out[k * range.count + j] = bands[k] }
            }
        }
    }

    private final class Model {
        let banks: [FilterBank]
        let frequencies: [Double]
        let net: MLModel
        init() throws {
            let folder = Assets.url("Models")
            var reader = Reader(data: try Data(contentsOf: folder.appendingPathComponent("Filters.bin")))
            guard try reader.next(8, UInt8.self) == Array("ORB-F001".utf8) else { throw failure }
            banks = try [1024, 2048, 512].map { try FilterBank(&reader, windowSize: $0) }
            frequencies = try reader.next(95, Double.self)
            guard reader.cursor == reader.data.count, frequencies.allSatisfy(\.isFinite) else { throw failure }
            let url = try Assets.model("SwiftF0")
            let config = MLModelConfiguration()
            // Small, variably sized CPU predictions avoid per-shape GPU
            // specialization stalls and never compete with the Metal renderer.
            config.computeUnits = .cpuOnly
            net = try MLModel(contentsOf: url, configuration: config)
        }
        func run(_ signal: [Float], _ range: Range<Int>) throws -> [Frame] {
            let n = range.count
            let tensor = try MLMultiArray(shape: [1, 3, 128, NSNumber(value: n)], dataType: .float32)
            try tensor.withUnsafeMutableBufferPointer(ofType: Float.self) { values, strides in
                guard let start = values.baseAddress, strides[3] == 1, strides[2] == n, strides[1] == n * 128 else {
                    throw failure
                }
                for (i, bank) in banks.enumerated() {
                    bank.project(signal, range: range, into: start + i * strides[1])
                }
            }
            let features = try MLDictionaryFeatureProvider(dictionary: ["features": tensor])
            let result = try net.prediction(from: features)
            guard let scores = result.featureValue(for: "scores")?.multiArrayValue,
                let certainty = result.featureValue(for: "confidence")?.multiArrayValue,
                scores.shape.map(\.intValue) == [1, 95, n], certainty.count == n
            else { throw failure }
            let row = scores.strides[1].intValue
            let col = scores.strides[2].intValue
            let stride = certainty.strides.last!.intValue
            let low = frequencies.firstIndex { $0 >= log(ORB_SUNG_MIN) } ?? 0
            let high = frequencies.lastIndex { $0 <= log(ORB_SUNG_MAX) } ?? 94
            return scores.withUnsafeBufferPointer(ofType: Float.self) { logits in
                certainty.withUnsafeBufferPointer(ofType: Float.self) { c in
                    var frames = [Frame]()
                    frames.reserveCapacity(n)
                    for i in 0..<n {
                        let base = i * col
                        var winner = 0
                        var best = low
                        for j in 1...94 {
                            let s = logits[base + j * row]
                            if s > logits[base + winner * row] { winner = j }
                            if j >= low && j <= high && s > logits[base + best * row] { best = j }
                        }
                        // Local softmax over one neighboring pitch bin on each
                        // side, interpolated in log frequency, as in SwiftF0.
                        var total = 0.0
                        var sum = 0.0
                        for j in max(low, best - 1)...min(high, best + 1) {
                            let p = exp(Double(logits[base + j * row] - logits[base + best * row]))
                            total += p
                            sum += p * frequencies[j]
                        }
                        let start = (range.lowerBound + i) * VocalPitch.frame
                        let silent = !signal[start..<(start + VocalPitch.frame)].contains { abs($0) >= 0.001 }
                        let confidence = silent || winner < low || winner > high ? 0 : Double(c[i * stride])
                        frames.append(Frame(hz: exp(sum / total), confidence: confidence))
                    }
                    return frames
                }
            }
        }
    }
}
