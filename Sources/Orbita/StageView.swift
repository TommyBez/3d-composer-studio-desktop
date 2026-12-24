import MetalKit
import Music
import StageKit
import SwiftUI

#if DEBUG || ORBITA_VALIDATION
    import Synchronization

    /// Only active in the opt-in frame timing test. CAMetalDrawable callbacks
    /// report actual presentation, including compositor scheduling and dropped frames.
    final class FrameProbe: Sendable {
        @MainActor private(set) var starts: [Double] = []
        @MainActor private(set) var cpuCosts: [Double] = []
        @MainActor func submit(_ start: Double) {
            starts.append(start)
            cpuCosts.append((CACurrentMediaTime() - start) * 1000)
        }
        private let times = Mutex<[Double]>([])
        private let gpu = Mutex<[Double]>([])
        func record(_ time: Double) { times.withLock { $0.append(time) } }
        func complete(_ time: Double) { gpu.withLock { $0.append(time) } }
        var timestamps: [Double] { times.withLock { $0.sorted() } }
        var completions: [Double] { gpu.withLock { $0.sorted() } }
    }

#endif

/// A run-loop source retains its target. Keep the Metal view weak so a
/// closed projection window can release its drawable pool immediately.
@MainActor
private final class DisplayPulse: NSObject {
    weak var view: SkyView?
    @objc func presentFrame(_ sender: CADisplayLink) {
        guard let view else {
            sender.invalidate()
            return
        }
        view.advance(sender)
    }
}

@MainActor
final class SkyView: MTKView {
    weak var owner: Studio?
    private(set) var renderer: Renderer?
    private let epoch = CACurrentMediaTime()
    private var dragStart = CGFloat(0)
    private var down = CGPoint.zero
    private var panStart = SIMD2<Float>.zero
    private var dragPan = false
    private var pickArea: NSTrackingArea?
    private var downHit: StageHit?
    private var moved = false
    private var lastTimestamp = 0.0
    private var refresh: CADisplayLink?
    private(set) var targetHz = 0
    private var lastFrame = 0
    private var anchorBeat = 0.0
    private var anchorTime = 0.0
    private var isRunning = false
    private var revision: UInt64 = 0
    private var lastLens: Lens?
    private var lastFocus: String?
    private var lastBounds: CGSize = .zero
    #if DEBUG || ORBITA_VALIDATION
        var frameCount = 0
        var probe: FrameProbe?
    #endif

    init(studio: Studio) {
        owner = studio
        let device = MTLCreateSystemDefaultDevice()
        super.init(frame: .zero, device: device)
        colorPixelFormat = .bgra8Unorm
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        framebufferOnly = true
        autoResizeDrawable = true
        clearColor = MTLClearColorMake(0.018, 0.015, 0.04, 1)
        isPaused = true
        enableSetNeedsDisplay = false
        do {
            renderer = try Renderer(device: device)
            renderer?.scene.update(studio.song, revision: studio.revision)
            revision = studio.revision
        } catch { Task { @MainActor in studio.fail(error) } }
        setAccessibilityElement(true)
        setAccessibilityLabel("Spatial score. Click an instrument to select its track.")
    }
    required init(coder: NSCoder) { fatalError("Use init(studio:)") }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let pickArea { removeTrackingArea(pickArea) }
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self, userInfo: nil)
        addTrackingArea(area)
        pickArea = area
    }
    private func picked(_ point: CGPoint) -> StageHit? {
        guard bounds.width > 1, bounds.height > 1 else { return nil }
        let y = point.y * 2 / bounds.height - 1
        return renderer?.scene.hit(x: point.x * 2 / bounds.width - 1, y: isFlipped ? -y : y)
    }
    override func mouseMoved(with event: NSEvent) {
        guard let owner, window === owner.window, !owner.immersive else { return }
        let hit = picked(convert(event.locationInWindow, from: nil))
        if owner.hoverNote != hit { owner.hoverNote = hit }
        (hit == nil ? NSCursor.openHand : NSCursor.pointingHand).set()
    }
    override func mouseExited(with event: NSEvent) {
        if window === owner?.window { owner?.hoverNote = nil }
        NSCursor.arrow.set()
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh?.invalidate()
        refresh = nil
        targetHz = 0
        guard window != nil, renderer != nil else { return }
        let pulse = DisplayPulse()
        pulse.view = self
        let link = self.displayLink(target: pulse, selector: #selector(DisplayPulse.presentFrame(_:)))
        refresh = link
        link.add(to: .main, forMode: .common)
    }
    fileprivate func advance(_ source: CADisplayLink) {
        guard let studio = owner, let window else {
            source.invalidate()
            return
        }
        let native = max(24, window.screen?.maximumFramesPerSecond ?? 60)
        // Pick a whole number of refresh periods while idle. During
        // playback follow the view's own screen, including projectors.
        let idleDivisor = max(1, Int((Double(native) / 25).rounded()))
        let hz = studio.playing ? native : native / idleDivisor
        if targetHz != hz {
            targetHz = hz
            let rate = Float(hz)
            source.preferredFrameRateRange = CAFrameRateRange(minimum: rate, maximum: rate, preferred: rate)
        }
        draw()
    }
    func time(_ studio: Studio, now: Double) -> (Double, Double) {
        let clock = studio.device
        var position = studio.monitor.position
        let running = studio.playing
        if let clock, running {
            let frame = clock.frame
            let rate = studio.song.framesPerBeat
            let beat = Double(frame) / rate
            let estimate = anchorBeat + (now - anchorTime) * 48000 / rate
            if !isRunning || abs(estimate - beat) > 0.08 || now - anchorTime > 0.3 {
                anchorBeat = beat
                anchorTime = now
            } else if frame != lastFrame {
                anchorBeat += (beat - estimate) * 0.13
            }
            lastFrame = frame
            position = (anchorBeat + (now - anchorTime) * 48000 / rate)
                .truncatingRemainder(dividingBy: studio.song.beats)
        }
        isRunning = running
        return (position, now - epoch)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let studio = owner, let renderer, let window, window.isVisible, !window.isMiniaturized,
            bounds.width > 1, bounds.height > 1
        else { return }
        guard studio.testing || window.occlusionState.contains(.visible) else { return }
        let now = CACurrentMediaTime()
        let focus = studio.focusLens ? studio.selected : nil
        let force =
            lastLens != studio.lens || lastFocus != focus || lastBounds != bounds.size
            || revision != studio.revision
        if !force && !studio.playing
            && (now - lastTimestamp < 0.03 || (studio.lens.motion == 0 && anchorBeat == studio.monitor.position))
        {
            return
        }
        if revision != studio.revision {
            renderer.scene.update(studio.song, revision: studio.revision)
            revision = studio.revision
        }
        guard let drawable = currentDrawable else { return }
        #if DEBUG || ORBITA_VALIDATION
            if let probe { drawable.addPresentedHandler { surface in probe.record(surface.presentedTime) } }
            let completion: (@Sendable (Double) -> Void)? = probe.map { sample in
                { @Sendable time in sample.complete(time) }
            }
            frameCount += 1
        #else
            let completion: (@Sendable (Double) -> Void)? = nil
        #endif
        let point = time(studio, now: now)
        do {
            try renderer.render(
                into: drawable.texture, present: drawable, beat: point.0, time: point.1, lens: studio.lens,
                focus: focus, completion: completion)
            #if DEBUG || ORBITA_VALIDATION
                probe?.submit(now)
            #endif
            if !studio.playing { anchorBeat = point.0 }
            lastTimestamp = now
            lastLens = studio.lens
            lastFocus = focus
            lastBounds = bounds.size
        } catch {
            refresh?.invalidate()
            refresh = nil
            studio.fail(error)
        }
    }
    override func mouseDown(with event: NSEvent) {
        guard let studio = owner else { return }
        window?.makeFirstResponder(self)
        down = convert(event.locationInWindow, from: nil)
        downHit = picked(down)
        if event.clickCount > 1 {
            if let hit = downHit, !studio.immersive, window === studio.window {
                studio.openEditor(hit.track)
            } else {
                studio.immersive.toggle()
            }
            return
        }
        dragStart = CGFloat(studio.lens.roll)
        dragPan = event.modifierFlags.contains(.option)
        panStart = studio.lens.offset
        moved = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let studio = owner else { return }
        let point = convert(event.locationInWindow, from: nil)
        if hypot(point.x - down.x, point.y - down.y) < 3 { return }
        if !moved {
            NSCursor.closedHand.push()
            moved = true
            studio.hoverNote = nil
        }
        if dragPan {
            let dx = Float(2 * (point.x - down.x) / bounds.width)
            let dy = Float(2 * (point.y - down.y) / bounds.height) * (isFlipped ? -1 : 1)
            studio.lens.offset = SIMD2(
                (panStart.x + dx).clamped(-0.75, 0.75), (panStart.y + dy).clamped(-0.75, 0.75))
            return
        }
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        let delta = atan2(point.y - c.y, point.x - c.x) - atan2(down.y - c.y, down.x - c.x)
        studio.lens.roll = Float(dragStart + delta)
    }
    override func mouseUp(with event: NSEvent) {
        if moved {
            NSCursor.pop()
            moved = false
            return
        }
        if event.clickCount > 1 { return }
        if let id = downHit?.track, let owner, let index = owner.song.index(id) {
            owner.select(id)
            if event.modifierFlags.contains(.option) {
                owner.inspect(id)
            } else if owner.tracksHidden && !owner.immersive {
                owner.show(owner.song.tracks[index].name)
            }
        }
        downHit = nil
    }
    override func magnify(with event: NSEvent) {
        guard let owner else { return }
        owner.lens.zoom = (owner.lens.zoom * (1 + Float(event.magnification))).clamped(0.5, 2.1)
    }
    override func scrollWheel(with event: NSEvent) {
        guard let owner else { return }
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
            owner.lens.roll += Float(event.scrollingDeltaX) * 0.003
        } else {
            owner.lens.zoom = (owner.lens.zoom + Float(event.scrollingDeltaY) * 0.003).clamped(0.5, 2.1)
        }
    }
    override func rightMouseDown(with event: NSEvent) { owner?.lens = Lens() }
}

struct StageSurface: NSViewRepresentable {
    let studio: Studio
    func makeNSView(context: Context) -> SkyView { SkyView(studio: studio) }
    func updateNSView(_ nsView: SkyView, context: Context) {}
}

struct StageHeader: View {
    @Bindable var studio: Studio
    @State private var options = false
    var body: some View {
        HStack {
            Button {
                options.toggle()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "circle.hexagongrid").font(.ui(14, .medium))
                    Text(Lens.names[studio.lens.mode]).font(.ui(12, .medium))
                    Image(systemName: "chevron.down").font(.ui(9, .bold)).opacity(0.76)
                }
                .padding(.horizontal, 11).frame(height: 30)
                .plate(.black.opacity(0.32), radius: 16, outline: .white.opacity(0.17))
            }
            .buttonStyle(.plain).help("Stage appearance")
            .popover(isPresented: $options, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 15) {
                    HStack {
                        Text("Stage").font(.ui(16, .semibold))
                        Spacer()
                        Button("Reset") { studio.lens = Lens() }.buttonStyle(.plain).foregroundStyle(Color.lime)
                    }
                    Picker("Light", selection: $studio.lens.mode) {
                        ForEach(Lens.names.indices, id: \.self) { i in Text(Lens.names[i]).tag(i) }
                    }
                    .labelsHidden().pickerStyle(.segmented)
                    ForEach(["Zoom", "Bloom", "Motion"], id: \.self) { title in
                        HStack(spacing: 12) {
                            Text(title).font(.ui(12)).frame(width: 48, alignment: .leading)
                            Fader(
                                value: Binding(
                                    get: {
                                        Double(
                                            title == "Zoom"
                                                ? studio.lens.zoom
                                                : title == "Bloom" ? studio.lens.glow : studio.lens.motion)
                                    },
                                    set: { value in
                                        switch title {
                                        case "Zoom": studio.lens.zoom = Float(value)
                                        case "Bloom": studio.lens.glow = Float(value)
                                        default: studio.lens.motion = Float(value)
                                        }
                                    }), range: (title == "Zoom" ? 0.5 : 0)...2, reset: 1)
                        }
                    }
                    Toggle("Beat rings", isOn: $studio.lens.rings)
                    Toggle("Emphasize selected track", isOn: $studio.focusLens)
                    Line()
                    Text(
                        "Drag to rotate, ⌥-drag to pan, scroll to zoom. Double-click a note to edit. Right-click to reset."
                    )
                    .fixedSize(horizontal: false, vertical: true).font(.ui(11)).foregroundStyle(Color.quiet)
                }
                .panelStyle(width: 376)
            }
            Spacer()
            if let hit = studio.hoverNote, let i = studio.song.index(hit.track) {
                let t = studio.song.tracks[i]
                HStack(spacing: 8) {
                    Circle().fill(t.tint).frame(width: 7, height: 7)
                    Text(t.name).font(.ui(12, .medium)).lineLimit(1)
                    if let pitch = hit.pitch {
                        Text(t.instrument.pitched ? Pitch.name(pitch) : Catalog.name(pitch))
                            .font(.digits(11.5)).foregroundStyle(t.tint).lineLimit(1)
                    }
                    ThinRule(h: 12)
                    Text("Bar \(hit.bar)").font(.digits(11)).foregroundStyle(Color.quiet)
                }
                .padding(.horizontal, 12).frame(height: 30)
                .plate(.black.opacity(0.68), radius: 14, outline: .white.opacity(0.18))
                .allowsHitTesting(false)
                Spacer()
            }
            HStack(spacing: 3) {
                Glyph("rectangle.on.rectangle", "Open a projection window", size: 14, box: 28, base: .white) {
                    studio.projection()
                }
                Glyph("arrow.up.left.and.arrow.down.right", "Immersive view (F)", size: 14, box: 28, base: .white) {
                    studio.immersive = true
                }
            }
            .padding(.horizontal, 4).frame(height: 32)
            .plate(.black.opacity(0.62), radius: 16, outline: .white.opacity(0.17))
        }
    }
}
extension Studio {
    func projection() {
        if let projectScreen, projectScreen.isVisible {
            projectScreen.makeKeyAndOrderFront(nil)
            return
        }
        let target = NSScreen.screens.first(where: { $0 != self.window?.screen }) ?? self.window?.screen
        let width = min(1400, (target?.visibleFrame.width ?? 1440) * 0.8)
        let f = NSRect(x: 0, y: 0, width: width, height: width * 9 / 16)
        let output = NSWindow(
            contentRect: f, styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false, screen: target)
        output.isReleasedWhenClosed = false
        output.title = "Orbita · Stage"
        output.collectionBehavior = [.fullScreenPrimary, .managed]
        output.titlebarAppearsTransparent = true
        output.titleVisibility = .hidden
        output.backgroundColor = .black
        output.contentView = SkyView(studio: self)
        output.center()
        output.makeKeyAndOrderFront(nil)
        if NSScreen.screens.count > 1 && target != window?.screen { output.toggleFullScreen(nil) }
        projectScreen = output
    }
}
