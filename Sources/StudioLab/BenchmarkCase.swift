import Foundation
import LabSupport
import Music

/// One frozen composer request. Its wording is in Benchmarks/requests.json, under the same id.
/// Recorded results refer to these ids.
struct BenchmarkCase: Sendable {
    /// The state text of requests.json, rebuilt as a session.
    enum Setup {
        case blank, groove, vocal, kit

        var selected: String? { self == .blank ? nil : "b" }
        var previous: String? { self == .blank ? nil : self == .kit ? "c" : "a" }

        func session() throws -> Session {
            if self == .blank { return Session(bpm: 100, chords: ["Am", "F", "C", "G"]) }
            var song = try ScoreEdit(
                [
                    "bpm 122", "chords Dm7 Dm7 Fmaj7 G", "track a synth", "level a 63", "reverb a 12",
                    "part a 0:*:14@81", "track b electric", "level b 81", "part b 0:R:3@95 6:R:2@82 10:R:4@96",
                ], in: Session()
            )
            .session
            if self == .vocal {
                var v = Track(id: "v", sound: "aahs", color: 3)
                v.take = Recording([0, 0, 0, 0], bpm: 122, style: .natural)
                song.tracks.append(v)
            }
            if self == .kit {
                song = try ScoreEdit(
                    [
                        "track c live",
                        "part c 0:36:1@100 2:42:1@51 4:38:1@95 6:42:1@62 8:36:1@100 10:42:1@57 12:38:1@93 14:42:1@67",
                    ], in: song
                )
                .session
            }
            return song
        }
    }
    let id: String
    let setup: Setup
    let savesAudio: Bool
    let passes: @Sendable (_ initial: Session, _ result: ScoreEdit) -> Bool

    init(
        _ id: String, _ setup: Setup, savesAudio: Bool = false,
        passes: @escaping @Sendable (_ initial: Session, _ result: ScoreEdit) -> Bool
    ) {
        self.id = id
        self.setup = setup
        self.savesAudio = savesAudio
        self.passes = passes
    }

    static func requests() throws -> [String: String] {
        struct Entry: Decodable { let id, request: String }
        let file: [String: [Entry]] = try readJSON("Benchmarks/requests.json")
        let requests = Dictionary(uniqueKeysWithValues: file.values.joined().map { ($0.id, $0.request) })
        guard Set(requests.keys) == Set(all.map(\.id)) else {
            throw StudioError.message("Benchmarks/requests.json does not match the comparison cases.")
        }
        return requests
    }

    static let all = [
        BenchmarkCase("fx", .groove) { initial, result in
            let s = result.session
            return s.tracks.count == 2 && s.tracks[0].sound == "organ" && s.tracks[0].phaser > 0
                && s.tracks[0].rotary > 0 && s.tracks[0].notes == initial.tracks[0].notes
                && s.tracks[1] == initial.tracks[1]
        },
        BenchmarkCase("harmony", .blank) { _, result in
            let s = result.session
            return s.bpm == 122 && s.chords == ["Dm7", "Dm7", "Fmaj7", "G"] && s.tracks.count == 1
                && s.tracks[0].sound == "synth" && !s.tracks[0].notes.isEmpty
        },
        BenchmarkCase("mix", .groove) { _, result in
            let s = result.session
            return s.tracks.count == 2 && s.tracks[1].level == 0.70 && s.tracks[0].mute && s.tracks[1].pan == 0.5
        },
        BenchmarkCase("record", .groove) { initial, result in
            result.actions == [.record(.melody)] && result.session == initial
        },
        BenchmarkCase("silence", .groove) { _, result in result.changes.isEmpty },
        BenchmarkCase("rhythm", .groove) { initial, result in
            guard let kit = addedKit(initial, result) else { return false }
            return kit.sound == "machine"
                && [36, 39, 46]
                    .allSatisfy { key in
                        kit.notes.filter { $0.pitch == key }.map(\.at)
                            == (0..<16)
                            .compactMap { i in
                                if key == 39 && i % 2 == 0 { return nil }
                                return Double(i) + (key == 46 ? 0.5 : 0)
                            }
                    }
        },
        BenchmarkCase("spot", .groove) { initial, result in
            let s = result.session
            guard s.tracks.count == 2 else { return false }
            let n = s.tracks[1].notes.filter { (8..<12).contains($0.at) }
            return n.map(\.at) == [8, 10] && n.allSatisfy { $0.pitch == 41 && $0.length == 1 }
                && s.tracks[1].notes.filter { !(8..<12).contains($0.at) }
                    == initial.tracks[1].notes.filter { !(8..<12).contains($0.at) }
        },
        BenchmarkCase("song", .blank, savesAudio: true) { _, result in
            let s = result.session
            return s.meter == Meter(3, 4) && s.bars == 8 && s.bpm == 97 && s.tracks.count == 3
                && s.tracks.contains { $0.sound == "vibraphone" }
                && s.tracks.contains { ["upright", "contrabass"].contains($0.sound) }
                && s.tracks.contains {
                    $0.sound == "clarinet" && (6..<9).contains($0.notes.first?.at ?? -1)
                        && $0.notes.contains { (18..<21).contains($0.at) }
                }
        },
        BenchmarkCase("add", .groove) { initial, result in
            let s = result.session
            return s.tracks.prefix(2).elementsEqual(initial.tracks) && s.tracks.count >= 4
                && s.tracks.contains { $0.sound == "tamb" }
                && s.tracks.dropFirst(2).contains { $0.instrument.pitched && $0.notes.contains { $0.at >= 12 } }
        },
        BenchmarkCase("shift", .vocal) { _, result in result.session.tracks.last?.take?.style == .bright },
        BenchmarkCase("odd", .blank, savesAudio: true) { _, result in
            let s = result.session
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
        },
        BenchmarkCase("exact", .kit) { initial, result in
            let s = result.session
            guard s.tracks.count == 3 else { return false }
            func events(_ t: Track) -> [String] {
                t.notes.map { "\($0.at)-\($0.pitch)-\($0.velocity)-\($0.length)" }.sorted()
            }
            let original = events(initial.tracks[2])
            let after = events(s.tracks[2])
            let additions = s.tracks[2].notes.filter { $0.pitch == 38 && $0.velocity == 34 }
            return after.count == original.count + 2 && original.allSatisfy(after.contains)
                && additions.map(\.at) == [6.875, 14.875]
        },
        BenchmarkCase("duet", .blank, savesAudio: true) { _, result in
            let s = result.session
            guard s.bpm == 88, s.bars == 8, s.tracks.count == 2, s.key == "Fm",
                let p = s.tracks.first(where: { $0.sound == "piano" }),
                let c = s.tracks.first(where: { $0.sound == "cello" })
            else { return false }
            return (p.notes.last?.pitch ?? 127) < (c.notes.last?.pitch ?? 0) && c.notes.contains { $0.at >= 16 }
                && p.notes.contains { $0.at >= 16 }
        },
        BenchmarkCase("context", .groove) { initial, result in
            guard let kit = addedKit(initial, result) else { return false }
            let hats = kit.notes.filter {
                [42, 46].contains($0.pitch) && $0.at.truncatingRemainder(dividingBy: 1) == 0.5
            }
            return kit.sound == "live" && hats.map(\.at) == (0..<15).map { Double($0) + 0.5 }
                && kit.notes.contains { [41, 45, 48].contains($0.pitch) && $0.at >= 12 }
                && kit.notes.contains { $0.pitch == 38 && $0.velocity < 60 }
        },
    ]

    private static func addedKit(_ initial: Session, _ result: ScoreEdit) -> Track? {
        guard result.session.tracks.prefix(2).elementsEqual(initial.tracks) else { return nil }
        return result.session.tracks.first { $0.instrument.isKit }
    }
}

extension Lab {
    private struct Record: Decodable {
        let id, model: String
        let edits: [String]?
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
                guard let test = BenchmarkCase.all.first(where: { $0.id == record.id }) else {
                    throw StudioError.message("Unknown comparison case \(record.id).")
                }
                let initial = try test.setup.session()
                do {
                    guard let edits = record.edits else { throw StudioError.message("No complete response") }
                    let result = try ScoreEdit(edits, in: initial)
                    if test.savesAudio {
                        let name = record.id + "-" + record.model.replacingOccurrences(of: "/", with: "-")
                        try Bounce.render(result.session, bank: bank)
                            .write(to: Evidence.folder.appendingPathComponent(name + ".wav"))
                    }
                    guard test.passes(initial, result) else {
                        print("Mismatch", record.id, record.model)
                        continue
                    }
                    success[record.model, default: 0] += 1
                } catch { print("Failed", record.id, record.model, error.localizedDescription) }
            }
        }
        for key in success.keys.sorted() { print(key, success[key]!) }
    }
}
