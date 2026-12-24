import AVFoundation
import Accelerate
import CStudio
import Foundation

package struct VocalRequest: Hashable, Sendable {
    fileprivate let take: Recording
    fileprivate let bpm, framesPerBeat, bar: Double
    fileprivate let frames: Int
    fileprivate let chords: [String]
    package init(_ take: Recording, in song: Session) {
        var take = take
        take.trimDB = nil
        take.peaks = []
        self.take = take
        bpm = song.bpm
        framesPerBeat = song.framesPerBeat
        bar = song.meter.bar
        frames = song.frames
        chords = take.style.effect?.followsChords == true ? song.chords : []
    }
    // Two projects can reuse a take ID, so equality also compares the samples.
    package func hash(into hasher: inout Hasher) { hasher.combine(take.id) }
}

private struct VocalEffect {
    enum Pitch {
        case interval(Double, correction: Double)
        case harmony(Int, detune: Double)
    }
    struct Line {
        let pitch: Pitch
        let formant: Float
    }
    enum Synthesis {
        /// Overlap-add of the original periods. It cannot move formants.
        case periods
        case world
    }
    enum Finish { case mono, doubled, choir }
    let line: Line
    var second: Line?
    var synthesis = Synthesis.world
    let finish: Finish
    var followsChords: Bool {
        if case .harmony = line.pitch { true } else { false }
    }
}
extension VocalStyle {
    fileprivate var effect: VocalEffect? {
        switch self {
        case .original: nil
        case .natural:
            VocalEffect(
                line: .init(pitch: .interval(0, correction: 0.82), formant: 1), synthesis: .periods, finish: .mono)
        case .bright:
            VocalEffect(line: .init(pitch: .interval(12, correction: 0.54), formant: 1.16), finish: .doubled)
        case .deep:
            VocalEffect(line: .init(pitch: .interval(-12, correction: 0.54), formant: 0.86), finish: .doubled)
        case .choir:
            VocalEffect(
                line: .init(pitch: .harmony(4, detune: 0.045), formant: 1.055),
                second: .init(pitch: .harmony(-5, detune: -0.06), formant: 0.92), finish: .choir)
        }
    }
}

package enum Vocals {
    private struct Position {
        let request: VocalRequest
        let chords: [Chord]
        let seconds: Double
        func chord(_ frame: Int) -> Chord {
            let take = request.take
            let loc = (seconds + Double(frame) * WorldPitch.step) * take.sourceBPM / 60 + take.start
            return chords[Int(loc / request.bar) % chords.count]
        }
    }

    private static func target(_ f0: [Double], line: VocalEffect.Line, at position: Position) -> [Double] {
        var target = f0
        let semitones = f0.map { $0 > 0 ? 69 + 12 * log2($0 / 440) : 0 }
        var move = 0.0
        for i in f0.indices {
            if f0[i] <= 0 {
                move = 0
                continue
            }
            let smooth = semitones[max(0, i - 8)..<min(i + 9, semitones.count)].median
            let anchor = smooth > 0 ? smooth : semitones[i]
            let delta: Double
            switch line.pitch {
            case .interval(let interval, let correction):
                delta = interval + correction * (anchor.rounded() - anchor)
            case .harmony(let interval, let detune):
                let wanted = position.chord(i).closest(to: Int(anchor.rounded()) + interval)
                delta = Double(wanted) - anchor + detune
            }
            if i == 0 || f0[i - 1] == 0 { move = delta } else { move += (delta - move) * 0.24 }
            target[i] = f0[i] * pow(2, move / 12)
        }
        return target
    }

    private static let voiced = 0.6
    /// WORLD alone follows a strong low harmonic or an electrical hum through whole vowels.
    static func contour(_ pcm: [Float]) throws -> [Double] {
        let observations = try VocalPitch.track(pcm)
        var f0 = try WorldPitch.track(pcm)
        let last = observations.count - 1
        guard observations.contains(where: { $0.confidence >= voiced }) else { return f0 }
        for i in f0.indices {
            let frame = i * WorldPitch.hop
            let closest = min(last, (frame + VocalPitch.hop / 2) / VocalPitch.hop)
            let near = observations[closest]
            if near.confidence < voiced {
                if f0[i] > 0
                    && !(max(0, closest - 4)...min(last, closest + 4))
                        .contains(where: { n in
                            let other = observations[n]
                            return other.confidence >= voiced && abs(log2(other.hz / f0[i])) < 0.16
                        })
                {
                    f0[i] = 0
                }
                continue
            }
            let index = min(last, frame / VocalPitch.hop)
            let left = observations[index]
            let right = observations[min(last, index + 1)]
            var guide = near.hz
            if min(left.confidence, right.confidence) > 0.5 && abs(log2(left.hz / right.hz)) < 0.1 {
                guide = left.hz + (right.hz - left.hz) * Double(frame % VocalPitch.hop) / Double(VocalPitch.hop)
            }
            if f0[i] <= 0 || abs(log2(guide / f0[i])) > 0.045 { f0[i] = guide }
        }
        return f0
    }

    private static func process(_ pcm: [Float], effect: VocalEffect, at position: Position) throws -> (
        [Float], [Float]
    ) {
        let f0 = try contour(pcm)
        let first = target(f0, line: effect.line, at: position)
        var a = [Float](repeating: 0, count: pcm.count)
        var b = [Float]()
        let n = Int32(pcm.count)
        let frames = Int32(f0.count)
        let ok: Bool
        try Task.checkCancellation()
        switch (effect.synthesis, effect.second) {
        case (.periods, _): ok = orb_tune(pcm, n, f0, first, frames, &a)
        case (.world, let line?):
            let second = target(f0, line: line, at: position)
            b = [Float](repeating: 0, count: pcm.count)
            ok = orb_voice(pcm, n, f0, frames, first, effect.line.formant, &a, second, line.formant, &b)
        case (.world, nil): ok = orb_voice(pcm, n, f0, frames, first, effect.line.formant, &a, nil, 1, nil)
        }
        guard ok else { throw StudioError.message("Could not process this recording.") }
        return (a, b)
    }

    struct Prepared {
        var left: [Float]
        var right: [Float]?
        var start: Int
    }

    private static func double(_ source: [Float], right: Bool) -> [Float] {
        let delay = right ? 1271.0 : 772.0
        let frequency = right ? 0.32 : 0.43
        let phase = right ? 1.13 : 0.0
        var output = source
        for i in source.indices {
            let at =
                Double(i) - delay - Double(77)
                * sin(phase + Double(i) * (2 * Double.pi * frequency / Double(Session.rate)))
            guard at >= 0 else { continue }
            let k = Int(at)
            let other = source[k] + Float(at - Double(k)) * (source[k + 1] - source[k])
            output[i] += other * 0.14
        }
        return output
    }
    static func prepare(_ request: VocalRequest) throws -> Prepared {
        let take = request.take
        let first = min(request.frames, Int((request.framesPerBeat * take.start).rounded()))
        if first >= request.frames { return Prepared(left: [0], right: nil, start: 0) }
        let ratio = request.bpm / take.sourceBPM
        var pcm = take.samples
        guard !pcm.isEmpty, pcm.allSatisfy(\.isFinite) else { throw StudioError.message("Invalid audio samples.") }
        let needed = Int(ceil(Double(request.frames - first) * ratio)) + Session.rate / 10
        if pcm.count > needed { pcm.removeLast(pcm.count - needed) }
        var right: [Float]?
        if let effect = take.style.effect, pcm.count > 4096 {
            let chords = try request.chords.map(Chord.init)
            let overlap = 4800
            let reference = vDSP.rootMeanSquare(pcm)
            var output = [Float](repeating: 0, count: pcm.count)
            var companion = effect.finish == .choir ? output : []
            var start = 0
            while start < pcm.count {
                try Task.checkCancellation()
                let end = min(pcm.count, start + Int(ORB_VOICE_SECONDS) * Session.rate)
                let part = Array(pcm[start..<end])
                let position = Position(request: request, chords: chords, seconds: Session.seconds(frames: start))
                let (a, b) = try process(part, effect: effect, at: position)
                if effect.finish == .choir {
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
            if effect.finish == .doubled {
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
            var audio = abs(take.sourceBPM - request.bpm) > 0.00001 ? try stretch(channel, ratio: ratio) : channel
            let count = min(audio.count, request.frames - first)
            guard count > 0 else { throw StudioError.message("Recording is too short.") }
            if count < audio.count { audio.removeLast(audio.count - count) }
            for i in 0..<min(96, count) { audio[i] *= Float(i) / 96 }
            for i in 0..<min(240, count) { audio[count - 1 - i] *= Float(i) / 240 }
            return audio
        }
        return try Prepared(left: align(pcm), right: right.map(align), start: first)
    }
    package static func render(_ take: Recording, in song: Session) throws -> [Float] {
        let audio = try prepare(VocalRequest(take, in: song))
        var mono = audio.left
        if let right = audio.right { mono = vDSP.multiply(0.5, vDSP.add(mono, right)) }
        return Array(repeating: 0, count: audio.start) + mono
    }

    private static func stretch(_ source: [Float], ratio: Double) throws -> [Float] {
        // AVAudioUnitTimePitch's offline render mode preserves formants and pitch for tempo edits.
        let outputCount = Int((Double(source.count) / ratio).rounded())
        guard outputCount > 0, outputCount <= NativeClip.maxFrames else {
            throw StudioError.message("This tempo would make the recording too long.")
        }
        let format = AVAudioFormat.studio(channels: 1)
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
        let skip = max(0, Int((speed.latency * format.sampleRate).rounded()))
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
