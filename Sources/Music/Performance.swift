import Accelerate
import Foundation

/// A sung performance is interpreted locally. It never needs a cloud score
/// round trip. A filled part is preserved when a musician adds a new take.
package struct Performance: Sendable {
    package let song: Session
    package let selected: String

    package init(
        _ pcm: [Float], in score: Session, mode: CaptureMode, selected target: String? = nil,
        offset: Double = 0, name: String? = nil, expand: Bool = false, quantize: Double = 0.25,
        follow: Bool = false, sourceTempo: Double? = nil
    ) throws {
        guard mode != .command, !pcm.isEmpty, pcm.count <= 28_800_000,
            (30...260).contains(sourceTempo ?? score.bpm),
            pcm.allSatisfy({ $0.isFinite && abs($0) <= 8 })
        else {
            throw StudioError.message("Choose a recording up to ten minutes long.")
        }
        var next = score
        let length = Double(pcm.count) * (sourceTempo ?? score.bpm) / (60 * 48000) + max(0, offset)
        if expand && length > next.beats + 0.001 {
            let count = Int(ceil(length / next.meter.bar))
            guard count <= Session.maxBars else {
                throw StudioError.message(
                    "This file exceeds 128 bars at the current tempo. Choose a shorter section.")
            }
            next.resize(count, repeatMusic: false)
        }
        let id = score.nextID(prefix: mode == .vocal ? "vox" : "take")
        var focus = id
        if mode == .vocal {
            var t = Track(id: id, sound: "piano", color: 7, name: name ?? "Vocal")
            var recording = Recording(pcm, bpm: sourceTempo ?? next.bpm, start: max(0, offset))
            recording.trimDB = Self.initialTrim(pcm)
            t.take = recording
            t.reverb = 0.16
            t.level = 0.8
            next.tracks.append(t)
        } else {
            let tones = try Singing.analyze(pcm, rhythm: mode == .rhythm)
            try Task.checkCancellation()
            // Timing of a previously recorded take belongs to its source tempo.
            // Analyze the dry samples, even if the current playback is time-stretched.
            var timebase = next
            timebase.bpm = sourceTempo ?? next.bpm
            let events = try Singing.notes(
                tones, in: timebase, mode: mode, offset: offset, quantize: quantize, follow: follow)
            if let i = next.index(target), !next.tracks[i].isAudio,
                next.tracks[i].instrument.pitched, next.tracks[i].notes.isEmpty
            {
                next.tracks[i].notes = events
                focus = next.tracks[i].id
            } else {
                let patch = mode == .rhythm ? "house" : mode == .bass ? "electric" : "saw"
                let label = mode == .bass ? "Sung bass" : mode == .melody ? "Sung lead" : "Sung rhythm"
                let t = Track(id: id, sound: patch, color: score.tracks.count, name: name ?? label, notes: events)
                next.tracks.append(t)
            }
        }
        song = try next.validated()
        selected = focus
    }

    /// Commit only the new recording or its notes. The musician may have
    /// changed the mix or kept playing MIDI while analysis ran off-thread.
    package func merged(from original: Session, into current: Session) throws -> (song: Session, selected: String) {
        if current == original { return (song, selected) }
        guard current.meter == original.meter, current.chords == original.chords,
            let source = song.index(selected)
        else {
            throw StudioError.message("The bar layout changed during analysis.")
        }
        var result = current
        if song.bars > original.bars { result.resize(song.bars) }
        var part = song.tracks[source]
        if original.index(selected) != nil,
            let target = result.index(selected), result.tracks[target].notes.isEmpty,
            !result.tracks[target].isAudio, result.tracks[target].instrument.pitched
        {
            result.tracks[target].notes = part.notes
        } else {
            if result.index(part.id) != nil { part.id = result.nextID(prefix: part.isAudio ? "vox" : "take") }
            result.tracks.append(part)
        }
        return (try result.validated(), part.id)
    }

    /// Use the loudest active windows to place a new take near the other
    /// instruments. No gain is baked into the original or its pitch analysis.
    static func initialTrim(_ pcm: [Float]) -> Double {
        var levels = [Float]()
        let peak = Double(vDSP.maximumMagnitude(pcm))
        for i in stride(from: 0, to: pcm.count, by: 2400) {
            let rms = vDSP.rootMeanSquare(pcm[i..<min(i + 2400, pcm.count)])
            if rms > 0.001 { levels.append(rms) }
        }
        guard !levels.isEmpty else { return 0 }
        levels.sort()
        let reference = Double(levels[Int(Double(levels.count - 1) * 0.90)])
        let gain = min(0.65 / peak, 0.084 / reference)
        return (20 * log10(gain)).clamped(-30, 18).rounded()
    }
}
