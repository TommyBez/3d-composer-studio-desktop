import Foundation
import Music

extension Lab {
    /// Public monophonic recordings for offline evaluation. Only the test
    /// binary knows about this dataset. No annotation goes into the engine.
    static func corpus() throws {
        let path = URL(fileURLWithPath: ".build/vocadito", isDirectory: true)
        let pitchOnly = CommandLine.arguments.contains("pitch")
        let dir = path.appendingPathComponent(pitchOnly ? "native" : "predicted")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let train = pitchOnly || CommandLine.arguments.contains("development")
        var timing = [Double]()
        let list = path.appendingPathComponent(train ? "development.txt" : "all.txt")
        let indices = try String(contentsOf: list, encoding: .utf8)
        for i in indices.split(whereSeparator: \.isWhitespace).compactMap({ Int($0) }) {
            let name = "vocadito_\(i)"
            let pcm = try AudioInput.read(path.appendingPathComponent("Audio/\(name).wav"))
            let start = Date()
            if pitchOnly {
                let samples = try VocalPitch.resample(pcm)
                let frames = try VocalPitch.infer16k(samples)
                let sec = Date().timeIntervalSince(start)
                timing.append(sec)
                let values = frames.flatMap { [$0.hz, $0.confidence] }
                try samples.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent(name + ".f32")) }
                try values.withUnsafeBytes { try Data($0).write(to: dir.appendingPathComponent(name + ".f64")) }
                print(name, Double(pcm.count) / 48000, frames.count, sec)
                continue
            }
            let tones = try Singing.analyze(pcm)
            let sec = Date().timeIntervalSince(start)
            timing.append(sec)
            let song = Session(bpm: 120, chords: [String](repeating: "C", count: 128))
            let events = try Singing.notes(tones, in: song, mode: .melody, quantize: 0)
            let noteMap = events.map { "\($0.at/2),\($0.pitch),\($0.length/2)" }.joined(separator: "\n")
            let raw = tones.map { "\($0.start),\($0.midi),\($0.end-$0.start)" }.joined(separator: "\n")
            try raw.write(to: dir.appendingPathComponent(name + "_raw.csv"), atomically: true, encoding: .utf8)
            try noteMap.write(
                to: dir.appendingPathComponent(name + "_notes.csv"), atomically: true, encoding: .utf8)
            print(name, Double(pcm.count) / 48000, tones.count, events.count, sec)
        }
        timing.sort()
        print(
            "Analyzed", timing.count, "excerpts, median s", timing[timing.count / 2], "total", timing.reduce(0, +))
    }
}

extension Lab {
    /// Local-only development set for checking transposition and the integrity
    /// of consonants. No clips from this collection ship with the application.
    static func voiceCorpus() throws {
        let root = URL(fileURLWithPath: ".build/vocadito", isDirectory: true)
        let dir = root.appendingPathComponent("harmony")
        let indices = try String(contentsOf: root.appendingPathComponent("development.txt"), encoding: .utf8)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let song = Session(bpm: 120, chords: [String](repeating: "C", count: 128))
        let subset = Set(CommandLine.arguments.dropFirst(2).compactMap { Int($0) })
        for n in indices.split(whereSeparator: \.isWhitespace).compactMap({ Int($0) })
        where subset.isEmpty || subset.contains(n) {
            let pcm = try AudioInput.read(root.appendingPathComponent("Audio/vocadito_\(n).wav"))
            let started = ContinuousClock.now
            for style in [VocalStyle.original, .bright, .deep] {
                let take = Recording(pcm, bpm: 120, style: style)
                let audio = try Singing.render(take, in: song)
                guard audio.count == pcm.count, audio.allSatisfy(\.isFinite) else {
                    throw StudioError.message("Invalid effect render.")
                }
                let target = dir.appendingPathComponent("\(n)-\(style.rawValue).f32")
                try audio.withUnsafeBytes { try Data($0).write(to: target, options: .atomic) }
            }
            print(n, Double(pcm.count) / 48000, (ContinuousClock.now - started) / .seconds(1))
        }
    }
}
