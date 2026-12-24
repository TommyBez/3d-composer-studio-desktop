import Foundation

package enum StudioError: LocalizedError, Equatable, Sendable {
    case message(String)
    package var errorDescription: String? {
        switch self {
        case .message(let value): value
        }
    }
}

package enum Assets {
    package static let folder: URL = {
        let bundle = Bundle.main
        if bundle.bundleURL.pathExtension == "app", let resources = bundle.resourceURL {
            return resources
        }
        #if ORBITA_BUNDLE
            // A distributed executable only trusts its signed resources.
            preconditionFailure("Open Orbita from the application bundle.")
        #else
            // SwiftPM tests and command-line tools can run from any directory.
            return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources")
        #endif
    }()
    package static func url(_ path: String) -> URL { folder.appendingPathComponent(path) }
    static func model(_ name: String) throws -> URL {
        let path = name + ".mlmodelc"
        let bundled = url("Models").appendingPathComponent(path, isDirectory: true)
        if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        guard Bundle.main.bundleURL.pathExtension != "app" else {
            throw StudioError.message("The application is missing the local voice models.")
        }
        let root = folder.deletingLastPathComponent().appendingPathComponent(".build/Models")
        let active = try String(contentsOf: root.appendingPathComponent("active"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard active.count == 64, active.allSatisfy(\.isHexDigit) else {
            throw StudioError.message("Rebuild the local voice models.")
        }
        return root.appendingPathComponent(active).appendingPathComponent(path, isDirectory: true)
    }
    static func decode<T: Decodable>(_ path: String) -> T {
        do { return try JSONDecoder().decode(T.self, from: Data(contentsOf: url(path))) } catch {
            fatalError("Missing or damaged app resource \(path). \(error)")
        }
    }
}

extension Comparable {
    package func clamped(_ low: Self, _ high: Self) -> Self { min(high, max(self, low)) }
}
extension Double {
    package var short: String {
        if self == rounded(), abs(self) < 1e10 { return String(Int(self)) }
        var result = String(format: "%.4f", locale: Locale(identifier: "en_US_POSIX"), self)
        while result.last == "0" { result.removeLast() }
        if result.last == "." { result.removeLast() }
        return result
    }
}

package struct Instrument: Decodable, Hashable, Identifiable, Sendable {
    package let id: String
    package let index: Int
    package let name, family: String
    package let gm: Int
    package let range, hits: [Int]?
    package var isKit: Bool { family == "Drum kits" }
    package var pitched: Bool { range != nil }
    package var hasSamples: Bool { Catalog.acoustic.contains(id) }
    package var symbol: String {
        switch family {
        case "Keyboards": return "pianokeys"
        case "Guitars & plucked": return "guitars"
        case "Basses": return "waveform.path"
        case "Drum kits": return "circle.grid.3x3"
        case "Strings": return "lines.measurement.horizontal"
        case "Mallets & bells": return "bell"
        case "Percussion": return "circle.hexagongrid"
        case "Woodwinds": return "wind"
        case "Brass": return "music.quarternote.3"
        case "Voices": return "mic"
        default: return "waveform"
        }
    }
    package var percussionKeys: [Int] {
        if isKit { return [49, 51, 53, 46, 42, 44, 56, 48, 45, 41, 39, 38, 37, 36] }
        return hits ?? []
    }
    package var typicalKey: Int { percussionKeys.first ?? (family == "Basses" ? 36 : 60) }
}

package enum Catalog {
    struct Inventory: Decodable {
        let items: [Instrument]
        let drumNames, standardHit: [String: StringOrNumber]
    }
    enum StringOrNumber: Decodable {
        case string(String)
        case number(Int)
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let s = try? c.decode(String.self) {
                self = .string(s)
            } else {
                self = .number(try c.decode(Int.self))
            }
        }
    }
    static let source: Inventory = Assets.decode("Instruments.json")
    package static let instruments = source.items
    package static let byID = Dictionary(uniqueKeysWithValues: instruments.map { ($0.id, $0) })
    package static let families = instruments.reduce(into: [String]()) { list, item in
        if !list.contains(item.family) { list.append(item.family) }
    }
    package static let acoustic: Set<String> = [
        "piano", "house", "electric", "pick", "nylon", "steel", "live", "strings", "cello", "viola", "violin",
        "pizzicato", "upright", "harp", "clarinet", "trumpet", "horn", "flute", "oboe", "vibraphone", "tenor",
        "tamb", "shaker",
    ]
    package static func name(_ pitch: Int) -> String {
        if case .string(let value) = source.drumNames[String(pitch)] { return value }
        return Pitch.name(pitch)
    }
    package static func standard(_ pitch: Int) -> Int {
        if case .number(let value) = source.standardHit[String(pitch)] { return value }
        return pitch
    }
}

package struct Meter: Codable, Hashable, Sendable {
    package var numerator: Int
    package var denominator: Int
    package init(_ n: Int = 4, _ d: Int = 4) {
        numerator = n
        denominator = d
    }
    package init?(_ text: String) {
        let values = text.split(separator: "/", omittingEmptySubsequences: false)
        guard values.count == 2, let n = Int(values[0]), let d = Int(values[1]),
            (1...16).contains(n), [2, 4, 8, 16].contains(d)
        else { return nil }
        self.init(n, d)
    }
    package var label: String { "\(numerator)/\(denominator)" }
    package var beat: Double { 4 / Double(denominator) }
    package var bar: Double { Double(numerator) * beat }
    package static let choices = ["2/4", "3/4", "4/4", "5/4", "6/8", "7/8", "9/8", "12/8"].compactMap(Meter.init)
}

/// Uniform time samples from the start to the release of a note. Pitch is
/// relative to the written note, so the performance survives transposition.
package struct Expression: Codable, Equatable, Sendable {
    package let cents, pressure: Int16
    package init(cents: Int16, pressure: Int16) {
        self.cents = cents
        self.pressure = pressure
    }
    var valid: Bool { (-200...200).contains(cents) && (0...140).contains(pressure) }
}
package struct Note: Codable, Equatable, Sendable, Identifiable {
    package var id: UUID
    // Time and gate are in quarter notes, independent of tempo.
    package var at, length: Double
    package var pitch, velocity: Int
    package var expression: [Expression]?
    package init(_ at: Double, _ pitch: Int, _ length: Double, _ velocity: Int = 88) {
        self.id = UUID()
        self.at = at
        self.pitch = pitch
        self.length = length
        self.velocity = velocity
    }
    package var end: Double { at + length }
    package func copied(at position: Double) -> Self {
        var n = self
        n.id = UUID()
        n.at = position
        return n
    }
    var validExpression: Bool {
        guard let expression else { return true }
        return (2...64).contains(expression.count) && expression.allSatisfy(\.valid)
    }
    package static func order(_ a: Self, _ b: Self) -> Bool {
        a.at == b.at ? a.pitch < b.pitch : a.at < b.at
    }
}

package enum VocalStyle: String, Codable, CaseIterable, Sendable {
    case original, natural, bright, deep, choir
    package var label: String {
        switch self {
        case .original: "Original"
        case .natural: "Tuned"
        case .bright: "Higher voice"
        case .deep: "Lower voice"
        case .choir: "Choir"
        }
    }
}

package struct Recording: Codable, Equatable, Sendable {
    package var id = UUID()
    package var style: VocalStyle
    // Unmodified 48 kHz mono source. Preserve through all edits and saves.
    package var source: Data
    package var sourceBPM: Double
    package var trimDB: Double?
    package var start: Double
    package var peaks: [Float]
    package init(_ pcm: [Float], bpm: Double, style: VocalStyle = .original, start: Double = 0) {
        self.style = style
        source = pcm.withUnsafeBytes { Data($0) }
        sourceBPM = bpm
        self.start = start
        let span = max(1, pcm.count / 1024)
        peaks = stride(from: 0, to: pcm.count, by: span)
            .map { offset in
                var peak: Float = 0
                for sample in pcm[offset..<min(pcm.count, offset + span)] { peak = max(peak, abs(sample)) }
                return peak
            }
    }
    package var samples: [Float] {
        var result = Array(repeating: Float(0), count: source.count / 4)
        _ = result.withUnsafeMutableBytes { source.copyBytes(to: $0) }
        return result
    }
    package var beats: Double { Double(source.count / 4) * sourceBPM / (60 * 48000) }
}

package struct Track: Equatable, Identifiable, Codable, Sendable {
    package var id: String
    package var name: String
    package var sound: String
    package var color: Int
    package var notes = [Note]()
    package var take: Recording?
    package var samples = true
    package var mute = false, solo = false
    package var level: Double = 0.68, pan: Double = 0.5, tone: Double = 0.5
    package var reverb: Double = 0.17, delay: Double = 0
    package var attack: Double = 0.5, release: Double = 0.5
    package var touch: Double = 0.5, motion: Double = 0.5
    package var rotary: Double = 0, phaser: Double = 0
    package var low: Double = 0, high: Double = 0, width: Double = 1, drive: Double = 0

    package init(id: String, sound: String, color: Int, name: String? = nil, notes: [Note] = []) {
        self.id = id
        self.sound = sound
        self.color = color
        self.name = name ?? Catalog.byID[sound]?.name ?? "Audio"
        self.notes = notes
        switch instrument.family {
        case "Basses":
            level = 0.77
            reverb = 0.03
            width = 0.38
        case "Drum kits":
            level = 0.82
            reverb = 0.07
        case "Percussion":
            level = 0.56
            reverb = 0.12
        case "Strings", "Woodwinds": reverb = 0.25
        default: break
        }
    }
    package var instrument: Instrument { Catalog.byID[sound] ?? Catalog.instruments[0] }
    package var isAudio: Bool { take != nil }
    package var symbol: String { isAudio ? "mic" : instrument.symbol }
    package var description: String {
        if let take { return "Audio · \(take.style.label)" }
        return instrument.name
    }
    package mutating func changeSound(to next: Instrument) {
        if name == instrument.name { name = next.name }
        let previous = instrument
        if !next.pitched && next.id != sound {
            for i in notes.indices where !next.percussionKeys.contains(notes[i].pitch) {
                let hit = previous.percussionKeys.firstIndex(of: notes[i].pitch) ?? 0
                notes[i].pitch =
                    next.percussionKeys.isEmpty ? 36 : next.percussionKeys[hit % next.percussionKeys.count]
            }
        }
        sound = next.id
        samples = true
    }
    package var decibels: String { level < 0.001 ? "−∞" : String(format: "%.1f", 40 * log10(level)) }
}

package struct Session: Codable, Equatable, Sendable {
    package static let maxTracks = 64
    package static let maxBars = 128
    package static let rate = 48000
    package var title: String
    package var bpm: Double
    package var meter: Meter
    package var chords: [String]
    package var tracks: [Track]
    package var swing: Double = 0, humanize: Double = 0.14, duck: Double = 0.16, master: Double = 0.83
    package var swingGrid: Int = 16
    package init(
        title: String = "Untitled", bpm: Double = 120, meter: Meter = Meter(),
        chords: [String] = Array(repeating: "C", count: 4), tracks: [Track] = []
    ) {
        self.title = title
        self.bpm = bpm
        self.meter = meter
        self.chords = chords
        self.tracks = tracks
    }
    package var bars: Int { chords.count }
    package var beats: Double { Double(bars) * meter.bar }
    package var framesPerBeat: Double { 60 * Double(Self.rate) / bpm }
    package var frames: Int { Int((beats * framesPerBeat).rounded()) }
    package var key: String { (try? Chord(chords.first ?? "C").key) ?? "C" }
    package var hasSolo: Bool { tracks.contains(where: \.solo) }
    package func audible(_ t: Track) -> Bool { !t.mute && (!hasSolo || t.solo) }
    package func nextID(prefix: String = "t") -> String {
        var i = 1
        while tracks.contains(where: { $0.id == "\(prefix)\(i)" }) { i += 1 }
        return "\(prefix)\(i)"
    }
    package func index(_ id: String?) -> Int? { tracks.firstIndex { $0.id == id } }
    package mutating func resize(_ count: Int, repeatMusic: Bool = false) {
        guard (1...Self.maxBars).contains(count), count != bars else { return }
        let previous = beats
        let base = chords
        chords = (0..<count).map { base[$0 % base.count] }
        let limit = beats
        for i in tracks.indices {
            let original = tracks[i].notes
            if repeatMusic && previous < limit {
                for off in stride(from: previous, to: limit, by: previous) {
                    tracks[i].notes += original.filter { $0.at + off < limit }.map { $0.copied(at: $0.at + off) }
                }
            }
            tracks[i].notes.removeAll { $0.at >= limit }
        }
    }
    package mutating func setMeter(_ new: Meter) {
        let scale = new.bar / meter.bar
        for i in tracks.indices {
            for j in tracks[i].notes.indices {
                tracks[i].notes[j].at *= scale
                tracks[i].notes[j].length *= scale
            }
        }
        meter = new
    }
    package mutating func transpose(_ semitones: Int) {
        for i in tracks.indices where tracks[i].instrument.pitched && !tracks[i].isAudio {
            for n in tracks[i].notes.indices {
                tracks[i].notes[n].pitch = (tracks[i].notes[n].pitch + semitones).clamped(0, 127)
            }
        }
        chords = chords.map { (try? Chord($0).offset(semitones)) ?? $0 }
    }
    package mutating func setChord(_ bar: Int, to next: String, follow: Bool) throws {
        let target = try Chord(next)
        guard chords.indices.contains(bar) else { throw StudioError.message("Choose an existing bar.") }
        let old = try Chord(chords[bar])
        chords[bar] = target.label
        if !follow || old.label == target.label { return }
        let start = Double(bar) * meter.bar
        for i in tracks.indices where tracks[i].instrument.pitched && !tracks[i].isAudio {
            for n in tracks[i].notes.indices {
                let e = tracks[i].notes[n]
                guard (start..<(start + meter.bar)).contains(e.at) else { continue }
                tracks[i].notes[n].pitch = old.adapt(e.pitch, to: target)
            }
        }
    }
    package func hasSameTiming(as other: Self) -> Bool {
        bpm == other.bpm && meter == other.meter && bars == other.bars && swing == other.swing
            && swingGrid == other.swingGrid && humanize == other.humanize
    }
    /// The optional baseline must have passed validation, for example the
    /// currently published session. Arrays shared via copy-on-write compare
    /// in constant time, even while mixing a large project.
    package func validated(against baseline: Self? = nil) throws -> Self {
        guard !title.isEmpty, title.count <= 160, (30...260).contains(bpm),
            Meter(meter.label) == meter, (1...Self.maxBars).contains(bars),
            tracks.count <= Self.maxTracks, [8, 16].contains(swingGrid),
            [swing, humanize, duck, master].allSatisfy({ (0...1).contains($0) })
        else { throw StudioError.message("Check tempo, time signature and loop length.") }
        if baseline?.chords != chords { for chord in chords { _ = try Chord(chord) } }
        var ids = Set<String>()
        var total = 0
        for (i, t) in tracks.enumerated() {
            let previous = baseline.flatMap { $0.tracks.indices.contains(i) ? $0.tracks[i] : nil }
            let verified = previous?.id == t.id && baseline?.beats == beats && previous?.notes == t.notes
            total += t.notes.count
            let values = [
                t.level, t.pan, t.tone, t.reverb, t.delay, t.attack, t.release, t.touch, t.motion, t.rotary,
                t.phaser, t.drive,
            ]
            guard ids.insert(t.id).inserted, !t.id.isEmpty, t.id.count <= 48,
                t.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) }),
                !t.name.isEmpty, t.name.count <= 128, Catalog.byID[t.sound] != nil,
                (0...255).contains(t.color), values.allSatisfy({ (0...1).contains($0) }),
                (-12...12).contains(t.low), (-12...12).contains(t.high), (0...2).contains(t.width),
                t.notes.count <= 32768, total <= 131072,
                verified
                    || (Set(t.notes.map(\.id)).count == t.notes.count
                        && t.notes.allSatisfy({
                            (0...127).contains($0.pitch) && (1...127).contains($0.velocity)
                                && (0..<beats).contains($0.at) && $0.length > 0 && $0.length <= 4096
                                && $0.validExpression
                        }))
            else { throw StudioError.message("Invalid instrument, notes or mix on \(t.name.prefix(60)).") }
            if let clip = t.take {
                guard t.notes.isEmpty, (-36...24).contains(clip.trimDB ?? 0), (30...260).contains(clip.sourceBPM),
                    (0...4096).contains(clip.start),
                    clip.source.count.isMultiple(of: 4), (4...115_200_000).contains(clip.source.count),
                    clip.peaks.count <= 2048, clip.peaks.allSatisfy({ (0...8).contains($0) })
                else { throw StudioError.message("The audio recording is damaged.") }
            }
        }
        return self
    }
}
