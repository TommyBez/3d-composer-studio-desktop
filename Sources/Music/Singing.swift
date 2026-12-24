import AVFoundation
import Accelerate
import CStudio
import Foundation

package enum AudioInput {
    private final class Packet: @unchecked Sendable {
        var buffer: AVAudioPCMBuffer?
        init(_ value: AVAudioPCMBuffer) { buffer = value }
        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioPCMBuffer? {
            guard let value = buffer else {
                status.pointee = .endOfStream
                return nil
            }
            status.pointee = .haveData
            buffer = nil
            return value
        }
    }

    /// Convert a file locally. Keep a single dry 48 kHz mono source in the project.
    package static func read(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        let input = file.processingFormat
        let seconds = Double(file.length) / input.sampleRate
        guard (0.05...600).contains(seconds), input.channelCount <= 8,
            file.length * Int64(input.channelCount) < 112_000_000,
            let source = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: AVAudioFrameCount(file.length)),
            let out = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1),
            let dest = AVAudioPCMBuffer(
                pcmFormat: out, frameCapacity: AVAudioFrameCount(ceil(seconds * 48000)) + 256),
            let converter = AVAudioConverter(from: input, to: out)
        else {
            throw StudioError.message("Choose an audio file between 50 ms and 10 minutes long.")
        }
        try file.read(into: source)
        converter.sampleRateConverterQuality = AVAudioQuality.max.rawValue
        converter.downmix = true
        let packet = Packet(source)
        var error: NSError?
        let status = converter.convert(to: dest, error: &error) { _, flag in packet.next(flag) }
        if let error { throw error }
        guard status != .error, dest.frameLength > 0, let data = dest.floatChannelData else {
            throw StudioError.message("No readable audio in this file.")
        }
        let pcm = Array(UnsafeBufferPointer(start: data[0], count: min(28_800_000, Int(dest.frameLength))))
        guard pcm.allSatisfy({ $0.isFinite && abs($0) <= 16 }) else {
            throw StudioError.message("Invalid samples in the audio file.")
        }
        return pcm
    }
}

package enum Singing {
    package struct Tone: Sendable {
        package var start, end, midi, level: Double
        package var expression: [Expression]?
    }
    private static let hop = 240  // 5 ms
    private static let step = 0.005
    static func pitch(_ pcm: [Float]) throws -> [Double] {
        guard (2048...28_800_000).contains(pcm.count) else { throw StudioError.message("Record a longer phrase.") }
        // DIO uses an FFT over its input. Bound working memory even when
        // converting a ten-minute take, with context beyond both seams.
        let frames = pcm.count / hop + 1
        var result = [Double]()
        result.reserveCapacity(frames)
        let chunk = 2400
        for start in stride(from: 0, to: frames, by: chunk) {
            try Task.checkCancellation()
            let end = min(start + chunk, frames)
            let first = max(0, start - 24)
            let limit = min(pcm.count, (end + 24) * hop)
            var hz = [Double](repeating: 0, count: (limit - first * hop) / hop + 2)
            let count = pcm.withUnsafeBufferPointer { source in
                orb_pitch(
                    source.baseAddress! + first * hop, Int32(limit - first * hop), 48000, &hz, Int32(hz.count))
            }
            guard count >= end - first else { throw StudioError.message("Could not measure the sung pitch.") }
            result.append(contentsOf: hz[(start - first)..<(end - first)])
        }
        return result
    }
    private static func median(_ values: ArraySlice<Double>) -> Double {
        let v = values.sorted()
        return v.isEmpty ? 0 : v[v.count / 2]
    }

    /// Energy and high-frequency flux retain separate attacks even when consecutive
    /// syllables have the same pitch or a whispered consonant.
    private static func envelope(_ pcm: [Float]) -> (level: [Double], attacks: [Int]) {
        let n = pcm.count / hop + 1
        var energy = [Double](repeating: 0, count: n)
        var highs = energy
        var prev: Float = 0
        for i in pcm.indices {
            let v = pcm[i]
            energy[i / hop] += Double(v * v)
            let diff = v - prev
            highs[i / hop] += Double(diff * diff)
            prev = v
        }
        energy = energy.map { sqrt($0 / Double(hop)) }
        highs = highs.map { sqrt($0 / Double(hop)) }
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

    package static func analyze(_ samples: [Float], rhythm: Bool = false) throws -> [Tone] {
        let env = envelope(samples)
        let peak = env.level.max() ?? 0
        guard peak > 0.001 else {
            throw StudioError.message("The recording is too quiet. Move closer to the microphone.")
        }
        var tones = [Tone]()
        func append(_ start: Int, _ end: Int, _ pitch: Double) {
            guard end > start, start >= 0, start < env.level.count else { return }
            let power = env.level[start..<min(end, env.level.count)].max() ?? 0
            tones.append(
                Tone(start: Double(start) * step, end: Double(end) * step, midi: pitch, level: power / peak))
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

    /// Keep chromatic lines by default. Optional chord guidance is used only when requested.
    package static func notes(
        _ tones: [Tone], in score: Session, mode: CaptureMode,
        offset: Double = 0, quantize: Double = 0.25, follow: Bool = false
    ) throws -> [Note] {
        var result = [Note]()
        var previous = [Int]()
        let mid = median(tones.map(\.midi)[...])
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
                // One sung accent drives a whole chord. Spread its energy
                // over the voicing so a four-note stab does not overpower
                // the bass and drums. Keep the top voice slightly forward.
                let strength = Double(velocity) / pow(Double(max(1, previous.count)), 0.36)
                for (j, p) in previous.enumerated() {
                    let when = at + Double(j) * 0.004
                    let emphasis = j == previous.count - 1 ? 2 : -1
                    let v = Int(strength.rounded()) + emphasis
                    if when < score.beats { result.append(Note(when, p, length, v.clamped(1, 127))) }
                }
            } else {
                var pitch = Int(tone.midi.rounded()) + shift
                if follow { pitch = closest(to: pitch, chord: chord) }
                var note = Note(at, pitch.clamped(0, 127), length, velocity)
                note.expression = tone.expression
                // Rounding two adjacent syllables must not turn a single sung
                // line into an overlapping chord.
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

    private static func closest(to note: Int, chord: Chord) -> Int {
        let pitches = chord.intervals.map { note + Pitch.delta(chord.root + $0 - note) }
        return pitches.min { abs($0 - note) < abs($1 - note) } ?? note
    }

    private static func target(
        _ f0: [Double], startSeconds: Double, take: Recording, chords: [Chord], bar: Double,
        harmony: Int = 0
    ) -> (pitch: [Double], formant: Float) {
        let style = take.style
        var target = f0
        let semitones = f0.map { $0 > 0 ? 69 + 12 * log2($0 / 440) : 0 }
        let formant: Float
        switch style {
        case .bright: formant = 1.16
        case .deep: formant = 0.86
        case .choir: formant = harmony < 0 ? 0.92 : 1.055
        default: formant = 1
        }
        var move = 0.0
        for i in f0.indices {
            if f0[i] <= 0 {
                move = 0
                continue
            }
            let loc = (startSeconds + Double(i) * step) * take.sourceBPM / 60 + take.start
            let chord = chords[Int(loc / bar) % chords.count]
            let source = semitones[i]
            let smooth = median(semitones[max(0, i - 8)..<min(i + 9, semitones.count)])
            let anchor = smooth > 0 ? smooth : source
            let delta: Double
            switch style {
            case .bright: delta = 12 + 0.54 * (anchor.rounded() - anchor)
            case .deep: delta = -12 + 0.54 * (anchor.rounded() - anchor)
            case .choir:
                let wanted = closest(to: Int(anchor.rounded()) + harmony, chord: chord)
                delta = Double(wanted) - anchor + (harmony > 0 ? 0.045 : -0.06)
            case .natural: delta = 0.82 * (anchor.rounded() - anchor)
            case .original: delta = 0
            }
            if i == 0 || f0[i - 1] == 0 { move = delta } else { move += (delta - move) * 0.24 }
            target[i] = f0[i] * pow(2, move / 12)
        }
        return (target, formant)
    }

    /// Reconstruct the voiced contour on WORLD's 5 ms grid. A strong low
    /// harmonic or an electrical hum can otherwise take over entire vowels.
    /// Ignore uncertain consonants, and never sweep through a register break.
    static func contour(_ pcm: [Float]) throws -> [Double] {
        let observations = try VocalPitch.track(pcm)
        var f0 = try pitch(pcm)
        let last = observations.count - 1
        guard observations.contains(where: { $0.confidence >= 0.6 }) else { return f0 }
        for i in f0.indices {
            let frame = i * hop
            let closest = min(last, (frame + 384) / 768)
            let near = observations[closest]
            if near.confidence < 0.6 {
                // A 5 ms estimate can follow the release of a vowel across
                // a 16 ms hop. Require support from the same register.
                if f0[i] > 0
                    && !(max(0, closest - 4)...min(last, closest + 4))
                        .contains(where: { n in
                            let other = observations[n]
                            return other.confidence >= 0.6 && abs(log2(other.hz / f0[i])) < 0.16
                        })
                {
                    f0[i] = 0
                }
                continue
            }
            let index = min(last, frame / 768)
            let left = observations[index]
            let right = observations[min(last, index + 1)]
            var guide = near.hz
            if min(left.confidence, right.confidence) > 0.5 && abs(log2(left.hz / right.hz)) < 0.1 {
                guide = left.hz + (right.hz - left.hz) * Double(frame % 768) / 768
            }
            // Preserve fine bends from the denser analysis on agreement.
            if f0[i] <= 0 || abs(log2(guide / f0[i])) > 0.045 { f0[i] = guide }
        }
        return f0
    }

    private static func process(
        _ pcm: [Float], startSeconds: Double, take: Recording, chords: [Chord],
        bar: Double
    ) throws -> ([Float], [Float]) {
        let f0 = try contour(pcm)
        let first = target(f0, startSeconds: startSeconds, take: take, chords: chords, bar: bar, harmony: 4)
        var a = [Float](repeating: 0, count: pcm.count)
        var b = [Float]()
        let n = Int32(pcm.count)
        let frames = Int32(f0.count)
        let ok: Bool
        try Task.checkCancellation()
        switch take.style {
        case .natural: ok = orb_tune(pcm, n, f0, first.pitch, frames, &a)
        case .choir:
            let second = target(f0, startSeconds: startSeconds, take: take, chords: chords, bar: bar, harmony: -5)
            b = [Float](repeating: 0, count: pcm.count)
            ok = orb_voice(pcm, n, f0, frames, first.pitch, first.formant, &a, second.pitch, second.formant, &b)
        default:
            ok = orb_voice(pcm, n, f0, frames, first.pitch, first.formant, &a, nil, 1, nil)
        }
        guard ok else { throw StudioError.message("Could not process this recording.") }
        return (a, b)
    }

    struct Prepared {
        var left: [Float]
        var right: [Float]?
        var start: Int
    }

    /// The two delays run at different speeds and positions. Interpolate the
    /// read head so a second voice can drift by a few cents without clicks.
    private static func double(_ source: [Float], right: Bool) -> [Float] {
        let delay = right ? 1271.0 : 772.0
        let frequency = right ? 0.32 : 0.43
        let phase = right ? 1.13 : 0.0
        var output = source
        for i in source.indices {
            let at = Double(i) - delay - Double(77) * sin(phase + Double(i) * (2 * Double.pi * frequency / 48000))
            guard at >= 0 else { continue }
            let k = Int(at)
            let other = source[k] + Float(at - Double(k)) * (source[k + 1] - source[k])
            output[i] += other * 0.14
        }
        return output
    }
    static func prepare(_ take: Recording, in song: Session) throws -> Prepared {
        let first = min(song.frames, Int((song.framesPerBeat * take.start).rounded()))
        if first >= song.frames { return Prepared(left: [0], right: nil, start: 0) }
        let ratio = song.bpm / take.sourceBPM
        var pcm = take.samples
        guard !pcm.isEmpty, pcm.allSatisfy(\.isFinite) else { throw StudioError.message("Invalid audio samples.") }
        // Stop analysis just beyond the audible region. The complete source
        // remains available if a subsequent edit extends the project.
        let needed = Int(ceil(Double(song.frames - first) * ratio)) + 4800
        if pcm.count > needed { pcm.removeLast(pcm.count - needed) }
        var right: [Float]?
        if take.style != .original && pcm.count > 4096 {
            let chords = try song.chords.map(Chord.init)
            let overlap = 4800
            let reference = vDSP.rootMeanSquare(pcm)
            var output = [Float](repeating: 0, count: pcm.count)
            var companion = take.style == .choir ? output : []
            var start = 0
            while start < pcm.count {
                try Task.checkCancellation()
                let end = min(pcm.count, start + 48000 * 12)
                let part = Array(pcm[start..<end])
                let seconds = Double(start) / 48000
                let (a, b) = try process(
                    part, startSeconds: seconds, take: take, chords: chords, bar: song.meter.bar)
                if take.style == .choir {
                    for i in part.indices {
                        let blend = start > 0 ? min(1, Float(i) / Float(overlap)) : 1
                        let above: Float = i >= 643 ? a[i - 643] : 0
                        let below: Float = i >= 1361 ? b[i - 1361] : 0
                        let lead = part[i] * 0.79
                        let l = lead + above * 0.47 + below * 0.10
                        let r = lead + above * 0.11 + below * 0.435
                        output[start + i] += (l - output[start + i]) * blend
                        companion[start + i] += (r - companion[start + i]) * blend
                    }
                } else {
                    for i in a.indices {
                        let blend = start > 0 ? min(1, Float(i) / Float(overlap)) : 1
                        output[start + i] += (a[i] - output[start + i]) * blend
                    }
                }
                if end == pcm.count { break }
                start = end - overlap
            }
            if take.style == .bright || take.style == .deep {
                companion = double(output, right: true)
                output = double(output, right: false)
            }
            let peak = max(
                vDSP.maximumMagnitude(output), companion.isEmpty ? 0 : vDSP.maximumMagnitude(companion), 0.0001)
            let rms = vDSP.rootMeanSquare(output)
            let avg = companion.isEmpty ? rms : 0.5 * (rms + vDSP.rootMeanSquare(companion))
            let gain = min(3, 0.91 / peak, reference / max(0.00001, avg))
            pcm = vDSP.multiply(gain, output)
            if !companion.isEmpty { right = vDSP.multiply(gain, companion) }
        }
        func align(_ channel: [Float]) throws -> [Float] {
            var audio = abs(take.sourceBPM - song.bpm) > 0.00001 ? try stretch(channel, ratio: ratio) : channel
            let count = min(audio.count, song.frames - first)
            guard count > 0 else { throw StudioError.message("Recording is too short.") }
            if count < audio.count { audio.removeLast(audio.count - count) }
            // Keep the dry region bit-identical outside the short edge fades.
            for i in 0..<min(96, count) { audio[i] *= Float(i) / 96 }
            for i in 0..<min(240, count) { audio[count - 1 - i] *= Float(i) / 240 }
            return audio
        }
        return try Prepared(left: align(pcm), right: right.map(align), start: first)
    }
    package static func render(_ take: Recording, in song: Session) throws -> [Float] {
        let audio = try prepare(take, in: song)
        var mono = audio.left
        if let right = audio.right { mono = vDSP.multiply(0.5, vDSP.add(mono, right)) }
        return Array(repeating: 0, count: audio.start) + mono
    }

    private static func stretch(_ source: [Float], ratio: Double) throws -> [Float] {
        // AVAudioUnitTimePitch's offline render mode preserves formants and pitch for tempo edits.
        let outputCount = Int((Double(source.count) / ratio).rounded())
        guard outputCount > 0, outputCount <= 115_200_000 else {
            throw StudioError.message("This tempo would make the recording too long.")
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let speed = AVAudioUnitTimePitch()
        engine.attach(player)
        engine.attach(speed)
        engine.connect(player, to: speed, format: format)
        engine.connect(speed, to: engine.mainMixerNode, format: format)
        speed.rate = Float(ratio)
        speed.overlap = 12
        guard let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(source.count)),
            let block = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4096)
        else { throw StudioError.message("Cannot allocate the time stretcher.") }
        input.frameLength = input.frameCapacity
        source.withUnsafeBufferPointer {
            input.floatChannelData![0].update(from: $0.baseAddress!, count: source.count)
        }
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        player.scheduleBuffer(input, completionHandler: nil)
        try engine.start()
        player.play()
        defer {
            player.stop()
            engine.stop()
        }
        let skip = max(0, Int((speed.latency * 48000).rounded()))
        var pcm = [Float]()
        var attempts = 0
        pcm.reserveCapacity(outputCount + skip)
        while pcm.count < outputCount + skip {
            try Task.checkCancellation()
            let n = min(outputCount + skip - pcm.count, 4096)
            let status = try engine.renderOffline(AVAudioFrameCount(n), to: block)
            if status == .success && block.frameLength > 0 {
                pcm.append(
                    contentsOf: UnsafeBufferPointer(
                        start: block.floatChannelData![0], count: Int(block.frameLength)))
                attempts = 0
            } else {
                attempts += 1
                if attempts > 4 { throw StudioError.message("This audio could not be stretched to the new tempo.") }
            }
        }
        return Array(pcm.dropFirst(skip))
    }
}
