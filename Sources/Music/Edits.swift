import Foundation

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

package enum Action: Equatable, Sendable {
    case play, pause, stop, rewind, undo, redo, stopListening
    case record(CaptureMode)
    case hum(CaptureMode)
}

/// A model response is a transaction. The original score remains intact until
/// the entire change, including the last bar, has passed validation.
package struct ScoreEdit: Sendable {
    package var session: Session
    package var actions: [Action] = []
    package var subject: String?
    package var changes: [String]
    private let focus: String?
    private let selection: Set<UUID>
    package init(_ changes: [String], in song: Session, selected: String? = nil, selection: Set<UUID> = []) throws {
        self.focus = selected
        self.selection = selection
        self.changes = changes
        self.session = song
        self.subject = selected
        guard changes.count <= 512, changes.reduce(0, { $0 + $1.utf8.count }) <= 320_000 else {
            throw StudioError.message("The change is too large. Try a shorter passage.")
        }
        for change in changes { try edit(change) }
        if actions.contains(.undo) || actions.contains(.redo) {
            guard changes.count == 1 else { throw StudioError.message("Ask for undo or redo separately.") }
        }
        let captures = actions.filter {
            if case .record = $0 { return true }
            if case .hum = $0 { return true }
            return false
        }
        guard captures.count <= 1 else { throw StudioError.message("Record one part at a time.") }
        _ = try session.validated()
    }

    /// Keep manual edits made while a model is composing. Reject a transaction
    /// if its result would overwrite a change to the same part or master control.
    package func rebased(from base: Session, onto current: Session, selected: String?) throws -> Self {
        guard current != base else { return self }
        func compatible<T: Equatable>(_ field: KeyPath<Session, T>) -> Bool {
            let old = base[keyPath: field]
            let live = current[keyPath: field]
            let proposed = session[keyPath: field]
            return old == live || old == proposed || live == proposed
        }
        let conflict = StudioError.message("You changed the same part. Send again to use the latest score.")
        guard current.chords == base.chords, current.meter == base.meter,
            current.tracks.map(\.id) == base.tracks.map(\.id),
            compatible(\.bpm), compatible(\.swing), compatible(\.swingGrid), compatible(\.humanize),
            compatible(\.duck), compatible(\.master), compatible(\.title)
        else { throw conflict }
        for (old, live) in zip(base.tracks, current.tracks) where old != live {
            guard session.tracks.first(where: { $0.id == old.id }) == old else { throw conflict }
        }
        let result = try Self(changes, in: current, selected: selected, selection: selection)
        // Replaying a broad operation such as "unsolo all" must not also
        // change a channel the original plan left untouched.
        for (old, live) in zip(base.tracks, current.tracks) where old != live {
            guard result.session.tracks.first(where: { $0.id == live.id }) == live else { throw conflict }
        }
        func retained<T: Equatable>(_ field: KeyPath<Session, T>) -> Bool {
            base[keyPath: field] == current[keyPath: field]
                || result.session[keyPath: field] == current[keyPath: field]
        }
        guard retained(\.bpm), retained(\.swing), retained(\.swingGrid), retained(\.humanize),
            retained(\.duck), retained(\.master), retained(\.title)
        else { throw conflict }
        return result
    }

    private mutating func edit(_ line: String) throws {
        let w = line.split(whereSeparator: \.isWhitespace).map(String.init)
        guard let command = w.first?.lowercased() else { return }
        let failure = StudioError.message("That change could not be played. Try asking for one part at a time.")
        func value(_ i: Int) throws -> String {
            guard w.indices.contains(i) else { throw failure }
            return w[i]
        }
        func num(_ i: Int, _ min: Double, _ max: Double) throws -> Double {
            guard let n = try Double(value(i)), (min...max).contains(n) else { throw failure }
            return n
        }
        func integer(_ i: Int, _ min: Int, _ max: Int) throws -> Int {
            guard let n = try Int(value(i)), (min...max).contains(n) else { throw failure }
            return n
        }
        func size(_ n: Int) throws { guard w.count == n else { throw failure } }
        let op = [
            "play": Action.play, "pause": .pause, "stop": .stop, "rewind": .rewind,
            "undo": .undo, "redo": .redo, "stoplistening": .stopListening,
        ]
        if let action = op[command] {
            try size(1)
            actions.append(action)
            return
        }
        switch command {
        case "title":
            session.title = String(w.dropFirst().joined(separator: " ").prefix(160))
        case "bpm":
            try size(2)
            session.bpm = try num(1, 30, 260)
        case "meter":
            try size(2)
            guard let meter = Meter(w[1]) else { throw failure }
            if session.meter != meter { session.setMeter(meter) }
        case "chords":
            guard (2...Session.maxBars + 1).contains(w.count) else { throw failure }
            let labels = try w.dropFirst().map { try Chord($0).label }
            session.resize(labels.count)
            for (i, symbol) in labels.enumerated() where session.chords[i] != symbol {
                try session.setChord(i, to: symbol, follow: true)
            }
        case "key":
            try size(2)
            let start = try Chord(session.chords[0])
            let target = try Chord(w[1])
            session.transpose(Pitch.delta(target.root - start.root))
        case "swing", "humanize", "duck", "master":
            try size(2)
            let x = try num(1, 0, 100) / 100
            switch command {
            case "swing": session.swing = x
            case "humanize": session.humanize = x
            case "duck": session.duck = x
            default: session.master = x
            }
        case "record", "hum":
            try size(2)
            guard let mode = CaptureMode(rawValue: w[1]), mode != .command else { throw failure }
            actions.append(command == "record" ? .record(mode) : .hum(mode))
        case "vocal":
            guard w.count == 2 || w.count == 3, let style = VocalStyle(rawValue: w.last ?? "") else {
                throw failure
            }
            guard let index = session.tracks.lastIndex(where: { $0.isAudio && (w.count == 2 || w[1] == $0.id) })
            else {
                throw StudioError.message("Record a vocal take first.")
            }
            session.tracks[index].take?.style = style
            subject = session.tracks[index].id
        case "unsolo":
            try size(1)
            for i in session.tracks.indices { session.tracks[i].solo = false }
        case "track":
            try size(3)
            guard let instrument = Catalog.byID[w[2].lowercased()] else { throw failure }
            if let i = session.index(w[1]) {
                guard !session.tracks[i].isAudio else { throw failure }
                session.tracks[i].changeSound(to: instrument)
            } else {
                guard session.tracks.count < Session.maxTracks else {
                    throw StudioError.message("This project already has 64 tracks.")
                }
                session.tracks.append(Track(id: w[1], sound: instrument.id, color: session.tracks.count))
            }
            subject = w[1]
        default:
            let id = try value(1)
            guard let index = session.index(id) else { throw failure }
            subject = id
            var t = session.tracks[index]
            switch command {
            case "remove":
                try size(2)
                session.tracks.remove(at: index)
                subject = nil
                return
            case "mute":
                try size(2)
                t.mute = true
                t.solo = false
            case "unmute":
                try size(2)
                t.mute = false
            case "solo":
                try size(2)
                t.solo = true
                t.mute = false
            case "transpose", "gesture", "velocity":
                guard !t.isAudio, command == "velocity" || t.instrument.pitched,
                    (3...6).contains(w.count)
                else { throw failure }
                let targets: [Int]
                switch w.count {
                case 3: targets = Array(t.notes.indices)
                case 4:
                    guard w[3] == "selected", id == focus, !selection.isEmpty else { throw failure }
                    targets = t.notes.indices.filter { selection.contains(t.notes[$0].id) }
                    guard targets.count == selection.count else { throw failure }
                default:
                    let span = session.meter.bar
                    let bar = try integer(3, 1, session.bars) - 1
                    let step = try num(4, 0, span * 4)
                    guard step < span * 4 else { throw failure }
                    let onset = Double(bar) * span + step / 4
                    let key = w.count == 6 ? try Pitch.parse(w[5]) : nil
                    targets = t.notes.indices.filter {
                        abs(t.notes[$0].at - onset) < 0.0002 && (key == nil || key == t.notes[$0].pitch)
                    }
                }
                guard !targets.isEmpty else { throw failure }
                if command == "transpose" {
                    let offset = try integer(2, -48, 48)
                    for j in targets { t.notes[j].pitch += offset }
                    t.notes.sort(by: Note.order)
                } else if command == "velocity" {
                    let level = try integer(2, 1, 127)
                    for j in targets { t.notes[j].velocity = level }
                } else {
                    guard let shape = ExpressionCurve.Shape(rawValue: w[2]) else { throw failure }
                    let lane: ExpressionCurve.Lane = shape == .swell || shape == .crescendo ? .pressure : .pitch
                    for j in targets {
                        if shape == .flat {
                            t.notes[j].expression = nil
                            continue
                        }
                        var curve = ExpressionCurve(t.notes[j])
                        curve.apply(shape, to: lane, duration: t.notes[j].length * 60 / session.bpm)
                        t.notes[j].expression = curve.value
                    }
                }
            case "low", "high", "width":
                try size(3)
                switch command {
                case "low": t.low = try num(2, -12, 12)
                case "high": t.high = try num(2, -12, 12)
                default: t.width = try num(2, 0, 200) / 100
                }
            case "part", "add":
                guard !t.isAudio, w.count > 2 else { throw failure }
                let n = try Notation.decode(
                    Array(w.dropFirst(2)), session: session, repeatPart: command == "part", kit: t.instrument.isKit)
                if command == "part" { t.notes = n } else { t.notes += n }
                t.notes.sort(by: Note.order)
            case "clear":
                guard !t.isAudio, (3...4).contains(w.count) else { throw failure }
                let first = try integer(2, 1, session.bars)
                let last = w.count == 4 ? try integer(3, first, session.bars) : first
                let region = Double(first - 1) * session.meter.bar..<Double(last) * session.meter.bar
                t.notes.removeAll { region.contains($0.at) }
            default:
                try size(3)
                guard let path = Self.parameters[command] else { throw failure }
                t[keyPath: path] = try num(2, 0, 100) / 100
            }
            session.tracks[index] = t
        }
    }
    private static var parameters: [String: WritableKeyPath<Track, Double>] {
        [
            "level": \.level, "pan": \.pan, "tone": \.tone, "reverb": \.reverb, "delay": \.delay,
            "attack": \.attack, "release": \.release, "motion": \.motion, "touch": \.touch, "phaser": \.phaser,
            "rotary": \.rotary, "drive": \.drive,
        ]
    }
}

private enum Notation {
    struct Stroke {
        var time: Double
        var token: String
        var length: Double
        var velocity: Int
    }
    static func decode(_ words: [String], session: Session, repeatPart: Bool, kit: Bool) throws -> [Note] {
        let end = session.bars
        let span = session.meter.bar
        let numbered = words.contains { ($0.hasSuffix("|") && $0 != "|") || $0.contains("=") }
        var bars = Array(repeating: [Stroke](), count: end)
        var current = 0
        var used = 1
        var total = 0
        let long = StudioError.message("Too many notes in one track.")
        for word in words {
            let failure = StudioError.message(
                "Some notes do not fit this instrument or loop. The score is unchanged.")
            if word.hasSuffix("|") {
                if word == "|" {
                    current += 1
                } else {
                    guard let n = Int(word.dropLast()), (1...end).contains(n) else { throw failure }
                    current = n - 1
                }
                guard current < end else { throw failure }
                used = max(used, current + 1)
            } else if word.contains("=") {
                let pieces = word.split(separator: "=", omittingEmptySubsequences: false)
                func indices(_ s: Substring) throws -> Range<Int> {
                    let limits = s.split(separator: "-", omittingEmptySubsequences: false)
                    guard (1...2).contains(limits.count), let a = Int(limits[0]), (1...end).contains(a),
                        let b = Int(limits.last ?? ""), (a...end).contains(b)
                    else { throw failure }
                    return (a - 1)..<b
                }
                guard pieces.count == 2 else { throw failure }
                let dest = try indices(pieces[0])
                let source = try indices(pieces[1])
                guard source.upperBound <= dest.lowerBound else { throw failure }
                for i in dest {
                    bars[i] = bars[source.lowerBound + (i - dest.lowerBound) % source.count]
                    total += bars[i].count
                    if total > 32768 { throw long }
                }
                current = dest.upperBound - 1
            } else {
                let pair = word.split(separator: "@", omittingEmptySubsequences: false)
                guard pair.count == 2, let velocity = Int(pair[1]), (1...127).contains(velocity) else {
                    throw failure
                }
                let fields = pair[0].split(separator: ":", omittingEmptySubsequences: false)
                // One-shot kit hits can omit the gate. Explicit durations,
                // flams, and every pitched note still require strict validation.
                let oneShot =
                    kit && fields.count == 2
                    && fields[1].split(separator: "+", omittingEmptySubsequences: false)
                        .allSatisfy { Int($0) != nil }
                guard fields.count == 3 || oneShot, let step = Double(fields[0]), (0..<(span * 4)).contains(step),
                    fields[1].count <= 128, let duration = oneShot ? 1 : Double(fields[2]), duration > 0,
                    duration <= 16384
                else { throw failure }
                bars[current]
                    .append(
                        Stroke(time: step / 4, token: String(fields[1]), length: duration / 4, velocity: velocity))
                total += 1
                if total > 32768 { throw long }
            }
        }
        var output = [Note]()
        var previous = [Int]()
        for bar in 0..<end {
            let chord = try Chord(session.chords[bar])
            let index = repeatPart && !numbered ? bar % used : bar
            var voicing: [Int]?
            for s in bars[index] {
                let pitches: [Int]
                switch s.token {
                case "*":
                    if voicing == nil { voicing = chord.voiced(previous: previous) }
                    pitches = voicing ?? []
                    previous = pitches
                case "R": pitches = [chord.bassNote]
                default:
                    pitches = try s.token.split(separator: "+", omittingEmptySubsequences: false)
                        .map { try Pitch.parse(String($0)) }
                }
                for p in pitches {
                    if output.count >= 32768 { throw long }
                    output.append(Note(Double(bar) * span + s.time, p, s.length, s.velocity))
                }
            }
        }
        guard !output.isEmpty else { throw StudioError.message("The proposed part has no notes.") }
        return output
    }
}

extension Session {
    package func descriptionForComposer(selected: String?, previous: String?, selection: Set<UUID> = []) -> String {
        func pct(_ x: Double) -> Int { Int((x * 100).rounded()) }
        var lines = [
            "bpm \(bpm.short) meter \(meter.label) chords \(chords.joined(separator:" "))",
            "master \(pct(master)) swing \(pct(swing)) humanize \(pct(humanize)) duck \(pct(duck))",
        ]
        let priority = [selected, previous].compactMap { $0 }
        let ordered = tracks.filter { priority.contains($0.id) } + tracks.filter { !priority.contains($0.id) }
        var budget = 210_000
        for t in ordered {
            let label = (try? String(decoding: JSONEncoder().encode(t.name), as: UTF8.self)) ?? ""
            let patch = t.take.map { "vocal preset=\($0.style.rawValue)" } ?? t.sound
            lines.append(
                "track \(t.id) \(patch) name=\(label) level=\(pct(t.level)) pan=\(pct(t.pan)) tone=\(pct(t.tone)) reverb=\(pct(t.reverb)) delay=\(pct(t.delay)) attack=\(pct(t.attack)) release=\(pct(t.release)) touch=\(pct(t.touch)) motion=\(pct(t.motion)) rotary=\(pct(t.rotary)) phaser=\(pct(t.phaser)) drive=\(pct(t.drive)) width=\(pct(t.width)) low=\(t.low.short) high=\(t.high.short)\(t.mute ? " muted" : "")\(t.solo ? " solo" : "")"
            )
            guard !t.notes.isEmpty else { continue }
            let span = meter.bar
            let groups = Dictionary(grouping: t.notes.sorted(by: Note.order)) { Int($0.at / span) }
            var written = [String: Int]()
            var tokens = [String]()
            for i in 0..<bars {
                guard let notes = groups[i] else { continue }
                if budget <= 0 {
                    tokens.append("[remaining notes omitted, preserve them]")
                    break
                }
                let s =
                    notes.map {
                        "\((($0.at - Double(i)*span)*4).short):\($0.pitch):\(($0.length*4).short)@\($0.velocity)"
                    }
                    .joined(separator: " ")
                let token: String
                if let original = written[s] {
                    token = "\(i+1)=\(original)"
                } else {
                    token = "\(i+1)| \(s)"
                    written[s] = i + 1
                }
                guard token.utf8.count <= budget else {
                    tokens.append("[remaining notes omitted, preserve them]")
                    budget = 0
                    break
                }
                budget -= token.utf8.count
                tokens.append(token)
            }
            lines.append("part \(t.id) " + tokens.joined(separator: " "))
        }
        if tracks.isEmpty { lines.append("Empty score.") }
        if let s = selected {
            lines.append("Selected track \(s).")
            if !selection.isEmpty, let i = index(s) {
                let chosen = tracks[i].notes.filter { selection.contains($0.id) }
                let positions = chosen.prefix(32)
                    .map { n in
                        let bar = Int(n.at / meter.bar)
                        let tick = (n.at - Double(bar) * meter.bar) * 4
                        return "\(bar+1)|\(tick.short):\(n.pitch)@\(n.velocity)"
                    }
                lines.append(
                    "\(chosen.count) selected notes on \(s). Use the selected suffix for these notes. First positions: "
                        + positions.joined(separator: " "))
            }
        }
        if let s = previous { lines.append("Last subject \(s).") }
        return lines.joined(separator: "\n")
    }
}
