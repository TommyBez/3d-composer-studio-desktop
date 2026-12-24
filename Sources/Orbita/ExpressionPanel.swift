import Music
import SwiftUI

struct ExpressionPanel: View {
    let studio: Studio
    let trackID: String
    let original: Note
    private var note: Note { studio.track?.notes.first(where: { $0.id == original.id }) ?? original }
    let close: () -> Void
    @State private var lane: ExpressionCurve.Lane = .pitch
    @State private var draft: ExpressionCurve?
    @State private var previous: (Double, Double)?
    private var curve: ExpressionCurve { draft ?? ExpressionCurve(note) }
    private var tint: Color { studio.track?.tint ?? .lime }
    private var unit: String { lane == .pitch ? " ct" : "%" }
    private var low: Double { lane.limit.lowerBound }
    private var high: Double { lane.limit.upperBound }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Circle().fill(tint).frame(width: 8, height: 8)
                Text(Pitch.name(note.pitch)).font(.digits(14)).foregroundStyle(Color.bright)
                Text("Note expression").font(.ui(15, .semibold))
                Spacer()
                Text("\(note.length.short) beats").font(.digits(11)).foregroundStyle(Color.quiet)
            }
            HStack(spacing: 12) {
                Picker("Expression", selection: $lane) {
                    ForEach(ExpressionCurve.Lane.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .labelsHidden().pickerStyle(.segmented).frame(width: 185)
                Spacer()
                if let p = previous { Text("\(Int(p.1.rounded()))" + unit).font(.digits(12)).foregroundStyle(tint) }
                Button("Reset") { shape(.flat) }.buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                VStack(alignment: .trailing) {
                    Text("\(Int(high))" + unit)
                    Spacer()
                    Text("\(Int(low))" + unit)
                }
                .frame(width: 56, alignment: .trailing).font(.digits(10)).foregroundStyle(Color.quiet)
                graph
            }
            .frame(height: 151)
            HStack(spacing: 8) {
                if lane == .pitch {
                    action("Vibrato", .vibrato)
                    action("Slide in", .slide)
                } else {
                    action("Crescendo", .crescendo)
                    action("Swell", .swell)
                }
                Spacer()
                Button {
                    if studio.playing {
                        studio.pause()
                    } else {
                        studio.seek(note.at)
                        studio.play()
                    }
                } label: {
                    Image(systemName: studio.playing ? "pause.fill" : "play.fill").frame(width: 25, height: 25)
                }
                .buttonStyle(ControlStyle()).help("Play from this note")
                Button("Done") { close() }.buttonStyle(MainAction()).keyboardShortcut(.defaultAction)
            }
        }
        .panelStyle(width: 432)
    }
    private func action(_ title: String, _ shape: ExpressionCurve.Shape) -> some View {
        Button {
            self.shape(shape)
        } label: {
            Text(title).font(.ui(12, .medium)).padding(.horizontal, 9).frame(height: 28).plate()
        }
        .buttonStyle(.plain)
    }
    private var graph: some View {
        let data = curve
        let mode = lane
        let accent = tint
        let minimum = low
        let maximum = high
        return GeometryReader { _ in
            Canvas { context, size in
                func height(_ value: Double) -> CGFloat {
                    1.5 + (maximum - value) / (maximum - minimum) * (size.height - 3)
                }
                for i in 1...7 {
                    let x = Double(i) * size.width / 8
                    context.fill(
                        Path(CGRect(x: x, y: 0, width: 1, height: size.height)),
                        with: .color(.white.opacity(i % 2 == 0 ? 0.095 : 0.045)))
                }
                let base = height(mode.neutral)
                var middle = Path()
                middle.move(to: CGPoint(x: 0, y: base))
                middle.addLine(to: CGPoint(x: size.width, y: base))
                context.stroke(
                    middle, with: .color(.white.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
                var path = Path()
                for i in data.points.indices {
                    let x = Double(i) * size.width / Double(data.points.count - 1)
                    let y = height(data.level(mode, at: i))
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
                }
                var area = path
                area.addLine(to: CGPoint(x: size.width, y: base))
                area.addLine(to: CGPoint(x: 0, y: base))
                area.closeSubpath()
                context.fill(area, with: .color(accent.opacity(0.19)))
                context.stroke(
                    path, with: .color(accent), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            }
            .background(Color.black.opacity(0.34), in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.hair))
            .overlay {
                StrokeInput { pos, y, finished in
                    let value = maximum - y * (maximum - minimum)
                    var path = curve
                    path.draw(mode, from: previous ?? (pos, value), to: (pos, value))
                    if finished {
                        commit(path)
                        draft = nil
                        previous = nil
                    } else {
                        previous = (pos, value)
                        draft = path
                    }
                }
            }
            .help("Draw a curve across this note")
        }
    }
    private func shape(_ shape: ExpressionCurve.Shape) {
        var path = curve
        path.apply(shape, to: lane, duration: note.length * 60 / studio.song.bpm)
        commit(path)
    }
    private func commit(_ value: ExpressionCurve) {
        studio.editTrack(trackID, "note expression") { part in
            guard let i = part.notes.firstIndex(where: { $0.id == note.id }) else { return }
            part.notes[i].expression = value.value
        }
    }
}

/// Match the piano roll's AppKit pointer handling inside SwiftUI popovers.
/// Capture a continuous stroke, including the last point outside the graph.
private struct StrokeInput: NSViewRepresentable {
    let move: (Double, Double, Bool) -> Void
    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.move = move }
    final class Surface: NSView {
        var move: ((Double, Double, Bool) -> Void)?
        override var isFlipped: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        private func write(_ event: NSEvent, end: Bool = false) {
            let p = convert(event.locationInWindow, from: nil)
            move?(
                Double(p.x / max(1, bounds.width)).clamped(0, 1), Double(p.y / max(1, bounds.height)).clamped(0, 1),
                end)
        }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
        override func mouseDown(with event: NSEvent) { write(event) }
        override func mouseDragged(with event: NSEvent) { write(event) }
        override func mouseUp(with event: NSEvent) { write(event, end: true) }
    }
}
