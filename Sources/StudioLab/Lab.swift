import Foundation
import LabSupport
import Music

@main
struct Lab {
    static func main() async {
        await runLab(
            "StudioLab",
            [
                "audio": { _ in try benchmark() },
                "stems": { _ in try checkStems() },
                "voice": { _ in try voice() },
                "deliveries": { _ in try deliveries() },
                "balance": { try balance(write: $0.contains("write")) },
                "library": { _ in try checkLibrary() },
                "coreaudio": { _ in try await live() },
                "realtime": { _ in try await realtime() },
                "engine": { _ in print(AudioDevice.engineDigest) },
                // These use the online services and are billed.
                "cloud": { _ in try await cloud() },
                "expression": { _ in try await testGestures() },
            ])
    }
    @MainActor static func live() async throws {
        let bank = try SoundBank()
        let device = AudioDevice(bank: bank)
        let player = Playback(device)
        try device.update(Sessions.opening)
        try player.start(silent: true)
        let arm = ProcessInfo.processInfo.systemUptime
        device.playing = true
        for i in 0..<4 {
            try await Task.sleep(for: .milliseconds(500))
            let peaks = device.masterPeaks()
            print(
                "Core Audio", i, "running", player.running, "frame", device.frame, "latency", player.latency,
                "peak", peaks.left, peaks.right)
            if i == 1 {
                var changed = Sessions.opening
                changed.tracks[0].sound = "organ"
                changed.bpm = 124
                try device.update(changed)
            }
        }
        print("First output timestamp relative to Play (ms)", device.transportStart.map { ($0 - arm) * 1000 } ?? -1)
        let ok = device.frame > 65000
        player.stop()
        guard ok else { throw StudioError.message("Live audio clock did not advance.") }
    }
    static func benchmark() throws {
        let start = Date()
        let bank = try SoundBank()
        print("Bank:", bank.sampleCount, "Loaded", Date().timeIntervalSince(start))
        let song = Sessions.opening
        print(
            "Tracks", song.tracks.count, "notes", song.tracks.map(\.notes.count), "time", song.beats * 60 / song.bpm
        )
        let clock = Date()
        let mix = try Bounce.render(song, bank: bank)
        print("Loop", mix.duration, "seconds. Rendered with warmup", Date().timeIntervalSince(clock))
        print("Stereo measurement", try Loudness(mix, seamless: true).description)
        var master = mix
        print("Target -14 LUFS", try master.match(-14, seamless: true).description)
        try master.write(to: Evidence.folder.appendingPathComponent("Matched.wav"))
        for t in song.tracks {
            var stem = song
            stem.tracks = [t]
            try Bounce.render(stem, bank: bank)
                .write(to: Evidence.folder.appendingPathComponent("Stem-" + t.id + ".wav"))
        }
        var comparison = song
        for i in comparison.tracks.indices { comparison.tracks[i].samples = false }
        try Bounce.render(comparison, bank: bank).write(to: Evidence.folder.appendingPathComponent("Modeled.wav"))
        for (tracks, block) in [(8, 128), (8, 512), (32, 512), (64, 512)] {
            let stress = song.stacked(to: tracks)
            let device = AudioDevice(bank: bank)
            try device.update(stress)
            device.playing = true
            var times = [Double]()
            var left = [Float](repeating: 0, count: block)
            var right = left
            let count = stress.frames / block
            for _ in 0..<count {
                let t = DispatchTime.now().uptimeNanoseconds
                device.render(&left, &right, count: block)
                let end = DispatchTime.now().uptimeNanoseconds
                times.append(Double(end - t) / 1000)
                guard left.allSatisfy(\.isFinite) && right.allSatisfy(\.isFinite) else {
                    throw StudioError.message("Non-finite samples.")
                }
            }
            let timing = Percentiles(times)
            let budget = 1e6 * Session.seconds(frames: block)
            print(
                "Real time", tracks, block, "us: median", timing[50], "p99", timing[99], "peak",
                timing.max, "budget", budget, "overruns", times.filter { $0 > budget }.count, "of", count)
        }
    }
}

extension Session {
    /// Track IDs seed the humanized timing.
    func stacked(to count: Int, level: Double = 0.41) -> Session {
        var stress = self
        for i in tracks.count..<count {
            var track = tracks[i % tracks.count]
            track.id = "t\(i)"
            track.level *= level
            stress.tracks.append(track)
        }
        return stress
    }
}
