import Foundation

package enum Singing {
    private static func envelope(_ pcm: [Float]) -> (level: [Double], attacks: [Int]) {
        let n = pcm.count / WorldPitch.hop + 1
        var energy = [Double](repeating: 0, count: n)
        var highs = energy
        var prev: Float = 0
        for i in pcm.indices {
            let v = pcm[i]
            energy[i / WorldPitch.hop] += Double(v * v)
            let diff = v - prev
            highs[i / WorldPitch.hop] += Double(diff * diff)
            prev = v
        }
        energy = energy.map { sqrt($0 / Double(WorldPitch.hop)) }
        highs = highs.map { sqrt($0 / Double(WorldPitch.hop)) }
        let peak = max(energy.max() ?? 0, 0.00001)
        var attacks = [Int]()
        var last = -32
        if n > 8 {
            for i in 1..<(n - 6) {
                let previous = max(0, i - 8)
                let before = energy[previous..<i].reduce(0, +) / Double(i - previous)
                let band = highs[previous..<i].reduce(0, +) / Double(i - previous)
                let after = energy[i...i + 6].reduce(0, +) / 7
                let h = highs[i...i + 6].reduce(0, +) / 7
                if i - last >= 18 && after > peak * 0.095
                    && (after > 2.4 * before + peak * 0.035 || h > 5.5 * band + peak * 0.032)
                {
                    let pos = (i...i + 6).first { energy[$0] >= max(peak * 0.036, after * 0.31) } ?? i
                    attacks.append(pos)
                    last = pos
                }
            }
        }
        if attacks.isEmpty, let i = energy.firstIndex(where: { $0 > peak * 0.1 }) { attacks.append(i) }
        return (energy, attacks)
    }

    package static func analyze(_ samples: [Float], rhythm: Bool = false) throws -> [Phrase.Tone] {
        let env = envelope(samples)
        let peak = env.level.max() ?? 0
        guard peak > 0.001 else {
            throw StudioError.message("The recording is too quiet. Move closer to the microphone.")
        }
        var tones = [Phrase.Tone]()
        func append(_ start: Int, _ end: Int, _ pitch: Double) {
            guard end > start, start >= 0, start < env.level.count else { return }
            let power = env.level[start..<min(end, env.level.count)].max() ?? 0
            tones.append(
                Phrase.Tone(
                    start: Double(start) * WorldPitch.step, end: Double(end) * WorldPitch.step, midi: pitch,
                    level: power / peak))
        }
        if rhythm {
            for (i, pos) in env.attacks.enumerated() {
                let last = i + 1 < env.attacks.count ? env.attacks[i + 1] : env.level.count
                var end = min(last, pos + 10)
                while end < last && env.level[end] > 0.07 * peak { end += 1 }
                append(pos, end, 60)
            }
        } else {
            tones = try Phrase.tones(samples, peak: peak)
        }
        guard !tones.isEmpty else {
            throw StudioError.message(
                rhythm ? "No rhythmic attacks detected." : "Sing one clear note at a time, or try Sing a rhythm.")
        }
        return tones
    }

    package static func notes(
        _ tones: [Phrase.Tone], in score: Session, mode: CaptureMode,
        offset: Double = 0, quantize: Double = 0.25, follow: Bool = false
    ) throws -> [Note] {
        var result = [Note]()
        var previous = [Int]()
        let mid = tones.map(\.midi).median
        let shift = mode == .bass ? 12 * Int(((39 - mid) / 12).rounded()) : 0
        let rate = score.bpm / 60
        for (i, tone) in tones.enumerated() {
            let raw = tone.start * rate + offset
            var at = quantize > 0 ? (raw / quantize).rounded() * quantize : raw
            if at < -0.15 || at >= score.beats { continue }
            at = max(0, at)
            if let last = result.last, last.at >= at {
                at = max(last.at + 0.035, raw)
                if at >= score.beats { continue }
            }
            let chord = try Chord(score.chords[Int(at / score.meter.bar)])
            let velocity = Int((40 + 75 * sqrt(tone.level.clamped(0, 1))).rounded())
            var length = (tone.end - tone.start) * rate
            if i + 1 < tones.count { length = min(length, (tones[i + 1].start - tone.start) * rate * 0.94) }
            length = min(score.beats - at, max(0.055, length))
            if mode == .rhythm {
                previous = chord.voiced(previous: previous)
                let strength = Double(velocity) / pow(Double(max(1, previous.count)), 0.36)
                for (j, p) in previous.enumerated() {
                    let when = at + Double(j) * 0.004
                    let emphasis = j == previous.count - 1 ? 2 : -1
                    let v = Int(strength.rounded()) + emphasis
                    if when < score.beats { result.append(Note(when, p, length, v.clamped(1, 127))) }
                }
            } else {
                var pitch = Int(tone.midi.rounded()) + shift
                if follow { pitch = chord.closest(to: pitch) }
                var note = Note(at, pitch.clamped(0, 127), length, velocity)
                note.expression = tone.expression
                if let last = result.last, last.end > at {
                    result[result.count - 1].length = at - last.at
                }
                result.append(note)
            }
        }
        guard !result.isEmpty else {
            throw StudioError.message("The performance falls outside the loop. Record from its start.")
        }
        return result
    }
}
