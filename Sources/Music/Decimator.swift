import Accelerate

/// To 16 kHz, the rate of the speech and pitch models and of the cloud recognizer.
package struct Decimator: Sendable {
    static let factor = 3
    static let rate = Session.rate / factor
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
    private(set) var history = [Float](repeating: 0, count: taps.count - 1)
    package init() {}

    package mutating func push(_ pcm: [Float]) -> [Float] {
        let kernel = Self.taps
        let window = history + pcm
        let n = max(0, (window.count - kernel.count + Self.factor) / Self.factor)
        guard n > 0 else {
            history = window
            return []
        }
        var out = [Float](repeating: 0, count: n)
        vDSP_desamp(window, Self.factor, kernel, &out, vDSP_Length(n), vDSP_Length(kernel.count))
        history = Array(window.dropFirst(n * Self.factor))
        return out
    }
}
