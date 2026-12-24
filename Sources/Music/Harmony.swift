import Foundation

package enum Pitch {
    package static let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    package static func pc(_ p: Int) -> Int { (p % 12 + 12) % 12 }
    package static func name(_ p: Int) -> String { names[pc(p)] + "\(p / 12 - 1)" }
    package static func delta(_ p: Int) -> Int { pc(p + 5) - 5 }
    static func split(_ name: String) -> (Int, String)? {
        var rest = name[...]
        guard let initial = rest.first,
            let natural = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11][initial.uppercased()]
        else { return nil }
        rest.removeFirst()
        let offset = rest.first == "#" ? 1 : (rest.first == "b" ? -1 : 0)
        if offset != 0 { rest.removeFirst() }
        return (natural + offset, String(rest))
    }
    package static func parse(_ text: String) throws -> Int {
        let value = text.replacingOccurrences(of: "♭", with: "b").replacingOccurrences(of: "♯", with: "#")
        if let n = Int(value), (0...127).contains(n) { return n }
        guard let (note, number) = split(value), let octave = Int(number), (-1...9).contains(octave),
            (0...127).contains(note + (octave + 1) * 12)
        else { throw StudioError.message("Unknown pitch “\(text.prefix(24))”.") }
        return note + (octave + 1) * 12
    }
}
package struct Chord: Sendable {
    private static let table: [String: [Int]] = Assets.decode("Chords.json")
    package var root: Int
    package var bass: Int
    package var quality: String
    package var intervals: [Int]
    package var minor: Bool { intervals.contains(3) && !intervals.contains(4) }
    package var key: String { Pitch.names[root] + (minor ? "m" : "") }
    package var label: String { offset(0) }
    package static let common = [
        "", "m", "maj7", "m7", "7", "maj9", "m9", "9", "6", "m6", "add9", "sus2", "sus4", "m7b5", "dim7", "aug",
        "13", "m11", "7alt",
    ]
    package func offset(_ shift: Int) -> String {
        Pitch.names[Pitch.pc(root + shift)] + quality
            + (bass != root ? "/" + Pitch.names[Pitch.pc(bass + shift)] : "")
    }
    package init(_ raw: String) throws {
        let unsupported = StudioError.message("Unknown chord “\(raw.prefix(24))”. Try Dm7, G13 or Cmaj9/E.")
        guard raw.count <= 30 else { throw unsupported }
        var input = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for (a, b) in [
            ("♭", "b"), ("♯", "#"), ("Δ", "maj"), ("°", "dim"), ("ø7", "m7b5"), ("ø", "m7b5"), ("6/9", "69"),
            ("(", ""), (")", ""),
        ] {
            input = input.replacingOccurrences(of: a, with: b)
        }
        let parts = input.split(separator: "/", omittingEmptySubsequences: false)
        guard (1...2).contains(parts.count), let (r, suffix) = Pitch.split(String(parts[0])) else {
            throw unsupported
        }
        root = Pitch.pc(r)
        bass = root
        if parts.count == 2 {
            guard let (b, tail) = Pitch.split(String(parts[1])), tail.isEmpty else { throw unsupported }
            bass = Pitch.pc(b)
        }
        var q = suffix
        if q.hasPrefix("M") && !q.lowercased().hasPrefix("ma") && !q.lowercased().hasPrefix("mi") {
            q = "maj" + q.dropFirst()
        }
        q = q.lowercased().replacingOccurrences(of: "min", with: "m").replacingOccurrences(of: "-", with: "m")
        q =
            [
                "maj": "", "majadd9": "add9", "sus": "sus4", "7sus": "7sus4", "9sus": "9sus4", "13sus": "13sus4",
                "+": "aug", "mmaj": "mmaj7", "m7-5": "m7b5", "madd2": "madd9", "add2": "add9",
            ][q] ?? q
        if let values = Self.table[q] {
            intervals = values
        } else {
            // Derive altered and added degrees without reducing the chord to a major triad.
            var base = q
            var extra = [Int]()
            for (ending, value) in [
                ("add13", 21), ("add11", 17), ("add9", 14), ("#11", 18), ("b13", 20), ("#9", 15), ("b9", 13),
            ] {
                if base.hasSuffix(ending) {
                    base.removeLast(ending.count)
                    extra.append(value)
                }
            }
            guard !extra.isEmpty, let basic = Self.table[base] else { throw unsupported }
            intervals = Array(Set(basic + extra)).sorted()
        }
        quality = q
    }
    package var bassNote: Int { 28 + Pitch.pc(bass - 28) }
    package func voiced(previous: [Int] = []) -> [Int] {
        let pcs = Array(Set(intervals.map { Pitch.pc(root + $0) })).sorted()
        var best = [Int]()
        var minimum = Int.max
        for low in 47...58 {
            let v = pcs.map { low + Pitch.pc($0 - low) }.sorted()
            guard let first = v.first, let last = v.last else { continue }
            let cost =
                abs(first + last - 120) + (first < 51 ? 5 : 0)
                + v.map { pitch in (previous.map { abs($0 - pitch) }.min() ?? 0) * 2 }.reduce(0, +)
            if cost < minimum {
                minimum = cost
                best = v
            }
        }
        return best
    }
    package func adapt(_ pitch: Int, to new: Self) -> Int {
        let pc = Pitch.pc(pitch - root)
        let relative = intervals.firstIndex { Pitch.pc($0) == pc }
        let target: Int
        if let index = relative {
            target = new.root + new.intervals[index % new.intervals.count]
        } else if Pitch.pc(pitch) == bass {
            target = new.bass
        } else {
            target = new.root + pc
        }
        return (pitch + Pitch.delta(target - pitch)).clamped(0, 127)
    }
}

package struct Starter: Decodable, Sendable, Identifiable {
    private struct Layer: Decodable, Sendable {
        let id, instrument: String
        let level, pan, reverb, delay, tone: Double
        let notes: [[Double]]
    }
    package var id: String { group + "/" + name }
    package let name, group: String
    package let chords: [String]
    package let bpm, swing: Double
    package let grid: Int
    private let tracks: [Layer]
    package static let all: [Starter] = Assets.decode("Starters.json")
    package var count: Int { tracks.count }
    package var song: Session {
        var session = Session(title: name, bpm: bpm, chords: chords)
        session.swing = swing
        session.swingGrid = grid
        for (i, t) in tracks.enumerated() {
            var strip = Track(
                id: t.id, sound: t.instrument, color: i,
                notes: t.notes.map {
                    Note($0[0], Int($0[1]), $0[2], Int($0[3]).clamped(1, 127))
                })
            strip.level = t.level
            strip.pan = 0.5 + t.pan * 0.5
            strip.reverb = t.reverb
            strip.delay = t.delay
            strip.tone = t.tone
            if strip.sound == "organ" && group == "From the web" {
                strip.rotary = 0.68
                strip.phaser = 0.42
            }
            session.tracks.append(strip)
        }
        return session
    }
}
