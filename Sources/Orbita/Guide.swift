import Music
import SwiftUI

/// This guide is always opt-in. The stage opens free of panels and tutorials.
struct StudioGuide: View {
    let studio: Studio
    @State private var section = 0
    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            PanelTitle("Orbita guide", studio)
            Picker("Section", selection: $section) {
                Text("Create").tag(0)
                Text("Voice").tag(1)
                Text("Shortcuts").tag(2)
                Text("Credits").tag(3)
            }
            .labelsHidden().pickerStyle(.segmented)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch section {
                    case 0:
                        block(
                            "Start a session",
                            "Play Night Drive with Space, pick a starting point with ⇧⌘O, or start a blank project with ⌘N. Every note is editable."
                        )
                        block(
                            "Direct the music",
                            "Type or speak in English or Italian. Select a track or a group of notes to change just that part."
                        )
                        Text("TRY A REQUEST").subhead()
                        ForEach(
                            [
                                "Add a warm, syncopated electric bass under the chords. Leave the other parts alone.",
                                "Write a flute melody with a short answer in the last two bars.",
                                "Change the piano to a rotating organ. Keep the notes and make it sit further back in the mix.",
                            ], id: \.self
                        ) { prompt in
                            Button {
                                studio.panel = nil
                                studio.prompt = prompt
                                studio.focusComposer()
                            } label: {
                                HStack(alignment: .center, spacing: 12) {
                                    Text(prompt).multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 2)
                                    Image(systemName: "arrow.down.left").foregroundStyle(Color.lime)
                                }
                                .padding(10).plate()
                            }
                            .buttonStyle(.plain).help("Insert this prompt without sending it")
                        }
                        block(
                            "Explore the stage",
                            "Click a note to select a track. Double-click to edit. Drag to rotate, Option-drag to pan and scroll to zoom. Right-click to reset the camera."
                        )
                        block(
                            "Shape a note",
                            "In the Piano Roll, select a pitched note. Click the waveform beside Velocity to draw its pitch and pressure or add a vibrato."
                        )
                        block(
                            "Work offline",
                            "The instruments, recording, note editor, vocal processing and exports all run on this Mac. Text and voice commands need an internet connection."
                        )
                    case 1:
                        block(
                            "Give a direction",
                            "Press V and say what should change. Use Shift-V for a sequence of instructions. Wait for a short pause between directions. Stop ends listening. Esc also cancels pending requests."
                        )
                        block(
                            "Sing a part",
                            "Press R and choose melody, bass or rhythm. Use headphones and follow the one-bar count-in. Sing one pitch at a time, or repeat a syllable to play the current chords. Select an empty pitched track first to use that instrument. Record → Add last take as audio keeps a copy of the previous performance. Use it before another recording or a project change."
                        )
                        block(
                            "Shape a vocal",
                            "Choose Record vocals to keep the audio. Press I to choose a voice, adjust clip gain or extract a new MIDI track. The original recording stays in the project."
                        )
                        block(
                            "Bring in a file",
                            "Drag in a recording, or use File → Extract MIDI from Audio. For the clearest results use a single, isolated voice without backing music."
                        )
                        block(
                            "Voice and privacy",
                            "Voice commands, including background audio, are transcribed online. Requests include the score and mix. Record (R) keeps your audio on this Mac."
                        )
                    case 2:
                        shortcuts(
                            "STAGE & SESSION",
                            [
                                ("Space / ⇧ Space", "Play or pause / Stop and rewind"), ("Return", "Rewind"),
                                ("L / K", "Loop / Metronome"),
                                ("T / E / I", "Tracks / Editor / Inspector"),
                                ("1 / 2 / 3", "Arrangement / Piano roll / Mixer"),
                                ("⇧ E / F", "Expand editor / Immersive stage"),
                                ("M / S", "Mute / Solo selected track"),
                                ("⌘ K", "Focus composer"), ("V / ⇧ V / R", "Command / Hands-free / Record"),
                                ("⇧ ⌘ P", "Projection window"), ("Esc", "Cancel, clear selection or close panels"),
                            ])
                        Line()
                        shortcuts(
                            "EDITING",
                            [
                                ("⌘ T / ⇧ ⌘ D", "Add / Duplicate track"), ("⌘ J", "Harmony and loop length"),
                                ("Double-click", "Add or remove a note"), ("⌥ drag", "Duplicate while dragging"),
                                ("P / G / Q", "Draw / Snap / Quantize"), ("⌃ drag", "Bypass grid"),
                                ("↑ ↓ / ⇧ ↑ ↓", "Move by semitone / octave"),
                                ("⌥ ← →", "Resize selected notes"), ("⌘ D", "Duplicate selected notes"),
                                ("⌘ Z / ⇧ ⌘ Z", "Undo / Redo"), ("⌘ S / ⌘ E", "Save / Export"),
                            ])
                    default:
                        Text(credits).font(.ui(12)).lineSpacing(3).foregroundStyle(Color.quiet)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Button("Show license files in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([
                                Assets.folder.appendingPathComponent("Licenses")
                            ])
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 10)
            }
            .id(section).frame(height: 402)
        }
        .font(.ui(13)).panelStyle(width: 530)
    }
    private var credits: String {
        (try? String(contentsOf: Assets.folder.appendingPathComponent("Licenses/Attribution.txt"), encoding: .utf8))
            ?? "See the Licenses folder."
    }
    private func block(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.ui(14, .semibold))
            Text(text).fixedSize(horizontal: false, vertical: true).lineSpacing(2).foregroundStyle(Color.quiet)
        }
    }
    private func shortcuts(_ title: String, _ rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).subhead()
            ForEach(rows.indices, id: \.self) { i in
                HStack(spacing: 16) {
                    Text(rows[i].0).font(.ui(12, .medium)).foregroundStyle(Color.lime)
                        .frame(width: 126, alignment: .leading)
                    Text(rows[i].1).foregroundStyle(Color.bright)
                }
            }
        }
    }
}
