import CStudio
import Foundation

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
    static let centsRange: ClosedRange<Int16> = Int16(-ORB_BEND_CENTS)...Int16(ORB_BEND_CENTS)
    static let pressureRange: ClosedRange<Int16> = 0...Int16(ORB_PRESSURE_PERCENT)
    static let maxPoints = Int(ORB_POINTS)
    package static let neutral = Expression(cents: 0, pressure: 100)
    package let cents, pressure: Int16
    package init(cents: Int16, pressure: Int16) {
        self.cents = cents
        self.pressure = pressure
    }
    var valid: Bool { Self.centsRange.contains(cents) && Self.pressureRange.contains(pressure) }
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
        return (2...Expression.maxPoints).contains(expression.count) && expression.allSatisfy(\.valid)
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
    static let maxSeconds = Int(ORB_TAKE_SECONDS)
    package static let maxFrames = maxSeconds * Session.rate
    private static let analyzable = Int(ORB_ANALYSIS_MIN)...maxFrames
    static func requireAnalyzable(_ pcm: [Float]) throws {
        guard analyzable.contains(pcm.count) else { throw StudioError.message("Record a longer phrase.") }
    }
    /// What a source file may contain. A take is stricter, because its peaks must stay within `peakRange`.
    static let amplitude: ClosedRange<Float> = -16...16
    static let peakRange: ClosedRange<Float> = 0...8
    package static let trimRange: ClosedRange<Double> = -36...24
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
        var result = Array(repeating: Float(0), count: frames)
        _ = result.withUnsafeMutableBytes { source.copyBytes(to: $0) }
        return result
    }
    fileprivate var frames: Int { source.count / MemoryLayout<Float>.size }
    package var beats: Double { Session.beats(frames: frames, bpm: sourceBPM) }
}

package enum CaptureMode: String, Sendable, CaseIterable {
    case command, melody, rhythm, bass, vocal
    package var label: String {
        switch self {
        case .command: "Voice commands"
        case .melody: "Sing a melody"
        case .rhythm: "Sing a rhythm"
        case .bass: "Sing a bass line"
        case .vocal: "Record vocals"
        }
    }
}

package struct Track: Equatable, Identifiable, Codable, Sendable {
    package static let maxName = 128
    package var id: String
    package var name: String
    package var sound: String
    package var color: Int
    /// The index of a note seeds its humanization. `editNotes` restores Note.order after a change of
    /// the notes. Harmony and sound changes keep every index instead, so the timing stays.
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
        case .basses:
            level = 0.77
            reverb = 0.03
            width = 0.38
        case .kits:
            level = 0.82
            reverb = 0.07
        case .percussion:
            level = 0.56
            reverb = 0.12
        case .strings, .woodwinds: reverb = 0.25
        case .keyboards, .synths, .mallets, .plucked, .brass, .voices: break
        }
    }
    package var instrument: Instrument { Catalog.byID[sound] ?? Catalog.instruments[0] }
    package var isAudio: Bool { take != nil }
    var isPitched: Bool { !isAudio && instrument.pitched }
    package mutating func editNotes(_ change: (inout [Note]) -> Void) {
        change(&notes)
        notes.sort(by: Note.order)
    }
    package mutating func setMute(_ on: Bool) {
        mute = on
        if on { solo = false }
    }
    package mutating func setSolo(_ on: Bool) {
        solo = on
        if on { mute = false }
    }
    package mutating func changeSound(to next: Instrument) {
        if name == instrument.name { name = next.name }
        let previous = instrument
        if !next.pitched && next.id != sound {
            for i in notes.indices where !next.percussionKeys.contains(notes[i].pitch) {
                let hit = previous.percussionKeys.firstIndex(of: notes[i].pitch) ?? 0
                notes[i].pitch = next.percussionKeys[hit % next.percussionKeys.count]
            }
        }
        sound = next.id
        samples = true
    }
    package var decibels: String { level < 0.001 ? "−∞" : String(format: "%.1f", 40 * log10(level)) }
}

extension Track {
    /// In the order the composer reads them.
    package static let mix: [Parameter<Track>] = [
        Parameter("level", \.level), Parameter("pan", \.pan), Parameter("tone", \.tone),
        Parameter("reverb", \.reverb), Parameter("delay", \.delay), Parameter("attack", \.attack),
        Parameter("release", \.release), Parameter("touch", \.touch), Parameter("motion", \.motion),
        Parameter("rotary", \.rotary), Parameter("phaser", \.phaser), Parameter("drive", \.drive),
        Parameter("width", \.width, 0...2), Parameter("low", \.low, -12...12, .decibels),
        Parameter("high", \.high, -12...12, .decibels),
    ]
}

package struct Session: Codable, Equatable, Sendable {
    package static let maxTracks = Int(ORB_TRACKS)
    package static let maxBars = 128
    static let maxNotes = Int(ORB_TRACK_NOTES)
    static let maxTotalNotes = 131_072
    package static let maxBeats = Double(maxBars) * Meter(16, 2).bar
    package static let maxTitle = 160
    package static let tempoRange = Double(ORB_TEMPO_MIN)...Double(ORB_TEMPO_MAX)
    /// Every filter is tuned for it.
    package static let rate = Int(ORB_RATE)
    static let settings: [@Sendable (Self, Self) -> Bool] = {
        func same<T: Equatable & Sendable>(_ field: KeyPath<Self, T> & Sendable) -> @Sendable (Self, Self) -> Bool {
            { $0[keyPath: field] == $1[keyPath: field] }
        }
        return [same(\.title), same(\.bpm), same(\.swingGrid)] + mix.map { same($0.path) }
    }()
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
    package static func seconds(frames: Int) -> Double { Double(frames) / Double(rate) }
    static func beats(frames: Int, bpm: Double) -> Double { Double(frames) * bpm / (60 * Double(rate)) }
    package var bars: Int { chords.count }
    package var beats: Double { Double(bars) * meter.bar }
    package var framesPerBeat: Double { 60 * Double(Self.rate) / bpm }
    package var frames: Int { Int((beats * framesPerBeat).rounded()) }
    package var key: String { (try? Chord(chords.first ?? "C").key) ?? "C" }
    package func audible(_ t: Track) -> Bool { !t.mute && (t.solo || !tracks.contains(where: \.solo)) }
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
        for i in tracks.indices where tracks[i].isPitched {
            for n in tracks[i].notes.indices {
                tracks[i].notes[n].pitch = (tracks[i].notes[n].pitch + semitones).clamped(0, 127)
            }
        }
        chords = chords.map { (try? Chord($0).offset(semitones)) ?? $0 }
    }
    package mutating func setChords(_ next: [String], follow: Bool, repeatMusic: Bool = false) throws {
        resize(next.count, repeatMusic: repeatMusic)
        for (i, chord) in next.enumerated() where chords[i] != chord { try setChord(i, to: chord, follow: follow) }
    }
    package mutating func setChord(_ bar: Int, to next: String, follow: Bool) throws {
        let target = try Chord(next)
        guard chords.indices.contains(bar) else { throw StudioError.message("Choose an existing bar.") }
        let old = try Chord(chords[bar])
        chords[bar] = target.label
        if !follow || old.label == target.label { return }
        let start = Double(bar) * meter.bar
        for i in tracks.indices where tracks[i].isPitched {
            for n in tracks[i].notes.indices {
                let e = tracks[i].notes[n]
                guard (start..<(start + meter.bar)).contains(e.at) else { continue }
                tracks[i].notes[n].pitch = old.adapt(e.pitch, to: target)
            }
        }
    }
    /// The baseline must have passed validation. Notes it shares are not checked
    /// again: arrays with the same storage compare in constant time.
    package func validated(against baseline: Self? = nil) throws -> Self {
        guard !title.isEmpty, title.count <= Self.maxTitle, Self.tempoRange.contains(bpm),
            Meter(meter.label) == meter, (1...Self.maxBars).contains(bars),
            tracks.count <= Self.maxTracks, [8, 16].contains(swingGrid),
            Self.mix.allSatisfy({ $0.accepts(self) })
        else { throw StudioError.message("Check tempo, time signature and loop length.") }
        if baseline?.chords != chords { for chord in chords { _ = try Chord(chord) } }
        var ids = Set<String>()
        var total = 0
        for (i, t) in tracks.enumerated() {
            let previous = baseline.flatMap { $0.tracks.indices.contains(i) ? $0.tracks[i] : nil }
            let verified = previous?.id == t.id && baseline?.beats == beats && previous?.notes == t.notes
            total += t.notes.count
            guard ids.insert(t.id).inserted, !t.id.isEmpty, t.id.count <= 48,
                t.id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) }),
                !t.name.isEmpty, t.name.count <= Track.maxName, Catalog.byID[t.sound] != nil,
                (0...255).contains(t.color), Track.mix.allSatisfy({ $0.accepts(t) }),
                t.notes.count <= Self.maxNotes, total <= Self.maxTotalNotes,
                verified
                    || (Set(t.notes.map(\.id)).count == t.notes.count
                        && t.notes.allSatisfy({
                            (0...127).contains($0.pitch) && (1...127).contains($0.velocity)
                                && (0..<beats).contains($0.at) && $0.length > 0 && $0.length <= Self.maxBeats
                                && $0.validExpression
                        }))
            else { throw StudioError.message("Invalid instrument, notes or mix on \(t.name.prefix(60)).") }
            if let clip = t.take {
                guard t.notes.isEmpty, Recording.trimRange.contains(clip.trimDB ?? 0),
                    Self.tempoRange.contains(clip.sourceBPM),
                    (0...Self.maxBeats).contains(clip.start),
                    clip.source.count.isMultiple(of: MemoryLayout<Float>.size),
                    (1...Recording.maxFrames).contains(clip.frames),
                    clip.peaks.count <= 2048, clip.peaks.allSatisfy(Recording.peakRange.contains)
                else { throw StudioError.message("The audio recording is damaged.") }
            }
        }
        return self
    }
}
extension Session {
    package static let mix: [Parameter<Session>] = [
        Parameter("master", \.master), Parameter("swing", \.swing), Parameter("humanize", \.humanize),
        Parameter("duck", \.duck),
    ]
}
