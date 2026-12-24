import Foundation
import LabSupport
import Music

/// Public monophonic recordings for offline evaluation. Only the test
/// binary knows about this dataset. No annotation goes into the engine.
private enum Vocadito {
    static let root = URL(fileURLWithPath: ".build/vocadito", isDirectory: true)

    static func tracks(_ split: String) throws -> [Int] {
        try String(contentsOf: root.appendingPathComponent(split + ".txt"), encoding: .utf8)
            .split(whereSeparator: \.isWhitespace).compactMap { Int($0) }
    }
    static func audio(_ track: Int) throws -> [Float] {
        try AudioInput.read(root.appendingPathComponent("Audio/vocadito_\(track).wav"))
    }
    static func output(_ name: String) throws -> URL {
        let folder = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    static func summarize(_ timing: [Double]) {
        print(
            "Analyzed", timing.count, "excerpts, median s", Percentiles(timing)[50], "total", timing.reduce(0, +))
    }
}

extension Lab {
    static func pitch() throws {
        let dir = try Vocadito.output("native")
        var timing = [Double]()
        for i in try Vocadito.tracks("development") {
            let name = "vocadito_\(i)"
            let pcm = try Vocadito.audio(i)
            let start = Date()
            let samples = try VocalPitch.resample(pcm)
            let frames = try VocalPitch.infer16k(samples)
            let sec = Date().timeIntervalSince(start)
            timing.append(sec)
            let values = frames.flatMap { [$0.hz, $0.confidence] }
            try samples.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent(name + ".f32")) }
            try values.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent(name + ".f64")) }
            print(name, Session.seconds(frames: pcm.count), frames.count, sec)
        }
        Vocadito.summarize(timing)
    }

    static func corpus(development: Bool) throws {
        let dir = try Vocadito.output("predicted")
        let song = Session(bpm: 120, chords: [String](repeating: "C", count: 128))
        var timing = [Double]()
        for i in try Vocadito.tracks(development ? "development" : "all") {
            let name = "vocadito_\(i)"
            let pcm = try Vocadito.audio(i)
            let start = Date()
            let tones = try Singing.analyze(pcm)
            let sec = Date().timeIntervalSince(start)
            timing.append(sec)
            let events = try Singing.notes(tones, in: song, mode: .melody, quantize: 0)
            let noteMap = events.map { "\($0.at/2),\($0.pitch),\($0.length/2)" }.joined(separator: "\n")
            let raw = tones.map { "\($0.start),\($0.midi),\($0.end-$0.start)" }.joined(separator: "\n")
            try raw.write(to: dir.appendingPathComponent(name + "_raw.csv"), atomically: true, encoding: .utf8)
            try noteMap.write(
                to: dir.appendingPathComponent(name + "_notes.csv"), atomically: true, encoding: .utf8)
            print(name, Session.seconds(frames: pcm.count), tones.count, events.count, sec)
        }
        Vocadito.summarize(timing)
    }

    /// Local-only development set for checking transposition and the integrity
    /// of consonants. No clips from this collection ship with the application.
    static func voiceCorpus(_ subset: Set<Int>) throws {
        let dir = try Vocadito.output("harmony")
        let song = Session(bpm: 120, chords: [String](repeating: "C", count: 128))
        for n in try Vocadito.tracks("development") where subset.isEmpty || subset.contains(n) {
            let pcm = try Vocadito.audio(n)
            let started = ContinuousClock.now
            for style in [VocalStyle.original, .bright, .deep] {
                let take = Recording(pcm, bpm: 120, style: style)
                let audio = try Vocals.render(take, in: song)
                guard audio.count == pcm.count, audio.allSatisfy(\.isFinite) else {
                    throw StudioError.message("Invalid effect render.")
                }
                let target = dir.appendingPathComponent("\(n)-\(style.rawValue).f32")
                try audio.withUnsafeBytes { try Data($0).write(to: target, options: .atomic) }
            }
            print(n, Session.seconds(frames: pcm.count), (ContinuousClock.now - started) / .seconds(1))
        }
    }
}
