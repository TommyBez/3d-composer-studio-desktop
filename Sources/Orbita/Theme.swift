import Music
import StageKit
import SwiftUI

/// Red, green and blue from 0 to 1.
private func channels(_ hex: UInt32) -> SIMD3<Double> {
    SIMD3(Double(hex >> 16), Double((hex >> 8) & 255), Double(hex & 255)) / 255
}
/// The colours that both SwiftUI and AppKit draw.
enum Palette {
    static let desk: UInt32 = 0x15161A
    static let lime: UInt32 = 0xD4FF71
}
extension NSColor {
    convenience init(hex: UInt32) {
        let c = channels(hex)
        self.init(srgbRed: c.x, green: c.y, blue: c.z, alpha: 1)
    }
}
extension Color {
    init(hex: UInt32) {
        let c = channels(hex)
        self.init(.sRGB, red: c.x, green: c.y, blue: c.z)
    }
    static let shell = Color(hex: 0x101114)
    static let desk = Color(hex: Palette.desk)
    static let raised = Color(hex: 0x1D1F24)
    static let well = Color(hex: 0x0C0D10)
    static let bright = Color(hex: 0xF5F5F6)
    static let quiet = Color(hex: 0xA1A3AD)
    static let ghost = Color(hex: 0x7F828D)
    static let hair = Color.white.opacity(0.085)
    static let lime = Color(hex: Palette.lime)
    static let alert = Color(hex: 0xFF665F)
    static func part(_ index: Int) -> Color { Color(hex: Spectrum.hex(index)) }
}
extension Track {
    var tint: Color { Color.part(color) }
}

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }
    static func digits(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}
extension View {
    func plate(_ fill: Color = .raised, radius: CGFloat = 8, outline: Color = .hair) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(outline, lineWidth: 1)
                    .allowsHitTesting(false))
    }
    func subhead() -> some View {
        font(.ui(10.5, .semibold)).tracking(1.1).foregroundStyle(Color.quiet)
    }
    func panelStyle(width: CGFloat) -> some View {
        self.padding(23).frame(width: width).background(Color.desk).foregroundStyle(Color.bright)
    }
}

struct Brand: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let unit = min(rect.width, rect.height) / 28
        for (i, h) in [5, 13, 20, 27, 18, 11, 5].enumerated() {
            let x = rect.midX + CGFloat(i - 3) * 3.94 * unit
            let y = rect.midY - CGFloat(h) * unit / 2 + sin(CGFloat(i) * 1.03) * 2.65 * unit
            path.addRoundedRect(
                in: CGRect(x: x - 1.28 * unit, y: y, width: 2.56 * unit, height: CGFloat(h) * unit),
                cornerSize: CGSize(width: 1.28 * unit, height: 1.28 * unit))
        }
        let m = CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: 0.22)
            .translatedBy(x: -rect.midX, y: -rect.midY)
        return path.applying(m)
    }
}
struct PartIcon: View {
    let patch: Instrument
    var voice = false
    var size: CGFloat = 21
    var body: some View {
        Canvas { context, bounds in
            context.scaleBy(x: bounds.width / 24, y: bounds.height / 24)
            let ink = GraphicsContext.Shading.foreground
            func stroke(_ path: Path, _ width: CGFloat = 1.6) {
                context.stroke(
                    path, with: ink, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
            }
            func line(_ p: [CGFloat], _ width: CGFloat = 1.65) {
                var path = Path()
                path.move(to: CGPoint(x: p[0], y: p[1]))
                for i in stride(from: 2, to: p.count, by: 2) { path.addLine(to: CGPoint(x: p[i], y: p[i + 1])) }
                stroke(path, width)
            }
            func circle(
                _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, filled: Bool = false, _ lw: CGFloat = 1.6
            ) {
                let p = Path(ellipseIn: CGRect(x: x, y: y, width: w, height: h))
                if filled { context.fill(p, with: ink) } else { stroke(p, lw) }
            }
            func round(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat, filled: Bool = false) {
                let p = Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
                if filled { context.fill(p, with: ink) } else { stroke(p) }
            }
            if voice || patch.family == .voices {
                round(8.7, 2, 6.6, 13, 3.3)
                line([12, 18, 12, 22])
                line([8.5, 22, 15.5, 22])
                var p = Path()
                p.move(to: CGPoint(x: 5, y: 11))
                p.addArc(
                    center: CGPoint(x: 12, y: 11), radius: 7, startAngle: .degrees(180), endAngle: .degrees(0),
                    clockwise: true)
                stroke(p)
                return
            }
            switch patch.family {
            case .keyboards:
                round(2, 4.4, 20, 15.2, 2.1)
                for x: CGFloat in [6, 10, 14, 18] { line([x, 12, x, 19.5], 1.3) }
                for x: CGFloat in [6, 10, 18] { round(x - 1.35, 5, 2.7, 8, 0.65, filled: true) }
            case .kits:
                circle(2, 6.8, 20, 6.4)
                line([2, 10, 2, 17])
                line([22, 10, 22, 17])
                var p = Path()
                p.move(to: CGPoint(x: 2, y: 17))
                p.addCurve(
                    to: CGPoint(x: 22, y: 17), control1: CGPoint(x: 2, y: 21.7), control2: CGPoint(x: 22, y: 21.7))
                stroke(p)
                line([3.5, 12, 7, 19.1, 10.5, 13.4, 14, 20, 17, 13, 20, 18.3], 1.25)
                line([4, 1.9, 10.5, 8.7])
                line([19, 1.8, 13.9, 8.3])
            case .basses, .synths:
                var wave = Path()
                wave.move(to: CGPoint(x: 1, y: 13))
                wave.addCurve(
                    to: CGPoint(x: 7, y: 5.5), control1: CGPoint(x: 4.7, y: 13), control2: CGPoint(x: 3.4, y: 5.5))
                wave.addCurve(
                    to: CGPoint(x: 16.5, y: 18.5), control1: CGPoint(x: 10.4, y: 5.5),
                    control2: CGPoint(x: 12.9, y: 18.5))
                wave.addCurve(
                    to: CGPoint(x: 23, y: 11), control1: CGPoint(x: 20, y: 18.5), control2: CGPoint(x: 19.2, y: 11))
                stroke(wave, 2.1)
                if patch.family == .synths { line([3, 5, 3, 3, 20, 3, 20, 5], 1.3) }
            case .strings, .plucked:
                context.translateBy(x: 12, y: 12)
                context.rotate(by: .degrees(39))
                context.translateBy(x: -12, y: -12)
                var p = Path()
                p.move(to: CGPoint(x: 12, y: 9.5))
                p.addCurve(
                    to: CGPoint(x: 6, y: 18.6), control1: CGPoint(x: 4.4, y: 9.5), control2: CGPoint(x: 10.8, y: 13)
                )
                p.addCurve(
                    to: CGPoint(x: 18, y: 18.6), control1: CGPoint(x: 5, y: 25.5), control2: CGPoint(x: 19, y: 25.5)
                )
                p.addCurve(
                    to: CGPoint(x: 12, y: 9.5), control1: CGPoint(x: 13.9, y: 13),
                    control2: CGPoint(x: 19.5, y: 9.5))
                stroke(p, 1.8)
                line([12, 1, 12, 13], 2.2)
                line([10.3, 1.4, 13.7, 1.4], 2)
                if patch.family == .strings {
                    line([10, 16, 14, 16])
                    line([4, 19, 21, 5], 1.25)
                } else {
                    circle(10.25, 13, 3.5, 3.5, filled: true)
                    line([10, 19, 14, 19])
                }
            case .mallets:
                for i in 0..<4 {
                    let x = 2 + CGFloat(i) * 5.5
                    let y = 13 - CGFloat(i) * 3
                    round(x, y, 3.6, 21 - y, 1.4, filled: true)
                }
                line([3, 3, 9, 3, 9, 6, 14, 6], 1.4)
            case .percussion:
                circle(3, 3, 18, 18)
                circle(7, 7, 10, 10)
                for i in 0..<8 {
                    let a = CGFloat(i) * (.pi / 4)
                    circle(10.6 + cos(a) * 7, 10.6 + sin(a) * 7, 2.8, 2.8, filled: true)
                }
            case .woodwinds, .brass, .voices:
                context.translateBy(x: 12, y: 12)
                context.rotate(by: .degrees(44))
                context.translateBy(x: -12, y: -12)
                round(9.3, 0.1, 5.4, 23.8, 1.3)
                for i in 0..<4 { circle(11.02, 6.4 + CGFloat(i) * 3.65, 1.95, 1.95, filled: true) }
                line([9.5, 4, 14.4, 4])
                line([9.6, 20, 14.4, 20])
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

struct ControlStyle: ButtonStyle {
    var active = false
    var selected: Color = .lime
    var base: Color = .quiet
    func makeBody(configuration: Configuration) -> some View {
        InteractiveBody(configuration: configuration, active: active, selected: selected, base: base)
    }
    private struct InteractiveBody: View {
        let configuration: Configuration
        let active: Bool
        let selected, base: Color
        @State var hover = false
        @Environment(\.isEnabled) var enabled
        var body: some View {
            configuration.label
                .foregroundStyle(active ? selected : hover ? Color.bright : base)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hover ? Color.white.opacity(configuration.isPressed ? 0.16 : 0.075) : Color.clear)
                )
                .contentShape(Rectangle()).onHover { hover = $0 }
                .opacity(enabled ? 1 : 0.32)
                .scaleEffect(configuration.isPressed ? 0.94 : 1)
        }
    }
}
struct Glyph: View {
    let symbol, tip: String
    var size: CGFloat
    var box: CGFloat
    var active: Bool
    var base: Color
    let action: () -> Void
    init(
        _ symbol: String, _ tip: String, size: CGFloat = 15, box: CGFloat = 30, active: Bool = false,
        base: Color = .quiet, action: @escaping () -> Void
    ) {
        self.symbol = symbol
        self.tip = tip
        self.size = size
        self.box = box
        self.active = active
        self.base = base
        self.action = action
    }
    var body: some View {
        Button(action: action) { Image(systemName: symbol).font(.ui(size, .medium)).frame(width: box, height: box) }
            .buttonStyle(ControlStyle(active: active, base: base)).help(tip)
            .accessibilityLabel(tip)
    }
}
struct MainAction: ButtonStyle {
    var primary = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.ui(13, .semibold)).lineLimit(1).padding(.horizontal, 16).frame(height: 34)
            .foregroundStyle(primary ? Color.well : Color.bright)
            .plate(primary ? Color.lime : Color.raised, radius: 9, outline: primary ? .clear : .hair)
            .opacity(configuration.isPressed ? 0.78 : 1)
    }
}
struct ThinRule: View {
    var h: CGFloat = 22
    var body: some View { Rectangle().fill(Color.hair).frame(width: 1, height: h) }
}
struct Line: View {
    static let height: CGFloat = 1
    var body: some View { Rectangle().fill(Color.hair).frame(height: Self.height) }
}

struct Fader: View {
    @Binding var value: Double
    var tint: Color = .lime
    var range: ClosedRange<Double>
    var reset: Double
    var thumb: CGFloat = 8
    var center = false
    @State private var hovered = false
    @State private var dragging = false
    var body: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - thumb)
            let x =
                CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound)).clamped(0, 1) * travel
            let base: CGFloat = center ? travel / 2 : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.115)).frame(height: 3)
                Capsule().fill(tint.opacity(hovered || dragging ? 1 : 0.8))
                    .frame(width: abs(x - base) + thumb / 2, height: 3).offset(x: min(base, x))
                Circle().fill(hovered || dragging ? .white : tint).frame(width: thumb, height: thumb)
                    .shadow(color: .black.opacity(0.38), radius: 2, y: 1).scaleEffect(dragging ? 1.24 : 1)
                    .offset(x: x)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            .overlay {
                SliderTouch(value: $value, dragging: $dragging, thumb: thumb, range: range, reset: reset)
            }
            .onHover { hovered = $0 }
        }
        .frame(height: 16)
        .accessibilityValue(String(format: "%.2f", value))
        .accessibilityAdjustableAction { d in
            let amount = (range.upperBound - range.lowerBound) / 50
            value = (value + (d == .increment ? amount : -amount)).clamped(range.lowerBound, range.upperBound)
        }
    }
}

/// A real AppKit drag target keeps tracking outside the narrow rail, including
/// when a scroll view is underneath. Hold Shift to ride the fader precisely.
private struct SliderTouch: NSViewRepresentable {
    @Binding var value: Double
    @Binding var dragging: Bool
    let thumb: CGFloat
    let range: ClosedRange<Double>
    let reset: Double
    func makeNSView(context: Context) -> TouchView { TouchView(control: self) }
    func updateNSView(_ nsView: TouchView, context: Context) { nsView.control = self }

    final class TouchView: NSView {
        var control: SliderTouch
        var start: Double = 0
        var anchor: CGFloat = 0
        init(control: SliderTouch) {
            self.control = control
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
        override func mouseDown(with event: NSEvent) {
            window?.makeFirstResponder(nil)
            start = control.value
            anchor = convert(event.locationInWindow, from: nil).x
            if event.clickCount > 1 || event.modifierFlags.contains(.option) {
                control.value = control.reset
            } else {
                control.dragging = true
                apply(event)
            }
        }
        override func mouseDragged(with event: NSEvent) { if control.dragging { apply(event) } }
        override func mouseUp(with event: NSEvent) {
            if control.dragging { apply(event) }
            control.dragging = false
        }
        private func apply(_ event: NSEvent) {
            let x = convert(event.locationInWindow, from: nil).x
            let span = max(1, bounds.width - control.thumb)
            let steps = control.range.upperBound - control.range.lowerBound
            let v =
                event.modifierFlags.contains(.shift)
                ? start + (x - anchor) / span * steps / 8
                : control.range.lowerBound + (x - control.thumb / 2) / span * steps
            control.value = v.clamped(control.range.lowerBound, control.range.upperBound)
        }
    }
}
