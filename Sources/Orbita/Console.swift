import Music
import SwiftUI

struct MuteSolo: View {
    let studio: Studio
    let track: Track
    var body: some View {
        HStack(spacing: 4) {
            Latch(kind: .mute, active: track.mute) { studio.toggleMute(track.id) }
            Latch(kind: .solo, active: track.solo) {
                studio.toggleSolo(track.id, alone: NSEvent.modifierFlags.contains(.option))
            }
        }
    }
    private enum Kind: String {
        case mute = "Mute"
        case solo = "Solo"
        var letter: String { self == .mute ? "M" : "S" }
        var tint: Color { self == .mute ? .alert : Color(hex: 0xFFE07A) }
        var undoing: String { self == .mute ? "Unmute" : "Unsolo" }
    }
    private struct Latch: View {
        let kind: Kind
        let active: Bool
        let action: () -> Void
        @State private var hovered = false
        var body: some View {
            Button(action: action) {
                Text(kind.letter).font(.ui(10.5, .bold)).frame(width: 21, height: 20)
                    .foregroundStyle(active ? Color.well : hovered ? Color.bright : Color.quiet)
                    .plate(
                        active ? kind.tint : Color.white.opacity(hovered ? 0.13 : 0.035), radius: 5,
                        outline: active ? .clear : Color.white.opacity(0.055))
            }
            .buttonStyle(.plain).onHover { hovered = $0 }
            .help(active ? kind.undoing : kind.rawValue)
            .accessibilityLabel(kind.rawValue).accessibilityValue(active ? "On" : "Off")
        }
    }
}

/// How a mix control is shown. Its range and unit come from the `mix` tables.
struct Control<Root> {
    let parameter: Parameter<Root>
    let title: String
    let reset: Double
    /// Drawn from the middle of its range.
    let center: Bool
    init(_ parameter: Parameter<Root>, _ title: String, reset: Double, center: Bool = false) {
        self.parameter = parameter
        self.title = title
        self.reset = reset
        self.center = center
    }
    func text(_ value: Double) -> String {
        if parameter.unit == .decibels { return String(format: "%+.1f dB", value) }
        if center {
            let i = Int((value * 200 - 100).rounded())
            return i == 0 ? "C" : "\(i<0 ? "L":"R") \(abs(i))"
        }
        return "\(Int((value*100).rounded()))%"
    }
}
@MainActor
extension Track {
    static func control(_ path: KeyPath<Track, Double>) -> Control<Track> {
        controls.first { $0.parameter.path == path }!
    }
    private static let controls = [
        Control(mix[\.level], "Volume", reset: 0.7), Control(mix[\.pan], "Pan", reset: 0.5, center: true),
        Control(mix[\.width], "Width", reset: 1), Control(mix[\.low], "Bass", reset: 0, center: true),
        Control(mix[\.high], "Treble", reset: 0, center: true), Control(mix[\.attack], "Attack", reset: 0.5),
        Control(mix[\.release], "Release", reset: 0.5), Control(mix[\.touch], "Touch", reset: 0.5),
        Control(mix[\.motion], "Motion", reset: 0.5), Control(mix[\.tone], "Tone", reset: 0.5),
        Control(mix[\.drive], "Drive", reset: 0), Control(mix[\.rotary], "Rotary", reset: 0),
        Control(mix[\.phaser], "Phaser", reset: 0), Control(mix[\.delay], "Delay", reset: 0),
        Control(mix[\.reverb], "Reverb", reset: 0.16),
    ]
}
@MainActor
extension Session {
    static func control(_ path: KeyPath<Session, Double>) -> Control<Session> {
        controls.first { $0.parameter.path == path }!
    }
    private static let controls = [
        Control(mix[\.master], "Volume", reset: 0.9), Control(mix[\.swing], "Swing", reset: 0),
        Control(mix[\.humanize], "Humanize", reset: 0.14), Control(mix[\.duck], "Kick ducking", reset: 0.16),
    ]
}

struct Levels: View {
    let studio: Studio
    var index: Int = AudioDevice.masterMeter
    var stereo = true
    var vertical = false
    var color: Color = .lime
    var body: some View {
        let levels = studio.monitor.levels
        Canvas { ctx, size in
            let count = stereo ? 2 : 1
            let axis = vertical ? size.height : size.width
            let thickness = ((vertical ? size.width : size.height) - CGFloat(count - 1) * 2) / CGFloat(count)
            let bins = max(6, Int(axis / 4))
            let step = axis / CGFloat(bins)
            // Batch segments of a given color into one fill per meter.
            var off = Path()
            var active = Path()
            var high = Path()
            var clipped = Path()
            let corners = CGSize(width: 0.4, height: 0.4)
            for i in 0..<count {
                let peak = levels.indices.contains(index + i) ? levels[index + i] : 0
                let db = max(0, (20 * log10(max(peak, 0.00001)) + 48) / 48)
                let delta = (thickness + 2) * CGFloat(i)
                for j in 0..<bins {
                    let p = CGFloat(j) * step
                    let r =
                        vertical
                        ? CGRect(x: delta, y: size.height - p - step, width: thickness, height: step - 1)
                        : CGRect(x: p, y: delta, width: step - 1, height: thickness)
                    let ratio = Float(j) / Float(bins)
                    if ratio >= db {
                        off.addRoundedRect(in: r, cornerSize: corners)
                    } else if ratio > 0.964 {
                        clipped.addRoundedRect(in: r, cornerSize: corners)
                    } else if ratio > 0.86 {
                        high.addRoundedRect(in: r, cornerSize: corners)
                    } else {
                        active.addRoundedRect(in: r, cornerSize: corners)
                    }
                }
            }
            ctx.fill(off, with: .color(.white.opacity(0.115)))
            ctx.fill(active, with: .color(color))
            ctx.fill(high, with: .color(Color(hex: 0xffcd6b)))
            ctx.fill(clipped, with: .color(.alert))
        }
        .accessibilityLabel("Audio level")
    }
}
struct MasterStrip: View {
    let studio: Studio
    var body: some View {
        let master = Session.control(\.master)
        VStack(spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: "speaker.wave.2").font(.ui(13, .medium)).foregroundStyle(Color.quiet)
                Text("Master").font(.ui(13.5, .semibold))
                Spacer()
                Text(
                    studio.song.master < 0.001 ? "−∞ dB" : String(format: "%.1f dB", 20 * log10(studio.song.master))
                )
                .font(.digits(10.5)).foregroundStyle(Color.quiet)
                Glyph(
                    "slider.horizontal.3", "Master effects", size: 14, box: 22,
                    active: studio.layout.inspection == .master
                ) { studio.inspect(nil) }
            }
            Levels(studio: studio).frame(height: 10)
            Fader(
                value: Binding(
                    get: { studio.song.master },
                    set: { v in studio.edit("master volume", group: "master") { $0.master = v } }), tint: .bright,
                range: master.parameter.range, reset: master.reset, thumb: 9
            )
            .accessibilityLabel("Master volume")
        }
        .padding(.horizontal, 18).padding(.vertical, 15)
        .background(Color.desk)
    }
}
struct ChannelList: View {
    let studio: Studio
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Tracks").font(.ui(15, .semibold))
                Text("\(studio.song.tracks.count)").font(.digits(10.5)).foregroundStyle(Color.quiet)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .plate(Color.white.opacity(0.055), radius: 5, outline: .clear)
                Spacer()
                Glyph(
                    "slider.horizontal.3", .trackControls, studio, size: 14, box: 26,
                    active: studio.layout.inspection == .track
                )
                .disabled(studio.selected == nil)
                Glyph("plus", .addTrack, studio, size: 16, box: 26, base: .bright)
                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
            }
            .padding(.leading, 18).padding(.trailing, 14).frame(height: 53)
            GeometryReader { geo in
                let height = ((geo.size.height - 10) / CGFloat(max(1, studio.song.tracks.count))).clamped(62, 78)
                ScrollViewReader { reader in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(studio.song.tracks) { track in
                                Channel(studio: studio, t: track).frame(height: height).id(track.id)
                            }
                            if studio.song.tracks.isEmpty {
                                Button {
                                    studio.layout.panel = .instruments(nil)
                                } label: {
                                    Label("Add instrument", systemImage: "plus").frame(maxWidth: .infinity)
                                        .frame(height: 42)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9)
                                                .strokeBorder(
                                                    Color.hair, style: StrokeStyle(lineWidth: 1, dash: [4])))
                                }
                                .buttonStyle(ControlStyle()).padding(14)
                            }
                        }
                        .padding(.horizontal, 8).padding(.bottom, 9)
                    }
                    .onChange(of: studio.selected) { _, id in
                        if let id { withAnimation(.easeOut(duration: 0.2)) { reader.scrollTo(id) } }
                    }
                }
            }
            Line()
            MasterStrip(studio: studio)
        }
        .background(Color.desk)
    }
}

struct Channel: View {
    let studio: Studio
    let t: Track
    @State private var over = false
    var selected: Bool { t.id == studio.selected }
    var body: some View {
        let level = Track.control(\.level)
        HStack(spacing: 11) {
            Button {
                studio.select(t.id)
                if t.isAudio { studio.inspect(t.id) } else { studio.layout.panel = .instruments(t.id) }
            } label: {
                PartIcon(patch: t.instrument, voice: t.isAudio, size: 20).foregroundStyle(t.tint)
                    .frame(width: 35, height: 35)
                    .plate(
                        t.tint.opacity(selected ? 0.19 : 0.105), radius: 10,
                        outline: t.tint.opacity(over ? 0.35 : 0.075))
            }
            .buttonStyle(.plain).help(t.isAudio ? "Vocal effects" : "Change instrument · \(t.instrument.name)")
            VStack(spacing: 3) {
                HStack(spacing: 5) {
                    Button {
                        studio.select(t.id)
                        if NSApp.currentEvent?.clickCount == 2 { studio.inspect(t.id) }
                    } label: {
                        Text(t.name).font(.ui(13.3, .medium)).lineLimit(1).truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading).frame(height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Select \(t.name) · double-click for controls")
                    MuteSolo(studio: studio, track: t)
                }
                HStack(spacing: 9) {
                    Fader(
                        value: studio.parameter(t, \.level, "volume"), tint: t.tint,
                        range: level.parameter.range, reset: level.reset, thumb: 7
                    )
                    .accessibilityLabel("\(t.name) volume")
                    Text(t.decibels).font(.digits(10)).foregroundStyle(Color.quiet)
                        .frame(width: 34, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 10).frame(maxHeight: .infinity)
        .opacity(studio.song.audible(t) ? 1 : 0.58)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.white.opacity(0.065) : Color.white.opacity(over ? 0.035 : 0))
        )
        .overlay(alignment: .leading) {
            if selected { Capsule().fill(t.tint).frame(width: 3, height: 28).offset(x: -1) }
        }
        .padding(.vertical, 2).contentShape(Rectangle())
        .onTapGesture {
            if NSApp.currentEvent?.clickCount == 2 { studio.inspect(t.id) } else { studio.select(t.id) }
        }
        .onHover { over = $0 }
        .contextMenu { TrackActions(studio: studio, t: t) }
    }
}

struct ExtractNotes: View {
    let studio: Studio
    let track: Track
    var body: some View {
        Menu("Extract MIDI") {
            ForEach(CaptureMode.extractions, id: \.mode) { mode, part in
                Button(part.prefix(1).uppercased() + part.dropFirst()) { studio.extract(track, as: mode) }
            }
        }
        .help("Create a new track from the original monophonic performance")
    }
}

struct TrackActions: View {
    let studio: Studio
    let t: Track
    var body: some View {
        Button("Track Controls") { studio.inspect(t.id) }
        if !t.isAudio {
            Button("Change Instrument…") { studio.layout.panel = .instruments(t.id) }
            Button("Edit Notes") { studio.openEditor(t.id) }
        } else {
            ExtractNotes(studio: studio, track: t)
        }
        Button("Duplicate") { studio.duplicate(t.id) }
        Button("Move Up") { move(-1) }.disabled(studio.song.tracks.first?.id == t.id)
        Button("Move Down") { move(1) }.disabled(studio.song.tracks.last?.id == t.id)
        Divider()
        Button("Delete Track", role: .destructive) { studio.remove(t.id) }
    }
    private func move(_ by: Int) {
        studio.edit("reorder tracks") { s in
            if let i = s.index(t.id), s.tracks.indices.contains(i + by) { s.tracks.swapAt(i, i + by) }
        }
    }
}
extension Studio {
    func parameter(_ track: Track, _ path: WritableKeyPath<Track, Double>, _ label: String) -> Binding<Double> {
        Binding(
            get: { track[keyPath: path] },
            set: { [weak self] value in
                self?.editTrack(track.id, label, group: track.id + label) { $0[keyPath: path] = value }
            })
    }
}
struct Inspector: View {
    @Bindable var studio: Studio
    @State private var title = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(studio.layout.inspection == .master ? "Master" : "Track controls").font(.ui(15, .semibold))
                Spacer()
                Glyph("xmark", "Close inspector", size: 12, box: 22) { studio.layout.inspection = nil }
            }
            .padding(.horizontal, 16).frame(height: 52)
            Line()
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    if let t = studio.track, studio.layout.inspection != .master {
                        HStack(spacing: 10) {
                            PartIcon(patch: t.instrument, voice: t.isAudio).foregroundStyle(t.tint)
                            TextField("Track name", text: $title).textFieldStyle(.plain).font(.ui(14, .medium))
                                .onSubmit {
                                    if !title.isEmpty {
                                        studio.editTrack(t.id, "rename track") {
                                            $0.name = String(title.prefix(Track.maxName))
                                        }
                                    }
                                }
                                .onChange(of: t.id, initial: true) { _, _ in title = t.name }
                            MuteSolo(studio: studio, track: t)
                        }
                        HStack(spacing: 5) {
                            ForEach(0..<9, id: \.self) { n in
                                Button {
                                    studio.editTrack(t.id, "track color") { $0.color = n }
                                } label: {
                                    Circle().fill(Color.part(n)).frame(width: 13, height: 13)
                                        .padding(2)
                                        .overlay(
                                            Circle().strokeBorder(t.color == n ? .white : .clear, lineWidth: 1))
                                }
                                .buttonStyle(.plain).accessibilityLabel("Color \(n+1)")
                            }
                        }
                        if let source = t.take {
                            Picker(
                                "Voice",
                                selection: Binding(
                                    get: { source.style },
                                    set: { value in
                                        studio.editTrack(t.id, "vocal effect") { $0.take?.style = value }
                                    })
                            ) {
                                ForEach(VocalStyle.allCases, id: \.self) { style in Text(style.label).tag(style) }
                            }
                            HStack {
                                Text("Start beat").foregroundStyle(Color.quiet)
                                Spacer()
                                Text(source.start.short).monospacedDigit()
                                Stepper(
                                    "Offset",
                                    value: Binding(
                                        get: { source.start },
                                        set: { v in studio.editTrack(t.id, "clip start") { $0.take?.start = v } }),
                                    in: 0...max(0, studio.song.beats - 0.25), step: max(0.0625, studio.grid)
                                )
                                .labelsHidden()
                            }
                            HStack {
                                Text("Clip gain").foregroundStyle(Color.quiet)
                                Spacer()
                                Text(String(format: "%+.0f dB", source.trimDB ?? 0)).monospacedDigit()
                                Stepper(
                                    "Gain",
                                    value: Binding(
                                        get: { source.trimDB ?? 0 },
                                        set: { v in
                                            studio.editTrack(t.id, "clip gain", group: "trim-\(t.id)") {
                                                $0.take?.trimDB = v
                                            }
                                        }), in: Recording.trimRange, step: 1
                                )
                                .labelsHidden()
                            }
                            ExtractNotes(studio: studio, track: t)
                            Button("Save original take…") { studio.saveSource(t) }.buttonStyle(.plain)
                                .foregroundStyle(t.tint)
                        } else {
                            Button {
                                studio.layout.panel = .instruments(t.id)
                            } label: {
                                HStack {
                                    Text(t.instrument.name)
                                    Spacer()
                                    Image(systemName: "chevron.up.chevron.down").font(.ui(10))
                                }
                                .padding(9).plate()
                            }
                            .buttonStyle(.plain)
                        }
                        Text("MIX").subhead()
                        knobs(t, [\.level, \.pan, \.width, \.low, \.high])
                        if !t.isAudio {
                            Line()
                            Text("EXPRESSION").subhead()
                            knobs(t, [\.attack, \.release, \.touch, \.motion])
                        }
                        Line()
                        Text("EFFECTS").subhead()
                        knobs(t, [\.tone, \.drive, \.rotary, \.phaser, \.delay, \.reverb])
                    } else {
                        Levels(studio: studio).frame(height: 16)
                        knob(\.master)
                        knob(\.swing)
                        Picker(
                            "Swing grid",
                            selection: Binding(
                                get: { studio.song.swingGrid },
                                set: { n in studio.edit("swing grid") { $0.swingGrid = n } })
                        ) {
                            Text("1/8").tag(8)
                            Text("1/16").tag(16)
                        }
                        .pickerStyle(.segmented)
                        knob(\.humanize)
                        knob(\.duck)
                    }
                }
                .font(.ui(12)).padding(16)
            }
        }
        .frame(width: 250).background(Color.desk)
    }
    private func knob(_ path: WritableKeyPath<Session, Double>) -> some View {
        let control = Session.control(path)
        return Knob(
            control: control,
            v: Binding(
                get: { studio.song[keyPath: path] },
                set: { v in
                    studio.edit(control.title, group: "master" + control.title) { $0[keyPath: path] = v }
                }))
    }
    private func knobs(_ t: Track, _ paths: [WritableKeyPath<Track, Double>]) -> some View {
        ForEach(paths, id: \.self) { path in
            let control = Track.control(path)
            Knob(control: control, v: studio.parameter(t, path, control.title), tint: t.tint)
        }
    }
}

struct Knob<Root>: View {
    let control: Control<Root>
    var title: String?
    @Binding var v: Double
    var tint: Color = .lime
    var body: some View {
        let title = self.title ?? control.title
        VStack(spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(control.text(v)).font(.digits(11)).foregroundStyle(Color.quiet)
            }
            Fader(
                value: $v, tint: tint, range: control.parameter.range, reset: control.reset, center: control.center
            )
            .accessibilityLabel(title)
        }
    }
}
struct Mixer: View {
    let studio: Studio
    let effects: Int
    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(studio.song.tracks) { t in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                PartIcon(patch: t.instrument, voice: t.isAudio, size: 17)
                                Text(t.name).lineLimit(1).font(.ui(12, .medium))
                                Spacer()
                            }
                            .foregroundStyle(t.tint)
                            HStack(spacing: 14) {
                                Levels(
                                    studio: studio, index: studio.song.index(t.id) ?? 0, stereo: false,
                                    vertical: true,
                                    color: t.tint
                                )
                                .frame(width: 8)
                                VStack(spacing: 7) {
                                    Knob(
                                        control: Track.control(\.level), title: "Level",
                                        v: studio.parameter(t, \.level, "volume"), tint: t.tint)
                                    Knob(
                                        control: Track.control(\.pan), v: studio.parameter(t, \.pan, "pan"),
                                        tint: t.tint)
                                    ForEach([\Track.reverb, \.delay].prefix(effects), id: \.self) { path in
                                        let control = Track.control(path)
                                        Knob(
                                            control: control, v: studio.parameter(t, path, control.title),
                                            tint: t.tint)
                                    }
                                }
                                .font(.ui(11))
                            }
                            HStack {
                                MuteSolo(studio: studio, track: t)
                                Spacer()
                                Glyph("slider.horizontal.3", "Track controls", size: 13, box: 22) {
                                    studio.inspect(t.id)
                                }
                            }
                        }
                        .padding(14).frame(width: 154).frame(maxHeight: .infinity)
                        .background(t.id == studio.selected ? t.tint.opacity(0.058) : .clear)
                        .contentShape(Rectangle())
                        .onTapGesture { studio.select(t.id) }.contextMenu { TrackActions(studio: studio, t: t) }
                        .padding(.trailing, 1)
                        .overlay(alignment: .trailing) { Rectangle().fill(Color.hair).frame(width: 1) }
                        .id(t.id)
                    }
                }
            }
            .onChange(of: studio.selected, initial: true) { _, selected in
                if let selected { reader.scrollTo(selected) }
            }
        }
    }
}
