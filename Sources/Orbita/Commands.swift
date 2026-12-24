import AppKit
import Music
import SwiftUI

/// Written as "⇧⌘D": the modifier symbols, then a character or the name of a key.
struct Shortcut: ExpressibleByStringLiteral {
    private static let symbols: [Character: (flag: NSEvent.ModifierFlags, word: String)] = [
        "⇧": (.shift, "Shift"), "⌘": (.command, "Command"),
    ]
    private static let codes: [String: [UInt16]] = [
        "Space": [49], "Return": [36], "Esc": [53], "Delete": [51, 117],
    ]
    let key: String
    private let prefix: String
    init(stringLiteral text: String) {
        prefix = String(text.prefix { Self.symbols[$0] != nil })
        key = String(text.dropFirst(prefix.count))
    }
    var modifiers: NSEvent.ModifierFlags {
        prefix.reduce(into: []) { flags, symbol in flags.formUnion(Self.symbols[symbol]!.flag) }
    }
    /// Compares the key alone; the caller decides which modifiers it accepts.
    func hasKey(of event: NSEvent) -> Bool {
        Self.codes[key]?.contains(event.keyCode)
            ?? (event.charactersIgnoringModifiers?.lowercased() == key.lowercased())
    }
    var inMenu: String { prefix + (key == "Space" ? "␣" : key) }
    var inTip: String { key.count > 1 ? spelled(" ") : prefix + key }
    var inGuide: String { (prefix.map(String.init) + [key]).joined(separator: " ") }
    func spelled(_ separator: String) -> String {
        (prefix.map { Self.symbols[$0]!.word } + [key]).joined(separator: separator)
    }
}

/// What the user can ask for outside a panel. The key handler, the menus, the
/// tooltips and the guide all read it from here.
@MainActor
struct Command {
    let shortcuts: [Shortcut]
    let title, tip, guide: String
    let needsNotes: Bool
    let run: @MainActor (Studio) -> Void
    init(
        _ shortcuts: [Shortcut], _ title: String, tip: String? = nil, guide: String? = nil,
        needsNotes: Bool = false, run: @escaping @MainActor (Studio) -> Void
    ) {
        self.shortcuts = shortcuts
        self.title = title
        self.tip = tip ?? title
        self.guide = guide ?? self.tip
        self.needsNotes = needsNotes
        self.run = run
    }
    var shortcut: Shortcut { shortcuts[0] }
    func hint(_ text: String? = nil) -> String { "\(text ?? tip) (\(shortcut.inTip))" }

    // MARK: Session
    static let settings = Command(["⌘,"], "Settings…", tip: "Settings") { $0.layout.panel = .settings }
    static let newProject = Command(["⌘N"], "New Project") { $0.choose(Session()) }
    static let open = Command(["⌘O"], "Open…") { $0.openProject() }
    static let library = Command(["⇧⌘O"], "Examples & Starting Points…") { $0.layout.panel = .library }
    static let importAudio = Command(["⌘I"], "Import Audio…") { $0.importAudio() }
    static let save = Command(["⌘S"], "Save") { $0.save() }
    static let saveAs = Command(["⇧⌘S"], "Save As…") { $0.save(as: true) }
    static let export = Command(["⌘E"], "Export…", guide: "Export") { $0.layout.panel = .export }
    static let guidebook = Command(["⌘/"], "Orbita Guide") { $0.layout.panel = .guide }

    // MARK: Editing
    static let undo = Command(["⌘Z"], "Undo") { studio in
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            text.undoManager?.undo()
        } else {
            studio.undo()
        }
    }
    static let redo = Command(["⇧⌘Z"], "Redo") { studio in
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            text.undoManager?.redo()
        } else {
            studio.redo()
        }
    }
    static let addTrack = Command(["⌘T"], "Add Track…", tip: "Add track", guide: "Add") {
        $0.layout.panel = .instruments(nil)
    }
    static let duplicateTrack = Command(["⇧⌘D"], "Duplicate Track", guide: "Duplicate track") {
        if let id = $0.selected { $0.duplicate(id) }
    }
    static let harmony = Command(["⌘J"], "Harmony & Loop…", guide: "Harmony and loop length") {
        $0.layout.panel = .harmony($0.bar)
    }
    static let composer = Command(["⌘K"], "Focus Composer", tip: "Compose", guide: "Focus composer") {
        $0.focusComposer()
    }
    static let mute = Command(["M"], "Mute") { if let id = $0.selected { $0.toggleMute(id) } }
    static let solo = Command(["S"], "Solo", guide: "Solo selected track") {
        if let id = $0.selected { $0.toggleSolo(id) }
    }

    // MARK: Notes
    static let selectAll = Command(["⌘A"], "Select All", needsNotes: true) { $0.selectAllNotes() }
    static let cut = Command(["⌘X"], "Cut", needsNotes: true) {
        $0.copyNotes()
        $0.deleteNotes()
    }
    static let copy = Command(["⌘C"], "Copy", needsNotes: true) { $0.copyNotes() }
    static let paste = Command(["⌘V"], "Paste", needsNotes: true) { $0.pasteNotes() }
    static let duplicateNotes = Command(["⌘D"], "Duplicate selected notes", needsNotes: true) {
        $0.pasteNotes(duplicate: true)
    }
    static let deleteNotes = Command(["Delete"], "Delete selected notes", needsNotes: true) { $0.deleteNotes() }
    static let quantize = Command(
        ["Q"], "Quantize", tip: "Quantize selection or part", guide: "Quantize", needsNotes: true
    ) { $0.quantizeNotes() }
    static let snap = Command(["G"], "Snap", tip: "Snap to grid", guide: "Snap") { $0.snap.toggle() }
    static let draw = Command(["P"], "Draw") {
        $0.pen.toggle()
        if let id = $0.selected { $0.openEditor(id) }
    }
    static let pencil = Command(draw.shortcuts, "Pencil") { $0.pen.toggle() }

    // MARK: Transport
    static let play = Command(["Space"], "Play / Pause", tip: "Play or pause") { $0.toggle() }
    static let stop = Command(["⇧Space"], "Stop and Rewind", tip: "Stop and rewind") { $0.stop() }
    static let rewind = Command(["Return"], "Rewind", tip: "Return to start", guide: "Rewind") { $0.seek(0) }
    static let metronome = Command(["K"], "Metronome") { $0.click.toggle() }
    static let loop = Command(["L"], "Loop") { $0.loop.toggle() }
    static let tapTempo = Command(["⇧⌘T"], "Tap Tempo") { $0.tap() }
    static let voice = Command(["V"], "Voice Command", tip: "Voice command", guide: "Command") { $0.voice.listen() }
    static let handsFree = Command(["⇧V"], "Hands-Free Commands", guide: "Hands-free") {
        $0.voice.listen(.command, handsFree: true)
    }
    static let record = Command(["R"], "Record", tip: "Record a part", guide: "Record") {
        if !$0.stopRecording() { $0.layout.panel = .record }
    }
    static let recordPanel = Command(record.shortcuts, "Record…") { $0.layout.panel = .record }

    // MARK: View
    static let tracks = Command(["T", "⌘0"], "Toggle Tracks", tip: "Tracks") { $0.layout.tracksHidden.toggle() }
    static let inspector = Command(["I"], "Track Controls", tip: "Inspector") {
        if $0.layout.inspection != nil { $0.layout.inspection = nil } else { $0.inspect($0.selected) }
    }
    /// From the master controls it moves to the track, where `inspector` closes.
    static let trackControls = Command(inspector.shortcuts, "Track controls") {
        if $0.layout.inspection == .track { $0.layout.inspection = nil } else { $0.inspect($0.selected) }
    }
    static let arrangement = Command(["1"], "Arrangement") { $0.layout.reveal(.arrangement) }
    static let pianoRoll = Command(["2"], "Piano Roll", guide: "Piano roll") {
        if let id = $0.selected { $0.openEditor(id) }
    }
    static let mixer = Command(["3"], "Mixer") { $0.layout.reveal(.mixer) }
    static let editor = Command(["E"], "Toggle Editor", tip: "Editor") { $0.layout.toggleEditor() }
    static let expandEditor = Command(["⇧E"], "Expand Editor", tip: "Expand editor") {
        $0.layout.editorVisible = true
        $0.layout.stageHidden.toggle()
    }
    static let escape = Command(["Esc"], "Cancel, clear selection or close panels") { $0.escape() }
    static let closePanels = Command(escape.shortcuts, "Close All Panels") { $0.layout.collapse() }
    static let immersive = Command(["F"], "Immersive Stage", tip: "Immersive view", guide: "Immersive stage") {
        $0.layout.immersive.toggle()
    }
    static let projection = Command(["⇧⌘P"], "Open Projection Window", guide: "Projection window") {
        $0.projection()
    }

    /// The keys the main window handles itself, outside text fields. The menus print those without ⌘ in the title
    /// instead of claiming them.
    static let keys = [
        escape, play, stop, rewind, deleteNotes, loop, metronome, editor, expandEditor, tracks, inspector,
        immersive,
        record, voice, handsFree, mute, solo, snap, draw, quantize, arrangement, pianoRoll, mixer,
        selectAll, copy, paste, cut, duplicateNotes,
    ]
    /// ⌘ and ⌃ must match exactly. Without them, Shift chooses a command of its own where there is one and is
    /// ignored elsewhere, and Option is always ignored.
    static func pressed(_ event: NSEvent) -> Command? {
        let found = keys.filter { $0.shortcut.hasKey(of: event) }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard flags.isDisjoint(with: [.command, .control]) else {
            return found.first { $0.shortcut.modifiers == flags }
        }
        return found.first { $0.shortcut.modifiers == flags.intersection(.shift) }
            ?? found.first { $0.shortcut.modifiers.isEmpty }
    }
}

extension Glyph {
    init(
        _ symbol: String, _ command: Command, _ studio: Studio, size: CGFloat = 15, box: CGFloat = 30,
        active: Bool = false, base: Color = .quiet
    ) {
        self.init(symbol, command.hint(), size: size, box: box, active: active, base: base) { command.run(studio) }
    }
}
extension Button where Label == Text {
    init(_ command: Command, _ studio: Studio) { self.init(command.title) { command.run(studio) } }
}

extension Studio {
    /// False when nothing was being recorded.
    func stopRecording() -> Bool {
        if voice.captureMode != nil {
            voice.finish(resuming: true)
        } else if recordMIDI {
            stopMIDIRecording()
        } else {
            return false
        }
        return true
    }
    func escape() {
        if voice.isActive {
            voice.cancel()
        } else if layout.immersive {
            layout.immersive = false
        } else if !selectedNotes.isEmpty {
            selectedNotes = []
        } else {
            layout.collapse()
        }
    }
    func toggleMute(_ id: String) { editTrack(id, "mute") { $0.setMute(!$0.mute) } }
    func toggleSolo(_ id: String, alone: Bool = false) {
        edit("solo") { s in
            for i in s.tracks.indices {
                if s.tracks[i].id == id {
                    s.tracks[i].setSolo(!s.tracks[i].solo)
                } else if alone {
                    s.tracks[i].setSolo(false)
                }
            }
        }
    }
}
