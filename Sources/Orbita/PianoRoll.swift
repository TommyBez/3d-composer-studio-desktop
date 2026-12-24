import AppKit
import Music

@MainActor
final class PianoRoll: ScoreRows {
    private unowned let canvas: ScoreCanvas
    private var row: CGFloat = 18
    private var pitches = [Int]()
    private var anchor = CGPoint.zero
    private var marquee: CGRect?
    private var initial = Set<UUID>()
    private var dragged: [Note] = []
    private var hit: Note?
    private var stretching = false
    private var previousPitch: Int?
    private var gesture = UUID()
    let header: CGFloat = 30
    let left: CGFloat = 65
    let margin: CGFloat = 0
    let minBar: CGFloat = 141
    let barOpacity: CGFloat = 0.18
    init(_ canvas: ScoreCanvas) { self.canvas = canvas }

    func divisions(of meter: Meter) -> Int { max(1, Int(round(meter.bar / canvas.state.step))) }
    func opacity(ofDivision i: Int, in meter: Meter) -> CGFloat {
        let onBeat =
            abs((Double(i) * canvas.state.step / meter.beat).truncatingRemainder(dividingBy: 1)) < 0.0001
        return onBeat ? 0.115 : 0.045
    }
    func fit(_ height: CGFloat, _ studio: Studio) -> CGFloat {
        if let t = studio.track, !t.instrument.pitched {
            let extras = Set(t.notes.map(\.pitch)).subtracting(t.instrument.percussionKeys).sorted(by: >)
            pitches = t.instrument.percussionKeys + extras
        } else {
            pitches = Array((0...127).reversed())
        }
        row = max(16, (height - header) / CGFloat(max(1, pitches.count)))
        return header + row * CGFloat(pitches.count)
    }
    func start(_ height: CGFloat, _ studio: Studio) -> CGPoint {
        guard let t = studio.track else { return .zero }
        let mean = t.notes.isEmpty ? t.instrument.typicalKey : t.notes.reduce(0) { $0 + $1.pitch } / t.notes.count
        let y = CGFloat(pitches.firstIndex(of: mean) ?? pitches.count / 2) * row
        return CGPoint(x: canvas.visible.minX, y: max(0, y - (height - header) * 0.5))
    }

    func drawRows(_ studio: Studio) {
        guard let t = studio.track else { return }
        let v = canvas.visible
        let width = canvas.bounds.width - left
        for (i, p) in pitches.enumerated() {
            let y = header + CGFloat(i) * row
            if y + row < v.minY || y > v.maxY { continue }
            let white = t.instrument.pitched ? !Pitch.isBlackKey(p) : i % 2 == 0
            canvas.fill(
                CGRect(x: left, y: y, width: width, height: row), NSColor(hex: white ? 0x1B1D22 : 0x15161B))
            canvas.fill(
                CGRect(x: left, y: y + row - 0.5, width: width, height: 0.5),
                p % 12 == 0 ? .white.withAlphaComponent(0.16) : .faint)
        }
    }
    func drawMusic(_ studio: Studio, in dirtyRect: NSRect) {
        guard let t = studio.track else { return }
        let color = NSColor.track(t.color)
        for n in t.notes {
            guard let r = noteBounds(n), r.intersects(dirtyRect) else { continue }
            let highlighted = canvas.state.notes.contains(n.id)
            canvas.fill(r, highlighted ? .white : color.withAlphaComponent(0.49 + CGFloat(n.velocity) / 252), 3)
            if r.width > 33 {
                canvas.text(
                    Pitch.name(n.pitch), r.minX + 4, r.midY - 6, 9, .black.withAlphaComponent(0.76), .semibold,
                    width: r.width - 8)
            }
            if let points = n.expression, points.count > 1, r.width > 49 {
                let bend = NSBezierPath()
                for (i, p) in points.enumerated() {
                    let x = r.minX + 24 + CGFloat(i) * (r.width - 31) / CGFloat(points.count - 1)
                    let y = r.midY - CGFloat(p.cents).clamped(-110, 110) / 220 * (r.height - 3)
                    if i == 0 { bend.move(to: CGPoint(x: x, y: y)) } else { bend.line(to: CGPoint(x: x, y: y)) }
                }
                NSColor.black.withAlphaComponent(0.57).setStroke()
                bend.lineWidth = 1.2
                bend.stroke()
            }
            if r.width > 15 {
                canvas.fill(
                    CGRect(x: r.maxX - 3.5, y: r.minY + 2.5, width: 1.2, height: r.height - 5),
                    .black.withAlphaComponent(0.3))
            }
        }
        if let marquee {
            canvas.fill(marquee, NSColor.limeInk.withAlphaComponent(0.10))
            NSColor.limeInk.setStroke()
            NSBezierPath(rect: marquee).stroke()
        }
    }
    func drawGutter(_ studio: Studio) {
        guard let t = studio.track else { return }
        let v = canvas.visible
        for (i, p) in pitches.enumerated() {
            let y = header + CGFloat(i) * row
            if y + row < canvas.ruler || y > v.maxY { continue }
            let black = t.instrument.pitched && Pitch.isBlackKey(p)
            canvas.fill(
                CGRect(x: v.minX, y: y, width: left - 1, height: row - 1),
                NSColor(hex: black ? 0x22242A : 0x32353C),
                2)
            canvas.text(
                t.instrument.pitched ? Pitch.name(p) : Catalog.name(p), v.minX + 2, y + row / 2 - 6, 10,
                p % 12 == 0 ? .limeInk : .white.withAlphaComponent(0.79), width: left - 5, center: true)
        }
    }

    private func noteBounds(_ n: Note) -> CGRect? {
        guard let i = pitches.firstIndex(of: n.pitch) else { return nil }
        return CGRect(
            x: left + n.at * canvas.pixels, y: header + CGFloat(i) * row + 1,
            width: max(3, n.length * canvas.pixels - 1.2), height: row - 2)
    }
    func press(_ event: NSEvent, at p: CGPoint, _ studio: Studio) {
        let i = Int((p.y - header) / row)
        guard let track = studio.track, pitches.indices.contains(i) else { return }
        if p.x < canvas.visible.minX + left {
            studio.audition(track.instrument, pitch: pitches[i], samples: track.samples)
            return
        }
        anchor = p
        gesture = UUID()
        let selection = studio.selectedNotes
        let shift = event.modifierFlags.contains(.shift)
        let duplication = event.modifierFlags.contains(.option)
        initial = shift ? selection : []
        if let n = track.notes.last(where: { noteBounds($0)?.insetBy(dx: -1, dy: 0).contains(p) == true }),
            let rect = noteBounds(n)
        {
            if event.clickCount > 1 || studio.pen && !duplication && !shift && rect.maxX - p.x > 5 {
                studio.editTrack(track.id, "delete note") { t in t.notes.removeAll { $0.id == n.id } }
                return
            }
            if shift && selection.contains(n.id) {
                studio.selectedNotes.remove(n.id)
                return
            }
            if !selection.contains(n.id) { studio.selectedNotes = initial.union([n.id]) }
            hit = n
            stretching = rect.maxX - p.x < min(7, rect.width * 0.33) && !duplication
            dragged = track.notes.filter { studio.selectedNotes.contains($0.id) }
            if duplication { dragged = dragged.map { $0.copied(at: $0.at) } }
            previousPitch = n.pitch
            studio.audition(
                track.instrument, pitch: n.pitch, velocity: n.velocity, duration: 0.2, samples: track.samples)
        } else if event.clickCount > 1 || studio.pen {
            let beats = studio.song.beats
            let t = TimeGrid(step: studio.grid).cell(canvas.time(p))
            if t < beats {
                let n = Note(t, pitches[i], min(studio.noteLength, beats - t), 90)
                studio.insert(n, on: track.id)
            }
        } else {
            studio.selectedNotes = initial
            marquee = CGRect(origin: p, size: .zero)
        }
    }
    func drag(_ event: NSEvent, to p: CGPoint, _ studio: Studio) {
        guard let t = studio.track else { return }
        if marquee != nil {
            let box = CGRect(
                x: min(anchor.x, p.x), y: min(anchor.y, p.y), width: abs(anchor.x - p.x),
                height: abs(anchor.y - p.y))
            marquee = box
            studio.selectedNotes = initial.union(
                t.notes.filter { noteBounds($0)?.intersects(box) == true }.map(\.id))
            canvas.needsDisplay = true
            return
        }
        guard let n = hit, !dragged.isEmpty else { return }
        let grid = TimeGrid(step: event.modifierFlags.contains(.control) ? 0 : studio.grid)
        var shift = grid.nearest((p.x - anchor.x) / canvas.pixels)
        let rows = Int(((anchor.y - p.y) / row).rounded())
        if !stretching {
            let lo = dragged.map(\.at).min() ?? 0
            let hi = dragged.map(\.at).max() ?? 0
            shift = shift.clamped(-lo, studio.song.beats - hi - 0.001)
        }
        var result = dragged
        for i in result.indices {
            if stretching {
                result[i].length = (result[i].length + shift).clamped(0.03125, Session.maxBeats)
            } else {
                result[i].at += shift
                if let j = pitches.firstIndex(of: result[i].pitch) {
                    result[i].pitch = pitches[(j - rows).clamped(0, pitches.count - 1)]
                }
            }
        }
        if let j = pitches.firstIndex(of: n.pitch), !stretching {
            let pitch = pitches[(j - rows).clamped(0, pitches.count - 1)]
            if pitch != previousPitch {
                studio.audition(t.instrument, pitch: pitch, duration: 0.15, samples: t.samples)
                previousPitch = pitch
            }
        }
        let ids = Set(result.map(\.id))
        studio.editTrack(t.id, "edit notes", group: gesture.uuidString) { part in
            part.editNotes { notes in
                notes.removeAll { ids.contains($0.id) }
                notes += result
            }
        }
        studio.selectedNotes = ids
        canvas.autoscroll(with: event)
    }
    func release() {
        hit = nil
        marquee = nil
        dragged = []
    }
    func rightPress(at p: CGPoint, _ studio: Studio) {
        guard let n = studio.track?.notes.last(where: { noteBounds($0)?.contains(p) == true }) else { return }
        studio.selectedNotes = [n.id]
        studio.deleteNotes()
    }
}
