import Foundation

package enum MIDI {
    package static let fileExtensions = ["mid", "midi"]
    static let header = Array("MThd".utf8)
    private static let chunk = Array("MTrk".utf8)
    /// Marks the text event that names the exact instrument of a part.
    private static let tag = "Orbita/"
    private static let ppq = 960
    private static let tick = 1 / Double(ppq)
    private static let wheelPerCent = 8192 / Double(Expression.centsRange.upperBound)
    private static let maxPressure = Double(Expression.pressureRange.upperBound)
    private struct Event {
        let tick, order: Int
        let data: [UInt8]
        init(_ at: Int, _ priority: Int, _ bytes: [UInt8]) {
            tick = at
            order = priority
            data = bytes
        }
    }
    private static func encoded(_ value: Int, _ bytes: Int) -> [UInt8] {
        (0..<bytes).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) }
    }
    private static func vlq(_ i: Int) -> [UInt8] {
        var value = i
        var word = [UInt8(value & 127)]
        value >>= 7
        while value > 0 {
            word.insert(UInt8((value & 127) | 128), at: 0)
            value >>= 7
        }
        return word
    }
    private static func string(_ kind: UInt8, _ text: String) -> [UInt8] {
        [0xff, kind] + vlq(text.utf8.count) + text.utf8
    }
    package static func encode(_ score: Session, performed: Bool = false) throws -> Data {
        _ = try score.validated()
        let parts = score.tracks.filter { !$0.isAudio && !$0.notes.isEmpty }
        guard !parts.isEmpty else { throw StudioError.message("The project has no MIDI notes to export.") }
        let end = Int((score.beats * Double(ppq)).rounded())
        var bytes = header + [0, 0, 0, 6, 0, 1] + encoded(1 + parts.count, 2) + encoded(ppq, 2)
        func track(_ events: [Event]) {
            var out = [UInt8]()
            var t = 0
            for event in events.sorted(by: { $0.tick == $1.tick ? $0.order < $1.order : $0.tick < $1.tick }) {
                out += vlq(event.tick - t)
                out += event.data
                t = event.tick
            }
            out += vlq(max(0, end - t)) + [0xff, 0x2f, 0]
            bytes += chunk + encoded(out.count, 4)
            bytes += out
        }
        let tempo = Int((60_000_000 / score.bpm).rounded())
        var conductor = [
            Event(0, 0, string(3, score.title)),
            Event(0, 1, [0xff, 0x51, 3] + encoded(tempo, 3)),
            Event(
                0, 2,
                [
                    0xff, 0x58, 4, UInt8(score.meter.numerator),
                    UInt8(score.meter.denominator.trailingZeroBitCount), 24, 8,
                ]),
        ]
        for (i, c) in score.chords.enumerated() {
            conductor.append(Event(Int(Double(i * ppq) * score.meter.bar), 3, string(6, c)))
        }
        track(conductor)
        var pitchedIndex = 0
        for t in parts {
            let drum = !t.instrument.pitched
            let portIndex = pitchedIndex / 15
            let pos = pitchedIndex % 15
            let channel: UInt8 = drum ? 9 : UInt8(pos < 9 ? pos : pos + 1)
            if !drum { pitchedIndex += 1 }
            var events = [
                Event(0, 0, string(3, t.name)),
                Event(0, 1, string(4, tag + t.sound)),
                Event(0, 2, [0xff, 0x21, 1, UInt8(portIndex)]),
                Event(0, 3, [0xc0 | channel, UInt8(t.instrument.gm.clamped(0, 127))]),
                Event(0, 4, [0xb0 | channel, 7, UInt8((127 * t.level).rounded())]),
                Event(0, 5, [0xb0 | channel, 10, UInt8((127 * t.pan).rounded())]),
            ]
            // A MIDI 1.0 pitch wheel affects a whole channel. Keep independent
            // chords in tune, and export the curve only for monophonic takes.
            let hasCurves = performed && !drum && t.notes.contains { $0.expression != nil }
            let mono = hasCurves && zip(t.notes, t.notes.dropFirst()).allSatisfy { $0.end <= $1.at + 0.00001 }
            if mono {
                for (control, value) in [
                    (101, 0), (100, 0), (6, Int(Expression.centsRange.upperBound) / 100), (38, 0), (101, 127),
                    (100, 127),
                ] {
                    events.append(Event(0, 6, [0xb0 | channel, UInt8(control), UInt8(value)]))
                }
            }
            func add(_ n: Note, at: Double, length: Double, velocity: Int, until: Double? = nil) {
                let key = UInt8(drum ? Catalog.standard(n.pitch) : n.pitch)
                let start = min(end - 1, Int((at * Double(ppq)).rounded()))
                let off = min(at + length, until ?? score.beats)
                let stop = min(end, max(start + 1, Int((off * Double(ppq)).rounded())))
                if mono, let curve = n.expression {
                    for (i, p) in curve.enumerated() {
                        let time = start + (stop - start - 1) * i / (curve.count - 1)
                        let wheel = (8192 + Int((Double(p.cents) * wheelPerCent).rounded())).clamped(0, 16383)
                        let expression = Int((Double(p.pressure) * 127 / maxPressure).rounded()).clamped(0, 127)
                        events.append(Event(time, 12, [0xe0 | channel, UInt8(wheel & 127), UInt8(wheel >> 7)]))
                        events.append(Event(time, 12, [0xb0 | channel, 11, UInt8(expression)]))
                    }
                    events.append(Event(stop, 11, [0xe0 | channel, 0, 64]))
                    events.append(Event(stop, 11, [0xb0 | channel, 11, 127]))
                }
                events.append(Event(start, 13, [0x90 | channel, key, UInt8(velocity.clamped(1, 127))]))
                events.append(Event(stop, 10, [0x80 | channel, key, 0]))
            }
            if performed {
                let notes = score.performance(t)
                for (i, n) in notes.enumerated() {
                    let until = mono && i + 1 < notes.count ? Double(notes[i + 1].frame) / score.framesPerBeat : nil
                    add(
                        n.note, at: Double(n.frame) / score.framesPerBeat,
                        length: Double(n.length) / score.framesPerBeat,
                        velocity: Int((127 * n.velocity).rounded()), until: until)
                }
            } else {
                for n in t.notes { add(n, at: n.at, length: n.length, velocity: n.velocity) }
            }
            track(events)
        }
        return Data(bytes)
    }

    private static let invalid = StudioError.message("This is not a valid format 0 or 1 MIDI file.")
    private struct Reader {
        let bytes: [UInt8]
        var offset = 0
        var limit: Int
        init(_ data: Data) {
            bytes = Array(data)
            limit = data.count
        }
        mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
            guard n >= 0, n <= limit - offset else { throw invalid }
            defer { offset += n }
            return bytes[offset..<offset + n]
        }
        mutating func int(_ count: Int = 1) throws -> Int { try take(count).reduce(0) { $0 * 256 + Int($1) } }
        mutating func delta() throws -> Int {
            var value = 0
            for _ in 0..<4 {
                let b = try int()
                value = (value << 7) | (b & 127)
                if b < 128 { return value }
            }
            throw invalid
        }
    }
    private struct Channel {
        var program = 0
        var level, pan: Double?
        var on = [Int: (Double, Int)]()
        var held = Set<Int>()
        var pedal = false
        var bend: Int16 = 0
        var pressure: Int16?
        var curve = [(at: Double, value: Expression)]()
        var notes = [Note]()

        mutating func gesture(_ beat: Double) {
            guard on.count == 1 else { return }
            let point = Expression(cents: bend, pressure: pressure ?? Expression.neutral.pressure)
            if let last = curve.last, last.at == beat {
                curve[curve.count - 1].value = point
            } else if curve.count < 512 {
                curve.append((beat, point))
            }
        }
        mutating func start(_ key: Int, _ velocity: Int, _ beat: Double) {
            release(key, beat, force: true)
            on[key] = (beat, velocity)
            curve.removeAll(keepingCapacity: true)
            gesture(beat)
        }
        mutating func sustain(_ enabled: Bool, _ beat: Double) {
            pedal = enabled
            if !enabled {
                for key in held { release(key, beat, force: true) }
            }
        }
        mutating func release(_ key: Int, _ beat: Double, force: Bool = false) {
            guard let (start, vel) = on[key] else { return }
            if pedal && !force {
                held.insert(key)
                return
            }
            held.remove(key)
            on.removeValue(forKey: key)
            var note = Note(start, key, max(MIDI.tick, beat - start), vel)
            if on.isEmpty && !curve.isEmpty && (curve.count > 1 || curve[0].value.cents != 0 || pressure != nil) {
                let count = min(Expression.maxPoints, max(2, curve.count))
                var points = [Expression]()
                var index = 0
                for i in 0..<count {
                    let time = start + note.length * Double(i) / Double(count - 1)
                    while index + 1 < curve.count && curve[index + 1].at <= time + MIDI.tick { index += 1 }
                    points.append(curve[index].value)
                }
                note.expression = points
            }
            curve.removeAll(keepingCapacity: true)
            notes.append(note)
        }
    }
    /// SMPTE divisions and the independent sequences of format 2 have no common musical time, so both are refused.
    package static func decode(_ file: Data, title: String = "Imported MIDI") throws -> Session {
        guard file.count <= 64_000_000 else { throw StudioError.message("Choose a MIDI file up to 64 MB.") }
        var input = Reader(file)
        guard try input.take(4).elementsEqual(header) else { throw invalid }
        let size = try input.int(4)
        guard size >= 6, try input.int(2) <= 1 else { throw invalid }
        let number = try input.int(2)
        let division = try input.int(2)
        guard (1...256).contains(number), division > 0 && division < 0x8000 else { throw invalid }
        _ = try input.take(size - 6)
        var storedTitle = String(title.prefix(Session.maxTitle))
        var tempo: Double?
        var meter: Meter?
        var markers = [Int: String]()
        var parts: [Track] = []
        var maxTime = 0.0
        var noteCount = 0
        for index in 0..<number {
            guard try input.take(4).elementsEqual(chunk) else { throw invalid }
            let length = try input.int(4)
            guard length <= input.limit - input.offset else { throw invalid }
            input.limit = input.offset + length
            var tick = 0
            var last = 0
            var instrument: Instrument?
            var name = ""
            var channels = [Int: Channel]()
            while input.offset < input.limit {
                tick += try input.delta()
                let time = Double(tick) / Double(division)
                guard time <= Session.maxBeats + 0.0001 else {
                    throw StudioError.message("The MIDI sequence exceeds \(Session.maxBars) bars.")
                }
                maxTime = max(maxTime, time)
                var status = try input.int()
                if status < 0x80 {
                    guard last != 0 else { throw invalid }
                    status = last
                    input.offset -= 1
                }
                if status == 0xff {
                    let type = try input.int()
                    let count = try input.delta()
                    let payload = try input.take(count)
                    if type == 47 { break }
                    if type == 0x51 && count == 3 && tempo == nil {
                        let micros = payload.reduce(0) { $0 * 256 + Int($1) }
                        guard micros > 0 else { throw invalid }
                        tempo = (60_000_000 / Double(micros) * 1000).rounded() / 1000
                    } else if type == 0x58 && count == 4 && meter == nil {
                        let values = Array(payload)
                        guard values[1] <= 4, let signature = Meter("\(values[0])/\(1<<values[1])") else {
                            throw invalid
                        }
                        meter = signature
                    } else if count <= 1024 && [3, 4, 6].contains(type) {
                        let value = String(decoding: payload, as: UTF8.self)
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                        if type == 3 { name = String(value.prefix(Track.maxName)) }
                        if type == 4 && value.hasPrefix(tag) {
                            instrument = Catalog.byID[String(value.dropFirst(tag.count))]
                        }
                        if type == 6, (try? Chord(value)) != nil { markers[tick] = value }
                    }
                    continue
                }
                if status == 0xf0 || status == 0xf7 {
                    last = 0
                    let count = try input.delta()
                    _ = try input.take(count)
                    continue
                }
                guard status < 0xf0 else { throw invalid }
                last = status
                let ch = status & 15
                let kind = status >> 4
                let key = try input.int()
                let value = [12, 13].contains(kind) ? 0 : try input.int()
                guard key <= 127 && value <= 127 else { throw invalid }
                switch kind {
                case 8, 9:
                    if kind == 9 && value > 0 {
                        noteCount += 1
                        if noteCount > Session.maxTotalNotes {
                            throw StudioError.message("The MIDI file has too many notes.")
                        }
                        channels[ch, default: Channel()].start(key, value, time)
                    } else {
                        channels[ch, default: Channel()].release(key, time)
                    }
                case 11:
                    if key == 7 { channels[ch, default: Channel()].level = Double(value) / 127 }
                    if key == 10 { channels[ch, default: Channel()].pan = Double(value) / 127 }
                    if key == 11 {
                        channels[ch, default: Channel()].pressure = Int16(
                            (Double(value) * maxPressure / 127).rounded())
                        channels[ch, default: Channel()].gesture(time)
                    }
                    if key == 64 { channels[ch, default: Channel()].sustain(value >= 64, time) }
                case 14:
                    channels[ch, default: Channel()].bend = Int16(
                        (Double((value << 7) + key - 8192) / wheelPerCent).rounded())
                    channels[ch, default: Channel()].gesture(time)
                case 12 where channels[ch]?.notes.isEmpty ?? true: channels[ch, default: Channel()].program = key
                default: break
                }
            }
            input.offset = input.limit
            input.limit = input.bytes.count
            if index == 0 && channels.isEmpty && !name.isEmpty { storedTitle = name }
            for ch in channels.keys.sorted() {
                guard var channel = channels[ch] else { continue }
                for key in channel.on.keys { channel.release(key, Double(tick) / Double(division), force: true) }
                if channel.notes.isEmpty { continue }
                let sound =
                    instrument?.id
                    ?? (ch == 9
                        ? "live"
                        : Catalog.instruments.first(where: { $0.pitched && $0.gm == channel.program })?.id
                            ?? "piano")
                var part = Track(
                    id: "m\(parts.count+1)", sound: sound, color: parts.count, name: name.isEmpty ? nil : name,
                    notes: channel.notes.sorted(by: Note.order))
                if let level = channel.level { part.level = level }
                if let pan = channel.pan { part.pan = pan }
                parts.append(part)
            }
        }
        guard !parts.isEmpty else { throw StudioError.message("No playable MIDI notes found.") }
        let signature = meter ?? Meter()
        let bars = max(1, Int(ceil(maxTime / signature.bar - 0.0000001)))
        guard bars <= Session.maxBars else {
            throw StudioError.message("Import at most \(Session.maxBars) bars at once.")
        }
        var chord = "C"
        let chords = (0..<bars)
            .map { i in
                let tick = Int((Double(i * division) * signature.bar).rounded())
                chord = markers[tick] ?? chord
                return chord
            }
        var song = Session(title: storedTitle, bpm: tempo ?? 120, meter: signature, chords: chords, tracks: parts)
        song.humanize = 0
        return try song.validated()
    }
}
