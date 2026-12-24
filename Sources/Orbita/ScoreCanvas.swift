import AppKit
import Music
import StageKit

extension NSColor {
    fileprivate static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
    }
    fileprivate static func track(_ index: Int) -> NSColor { .rgb(Spectrum.colors[index % Spectrum.colors.count]) }
    fileprivate static let limeInk = NSColor.rgb(0xD4FF71)
    fileprivate static let faint = NSColor.white.withAlphaComponent(0.065)
}
@MainActor
final class ScoreCanvas: NSView {
    weak var owner: Studio?
    var version: UInt64 = 0, zoom: CGFloat = 1, layoutMode: WorkspaceTab = .arrangement, selection = Set<UUID>()
    var key: String?, step: Double = 0.25, beat: Double = 0, pen = false
    private var row: CGFloat = 18
    private var pitches = [Int]()
    private var header: CGFloat { piano ? 30 : 35 }
    private var left: CGFloat { piano ? 65 : 19 }
    private let head = CAShapeLayer()
    private var anchor = CGPoint.zero
    private var marquee: CGRect?
    private var initial = Set<UUID>()
    private var drag: [Note] = []
    private var hit: Note?
    private var stretching = false
    private var seekDrag = false
    private var duplication = false
    private var previousPitch: Int?
    private var slide = UUID()
    private var piano: Bool { layoutMode == .piano }
    private var margin: CGFloat { piano ? 0 : 7 }
    private var pixels: CGFloat { max(1, (bounds.width - left - margin) / max(0.001, owner?.song.beats ?? 1)) }
    private var visible: NSRect { visibleRect.integral }
    private var ruler: CGFloat { visible.minY + header }
    private var waitingForCenter = false

    init(_ owner: Studio) {
        self.owner = owner
        super.init(frame: .zero)
        wantsLayer = true
        head.fillColor = NSColor.limeInk.cgColor
        head.zPosition = 10
        head.actions = ["position": NSNull(), "bounds": NSNull(), "path": NSNull(), "hidden": NSNull()]
        layer?.addSublayer(head)
        setAccessibilityElement(true)
        setAccessibilityLabel("Score editor")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            if head.superlayer !== layer { layer?.addSublayer(head) }
            Task { @MainActor [weak self] in self?.moveHead() }
        }
    }
    override func layout() {
        super.layout()
        moveHead()
    }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() {
        super.resetCursorRects()
        if piano && pen { addCursorRect(bounds, cursor: .crosshair) }
    }
    func layoutGrid(_ size: CGSize, center: Bool = false) {
        guard let studio = owner else { return }
        if size.width < 2 || size.height < 2 {
            waitingForCenter = waitingForCenter || center
            return
        }
        let song = studio.song
        let minBar: CGFloat = piano ? 141 : 65
        let w = left + margin + max(size.width - left - margin, CGFloat(song.bars) * minBar) * zoom
        let h: CGFloat
        if piano {
            if let t = studio.track, !t.instrument.pitched {
                let extras = Set(t.notes.map(\.pitch)).subtracting(t.instrument.percussionKeys).sorted(by: >)
                pitches = t.instrument.percussionKeys + extras
            } else {
                pitches = Array((0...127).reversed())
            }
            row = max(16, (size.height - header) / CGFloat(max(1, pitches.count)))
            h = header + row * CGFloat(pitches.count)
        } else {
            row = max(14, (size.height - header - margin) / CGFloat(max(1, song.tracks.count)))
            h = header + row * CGFloat(song.tracks.count) + margin
        }
        let next = CGSize(width: round(w), height: max(size.height, round(h)))
        if frame.size != next { setFrameSize(next) }
        if center || waitingForCenter {
            waitingForCenter = false
            if piano, let t = studio.track {
                let mean =
                    t.notes.isEmpty ? t.instrument.typicalKey : t.notes.reduce(0) { $0 + $1.pitch } / t.notes.count
                let pos = CGFloat(pitches.firstIndex(of: mean) ?? pitches.count / 2) * row
                scroll(CGPoint(x: visible.minX, y: max(0, pos - (size.height - header) * 0.5)))
            } else {
                scroll(.zero)
            }
            window?.invalidateCursorRects(for: self)
        }
    }
    func moveHead() {
        let v = visible
        let x = left + beat * pixels
        if head.superlayer !== layer { layer?.addSublayer(head) }
        head.isHidden = v.isEmpty || x < v.minX + left - 0.1 || x > v.maxX
        if head.isHidden { return }
        let h = max(1, v.height)
        if abs(head.bounds.height - h) > 0.1 {
            head.bounds = CGRect(x: 0, y: 0, width: 11, height: h)
            let path = CGMutablePath()
            path.addLines(between: [
                CGPoint(x: 0, y: 0), CGPoint(x: 11, y: 0), CGPoint(x: 11, y: 4), CGPoint(x: 6.25, y: 8),
                CGPoint(x: 6.25, y: h), CGPoint(x: 4.75, y: h), CGPoint(x: 4.75, y: 8), CGPoint(x: 0, y: 4),
            ])
            path.closeSubpath()
            head.path = path
        }
        head.position = CGPoint(x: x.rounded() + 0.5, y: v.midY)
    }
    private func fill(_ rect: CGRect, _ color: NSColor, _ r: CGFloat = 0) {
        guard rect.width > 0 && rect.height > 0 else { return }
        color.setFill()
        if r > 0 { NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill() } else { rect.fill() }
    }
    private func text(
        _ value: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: NSColor,
        _ weight: NSFont.Weight = .medium, width: CGFloat = 90, center: Bool = false
    ) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        if center { style.alignment = .center }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, .foregroundColor: color, .paragraphStyle: style,
        ]
        (value as NSString)
            .draw(in: NSRect(x: x, y: y, width: max(1, width), height: 18), withAttributes: attributes)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let studio = owner else { return }
        let s = studio.song
        let v = visible
        let length = pixels * s.meter.bar
        fill(dirtyRect, .rgb(0x101115))
        if piano, let t = studio.track {
            for (i, p) in pitches.enumerated() {
                let y = header + CGFloat(i) * row
                if y + row < v.minY || y > v.maxY { continue }
                let white = t.instrument.pitched ? ![1, 3, 6, 8, 10].contains(p % 12) : i % 2 == 0
                fill(
                    CGRect(x: left, y: y, width: bounds.width - left, height: row),
                    .rgb(white ? 0x1B1D22 : 0x15161B))
                fill(
                    CGRect(x: left, y: y + row - 0.5, width: bounds.width - left, height: 0.5),
                    p % 12 == 0 ? .white.withAlphaComponent(0.16) : .faint)
            }
        } else {
            for (i, t) in s.tracks.enumerated() {
                let y = header + Double(i) * row
                if y + row < v.minY || y > v.maxY { continue }
                let color = NSColor.track(t.color)
                let active = s.audible(t)
                fill(
                    CGRect(x: left, y: y + 1, width: max(0, bounds.width - left - margin), height: row - 2),
                    color.withAlphaComponent(active ? (key == t.id ? 0.114 : 0.052) : 0.021), 3)
            }
        }
        let first = max(0, Int((v.minX - left) / length))
        let last = min(s.bars, Int(ceil((v.maxX - left) / length)) + 1)
        if first < last {
            for b in first..<last {
                let x = (left + CGFloat(b) * length).rounded()
                let subdivision = piano ? max(1, Int(round(s.meter.bar / step))) : s.meter.numerator
                if length / CGFloat(subdivision) > 5 {
                    for i in 1..<subdivision {
                        let line = x + (length * CGFloat(i) / CGFloat(subdivision)).rounded()
                        let main =
                            abs((Double(i) * step / s.meter.beat).truncatingRemainder(dividingBy: 1)) < 0.0001
                        fill(
                            CGRect(x: line, y: header, width: 0.7, height: bounds.height),
                            .white.withAlphaComponent(piano && main ? 0.115 : 0.045))
                    }
                }
                fill(
                    CGRect(x: x, y: header, width: 1, height: bounds.height),
                    .white.withAlphaComponent(piano ? 0.18 : 0.094))
            }
        }
        if piano, let t = studio.track {
            let color = NSColor.track(t.color)
            for n in t.notes {
                guard let r = noteBounds(n), r.intersects(dirtyRect) else { continue }
                let highlighted = selection.contains(n.id)
                fill(r, highlighted ? .white : color.withAlphaComponent(0.49 + CGFloat(n.velocity) / 252), 3)
                if r.width > 33 {
                    text(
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
                    fill(
                        CGRect(x: r.maxX - 3.5, y: r.minY + 2.5, width: 1.2, height: r.height - 5),
                        .black.withAlphaComponent(0.3))
                }
            }
            if let marquee {
                fill(marquee, NSColor.limeInk.withAlphaComponent(0.10))
                NSColor.limeInk.setStroke()
                NSBezierPath(rect: marquee).stroke()
            }
        } else {
            for (i, t) in s.tracks.enumerated() {
                let y = header + Double(i) * row
                if y + row < v.minY || y > v.maxY { continue }
                let color = NSColor.track(t.color)
                let active = s.audible(t)
                if let clip = t.take {
                    let span = clip.beats * pixels / Double(max(1, clip.peaks.count))
                    for (j, h) in clip.peaks.enumerated() {
                        let x = left + clip.start * pixels + Double(j) * span
                        if x > v.maxX { break }
                        let a = max(1, min(1, CGFloat(h) * 1.8) * row * 0.43)
                        fill(
                            CGRect(x: x, y: y + row / 2 - a, width: max(1, span), height: a * 2),
                            color.withAlphaComponent(active ? 0.87 : 0.25))
                    }
                } else {
                    let minKey = t.notes.map(\.pitch).min() ?? 0
                    let maxKey = t.notes.map(\.pitch).max() ?? 1
                    let vSpan = CGFloat(max(2, maxKey - minKey))
                    let height = min(3.2, max(1.7, row * 0.12))
                    for n in t.notes {
                        let x = left + n.at * pixels
                        if x > v.maxX || x + n.length * pixels < v.minX { continue }
                        let whereY =
                            y + row * 0.5 + ((CGFloat(maxKey + minKey) / 2 - Double(n.pitch)) / vSpan)
                            * (row - height - 6)
                        let w = max(2, min((s.beats - n.at) * pixels, n.length * pixels) - 1)
                        let opacity = active ? 0.46 + 0.53 * CGFloat(n.velocity) / 120 : 0.2
                        fill(
                            CGRect(x: x, y: whereY - height / 2, width: w, height: height),
                            color.withAlphaComponent(opacity), min(1.2, height / 2))
                    }
                }
            }
        }
        fill(CGRect(x: v.minX, y: v.minY, width: left, height: v.height), .rgb(0x121318))
        if piano, let t = studio.track {
            for (i, p) in pitches.enumerated() {
                let y = header + CGFloat(i) * row
                if y + row < ruler || y > v.maxY { continue }
                let black = t.instrument.pitched && [1, 3, 6, 8, 10].contains(p % 12)
                fill(
                    CGRect(x: v.minX, y: y, width: left - 1, height: row - 1), .rgb(black ? 0x22242A : 0x32353C), 2)
                text(
                    t.instrument.pitched ? Pitch.name(p) : Catalog.name(p), v.minX + 2, y + row / 2 - 6, 10,
                    p % 12 == 0 ? .limeInk : .white.withAlphaComponent(0.79), width: left - 5, center: true)
            }
        } else {
            for (i, t) in s.tracks.enumerated() {
                let y = header + Double(i) * row + row / 2
                fill(CGRect(x: v.minX + 7, y: y - 3, width: 6, height: 6), NSColor.track(t.color), 3)
            }
        }
        fill(CGRect(x: v.minX, y: v.minY, width: v.width, height: header), .rgb(0x15161A))
        if first < last {
            for b in first..<last {
                let x = left + CGFloat(b) * length
                let y = v.minY + header / 2
                fill(
                    CGRect(x: x.rounded(), y: v.minY + 5, width: 1, height: header - 10),
                    .white.withAlphaComponent(0.11))
                text("\(b+1)", x + 8, y - 6, 10.5, .rgb(0x898C97), .medium, width: 23)
                let inset: CGFloat = length > 100 ? 31 : 23
                text(s.chords[b], x + inset, y - 7, 12.5, .rgb(0xDDDFE7), .semibold, width: length - inset - 4)
            }
        }
        fill(CGRect(x: v.minX, y: v.minY, width: left, height: header), .rgb(0x15161A))
        fill(CGRect(x: v.minX, y: ruler - 1, width: v.width, height: 1), .faint)
    }
    private func noteBounds(_ n: Note) -> CGRect? {
        guard let i = pitches.firstIndex(of: n.pitch) else { return nil }
        return CGRect(
            x: left + n.at * pixels, y: header + CGFloat(i) * row + 1, width: max(3, n.length * pixels - 1.2),
            height: row - 2)
    }
    private func cursor(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    private func time(_ p: CGPoint) -> Double { max(0, (p.x - left) / pixels) }
    override func mouseDown(with event: NSEvent) {
        guard let studio = owner else { return }
        window?.makeFirstResponder(self)
        let p = cursor(event)
        let song = studio.song
        seekDrag = false
        hit = nil
        drag = []
        marquee = nil
        previousPitch = nil
        anchor = p
        slide = UUID()
        let bar = min(song.bars - 1, Int(time(p) / song.meter.bar))
        if p.y < ruler {
            if event.clickCount > 1 || event.modifierFlags.contains(.option) {
                studio.panel = .harmony(bar)
            } else {
                studio.seek(time(p))
                seekDrag = true
            }
            return
        }
        let i = Int((p.y - header) / row)
        guard piano else {
            if song.tracks.indices.contains(i) {
                let t = song.tracks[i]
                studio.select(t.id)
                if event.clickCount > 1 {
                    studio.openEditor(t.id)
                } else if p.x >= visible.minX + left {
                    studio.seek(time(p))
                    seekDrag = true
                }
            }
            return
        }
        guard let track = studio.track, pitches.indices.contains(i) else { return }
        if p.x < visible.minX + left {
            studio.audition(track.instrument, pitch: pitches[i], samples: track.samples)
            return
        }
        let shift = event.modifierFlags.contains(.shift)
        duplication = event.modifierFlags.contains(.option)
        initial = shift ? selection : []
        if let n = track.notes.last(where: { noteBounds($0)?.insetBy(dx: -1, dy: 0).contains(p) == true }),
            let rect = noteBounds(n)
        {
            if event.clickCount > 1 || pen && !duplication && !shift && rect.maxX - p.x > 5 {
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
            drag = track.notes.filter { studio.selectedNotes.contains($0.id) }
            if duplication { drag = drag.map { $0.copied(at: $0.at) } }
            previousPitch = n.pitch
            studio.audition(
                track.instrument, pitch: n.pitch, velocity: n.velocity, duration: 0.2, samples: track.samples)
        } else if event.clickCount > 1 || pen {
            let t = studio.grid > 0 ? floor(time(p) / studio.grid) * studio.grid : time(p)
            if t < song.beats {
                let n = Note(t, pitches[i], min(studio.noteLength, song.beats - t), 90)
                studio.insert(n, on: track.id)
            }
        } else {
            studio.selectedNotes = initial
            marquee = CGRect(origin: p, size: .zero)
        }
    }
    override func mouseDragged(with event: NSEvent) {
        let p = cursor(event)
        guard let studio = owner else { return }
        if seekDrag {
            studio.seek(time(p))
            return
        }
        guard piano, let t = studio.track else { return }
        if marquee != nil {
            let box = CGRect(
                x: min(anchor.x, p.x), y: min(anchor.y, p.y), width: abs(anchor.x - p.x),
                height: abs(anchor.y - p.y))
            marquee = box
            studio.selectedNotes = initial.union(
                t.notes.filter { noteBounds($0)?.intersects(box) == true }.map(\.id))
            needsDisplay = true
            return
        }
        guard let n = hit, !drag.isEmpty else { return }
        let delta = (p.x - anchor.x) / pixels
        let q = event.modifierFlags.contains(.control) ? 0 : studio.grid
        var shift = q > 0 ? (delta / q).rounded() * q : delta
        let rows = Int(((anchor.y - p.y) / row).rounded())
        if !stretching {
            let lo = drag.map(\.at).min() ?? 0
            let hi = drag.map(\.at).max() ?? 0
            shift = shift.clamped(-lo, studio.song.beats - hi - 0.001)
        }
        var result = drag
        for i in result.indices {
            if stretching {
                result[i].length = (result[i].length + shift).clamped(0.03125, 4096)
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
        studio.editTrack(t.id, "edit notes", group: slide.uuidString) { part in
            part.notes.removeAll { ids.contains($0.id) }
            part.notes += result
            part.notes.sort(by: Note.order)
        }
        studio.selectedNotes = ids
        autoscroll(with: event)
    }
    override func mouseUp(with event: NSEvent) {
        hit = nil
        marquee = nil
        drag = []
        seekDrag = false
        needsDisplay = true
    }
    override func rightMouseDown(with event: NSEvent) {
        guard let studio = owner else { return }
        let p = cursor(event)
        if p.y < ruler {
            studio.panel = .harmony(min(studio.song.bars - 1, Int(time(p) / studio.song.meter.bar)))
            return
        }
        if piano, let t = studio.track, let n = t.notes.last(where: { noteBounds($0)?.contains(p) == true }) {
            studio.selectedNotes = [n.id]
            studio.deleteNotes()
        } else if !piano {
            let i = Int((p.y - header) / row)
            if studio.song.tracks.indices.contains(i) { studio.inspect(studio.song.tracks[i].id) }
        }
    }
}
