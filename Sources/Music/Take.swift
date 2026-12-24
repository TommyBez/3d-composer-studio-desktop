import Accelerate
import Foundation

package struct Performance: Sendable {
    package let song: Session
    package let selected: String

    package init(
        _ pcm: [Float], in score: Session, mode: CaptureMode, selected target: String? = nil,
        offset: Double = 0, name: String? = nil, expand: Bool = false, quantize: Double = 0.25,
        follow: Bool = false, sourceTempo: Double? = nil
    ) throws {
        let tempo = sourceTempo ?? score.bpm
        guard mode != .command, !pcm.isEmpty, pcm.count <= Recording.maxFrames, Session.tempoRange.contains(tempo),
            pcm.allSatisfy({ Recording.peakRange.contains(abs($0)) })
        else {
            throw StudioError.message("Choose a recording up to ten minutes long.")
        }
        var next = score
        let length = Session.beats(frames: pcm.count, bpm: tempo) + max(0, offset)
        if expand && length > next.beats + 0.001 {
            let count = Int(ceil(length / next.meter.bar))
            guard count <= Session.maxBars else {
                throw StudioError.message(
                    "This file exceeds \(Session.maxBars) bars at the current tempo. Choose a shorter section.")
            }
            next.resize(count)
        }
        let id = score.takeID(audio: mode == .vocal)
        var focus = id
        let part = mode.part
        if mode == .vocal {
            var t = Track(id: id, sound: part.sound, color: 7, name: name ?? part.name)
            var recording = Recording(pcm, bpm: tempo, start: max(0, offset))
            recording.trimDB = Self.initialTrim(pcm)
            t.take = recording
            t.reverb = 0.16
            t.level = 0.8
            next.tracks.append(t)
        } else {
            let tones = try Singing.analyze(pcm, rhythm: mode == .rhythm)
            try Task.checkCancellation()
            var timebase = next
            timebase.bpm = tempo
            let events = try Singing.notes(
                tones, in: timebase, mode: mode, offset: offset, quantize: quantize, follow: follow)
            if let i = next.emptyPart(target) {
                next.tracks[i].notes = events
                focus = next.tracks[i].id
            } else {
                next.tracks.append(
                    Track(
                        id: id, sound: part.sound, color: score.tracks.count, name: name ?? part.name, notes: events
                    ))
            }
        }
        song = try next.validated()
        selected = focus
    }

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
        if original.index(selected) != nil, let target = result.emptyPart(selected) {
            result.tracks[target].notes = part.notes
        } else {
            if result.index(part.id) != nil { part.id = result.takeID(audio: part.isAudio) }
            result.tracks.append(part)
        }
        return (try result.validated(), part.id)
    }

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

extension Session {
    fileprivate func emptyPart(_ id: String?) -> Int? {
        index(id).flatMap { tracks[$0].isPitched && tracks[$0].notes.isEmpty ? $0 : nil }
    }
    fileprivate func takeID(audio: Bool) -> String { nextID(prefix: audio ? "vox" : "take") }
}

extension CaptureMode {
    fileprivate var part: (sound: String, name: String) {
        switch self {
        case .vocal: ("piano", "Vocal")
        case .rhythm: ("house", "Sung rhythm")
        case .bass: ("electric", "Sung bass")
        case .melody, .command: ("saw", "Sung lead")
        }
    }
}
