import Foundation
import Music

@main
struct Lab {
    static let output = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        .appendingPathComponent(".build/evidence")
    static func main() async throws {
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        switch CommandLine.arguments.dropFirst().first {
        case "engine": print(AudioDevice.engineDigest)
        case "verify-examples":
            do {
                let folder = CommandLine.arguments.dropFirst(2).first ?? "dist/Examples"
                try verifyExamples(at: URL(fileURLWithPath: folder, isDirectory: true))
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        case "expression":
            do { try await testGestures() } catch {
                print(error.localizedDescription)
                exit(1)
            }
        case "cloud", "stream":
            do { try await network(CommandLine.arguments[1] == "cloud") } catch {
                print(error.localizedDescription)
                exit(1)
            }
        case "rehearse", "tour", "session-cost", "session-replay", "session-cached-cost", "session-cached-replay":
            do {
                let mode = CommandLine.arguments[1]
                let comparison =
                    mode.hasPrefix("session-")
                    ? try SessionComparison(live: mode.hasSuffix("-cost"), native: mode.contains("cached")) : nil
                try await rehearsal(live: mode == "rehearse", comparison: comparison)
            } catch {
                print(error.localizedDescription)
                exit(1)
            }
        case "deliveries": try deliveries()
        case "backlit": try backlit()
        case "audio": try benchmark()
        case "stems": try checkStems()
        case "detection":
            do { try detection() } catch {
                print(error.localizedDescription)
                exit(1)
            }
        case "voice-corpus": try voiceCorpus()
        case "corpus", "pitch":
            do { try corpus() } catch {
                print(error.localizedDescription)
                exit(1)
            }
        case "balance": try balance()
        case "library": try checkLibrary()
        case "examples": try examples()
        case "voice":
            do { try voice() } catch {
                print(error.localizedDescription)
                exit(1)
            }
        case "replay": try replay()
        case "quality-cost", "quality-replay":
            do { try await quality(live: CommandLine.arguments[1] == "quality-cost") } catch {
                print(error.localizedDescription)
                exit(1)
            }
        case "coreaudio": try await live()
        case "realtime": try await realtime()
        default:
            print(
                "StudioLab audio | backlit | deliveries | stems | corpus | voice-corpus | pitch | detection | balance | library | examples | verify-examples | voice | replay | coreaudio | realtime | tour | stream | cloud | expression | rehearse | session-cost | session-replay | session-cached-cost | session-cached-replay | quality-cost | quality-replay"
            )
        }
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
            print(
                "Core Audio", i, "running", player.running, "frame", device.frame, "latency", player.latency,
                "peak", device.peak(64), device.peak(65))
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
    static func examples() throws {
        let bank = try SoundBank()
        for song in Sessions.miniatures {
            guard !song.title.contains("/"), !song.title.isEmpty else {
                throw StudioError.message("Invalid example title.")
            }
            let destination = output.appendingPathComponent(song.title)
            let project = destination.appendingPathExtension("orbita")
            try Project(song).write(to: project)
            let saved = try Project.read(from: project)
            guard saved == song else { throw StudioError.message("Saved example changed after reopening.") }
            try MIDI.encode(saved, performed: true).write(to: destination.appendingPathExtension("mid"))
            var audio = try Bounce.render(saved, bank: bank)
            let meter = try audio.match(-16, seamless: true)
            try audio.write(to: destination.appendingPathExtension("wav"))
            print(saved.title, saved.meter.numerator, "/", saved.meter.denominator, saved.bpm, meter.description)
        }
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
        try mix.write(to: output.appendingPathComponent("Night Drive.wav"))
        print("Stereo measurement", try Loudness(mix, seamless: true).description)
        var master = mix
        print("Target -14 LUFS", try master.match(-14, seamless: true).description)
        try master.write(to: output.appendingPathComponent("Matched.wav"))
        try Project(song).write(to: output.appendingPathComponent("Night Drive.orbita"))
        try MIDI.encode(song, performed: true).write(to: output.appendingPathComponent("Night Drive.mid"))
        for t in song.tracks {
            var stem = song
            stem.tracks = [t]
            try Bounce.render(stem, bank: bank).write(to: output.appendingPathComponent("Stem-" + t.id + ".wav"))
        }
        var comparison = song
        for i in comparison.tracks.indices { comparison.tracks[i].samples = false }
        try Bounce.render(comparison, bank: bank).write(to: output.appendingPathComponent("Modeled.wav"))
        for (tracks, block) in [(8, 128), (8, 512), (32, 512), (64, 512)] {
            let stress = stacked(song, tracks: tracks)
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
            times.sort()
            let budget = 1e6 * Double(block) / 48000
            print(
                "Real time", tracks, block, "us: median", times[count / 2], "p99", times[count * 99 / 100], "peak",
                times.last!, "budget", budget, "overruns", times.filter { $0 > budget }.count, "of", count)
        }
    }
    struct Record: Decodable {
        let id, model: String
        let edits: [String]?
    }
    static func fixture(_ id: String) throws -> Session {
        let base = try ScoreEdit(
            [
                "bpm 122", "chords Dm7 Dm7 Fmaj7 G", "track a synth", "level a 63", "reverb a 12",
                "part a 0:*:14@81", "track b electric", "level b 81", "part b 0:R:3@95 6:R:2@82 10:R:4@96",
            ], in: Session()
        )
        .session
        let kit = try ScoreEdit(
            [
                "track c live",
                "part c 0:36:1@100 2:42:1@51 4:38:1@95 6:42:1@62 8:36:1@100 10:42:1@57 12:38:1@93 14:42:1@67",
            ], in: base
        )
        .session
        var initial =
            ["harmony", "song", "odd", "duet"].contains(id)
            ? Session(bpm: 100, chords: ["Am", "F", "C", "G"]) : base
        if id == "exact" { initial = kit }
        if id == "shift" {
            var v = Track(id: "v", sound: "aahs", color: 3)
            v.take = Recording([0, 0, 0, 0], bpm: 122, style: .natural)
            initial.tracks.append(v)
        }
        return initial
    }
    static func replay() throws {
        let dir = URL(fileURLWithPath: "Benchmarks/results", isDirectory: true)
        let bank = try SoundBank()
        var success = [String: Int]()
        for url in try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        where (url.lastPathComponent.hasPrefix("compose-") || url.lastPathComponent.hasPrefix("challenge-"))
            && url.pathExtension == "jsonl"
        {
            let text = try String(contentsOf: url, encoding: .utf8)
            for line in text.split(separator: "\n") {
                let record = try JSONDecoder().decode(Record.self, from: Data(line.utf8))
                let initial = try fixture(record.id)
                do {
                    guard let edits = record.edits else { throw StudioError.message("No complete response") }
                    let patch = try ScoreEdit(edits, in: initial)
                    let s = patch.session
                    if ["odd", "duet", "song"].contains(record.id) {
                        let name = record.id + "-" + record.model.replacingOccurrences(of: "/", with: "-")
                        try Bounce.render(s, bank: bank).write(to: output.appendingPathComponent(name + ".wav"))
                    }
                    guard conforms(record.id, initial: initial, result: patch) else {
                        print("Mismatch", record.id, record.model)
                        continue
                    }
                    success[record.model, default: 0] += 1
                } catch { print("Failed", record.id, record.model, error.localizedDescription) }
            }
        }
        for key in success.keys.sorted() { print(key, success[key]!) }
    }
    static func conforms(_ task: String, initial: Session, result: ScoreEdit) -> Bool {
        let s = result.session
        if ["fx", "mix", "spot"].contains(task) && s.tracks.count != 2 { return false }
        if task == "exact" && s.tracks.count != 3 { return false }
        switch task {
        case "fx":
            return s.tracks[0].sound == "organ" && s.tracks[0].phaser > 0 && s.tracks[0].rotary > 0
                && s.tracks[0].notes == initial.tracks[0].notes && s.tracks[1] == initial.tracks[1]
        case "mix": return s.tracks[1].level == 0.70 && s.tracks[0].mute && s.tracks[1].pan == 0.5
        case "record": return result.actions == [.record(.melody)] && s == initial
        case "shift": return s.tracks.last?.take?.style == .bright
        case "silence": return result.changes.isEmpty
        case "harmony":
            return s.bpm == 122 && s.chords == ["Dm7", "Dm7", "Fmaj7", "G"] && s.tracks.count == 1
                && s.tracks[0].sound == "synth" && !s.tracks[0].notes.isEmpty
        case "spot":
            let n = s.tracks[1].notes.filter { (8..<12).contains($0.at) }
            return n.map(\.at) == [8, 10] && n.allSatisfy { $0.pitch == 41 && $0.length == 1 }
                && s.tracks[1].notes.filter { !(8..<12).contains($0.at) }
                    == initial.tracks[1].notes.filter { !(8..<12).contains($0.at) }
        case "rhythm", "context":
            guard s.tracks.prefix(2).elementsEqual(initial.tracks),
                let kit = s.tracks.first(where: { $0.instrument.isKit })
            else { return false }
            if task == "context" {
                let hats = kit.notes.filter {
                    [42, 46].contains($0.pitch) && $0.at.truncatingRemainder(dividingBy: 1) == 0.5
                }
                return kit.sound == "live" && hats.map(\.at) == (0..<15).map { Double($0) + 0.5 }
                    && kit.notes.contains { [41, 45, 48].contains($0.pitch) && $0.at >= 12 }
                    && kit.notes.contains { $0.pitch == 38 && $0.velocity < 60 }
            }
            let keys = [36, 39, 46]
            return kit.sound == "machine"
                && keys.allSatisfy { key in
                    kit.notes.filter { $0.pitch == key }.map(\.at)
                        == (0..<16)
                        .compactMap { i in
                            if key == 39 && i % 2 == 0 { return nil }
                            return Double(i) + (key == 46 ? 0.5 : 0)
                        }
                }
        case "song":
            return s.meter == Meter(3, 4) && s.bars == 8 && s.bpm == 97 && s.tracks.count == 3
                && s.tracks.contains { $0.sound == "vibraphone" }
                && s.tracks.contains { ["upright", "contrabass"].contains($0.sound) }
                && s.tracks.contains {
                    $0.sound == "clarinet" && (6..<9).contains($0.notes.first?.at ?? -1)
                        && $0.notes.contains { (18..<21).contains($0.at) }
                }
        case "add":
            return s.tracks.prefix(2).elementsEqual(initial.tracks) && s.tracks.count >= 4
                && s.tracks.contains { $0.sound == "tamb" }
                && s.tracks.dropFirst(2).contains { $0.instrument.pitched && $0.notes.contains { $0.at >= 12 } }
        case "exact":
            func events(_ t: Track) -> [String] {
                t.notes.map { "\($0.at)-\($0.pitch)-\($0.velocity)-\($0.length)" }.sorted()
            }
            let original = events(initial.tracks[2])
            let after = events(s.tracks[2])
            let additions = s.tracks[2].notes.filter { $0.pitch == 38 && $0.velocity == 34 }
            return after.count == original.count + 2 && original.allSatisfy(after.contains)
                && additions.map(\.at) == [6.875, 14.875]
        case "odd":
            guard s.bars == 8, s.meter == Meter(7, 8), s.bpm == 116, s.tracks.count == 3,
                let flute = s.tracks.first(where: { $0.sound == "flute" }),
                let guitar = s.tracks.first(where: { $0.sound == "nylon" }),
                let bass = s.tracks.first(where: { $0.sound == "upright" })
            else { return false }
            func pitches(_ bar: Int) -> [Int] {
                flute.notes.filter { Int($0.at / 3.5) == bar - 1 }.prefix(3).map(\.pitch)
            }
            let p = pitches(3)
            let q = pitches(7)
            let bridge = 14.0..<17.5
            return p.count == 3 && p[1] - p[0] == 3 && p[2] - p[1] == 2 && q == p.map { $0 + 5 }
                && !guitar.notes.contains { bridge.contains($0.at) }
                && !flute.notes.contains { bridge.contains($0.at) }
                && bass.notes.contains { bridge.contains($0.at) }
        case "duet":
            guard s.bpm == 88, s.bars == 8, s.tracks.count == 2, s.key == "Fm",
                let p = s.tracks.first(where: { $0.sound == "piano" }),
                let c = s.tracks.first(where: { $0.sound == "cello" })
            else { return false }
            return (p.notes.last?.pitch ?? 127) < (c.notes.last?.pitch ?? 0) && c.notes.contains { $0.at >= 16 }
                && p.notes.contains { $0.at >= 16 }
        default: return false
        }
    }
}
