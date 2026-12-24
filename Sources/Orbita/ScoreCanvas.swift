import AppKit
import Music
import StageKit

extension NSColor {
    static func track(_ index: Int) -> NSColor { NSColor(hex: Spectrum.hex(index)) }
    static let limeInk = NSColor(hex: Palette.lime)
    static let faint = NSColor.white.withAlphaComponent(0.065)
}

/// What the canvas shows, apart from the playhead and the song itself.
struct ScoreState: Equatable {
    var version: UInt64 = 0
    var focus: String?
    var notes = Set<UUID>()
    var tab: WorkspaceTab = .arrangement
    var zoom: CGFloat = 1
    var step: Double = 0.25
    var pen = false
}

/// The rows below the shared ruler: tracks in the arrangement, keys in the piano roll.
@MainActor
protocol ScoreRows: AnyObject {
    var header: CGFloat { get }
    var left: CGFloat { get }
    var margin: CGFloat { get }
    var minBar: CGFloat { get }
    var barOpacity: CGFloat { get }
    func divisions(of meter: Meter) -> Int
    func opacity(ofDivision i: Int, in meter: Meter) -> CGFloat
    /// Sizes the rows for the height in view and returns the height they need.
    func fit(_ height: CGFloat, _ studio: Studio) -> CGFloat
    func start(_ height: CGFloat, _ studio: Studio) -> CGPoint
    func drawRows(_ studio: Studio)
    func drawMusic(_ studio: Studio, in dirtyRect: NSRect)
    func drawGutter(_ studio: Studio)
    func press(_ event: NSEvent, at p: CGPoint, _ studio: Studio)
    func drag(_ event: NSEvent, to p: CGPoint, _ studio: Studio)
    func rightPress(at p: CGPoint, _ studio: Studio)
}

/// The timeline: ruler, bar lines, playhead and seeking.
@MainActor
final class ScoreCanvas: NSView {
    weak var owner: Studio?
    var state = ScoreState()
    var beat: Double = 0
    private lazy var arrangement = ArrangementRows(self)
    private lazy var roll = PianoRoll(self)
    private var rows: any ScoreRows { state.tab == .piano ? roll : arrangement }
    private var header: CGFloat { rows.header }
    private var left: CGFloat { rows.left }
    private let head = CAShapeLayer()
    private var seekDrag = false
    private var waitingForCenter = false
    var pixels: CGFloat {
        max(1, (bounds.width - left - rows.margin) / max(0.001, owner?.song.beats ?? 1))
    }
    var visible: NSRect { visibleRect.integral }
    var ruler: CGFloat { visible.minY + header }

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
        if state.tab == .piano && state.pen { addCursorRect(bounds, cursor: .crosshair) }
    }
    func layoutGrid(_ size: CGSize, center: Bool = false) {
        guard let studio = owner else { return }
        if size.width < 2 || size.height < 2 {
            waitingForCenter = waitingForCenter || center
            return
        }
        let sides = left + rows.margin
        let w = sides + max(size.width - sides, CGFloat(studio.song.bars) * rows.minBar) * state.zoom
        let h = rows.fit(size.height, studio)
        let next = CGSize(width: round(w), height: max(size.height, round(h)))
        if frame.size != next { setFrameSize(next) }
        if center || waitingForCenter {
            waitingForCenter = false
            scroll(rows.start(size.height, studio))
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
    func fill(_ rect: CGRect, _ color: NSColor, _ r: CGFloat = 0) {
        guard rect.width > 0 && rect.height > 0 else { return }
        color.setFill()
        if r > 0 { NSBezierPath(roundedRect: rect, xRadius: r, yRadius: r).fill() } else { rect.fill() }
    }
    func text(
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
        fill(dirtyRect, NSColor(hex: 0x101115))
        rows.drawRows(studio)
        let first = max(0, Int((v.minX - left) / length))
        let last = min(s.bars, Int(ceil((v.maxX - left) / length)) + 1)
        if first < last {
            let divisions = rows.divisions(of: s.meter)
            for b in first..<last {
                let x = (left + CGFloat(b) * length).rounded()
                if length / CGFloat(divisions) > 5 {
                    for i in 1..<divisions {
                        let line = x + (length * CGFloat(i) / CGFloat(divisions)).rounded()
                        fill(
                            CGRect(x: line, y: header, width: 0.7, height: bounds.height),
                            .white.withAlphaComponent(rows.opacity(ofDivision: i, in: s.meter)))
                    }
                }
                fill(
                    CGRect(x: x, y: header, width: 1, height: bounds.height),
                    .white.withAlphaComponent(rows.barOpacity))
            }
        }
        rows.drawMusic(studio, in: dirtyRect)
        fill(CGRect(x: v.minX, y: v.minY, width: left, height: v.height), NSColor(hex: 0x121318))
        rows.drawGutter(studio)
        let desk = NSColor(hex: Palette.desk)
        fill(CGRect(x: v.minX, y: v.minY, width: v.width, height: header), desk)
        if first < last {
            for b in first..<last {
                let x = left + CGFloat(b) * length
                let y = v.minY + header / 2
                fill(
                    CGRect(x: x.rounded(), y: v.minY + 5, width: 1, height: header - 10),
                    .white.withAlphaComponent(0.11))
                text("\(b+1)", x + 8, y - 6, 10.5, NSColor(hex: 0x898C97), .medium, width: 23)
                let inset: CGFloat = length > 100 ? 31 : 23
                text(
                    s.chords[b], x + inset, y - 7, 12.5, NSColor(hex: 0xDDDFE7), .semibold,
                    width: length - inset - 4)
            }
        }
        fill(CGRect(x: v.minX, y: v.minY, width: left, height: header), desk)
        fill(CGRect(x: v.minX, y: ruler - 1, width: v.width, height: 1), .faint)
    }
    private func cursor(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }
    func time(_ p: CGPoint) -> Double { max(0, (p.x - left) / pixels) }
    /// Moves the playhead, which then follows the pointer until it is released.
    func scrub(to p: CGPoint, _ studio: Studio) {
        studio.seek(time(p))
        seekDrag = true
    }
    override func mouseDown(with event: NSEvent) {
        guard let studio = owner else { return }
        window?.makeFirstResponder(self)
        let p = cursor(event)
        seekDrag = false
        roll.release()
        if p.y >= ruler {
            rows.press(event, at: p, studio)
        } else if event.clickCount > 1 || event.modifierFlags.contains(.option) {
            openHarmony(at: p, studio)
        } else {
            scrub(to: p, studio)
        }
    }
    override func mouseDragged(with event: NSEvent) {
        let p = cursor(event)
        guard let studio = owner else { return }
        if seekDrag { studio.seek(time(p)) } else { rows.drag(event, to: p, studio) }
    }
    override func mouseUp(with event: NSEvent) {
        roll.release()
        seekDrag = false
        needsDisplay = true
    }
    override func rightMouseDown(with event: NSEvent) {
        guard let studio = owner else { return }
        let p = cursor(event)
        if p.y < ruler { openHarmony(at: p, studio) } else { rows.rightPress(at: p, studio) }
    }
    private func openHarmony(at p: CGPoint, _ studio: Studio) {
        studio.layout.panel = .harmony(min(studio.song.bars - 1, Int(time(p) / studio.song.meter.bar)))
    }
}
