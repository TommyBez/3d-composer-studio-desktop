import Music
import StageKit
import SwiftUI

struct Editor: View {
    @Bindable var studio: Studio
    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                HStack(spacing: 5) {
                    ForEach(WorkspaceTab.allCases, id: \.self) { tab in
                        Button {
                            if tab == .piano, let id = studio.selected {
                                studio.openEditor(id)
                            } else {
                                studio.tab = tab
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: tab.icon).font(.ui(12, .medium))
                                if geo.size.width > 705 || studio.tab == tab {
                                    Text(tab.rawValue).font(.ui(12.5, .medium))
                                }
                            }
                            .frame(height: 27).padding(.horizontal, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 7)
                                    .fill(studio.tab == tab ? Color.white.opacity(0.085) : .clear))
                        }
                        .buttonStyle(ControlStyle(active: tab == studio.tab, selected: .bright, base: .quiet))
                        .help(tab.rawValue)
                        .disabled(tab == .piano && (studio.track == nil || studio.track?.isAudio == true))
                    }
                    Spacer(minLength: 3)
                    if studio.tab != .mixer {
                        if studio.tab == .piano {
                            if geo.size.width > 888 {
                                Menu {
                                    ForEach(
                                        [
                                            (0.125, "1/32"), (0.25, "1/16"), (0.5, "1/8"), (1, "1/4"), (2, "1/2"),
                                            (4, "1"),
                                        ], id: \.0
                                    ) { pair in
                                        Button(pair.1) { studio.noteLength = pair.0 }
                                    }
                                } label: {
                                    Label("Length", systemImage: "music.note").font(.ui(11))
                                }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                                .help("New note length")
                            }
                            Glyph("pencil", "Pencil (P)", size: 14, box: 24, active: studio.pen) {
                                studio.pen.toggle()
                            }
                            Glyph(
                                "square.grid.3x3.topleft.filled", "Quantize selection or part (Q)", size: 13,
                                box: 24
                            ) { studio.quantizeNotes() }
                            Glyph("circle.grid.2x2", "Snap to grid (G)", size: 13, box: 24, active: studio.snap) {
                                studio.snap.toggle()
                            }
                            Menu {
                                ForEach(
                                    [
                                        (1.0, "1/4"), (0.5, "1/8"), (1.0 / 3, "1/8 T"), (0.25, "1/16"),
                                        (1.0 / 6, "1/16 T"), (0.125, "1/32"),
                                    ], id: \.0
                                ) { v in
                                    Button(v.1) { studio.quantize = v.0 }
                                }
                            } label: {
                                Text(
                                    [
                                        1.0: "1/4", 0.5: "1/8", 1.0 / 3: "1/8 T", 0.25: "1/16", 1.0 / 6: "1/16 T",
                                        0.125: "1/32",
                                    ][studio.quantize] ?? "1/16"
                                )
                                .font(.digits(11))
                            }
                            .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
                        } else {
                            Button {
                                studio.panel = .harmony(studio.bar)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "metronome").font(.ui(12))
                                    Text("\(studio.song.bars) bars").font(.ui(12, .medium))
                                    Image(systemName: "chevron.down").font(.ui(8.5, .semibold))
                                }
                                .padding(.horizontal, 6).frame(height: 25)
                            }
                            .buttonStyle(ControlStyle()).help("Loop length and harmony")
                        }
                        if geo.size.width > 625 {
                            ThinRule(h: 16).padding(.horizontal, 5)
                            Glyph("minus.magnifyingglass", "Zoom out", size: 13, box: 23) {
                                studio.zoom = max(1, studio.zoom / 1.5)
                            }
                            Fader(
                                value: Binding(
                                    get: { log2(Double(studio.zoom)) },
                                    set: { studio.zoom = CGFloat(pow(2.0, Double($0))) }), tint: .quiet,
                                range: 0...4, reset: 0, thumb: 7
                            )
                            .frame(width: 58).accessibilityLabel("Timeline zoom")
                            Glyph("plus.magnifyingglass", "Zoom in", size: 13, box: 23) {
                                studio.zoom = min(16, studio.zoom * 1.5)
                            }
                        }
                        ThinRule(h: 16).padding(.horizontal, 4)
                    }
                    Glyph(
                        studio.stageHidden
                            ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                        "Expand editor (⇧E)", size: 13, box: 26
                    ) { studio.stageHidden.toggle() }
                    Glyph("xmark", "Close editor (E)", size: 12, box: 22) { studio.toggleEditor() }
                }
                .padding(.horizontal, 14).frame(height: 44).frame(maxWidth: .infinity)
            }
            .frame(height: 44)
            Line()
            if studio.tab == .mixer {
                Mixer(studio: studio)
            } else if studio.song.tracks.isEmpty {
                VStack(spacing: 13) {
                    Text("Start with a sound").font(.ui(17, .semibold))
                    HStack {
                        Button("Add instrument") { studio.panel = .instruments(nil) }.buttonStyle(MainAction())
                        Button("Browse examples") { studio.panel = .library }
                            .buttonStyle(MainAction(primary: false))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GridHost(
                    studio: studio, version: studio.revision, focus: studio.selected, notes: studio.selectedNotes,
                    tab: studio.tab, zoom: studio.zoom,
                    beat: studio.monitor.position, grid: studio.quantize, pen: studio.pen)
                if studio.tab == .piano { NoteStrip(studio: studio) }
            }
        }
        .background(Color.shell)
    }
}

private struct NoteStrip: View {
    let studio: Studio
    @State private var expression = false
    var body: some View {
        let selected = studio.track?.notes.filter { studio.selectedNotes.contains($0.id) } ?? []
        HStack(spacing: 11) {
            Circle().fill(studio.track?.tint ?? .quiet).frame(width: 7, height: 7)
            Text(studio.track?.name ?? "").lineLimit(1).font(.ui(12, .medium)).foregroundStyle(Color.bright)
            ThinRule(h: 13)
            if let note = selected.first {
                Text(selected.count == 1 ? Pitch.name(note.pitch) : "\(selected.count) notes").font(.digits(11))
                Text("\(note.length.short) beats")
                Spacer()
                if selected.count == 1, let track = studio.track, track.instrument.pitched {
                    Glyph(
                        "waveform.path", "Edit pitch and pressure", size: 14, box: 24,
                        active: note.expression != nil
                    ) { expression.toggle() }
                    .popover(isPresented: $expression, arrowEdge: .top) {
                        ExpressionPanel(studio: studio, trackID: track.id, original: note) { expression = false }
                    }
                }
                Text("Velocity")
                Fader(
                    value: Binding(
                        get: { Double(note.velocity) },
                        set: { v in
                            studio.transform("velocity", group: "velocity") { $0.velocity = Int(v.rounded()) }
                        }), tint: studio.track?.tint ?? .lime, range: 1...127, reset: 88
                )
                .frame(width: 100)
                Text("\(note.velocity)").font(.digits(11)).frame(width: 24)
                Glyph("trash", "Delete selected notes", size: 12, box: 23) { studio.deleteNotes() }
            } else {
                Text(
                    studio.pen
                        ? "Click to draw · Drag the edge to resize" : "Double-click to add a note · Drag to select")
                Spacer()
            }
        }
        .font(.ui(11.5)).foregroundStyle(Color.quiet).padding(.horizontal, 16).frame(height: 33)
        .background(Color.desk).overlay(alignment: .top) { Line() }
    }
}
private struct GridHost: NSViewRepresentable {
    let studio: Studio
    var version: UInt64
    var focus: String?
    var notes: Set<UUID>
    var tab: WorkspaceTab
    var zoom: CGFloat
    var beat, grid: Double
    var pen: Bool
    func makeNSView(context: Context) -> ScoreScroll {
        ScoreScroll(studio)
    }
    func updateNSView(_ scroll: ScoreScroll, context: Context) {
        scroll.sync(
            version: version, focus: focus, notes: notes, tab: tab, zoom: zoom, beat: beat, grid: grid, pen: pen)
    }
}
@MainActor private final class ScoreScroll: NSScrollView {
    let gridView: ScoreCanvas
    init(_ studio: Studio) {
        gridView = ScoreCanvas(studio)
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        hasHorizontalScroller = true
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
        autohidesScrollers = true
        scrollerStyle = .overlay
        documentView = gridView
        contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(changed), name: NSView.boundsDidChangeNotification, object: contentView)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc func changed() {
        gridView.needsDisplay = true
        gridView.moveHead()
    }
    override func layout() {
        super.layout()
        gridView.layoutGrid(contentSize)
    }
    func sync(
        version: UInt64, focus: String?, notes: Set<UUID>, tab: WorkspaceTab, zoom: CGFloat, beat: Double,
        grid: Double, pen: Bool
    ) {
        let resized = gridView.zoom != zoom || gridView.layoutMode != tab || gridView.key != focus
        let refresh =
            resized || version != gridView.version || gridView.selection != notes || gridView.step != grid
            || gridView.pen != pen
        let left = contentView.bounds.minX
        let ratio = gridView.zoom > 0 ? zoom / gridView.zoom : 1
        gridView.version = version
        gridView.zoom = zoom
        gridView.layoutMode = tab
        gridView.selection = notes
        gridView.key = focus
        gridView.step = grid
        gridView.pen = pen
        gridView.beat = beat
        if refresh {
            gridView.layoutGrid(contentSize, center: resized)
            if ratio != 1 { gridView.scroll(CGPoint(x: left * ratio, y: contentView.bounds.minY)) }
            gridView.needsDisplay = true
        }
        gridView.moveHead()
    }
}
