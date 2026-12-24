import Foundation
import LabSupport
import Music
import StageKit

extension StageLab {
    static func measureEditing() throws {
        let bank = try SoundBank(loadSamples: false)
        for size in [8, 64] {
            var song = Sessions.opening
            if size > 8 {
                song = Session(chords: Array(repeating: "Dm7", count: 128))
                for i in 0..<size {
                    let events = (0..<2048).map { Note(Double($0) / 4, 45 + (i + $0) % 32, 0.19, 64 + ($0 % 44)) }
                    song.tracks.append(Track(id: "channel\(i)", sound: "rhodes", color: i, notes: events))
                }
            }
            song = try song.validated()
            let device = AudioDevice(bank: bank)
            let stage = Constellation()
            var times = [[Double]](repeating: [], count: 4)
            for i in 0...40 {
                var next = song
                next.tracks[i % size].level = 0.25 + Double(i) / 70
                if i % 7 == 0 { next.tracks[i % size].mute.toggle() }
                func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e6 }
                let a = now()
                _ = try next.validated(against: song)
                let b = now()
                try device.update(next)
                let c = now()
                stage.update(next)
                let d = now()
                if i > 0 {
                    for (n, value) in [b - a, c - b, d - c, d - a].enumerated() { times[n].append(value) }
                } else {
                    print(size, "tracks, first plan ms", d - a)
                }
                song = next
            }
            for (i, key) in ["validate", "publish", "scene", "total"].enumerated() {
                let ms = Percentiles(times[i])
                print(size, "tracks", key, "ms p50", ms[50], "p95", ms[95], "max", ms.max)
            }
        }
    }
}
