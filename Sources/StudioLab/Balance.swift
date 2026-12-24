import Foundation
import Music

extension Lab {
    /// Measure recalls, tonal ranges and mixer staging in the same engine as
    /// the editor. Keep the written velocity, fader defaults and room sends.
    static func balance() throws {
        let bank = try SoundBank()
        let folder = output.appendingPathComponent("instruments")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        print("id\tfamily\tkey\tlufs\tpeak\tshort\tlong")
        for patch in Catalog.instruments {
            var t = Track(id: "solo", sound: patch.id, color: 0)
            let keys: [Int]
            if let range = patch.range {
                let key = (patch.family == "Basses" ? 36 : 60).clamped(range[0], max(range[0], range[1] - 9))
                keys = [0, 7, 3, 5, 8, 7, 3, 0].map { (key + $0).clamped(range[0], range[1]) }
            } else if patch.isKit {
                keys = [36, 42, 38, 46, 36, 42, 38, 42]
            } else {
                let notes = patch.percussionKeys
                keys = (0..<8).map { notes[$0 % notes.count] }
            }
            t.notes = keys.enumerated()
                .map { i, pitch in
                    Note(Double(i), pitch, i < 4 ? 0.39 : 0.91, [100, 81, 90, 77][i % 4])
                }
            let score = Session(bpm: 120, chords: ["Cm", "Fm"], tracks: [t])
            let mix = try Bounce.render(score, bank: bank)
            let full = try Loudness(mix, seamless: true)
            func partial(_ a: Int, _ b: Int) throws -> Double {
                let m = try Loudness(
                    RenderedAudio(left: Array(mix.left[a..<b]), right: Array(mix.right[a..<b])), seamless: false)
                return m.integrated ?? -120
            }
            guard let level = full.integrated, let peak = full.peak, level.isFinite, peak.isFinite, peak < 0 else {
                throw StudioError.message("Check the output for \(patch.id).")
            }
            let short = try partial(0, mix.frames / 2)
            let long = try partial(mix.frames / 2, mix.frames)
            print(
                patch.id, patch.family, keys[0], String(format: "%.2f\t%.2f\t%.2f\t%.2f", level, peak, short, long),
                separator: "\t")
            if CommandLine.arguments.contains("write") {
                try mix.write(to: folder.appendingPathComponent(patch.id + ".wav"))
            }
        }
    }

    static func checkLibrary() throws {
        let bank = try SoundBank()
        print("project\ttracks\tmeter\tbpm\tlufs\tpeak\tcorrelation\tseam")
        for item in Example.all {
            let score = item.song
            let mix = try Bounce.render(score, bank: bank)
            let meter = try Loudness(mix, seamless: true)
            guard let lufs = meter.integrated, let peak = meter.peak, lufs.isFinite, peak.isFinite else {
                throw StudioError.message("Check the output for \(item.name).")
            }
            var ll: Double = 0
            var lr: Double = 0
            var rr: Double = 0
            for i in mix.left.indices {
                let x = Double(mix.left[i])
                let y = Double(mix.right[i])
                ll += x * x
                lr += x * y
                rr += y * y
            }
            let boundary = max(
                abs(mix.left[0] - mix.left[mix.frames - 1]), abs(mix.right[0] - mix.right[mix.frames - 1]))
            let corr = lr / max(1e-10, sqrt(ll * rr))
            print(
                item.name, score.tracks.count, score.meter.label, score.bpm.short,
                String(format: "%.2f\t%.2f\t%.3f\t%.4f", lufs, peak, corr, boundary), separator: "\t")
        }
    }
}

extension Lab {
    /// Compare a fixed gain against the final file at a requested level.
    /// Use the same stereo signal and the same headroom in both cases.
    static func deliveries() throws {
        let bank = try SoundBank()
        print("name\tlevel\tpeak\tgain-only\tmatched\tmeasured-peak")
        for item in Example.all {
            var mix = try Bounce.render(item.song, bank: bank)
            if item.name == "Vespers" { try mix.write(to: output.appendingPathComponent("Vespers mix.wav")) }
            let meter = try Loudness(mix, seamless: true)
            guard let power = meter.integrated, let peak = meter.peak else {
                throw StudioError.message("Empty mix.")
            }
            let flat = min(-14, power - 1.05 - peak)
            let target = try mix.match(-14, seamless: true)
            if item.name == "Vespers" { try mix.write(to: output.appendingPathComponent("Vespers delivery.wav")) }
            guard let level = target.integrated, let top = target.peak, level.isFinite, top.isFinite, top <= -1,
                level >= flat - 0.16, level <= -13.8
            else { throw StudioError.message("Check delivery levels for \(item.name).") }
            print(
                item.name, String(format: "%.3f\t%.3f\t%.3f\t%.3f\t%.3f", power, peak, flat, level, top),
                separator: "\t")
        }
    }
}
