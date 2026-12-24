import Foundation
import Music

enum Vowels {
    static let song = Session(title: "Vocal lab", bpm: 120, chords: ["Dm7", "G13"])
    static let pitches = [57, 60, 60, 62, 59, 57, 55, 59]
    static let steps: [Double] = [0, 1.5, 2, 2.75, 4, 5, 5.75, 7]
    struct Notes: Encodable {
        let pitches = Vowels.pitches
        let steps = Vowels.steps
    }
    static var samples: [Float] { phrase(in: song, pitches: pitches, steps: steps) }

    static func phrase(in score: Session, pitches: [Int], steps: [Double]) -> [Float] {
        let span = score.framesPerBeat
        let offsets = steps.map { Int(($0 * span).rounded()) }
        var audio = [Float](repeating: 0, count: score.frames)
        var rnd: UInt32 = 1281
        for (i, key) in pitches.enumerated() {
            let at = offsets[i]
            let gap = (i + 1 < pitches.count ? offsets[i + 1] : score.frames) - at
            let length = max(0, gap - min(3500, gap / 5))
            let f = 440 * pow(2, Double(key - 69) / 12)
            let formant: [Double] =
                i % 3 == 0 ? [750.0, 1260, 2540] : i % 3 == 1 ? [460.0, 900, 2360] : [530.0, 1670, 2380]
            let harmonics = (1...24)
                .map { h -> Double in
                    let hz = f * Double(h)
                    let gain: Double = formant.enumerated()
                        .map { j, center -> Double in
                            let width: Double = j == 0 ? 112.0 : 238
                            return (1.0 / Double(j + 1)) * exp(-pow((hz - center) / width, 2.0))
                        }
                        .reduce(0.0, +)
                    return (0.25 + 2.6 * gain) / Double(h)
                }
            var phase = 0.0
            for k in 0..<length {
                let t = Session.seconds(frames: k)
                let bend = 0.23 * sin(2 * Double.pi * t * 5.2) * min(1, t * 6) - 0.44 * exp(-t * 40)
                phase += 2 * Double.pi * f * pow(2, bend / 12) / Double(Session.rate)
                var sample = 0.0
                for j in harmonics.indices { sample += harmonics[j] * sin(phase * Double(j + 1)) }
                rnd = rnd &* 1_664_525 &+ 1_013_904_223
                let breath = (Double(rnd) / Double(UInt32.max) - 0.5) * (0.05 + 0.12 * exp(-t * 80))
                let envelope = min(1, t * 44, Double(length - k) / 1650)
                audio[at + k] = Float((sample + breath) * envelope * 0.27 * (0.75 + 0.25 * sin(t * 9.0)))
            }
        }
        return audio
    }
}
