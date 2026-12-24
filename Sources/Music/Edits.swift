import Foundation

package enum Action: Equatable, Sendable {
    case play, pause, stop, rewind, undo, redo, stopListening
    case record(CaptureMode)
    case hum(CaptureMode)
}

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

    package func rebased(from base: Session, onto current: Session, selected: String?) throws -> Self {
        guard current != base else { return self }
        let conflict = StudioError.message("You changed the same part. Send again to use the latest score.")
        guard current.chords == base.chords, current.meter == base.meter,
            current.tracks.map(\.id) == base.tracks.map(\.id),
            Session.settings.allSatisfy({ same in
                same(base, current) || same(base, session) || same(current, session)
            })
        else { throw conflict }
        for (old, live) in zip(base.tracks, current.tracks) where old != live {
            guard session.tracks.first(where: { $0.id == old.id }) == old else { throw conflict }
        }
        let result = try Self(changes, in: current, selected: selected, selection: selection)
        for (old, live) in zip(base.tracks, current.tracks) where old != live {
            guard result.session.tracks.first(where: { $0.id == live.id }) == live else { throw conflict }
        }
        guard Session.settings.allSatisfy({ same in same(base, current) || same(result.session, current) }) else {
            throw conflict
        }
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
        func setting<Root>(_ parameter: Parameter<Root>, at i: Int) throws -> Double {
            try size(i + 1)
            let scale = parameter.unit.scale
            return try num(i, parameter.range.lowerBound * scale, parameter.range.upperBound * scale) / scale
        }
        let op = [
            "play": Action.play, "pause": .pause, "stop": .stop, "rewind": .rewind,
            "undo": .undo, "redo": .redo, "stoplistening": .stopListening,
        ]
        if let action = op[command] {
            try size(1)
            actions.append(action)
            return
        }
        if let parameter = Session.mix.first(where: { $0.name == command }) {
            session[keyPath: parameter.path] = try setting(parameter, at: 1)
            return
        }
        switch command {
        case "title":
            session.title = String(w.dropFirst().joined(separator: " ").prefix(Session.maxTitle))
        case "bpm":
            try size(2)
            session.bpm = try num(1, Session.tempoRange.lowerBound, Session.tempoRange.upperBound)
        case "meter":
            try size(2)
            guard let meter = Meter(w[1]) else { throw failure }
            if session.meter != meter { session.setMeter(meter) }
        case "chords":
            guard (2...Session.maxBars + 1).contains(w.count) else { throw failure }
            let labels = try w.dropFirst().map { try Chord($0).label }
            try session.setChords(labels, follow: true)
        case "key":
            try size(2)
            let start = try Chord(session.chords[0])
            let target = try Chord(w[1])
            session.transpose(Pitch.delta(target.root - start.root))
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
            for i in session.tracks.indices { session.tracks[i].setSolo(false) }
        case "track":
            try size(3)
            guard let instrument = Catalog.byID[w[2].lowercased()] else { throw failure }
            if let i = session.index(w[1]) {
                guard !session.tracks[i].isAudio else { throw failure }
                session.tracks[i].changeSound(to: instrument)
            } else {
                guard session.tracks.count < Session.maxTracks else {
                    throw StudioError.message("This project already has \(Session.maxTracks) tracks.")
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
                t.setMute(true)
            case "unmute":
                try size(2)
                t.setMute(false)
            case "solo":
                try size(2)
                t.setSolo(true)
            case "transpose", "gesture", "velocity":
                guard command == "velocity" ? !t.isAudio : t.isPitched,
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
                    t.editNotes { notes in for j in targets { notes[j].pitch += offset } }
                } else if command == "velocity" {
                    let level = try integer(2, 1, 127)
                    for j in targets { t.notes[j].velocity = level }
                } else {
                    guard let shape = ExpressionCurve.Shape(rawValue: w[2]) else { throw failure }
                    for j in targets {
                        guard let lane = shape.lane else {
                            t.notes[j].expression = nil
                            continue
                        }
                        var curve = ExpressionCurve(t.notes[j])
                        curve.apply(shape, to: lane, duration: t.notes[j].length * 60 / session.bpm)
                        t.notes[j].expression = curve.value
                    }
                }
            case "part", "add":
                guard !t.isAudio, w.count > 2 else { throw failure }
                let n = try Notation.decode(
                    Array(w.dropFirst(2)), session: session, repeatPart: command == "part", kit: t.instrument.isKit)
                t.editNotes { if command == "part" { $0 = n } else { $0 += n } }
            case "clear":
                guard !t.isAudio, (3...4).contains(w.count) else { throw failure }
                let first = try integer(2, 1, session.bars)
                let last = w.count == 4 ? try integer(3, first, session.bars) : first
                let region = Double(first - 1) * session.meter.bar..<Double(last) * session.meter.bar
                t.notes.removeAll { region.contains($0.at) }
            default:
                guard let parameter = Track.mix.first(where: { $0.name == command }) else { throw failure }
                t[keyPath: parameter.path] = try setting(parameter, at: 2)
            }
            session.tracks[index] = t
        }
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
                    if total > Session.maxNotes { throw long }
                }
                current = dest.upperBound - 1
            } else {
                let pair = word.split(separator: "@", omittingEmptySubsequences: false)
                guard pair.count == 2, let velocity = Int(pair[1]), (1...127).contains(velocity) else {
                    throw failure
                }
                let fields = pair[0].split(separator: ":", omittingEmptySubsequences: false)
                let oneShot =
                    kit && fields.count == 2
                    && fields[1].split(separator: "+", omittingEmptySubsequences: false)
                        .allSatisfy { Int($0) != nil }
                guard fields.count == 3 || oneShot, let step = Double(fields[0]), (0..<(span * 4)).contains(step),
                    fields[1].count <= 128, let duration = oneShot ? 1 : Double(fields[2]), duration > 0,
                    duration <= Session.maxBeats * 4
                else { throw failure }
                bars[current]
                    .append(
                        Stroke(time: step / 4, token: String(fields[1]), length: duration / 4, velocity: velocity))
                total += 1
                if total > Session.maxNotes { throw long }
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
                    if output.count >= Session.maxNotes { throw long }
                    output.append(Note(Double(bar) * span + s.time, p, s.length, s.velocity))
                }
            }
        }
        guard !output.isEmpty else { throw StudioError.message("The proposed part has no notes.") }
        return output
    }
}
