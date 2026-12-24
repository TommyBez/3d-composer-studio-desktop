import Music
import SwiftUI

struct Workspace: View {
    @Bindable var studio: Studio
    @State private var hStart: CGFloat?
    @State private var splitHover = false
    @State private var hoverProjection = false
    var body: some View {
        GeometryReader { geo in
            let rail = (geo.size.width * 0.19).clamped(230, 280)
            let height = geo.size.height
            let lower =
                studio.stageHidden ? height - 66 : min(max(studio.editorHeight, 195), max(205, height * 0.62))
            VStack(spacing: 0) {
                if !studio.immersive {
                    Transport(studio: studio, width: geo.size.width, rail: rail)
                    Line()
                }
                HStack(spacing: 0) {
                    if !studio.immersive && !studio.tracksHidden {
                        ChannelList(studio: studio).frame(width: rail)
                        Rectangle().fill(Color.hair).frame(width: 1)
                    }
                    VStack(spacing: 0) {
                        if !studio.stageHidden || studio.immersive {
                            StageSurface(studio: studio).frame(maxWidth: .infinity, maxHeight: .infinity)
                                .overlay(alignment: .top) {
                                    if !studio.immersive {
                                        StageHeader(studio: studio).padding(.horizontal, 18).padding(.top, 16)
                                    }
                                }
                                .overlay(alignment: .bottom) {
                                    if !studio.immersive || studio.captureMode != nil || studio.composing
                                        || studio.processingSpeech
                                    {
                                        CommandBar(studio: studio).padding(.horizontal, 24).padding(.bottom, 19)
                                    }
                                }
                                .overlay(alignment: .bottom) {
                                    if !studio.immersive { Feedback(studio: studio).padding(.bottom, 86) }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if studio.immersive {
                                        Glyph(
                                            "arrow.down.right.and.arrow.up.left", "Exit immersive view (Esc)",
                                            size: 16, box: 30, base: .white
                                        ) { studio.immersive = false }
                                        .hud(4).padding(18).opacity(hoverProjection ? 1 : 0.03)
                                        .onHover { hoverProjection = $0 }
                                    }
                                }
                        }
                        if !studio.immersive && studio.editorVisible {
                            Editor(studio: studio).frame(height: lower)
                                .overlay(alignment: .top) {
                                    if !studio.stageHidden {
                                        ZStack {
                                            Rectangle().fill(splitHover ? Color.lime.opacity(0.65) : Color.hair)
                                                .frame(height: 1)
                                            Capsule().fill(Color.white.opacity(splitHover ? 0.62 : 0.24))
                                                .frame(width: 38, height: 3)
                                        }
                                        .frame(height: 9).contentShape(Rectangle()).offset(y: -4)
                                        .onHover { active in
                                            if active != splitHover {
                                                if active { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
                                            }
                                            splitHover = active
                                        }
                                        .gesture(
                                            DragGesture(minimumDistance: 1)
                                                .onChanged { value in
                                                    if hStart == nil { hStart = lower }
                                                    studio.editorHeight =
                                                        ((hStart ?? lower) - value.translation.height)
                                                        .clamped(195, max(205, height * 0.62))
                                                }
                                                .onEnded { _ in hStart = nil })
                                    }
                                }
                                .overlay(alignment: .top) {
                                    if studio.stageHidden { Feedback(studio: studio).padding(.top, 47) }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if !studio.immersive && studio.inspector {
                        Rectangle().fill(Color.hair).frame(width: 1)
                        Inspector(studio: studio)
                    }
                }
            }
            .background(Color.shell).foregroundStyle(Color.bright)
        }
        .ignoresSafeArea().preferredColorScheme(.dark).tint(.lime)
        .sheet(item: $studio.panel) { panel in
            PanelRoot(studio: studio, panel: panel).preferredColorScheme(.dark).tint(.lime)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let first = providers.first else { return false }
            _ = first.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    if ["mid", "midi", "orbita"].contains(url.pathExtension.lowercased()) {
                        studio.openProject(url)
                    } else {
                        studio.importAudio(url)
                    }
                }
            }
            return true
        }
    }
}

struct Feedback: View {
    let studio: Studio
    var body: some View {
        if let progress = studio.exportProgress {
            HStack(spacing: 10) {
                Text(studio.exportLabel)
                ProgressView(value: progress).frame(width: 114)
                Button("Cancel") { studio.exporting?.cancel() }.buttonStyle(.plain).foregroundStyle(Color.lime)
            }
            .font(.ui(12, .medium)).padding(.horizontal, 13).frame(height: 34)
            .plate(.well.opacity(0.96), radius: 14)
        } else if studio.processingTakes || studio.loadingInstruments {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(studio.processingTakes ? "Rendering vocals…" : "Loading instruments…")
            }
            .font(.ui(12, .medium)).padding(.horizontal, 11).frame(height: 32)
            .plate(.well.opacity(0.94), radius: 14)
        } else if let note = studio.notice {
            HStack(spacing: 8) {
                Image(systemName: note.error ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(note.error ? Color.alert : Color.lime)
                Text(note.title).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                if note.error { Glyph("xmark", "Dismiss", size: 10, box: 18) { studio.notice = nil } }
            }
            .font(.ui(12, .medium)).padding(.horizontal, 13).padding(.vertical, 8)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 580).fixedSize(horizontal: true, vertical: true)
            .background(.black.opacity(0.84), in: Capsule()).padding(.horizontal, 25).id(note.id)
            .onTapGesture { studio.notice = nil }
        }
    }
}
struct CommandBar: View {
    @Bindable var studio: Studio
    @FocusState private var focus: Bool
    @State private var voiceOptions = false
    var busy: Bool { studio.composing || studio.processingSpeech }
    var canSend: Bool { !studio.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        HStack(spacing: 11) {
            if let mode = studio.captureMode {
                Listening(studio: studio, mode: mode)
            } else if busy {
                ProgressView().controlSize(.small).padding(.leading, 8)
                Text(studio.composing ? "Composing…" : "Processing audio…")
                    .font(.ui(13, .semibold)).foregroundStyle(Color.lime)
                Text(studio.transcript).font(.ui(13)).lineLimit(1).foregroundStyle(Color.quiet)
                Spacer(minLength: 0)
                Glyph("xmark", "Cancel (Esc)", size: 14, base: .bright) { studio.cancelCommand() }
            } else {
                TextField("", text: $studio.prompt)
                    .overlay(alignment: .leading) {
                        if studio.prompt.isEmpty {
                            Text(
                                studio.song.tracks.isEmpty
                                    ? "Describe your music…" : "Describe a change or a new part…"
                            )
                            .font(.ui(14))
                            .lineLimit(1).foregroundStyle(Color(hex: 0xBDBDC7)).allowsHitTesting(false)
                            .accessibilityHidden(true)
                        }
                    }
                    .focused($focus).textFieldStyle(.plain).font(.ui(14)).foregroundStyle(.white)
                    .accessibilityLabel("Compose in English or Italian").help("Compose (⌘K)")
                    .padding(.leading, 8)
                    .onSubmit { if canSend { dispatch() } }
                    .onChange(of: studio.promptFocus) { _, _ in focus = true }
                    .onExitCommand { focus = false }
                if canSend {
                    Button {
                        dispatch()
                    } label: {
                        Image(systemName: "return").font(.ui(14, .bold)).foregroundStyle(Color.well)
                            .frame(width: 33, height: 31)
                            .background(Color.lime, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain).help("Apply (Return)").accessibilityLabel("Apply")
                }
                ThinRule(h: 19)
                HStack(spacing: 0) {
                    Glyph("mic.fill", "Voice command (V)", size: 17, box: 32, base: .lime) {
                        focus = false
                        studio.listen()
                    }
                    Button {
                        voiceOptions.toggle()
                    } label: {
                        Image(systemName: "chevron.down").font(.ui(9, .bold)).frame(width: 19, height: 30)
                    }
                    .buttonStyle(ControlStyle()).help("Voice and recording options")
                    .popover(isPresented: $voiceOptions, arrowEdge: .top) {
                        VStack(alignment: .leading, spacing: 13) {
                            Button {
                                voiceOptions = false
                                focus = false
                                studio.listen(.command, handsFree: true)
                            } label: {
                                Label("Hands-free commands", systemImage: "waveform")
                            }
                            .buttonStyle(.plain)
                            Line()
                            ForEach([CaptureMode.melody, .bass, .rhythm, .vocal], id: \.self) { mode in
                                Button {
                                    voiceOptions = false
                                    focus = false
                                    studio.listen(mode)
                                } label: {
                                    Label(mode.label, systemImage: "mic")
                                }
                                .buttonStyle(.plain)
                            }
                            Line()
                            Button {
                                voiceOptions = false
                                studio.panel = .options
                            } label: {
                                Label("Voice settings…", systemImage: "gearshape")
                            }
                            .buttonStyle(.plain)
                        }
                        .panelStyle(width: 235)
                    }
                }
            }
        }
        .padding(.leading, 12).padding(.trailing, 10).frame(height: 54).frame(minWidth: 300, maxWidth: 556)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .background(RoundedRectangle(cornerRadius: 19, style: .continuous).fill(.black.opacity(0.84)))
        .overlay(
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(focus ? Color.lime.opacity(0.75) : .white.opacity(0.23), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.48), radius: 21, y: 6)
    }
    private func dispatch() {
        focus = false
        studio.send(studio.prompt)
    }
}
private struct Listening: View {
    let studio: Studio
    let mode: CaptureMode
    var body: some View {
        let monitor = studio.monitor
        Circle().fill(Color.alert).frame(width: 10, height: 10).shadow(color: .alert, radius: 5)
            .padding(.horizontal, 8)
        Text(
            monitor.countdown > 0
                ? "Start in \(monitor.countdown)"
                : studio.continuous && mode == .command ? "Hands-free" : mode.label
        )
        .font(.ui(13, .semibold)).lineLimit(1)
        if mode == .command {
            Image(systemName: "icloud")
                .font(.ui(13)).foregroundStyle(Color.quiet)
                .help("Transcribing voice commands in the cloud")
        }
        if studio.composing || studio.processingSpeech { ProgressView().controlSize(.small) }
        if !studio.transcript.isEmpty {
            Text(studio.transcript).font(.ui(13)).foregroundStyle(Color.quiet).lineLimit(1)
        }
        if !studio.voiceQueue.isEmpty {
            Text("+\(studio.voiceQueue.count)").font(.digits(11)).foregroundStyle(Color.lime)
                .help("Commands waiting for the current edit")
        }
        Spacer()
        if monitor.countdown == 0 {
            HStack(spacing: 2) {
                ForEach(monitor.input.indices, id: \.self) { i in
                    let peak = monitor.input[i]
                    let height = min(1, max(0, 1 + 20 * log10(max(peak, 0.0001)) / 54))
                    Capsule().fill(peak >= 0.999 ? Color.alert : Color.lime)
                        .frame(width: 2, height: 3 + CGFloat(height) * 25)
                }
            }
            .frame(width: 56, height: 30)
            .accessibilityLabel("Microphone level")
            if mode != .command {
                Text(String(format: "%.1fs", monitor.recordingSeconds)).font(.digits(11)).frame(width: 42)
            }
        }
        Glyph("xmark", "Discard recording", size: 13, box: 26) { studio.cancelCommand() }
        Button {
            studio.continuous = false
            studio.microphone?.stop()
        } label: {
            Image(systemName: "stop.fill").font(.ui(13)).foregroundStyle(Color.bright).frame(width: 32, height: 32)
                .background(Color.alert, in: Circle())
        }
        .buttonStyle(.plain).help("Finish")
    }
}
