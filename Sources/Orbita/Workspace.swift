import Music
import SwiftUI

struct Workspace: View {
    let studio: Studio
    @State private var hStart: CGFloat?
    @State private var splitHover = false
    @State private var hoverProjection = false
    private var layout: Layout { studio.layout }
    var body: some View {
        GeometryReader { geo in
            let rail = (geo.size.width * 0.19).clamped(230, 280)
            let height = geo.size.height
            let lower =
                layout.stageHidden
                ? height - Transport.height - Line.height
                : layout.editorHeight.clamped(to: Layout.editorHeights(in: height))
            VStack(spacing: 0) {
                if !layout.immersive {
                    Transport(studio: studio, width: geo.size.width, rail: rail)
                    Line()
                }
                HStack(spacing: 0) {
                    if !layout.immersive && !layout.tracksHidden {
                        ChannelList(studio: studio).frame(width: rail)
                        Rectangle().fill(Color.hair).frame(width: 1)
                    }
                    VStack(spacing: 0) {
                        if !layout.stageHidden || layout.immersive {
                            StageSurface(studio: studio).frame(maxWidth: .infinity, maxHeight: .infinity)
                                .overlay(alignment: .top) {
                                    if !layout.immersive {
                                        StageHeader(studio: studio).padding(.horizontal, 18).padding(.top, 16)
                                    }
                                }
                                .overlay(alignment: .bottom) {
                                    if !layout.immersive || studio.voice.isActive {
                                        CommandBar(studio: studio).padding(.horizontal, 24).padding(.bottom, 19)
                                    }
                                }
                                .overlay(alignment: .bottom) {
                                    if !layout.immersive { Feedback(studio: studio).padding(.bottom, 86) }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if layout.immersive {
                                        Glyph(
                                            "arrow.down.right.and.arrow.up.left",
                                            Command.escape.hint("Exit immersive view"),
                                            size: 16, box: 30, base: .white
                                        ) { layout.immersive = false }
                                        .padding(4)
                                        .plate(.black.opacity(0.36), radius: 12, outline: .white.opacity(0.12))
                                        .padding(18).opacity(hoverProjection ? 1 : 0.03)
                                        .onHover { hoverProjection = $0 }
                                    }
                                }
                        }
                        if !layout.immersive && layout.editorVisible {
                            Editor(studio: studio).frame(height: lower)
                                .overlay(alignment: .top) {
                                    if !layout.stageHidden {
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
                                                    layout.editorHeight =
                                                        ((hStart ?? lower) - value.translation.height)
                                                        .clamped(to: Layout.editorHeights(in: height))
                                                }
                                                .onEnded { _ in hStart = nil })
                                    }
                                }
                                .overlay(alignment: .top) {
                                    if layout.stageHidden { Feedback(studio: studio).padding(.top, 47) }
                                }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if !layout.immersive && layout.inspection != nil {
                        Rectangle().fill(Color.hair).frame(width: 1)
                        Inspector(studio: studio)
                    }
                }
            }
            .background(Color.shell).foregroundStyle(Color.bright)
        }
        .ignoresSafeArea().preferredColorScheme(.dark).tint(.lime)
        .sheet(item: Bindable(layout).panel) { panel in
            PanelRoot(studio: studio, panel: panel).preferredColorScheme(.dark).tint(.lime)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let first = providers.first else { return false }
            _ = first.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in
                    if ([Project.fileExtension] + MIDI.fileExtensions).contains(url.pathExtension.lowercased()) {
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
        if let progress = studio.exportJob.progress {
            HStack(spacing: 10) {
                Text(studio.exportJob.label)
                ProgressView(value: progress).frame(width: 114)
                Button("Cancel") { studio.exportJob.cancel() }.buttonStyle(.plain).foregroundStyle(Color.lime)
            }
            .font(.ui(12, .medium)).padding(.horizontal, 13).frame(height: 34)
            .plate(.well.opacity(0.96), radius: 14)
        } else if studio.publisher.preparing || studio.loadingInstruments, studio.notice?.error != true {
            HStack(spacing: 9) {
                ProgressView().controlSize(.small)
                Text(studio.publisher.preparing ? "Rendering vocals…" : "Loading instruments…")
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
    var canSend: Bool { !studio.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var body: some View {
        HStack(spacing: 11) {
            if let mode = studio.voice.captureMode {
                Listening(voice: studio.voice, mode: mode)
            } else if studio.voice.isWorking {
                ProgressView().controlSize(.small).padding(.leading, 8)
                Text(studio.voice.composing ? "Composing…" : "Processing audio…")
                    .font(.ui(13, .semibold)).foregroundStyle(Color.lime)
                Text(studio.voice.transcript).font(.ui(13)).lineLimit(1).foregroundStyle(Color.quiet)
                Spacer(minLength: 0)
                Glyph("xmark", Command.escape.hint("Cancel"), size: 14, base: .bright) { studio.voice.cancel() }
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
                    .accessibilityLabel("Compose in English or Italian").help(Command.composer.hint())
                    .padding(.leading, 8)
                    .onSubmit { if canSend { dispatch() } }
                    .onAppear(perform: takeFocus)
                    .onChange(of: studio.layout.composerWantsFocus, takeFocus)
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
                    Glyph("mic.fill", Command.voice.hint(), size: 17, box: 32, base: .lime) {
                        focus = false
                        studio.voice.listen()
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
                                studio.voice.listen(.command, handsFree: true)
                            } label: {
                                Label("Hands-free commands", systemImage: "waveform")
                            }
                            .buttonStyle(.plain)
                            Line()
                            ForEach(CaptureMode.takes, id: \.self) { mode in
                                Button {
                                    voiceOptions = false
                                    focus = false
                                    studio.voice.listen(mode)
                                } label: {
                                    Label(mode.label, systemImage: "mic")
                                }
                                .buttonStyle(.plain)
                            }
                            Line()
                            Button {
                                voiceOptions = false
                                studio.layout.panel = .settings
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
    private func takeFocus() {
        guard studio.layout.composerWantsFocus else { return }
        studio.layout.composerWantsFocus = false
        focus = true
    }
    private func dispatch() {
        focus = false
        studio.voice.send(studio.prompt)
    }
}
private struct Listening: View {
    let voice: VoiceSession
    let mode: CaptureMode
    var body: some View {
        Circle().fill(Color.alert).frame(width: 10, height: 10).shadow(color: .alert, radius: 5)
            .padding(.horizontal, 8)
        Text(
            voice.countdown > 0
                ? "Start in \(voice.countdown)"
                : voice.continuous && mode == .command ? "Hands-free" : mode.label
        )
        .font(.ui(13, .semibold)).lineLimit(1)
        if mode == .command {
            Image(systemName: "icloud")
                .font(.ui(13)).foregroundStyle(Color.quiet)
                .help("Transcribing voice commands in the cloud")
        }
        if voice.isWorking { ProgressView().controlSize(.small) }
        if !voice.transcript.isEmpty {
            Text(voice.transcript).font(.ui(13)).foregroundStyle(Color.quiet).lineLimit(1)
        }
        if !voice.queue.isEmpty {
            Text("+\(voice.queue.count)").font(.digits(11)).foregroundStyle(Color.lime)
                .help("Commands waiting for the current edit")
        }
        Spacer()
        if voice.countdown == 0 {
            HStack(spacing: 2) {
                ForEach(voice.input.indices, id: \.self) { i in
                    let peak = voice.input[i]
                    let height = min(1, max(0, 1 + 20 * log10(max(peak, 0.0001)) / 54))
                    Capsule().fill(peak >= 0.999 ? Color.alert : Color.lime)
                        .frame(width: 2, height: 3 + CGFloat(height) * 25)
                }
            }
            .frame(width: 56, height: 30)
            .accessibilityLabel("Microphone level")
            if mode != .command {
                Text(String(format: "%.1fs", voice.recordingSeconds)).font(.digits(11)).frame(width: 42)
            }
        }
        Glyph("xmark", "Discard recording", size: 13, box: 26) { voice.cancel() }
        Button {
            voice.finish(resuming: false)
        } label: {
            Image(systemName: "stop.fill").font(.ui(13)).foregroundStyle(Color.bright).frame(width: 32, height: 32)
                .background(Color.alert, in: Circle())
        }
        .buttonStyle(.plain).help("Finish")
    }
}
