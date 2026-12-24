import Music
import SwiftUI

struct ProjectTitle: View {
    @Bindable var studio: Studio
    var body: some View {
        Menu {
            Button("Rename…") { studio.panel = .name }
            Divider()
            Button("New Project") { studio.choose(Session()) }
            Button("Open…") { studio.openProject() }
            Button("Example Projects…") { studio.panel = .library }
            AudioImport(studio: studio, dismiss: {})
            Divider()
            Button("Save") { studio.save() }
            Button("Save As…") { studio.save(as: true) }
        } label: {
            HStack(spacing: 8) {
                Text(studio.song.title).font(.ui(14.5, .semibold)).lineLimit(1).minimumScaleFactor(0.90)
                    .truncationMode(.middle)
                Image(systemName: "chevron.down").font(.ui(10, .semibold)).foregroundStyle(Color.quiet)
            }
            .fixedSize(horizontal: false, vertical: true).padding(.vertical, 9)
        }
        .menuStyle(.button).menuIndicator(.hidden).buttonStyle(.plain)
        .help(
            studio.recoveryBlocked
                ? "Recovery unavailable · save your project manually"
                : (studio.document?.path ?? (studio.saved ? "Automatic recovery enabled" : "Saving session…")))
    }
}
struct Timecode: View {
    let studio: Studio
    var body: some View {
        let meter = studio.song.meter
        let t = max(0, studio.monitor.position / meter.beat)
        let sixteenth = Int((t - floor(t)) * meter.beat * 4)
        let bars = Int(t) / meter.numerator + 1
        let beat = Int(t) % meter.numerator + 1
        HStack(spacing: 2) {
            Text(String(format: bars >= 100 ? "%d" : "%02d", bars))
            Text(".").foregroundStyle(Color.ghost)
            Text(String(format: "%d", beat))
            Text(".").foregroundStyle(Color.ghost)
            Text("\(sixteenth+1)").foregroundStyle(Color.quiet)
        }
        .font(.digits(15, .semibold)).monospacedDigit().frame(minWidth: 61)
        .help("Bar · beat · sixteenth")
    }
}
struct BPMField: View {
    let studio: Studio
    @State private var active = false
    @State private var base: Double?
    @State private var text = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(studio.song.bpm.short).font(.ui(15, .semibold)).monospacedDigit()
            Text("BPM").font(.ui(9.5, .semibold)).foregroundStyle(Color.quiet)
        }
        .frame(minWidth: 52).frame(height: 30).contentShape(Rectangle())
        .onTapGesture {
            text = studio.song.bpm.short
            active = true
        }
        .gesture(
            DragGesture(minimumDistance: 3)
                .onChanged { event in
                    if base == nil { base = studio.song.bpm }
                    let delta = (event.translation.width - event.translation.height) / 3
                    let value = ((base ?? 100) + delta).rounded().clamped(30, 260)
                    studio.edit("tempo", group: "bpm") { $0.bpm = value }
                }
                .onEnded { _ in base = nil }
        )
        .help("Drag to adjust tempo, click to type")
        .popover(isPresented: $active, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Tempo").font(.ui(15, .semibold))
                    Spacer()
                    Button("Tap") {
                        studio.tap()
                        text = studio.song.bpm.short
                    }
                    .buttonStyle(MainAction(primary: false))
                }
                HStack {
                    Stepper(
                        "",
                        value: Binding(
                            get: { studio.song.bpm },
                            set: { b in
                                studio.edit("tempo", group: "bpm") { $0.bpm = b }
                                text = b.short
                            }), in: 30...260
                    )
                    .labelsHidden()
                    TextField("BPM", text: $text).textFieldStyle(.roundedBorder).onSubmit { commit() }
                    Button("Set") { commit() }.buttonStyle(MainAction())
                }
            }
            .panelStyle(width: 236)
        }
    }
    private func commit() {
        guard let value = Double(text.replacingOccurrences(of: ",", with: ".")), (30...260).contains(value) else {
            NSSound.beep()
            return
        }
        studio.edit("tempo") { $0.bpm = value }
        active = false
    }
}
struct Transport: View {
    @Bindable var studio: Studio
    let width: CGFloat
    let rail: CGFloat
    @State private var record = false
    @State private var export = false
    var compact: Bool { width < 1210 }
    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 10) {
                Brand().fill(Color.lime).frame(width: 22, height: 24)
                ProjectTitle(studio: studio)
                Spacer(minLength: 0)
            }
            .padding(.leading, compact ? 90 : 97).padding(.trailing, 10).frame(width: max(256, rail))
            ThinRule(h: 26)
            HStack(spacing: 2) {
                Glyph("sidebar.left", "Tracks (T)", size: 15, box: 28, active: !studio.tracksHidden) {
                    studio.tracksHidden.toggle()
                }
                Glyph(
                    "rectangle.bottomthird.inset.filled", "Editor (E)", size: 16, box: 28,
                    active: studio.editorVisible
                ) { studio.toggleEditor() }
                Glyph("sidebar.right", "Inspector (I)", size: 15, box: 28, active: studio.inspector) {
                    if studio.inspector { studio.inspector = false } else { studio.inspect(studio.selected) }
                }
            }
            .padding(.leading, compact ? 8 : 13)
            if width > 1200 {
                ThinRule().padding(.leading, 12)
                HStack(spacing: 0) {
                    Glyph("arrow.uturn.backward", "Undo (⌘Z)", size: 14, box: 29) { studio.undo() }
                        .disabled(!studio.canUndo)
                    Glyph("arrow.uturn.forward", "Redo (⇧⌘Z)", size: 14, box: 29) { studio.redo() }
                        .disabled(!studio.canRedo)
                }
                .padding(.leading, 9)
            }
            Spacer(minLength: 5)
            HStack(spacing: compact ? 5 : 10) {
                Glyph("backward.end.fill", "Return to start (Return)", size: 15, base: .bright) { studio.seek(0) }
                Button {
                    studio.toggle()
                } label: {
                    ZStack {
                        Circle().fill(Color.lime)
                        Image(systemName: studio.transportActive ? "pause.fill" : "play.fill")
                            .font(.ui(16, .bold)).foregroundStyle(Color.well)
                            .offset(x: studio.transportActive ? 0 : 1)
                    }
                    .frame(width: 39, height: 39)
                }
                .buttonStyle(.plain).help("Play or pause (Space)")
                .accessibilityLabel(studio.transportActive ? "Pause" : "Play")
                Glyph("stop.fill", "Stop and rewind (Shift Space)", size: 14, base: .bright) { studio.stop() }
                Button {
                    if studio.captureMode != nil {
                        studio.microphone?.stop()
                    } else if studio.recordMIDI {
                        studio.keyboard?.releaseAll()
                        studio.recordMIDI = false
                    } else {
                        record.toggle()
                    }
                } label: {
                    ZStack {
                        Circle().strokeBorder(Color.alert, lineWidth: 1.55).frame(width: 18, height: 18)
                        if studio.captureMode != nil || studio.recordMIDI {
                            RoundedRectangle(cornerRadius: 2).fill(Color.alert).frame(width: 8, height: 8)
                        } else {
                            Circle().fill(Color.alert).frame(width: 9, height: 9)
                        }
                    }
                    .frame(width: 26, height: 30)
                }
                .buttonStyle(ControlStyle()).help("Record a part (R)").accessibilityLabel("Record")
                .popover(isPresented: $record, arrowEdge: .bottom) {
                    RecordPanel(studio: studio, dismiss: { record = false })
                }
                Glyph("repeat", "Loop (L)", size: 17, active: studio.loop) { studio.loop.toggle() }
            }
            HStack(spacing: compact ? 8 : 13) {
                Timecode(studio: studio)
                ThinRule(h: 17)
                BPMField(studio: studio)
                ThinRule(h: 17)
                Menu {
                    ForEach(Meter.choices, id: \.self) { signature in
                        Button(signature.label) { studio.edit("time signature") { $0.setMeter(signature) } }
                    }
                } label: {
                    Text(studio.song.meter.label).font(.ui(14, .medium)).monospacedDigit().frame(minWidth: 26)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).help("Time signature")
                if !compact {
                    ThinRule(h: 17)
                    Button(studio.song.key) { studio.panel = .harmony(studio.bar) }.font(.ui(14, .medium))
                        .buttonStyle(.plain).frame(minWidth: 25).help("Harmony")
                }
            }
            .padding(.horizontal, compact ? 10 : 14).frame(height: 37)
            .plate(Color.well, radius: 9, outline: Color.white.opacity(0.055)).padding(.leading, compact ? 12 : 20)
            Glyph("metronome", "Metronome (K)", size: 16, active: studio.click) { studio.click.toggle() }
                .padding(.leading, compact ? 4 : 9)
            Spacer(minLength: 6)
            HStack(spacing: compact ? 4 : 10) {
                if width >= 1290 {
                    Glyph("square.stack", "Projects and starting points", size: 16) { studio.panel = .library }
                }
                Glyph("gearshape", "Settings (⌘,)", size: 16) { studio.panel = .options }
                Button {
                    export.toggle()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "square.and.arrow.up").font(.ui(13, .medium)).offset(y: -1)
                        Text("Export").font(.ui(12.5, .semibold))
                        Image(systemName: "chevron.down").font(.ui(9, .bold)).foregroundStyle(Color.quiet)
                    }
                    .padding(.horizontal, 13).frame(height: 33)
                    .plate(Color(hex: 0x25272C), radius: 9, outline: Color.white.opacity(0.12))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $export, arrowEdge: .bottom) {
                    ExportPanel(studio: studio, dismiss: { export = false })
                }
            }
            .padding(.trailing, compact ? 12 : 18)
        }
        .padding(.top, 1).frame(height: 65).background(Color.desk)
        .foregroundStyle(Color.bright)
    }
}
struct AudioImport: View {
    let studio: Studio
    let dismiss: () -> Void
    var body: some View {
        Menu("Import Audio") {
            Button("Audio track…") {
                dismiss()
                studio.importAudio()
            }
            Divider()
            Button("Extract melody…") {
                dismiss()
                studio.importAudio(mode: .melody)
            }
            Button("Extract bass line…") {
                dismiss()
                studio.importAudio(mode: .bass)
            }
            Button("Extract chord rhythm…") {
                dismiss()
                studio.importAudio(mode: .rhythm)
            }
        }
    }
}

struct RecordPanel: View {
    let studio: Studio
    let dismiss: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Record a part").font(.ui(16, .semibold))
            Text(
                "Use headphones to keep the backing track out of the take. Recording starts after a one-bar count-in."
            )
            .font(.ui(12)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            Line()
            ForEach([CaptureMode.vocal, .melody, .rhythm, .bass], id: \.self) { mode in
                Button {
                    dismiss()
                    studio.listen(mode)
                } label: {
                    HStack {
                        Image(
                            systemName: mode == .vocal
                                ? "microphone" : mode == .rhythm ? "rhythm.music.note" : "waveform"
                        )
                        .frame(width: 22)
                        Text(mode.label)
                        Spacer()
                        Text(mode == .vocal ? "Audio" : "MIDI").font(.ui(10, .semibold))
                            .foregroundStyle(Color.ghost)
                    }
                    .padding(.horizontal, 7).frame(height: 27)
                }
                .buttonStyle(ControlStyle(base: .bright))
            }
            Line()
            Button {
                dismiss()
                studio.recordMIDI = true
                studio.play()
            } label: {
                HStack {
                    Image(systemName: "pianokeys")
                    Text("Record MIDI")
                    Spacer()
                    Text("\(studio.midiSources) inputs").foregroundStyle(Color.ghost)
                }
                .padding(.horizontal, 7).frame(height: 27)
            }
            .buttonStyle(ControlStyle(base: .bright)).disabled(studio.track == nil || studio.track?.isAudio == true)
            if studio.lastTake != nil {
                Button {
                    dismiss()
                    studio.recoverRecording()
                } label: {
                    HStack {
                        Image(systemName: "waveform")
                        Text("Add last take as audio")
                        Spacer()
                    }
                    .padding(.horizontal, 7).frame(height: 27)
                }
                .buttonStyle(ControlStyle(base: .bright)).disabled(studio.processingSpeech)
                .help("Keep the previous sung performance as a separate audio track")
            }
            AudioImport(studio: studio, dismiss: dismiss)
        }
        .panelStyle(width: 284)
    }
}

struct ExportPanel: View {
    let studio: Studio
    let dismiss: () -> Void
    @State private var type: Deliverable = .wave
    @State private var loops = 1
    @State private var width = 1920
    @State private var fps = 60
    @State private var loop = true
    @State private var target: Double?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Export").font(.ui(18, .semibold))
                Spacer()
                Text(studio.song.title).foregroundStyle(Color.quiet).lineLimit(1)
            }
            ForEach(Deliverable.allCases, id: \.self) { kind in
                Button {
                    type = kind
                } label: {
                    HStack(spacing: 11) {
                        Image(systemName: kind.symbol).font(.ui(14)).frame(width: 19)
                        Text(kind.rawValue).font(.ui(13, .medium))
                        Spacer()
                        Image(systemName: type == kind ? "checkmark.circle.fill" : "circle").font(.ui(16))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(ControlStyle(active: type == kind, base: .quiet))
            }
            Line()
            if type == .movie {
                Picker("Resolution", selection: $width) {
                    Text("720p").tag(1280)
                    Text("1080p").tag(1920)
                    Text("4K").tag(3840)
                }
                .pickerStyle(.segmented)
                Picker("Frame rate", selection: $fps) {
                    ForEach([24, 30, 60], id: \.self) { Text("\($0) fps").tag($0) }
                }
                .pickerStyle(.segmented)
            }
            if type == .wave || type == .stems || type == .movie {
                if type != .movie { Toggle("Seamless loop", isOn: $loop) }
                Stepper(value: $loops, in: 1...64) {
                    Text(
                        "\(loops) \(loops==1 ? "pass":"passes") · \(String(format:"%.2f",Double(studio.song.frames*loops)/48000+(type != .movie && !loop ? 3:0))) s"
                    )
                    .monospacedDigit()
                }
            }
            if type == .wave || type == .movie {
                Picker("Loudness", selection: $target) {
                    Text("Keep mix").tag(Double?.none)
                    ForEach([-14, -16, -18, -23], id: \.self) { value in
                        Text("\(value) LUFS").tag(Double?.some(Double(value)))
                    }
                }
                if target != nil {
                    Text(
                        "Peak ceiling \(type == .movie ? "−2":"−1") dBTP\(type == .movie ? " before encoding":"")."
                    )
                    .font(.ui(11.5)).foregroundStyle(Color.quiet)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(detail).font(.ui(12)).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
            Button {
                dismiss()
                studio.export(type, loops: loops, seamless: loop, width: width, fps: fps, target: target)
            } label: {
                Text("Choose destination…").frame(maxWidth: .infinity)
            }
            .buttonStyle(MainAction())
            .disabled(studio.exportProgress != nil || !studio.engineReady || studio.song.tracks.isEmpty)
        }
        .panelStyle(width: 313)
    }
    private var detail: String {
        switch type {
        case .movie: "H.264 video with the current stage and a stereo AAC mix at 48 kHz."
        case .stems:
            "One 32-bit float WAV per audible track plus Shared FX. Keep all files at unity gain to recreate the mix at 48 kHz."
        case .wave:
            loop
                ? "24-bit / 48 kHz stereo, with effects wrapped across the loop point."
                : "24-bit / 48 kHz stereo with three seconds of effect tails."
        case .midi:
            "All instrumental tracks and chord markers. Original note positions, without playback timing adjustments."
        case .performed:
            "All instrumental tracks and chords, with swing, loose timing and velocity variation printed into MIDI."
        }
    }
}
