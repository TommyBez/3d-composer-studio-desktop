import AppKit
import Music
import SwiftUI

@main
struct Orbita {
    @MainActor static func main() {
        let app = NSApplication.shared
        #if DEBUG || ORBITA_VALIDATION
            let inspect =
                CommandLine.arguments.contains("--inspect-ui") || CommandLine.arguments.contains("--validate")
            app.setActivationPolicy(inspect ? .accessory : .regular)
            let delegate = Application(inspect: inspect)
        #else
            app.setActivationPolicy(.regular)
            let delegate = Application(inspect: false)
        #endif
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
@MainActor
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let studio: Studio
    var mainWindow: NSWindow!
    var host: NSHostingView<Workspace>!
    var monitor: Any?
    var pending: URL?
    var actions = [Int: () -> Void]()
    let inspect: Bool
    init(inspect: Bool) {
        self.inspect = inspect
        studio = Studio(testing: inspect)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        buildMenu()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1500, height: 950)
        let width = min(1580, max(1100, screen.width - 70))
        let height = min(956, max(690, screen.height - 58))
        let frame = NSRect(x: 0, y: 0, width: inspect ? 1440 : width, height: inspect ? 900 : height)
        let win = NSWindow(
            contentRect: frame, styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        mainWindow = win
        studio.window = win
        win.minSize = NSSize(width: 1050, height: 674)
        win.title = "Orbita"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.toolbarStyle = .unified
        let chrome = NSToolbar(identifier: "OrbitaTransport")
        chrome.displayMode = .iconOnly
        win.toolbar = chrome
        win.isReleasedWhenClosed = false
        win.backgroundColor = NSColor(srgbRed: 0.077, green: 0.08, blue: 0.096, alpha: 1)
        win.isMovableByWindowBackground = false
        win.collectionBehavior = [.managed, .fullScreenPrimary]
        win.delegate = self
        let view = NSHostingView(rootView: Workspace(studio: studio))
        view.sizingOptions = []
        host = view
        win.contentView = view
        win.center()
        if !inspect { win.setFrameAutosaveName("Orbita Studio") }
        studio.boot()
        #if DEBUG || ORBITA_VALIDATION
            if inspect && CommandLine.arguments.contains("--validate") {
                validateEarlyPlay()
            }
        #endif
        if let file = pending {
            studio.openProject(file)
            pending = nil
        }
        #if DEBUG || ORBITA_VALIDATION
            if inspect { win.orderBack(nil) }
        #endif
        if !inspect {
            win.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        win.makeFirstResponder(view)
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if self?.key(event) == true { return nil }
            return event
        }
        #if DEBUG || ORBITA_VALIDATION
            if inspect {
                Task { @MainActor in
                    do {
                        try await self.inspectWorkspace()
                        // Dismiss any final SwiftUI sheet before requesting termination.
                        // AppKit otherwise ignores the quit while a sheet is modal.
                        self.studio.panel = nil
                        for _ in 0..<80 where self.mainWindow.attachedSheet != nil {
                            try await Task.sleep(for: .milliseconds(25))
                        }
                        guard self.mainWindow.attachedSheet == nil else {
                            throw StudioError.message("Validation sheet did not close.")
                        }
                        fflush(nil)
                    } catch {
                        print("Validation failed", error)
                        fflush(nil)
                        exit(1)
                    }
                    NSApp.terminate(nil)
                }
            }
        #endif
    }
    func application(_ sender: NSApplication, open urls: [URL]) {
        guard let url = urls.first else { return }
        if mainWindow == nil { pending = url } else { studio.openProject(url) }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    private var closing = false
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        closing || studio.canClose() ? .terminateNow : .terminateCancel
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender !== mainWindow || studio.canClose()
    }
    func applicationWillTerminate(_ notification: Notification) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        studio.shutdown()
    }
    func windowWillClose(_ notification: Notification) {
        guard notification.object as? NSWindow === mainWindow else { return }
        closing = true
        studio.projectScreen?.close()
    }
    func key(_ event: NSEvent) -> Bool {
        guard let win = event.window, win === mainWindow || win === studio.projectScreen,
            !(win.firstResponder is NSTextView), studio.panel == nil
        else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let shift = flags.contains(.shift)
        let chars = event.charactersIgnoringModifiers?.lowercased()
        if flags == .command && studio.editorVisible && studio.tab == .piano {
            switch chars {
            case "a": studio.selectAllNotes()
            case "c": studio.copyNotes()
            case "v": studio.pasteNotes()
            case "x":
                studio.copyNotes()
                studio.deleteNotes()
            case "d": studio.pasteNotes(duplicate: true)
            default: return false
            }
            return true
        }
        if flags.contains(.command) || flags.contains(.control) { return false }
        if event.isARepeat && !(123...126).contains(event.keyCode) { return true }
        switch event.keyCode {
        case 53:
            if studio.captureMode != nil || studio.composing || studio.processingSpeech {
                studio.cancelCommand()
            } else if studio.immersive {
                studio.immersive = false
            } else if !studio.selectedNotes.isEmpty {
                studio.selectedNotes = []
            } else {
                studio.collapse()
            }
        case 49: if shift { studio.stop() } else { studio.toggle() }
        case 36: studio.seek(0)
        case 51, 117: if studio.editorVisible && studio.tab == .piano { studio.deleteNotes() } else { return false }
        case 123...126:
            if studio.editorVisible && studio.tab == .piano && !studio.selectedNotes.isEmpty {
                let x = event.keyCode == 123 ? -1 : event.keyCode == 124 ? 1 : 0
                let y = event.keyCode == 125 ? -1 : event.keyCode == 126 ? 1 : 0
                studio.nudge(x, y * (shift ? 12 : 1), resize: flags.contains(.option))
            } else if event.keyCode == 123 || event.keyCode == 124 {
                studio.seek(studio.monitor.position + studio.song.meter.bar * (event.keyCode == 123 ? -1 : 1))
            } else if let i = studio.index {
                studio.select(
                    studio.song
                        .tracks[(i + (event.keyCode == 125 ? 1 : -1)).clamped(0, studio.song.tracks.count - 1)].id)
            }
        default:
            switch chars {
            case "l": studio.loop.toggle()
            case "k": studio.click.toggle()
            case "e":
                if shift {
                    studio.editorVisible = true
                    studio.stageHidden.toggle()
                } else {
                    studio.toggleEditor()
                }
            case "t": studio.tracksHidden.toggle()
            case "i": if studio.inspector { studio.inspector = false } else { studio.inspect(studio.selected) }
            case "f": studio.immersive.toggle()
            case "r":
                if studio.captureMode != nil {
                    studio.microphone?.stop()
                } else if studio.recordMIDI {
                    studio.keyboard?.releaseAll()
                    studio.recordMIDI = false
                } else {
                    studio.panel = .capture
                }
            case "v": studio.listen(.command, handsFree: shift)
            case "m":
                if let id = studio.selected {
                    studio.editTrack(id, "mute") {
                        $0.mute.toggle()
                        if $0.mute { $0.solo = false }
                    }
                }
            case "s":
                if let id = studio.selected {
                    studio.editTrack(id, "solo") {
                        $0.solo.toggle()
                        if $0.solo { $0.mute = false }
                    }
                }
            case "g": studio.snap.toggle()
            case "p":
                studio.pen.toggle()
                if let id = studio.selected { studio.openEditor(id) }
            case "q":
                if studio.editorVisible && studio.tab == .piano { studio.quantizeNotes() } else { return false }
            case "1": studio.reveal(.arrangement)
            case "2": if let id = studio.selected { studio.openEditor(id) }
            case "3": studio.reveal(.mixer)
            default: return false
            }
        }
        return true
    }
    @objc func dispatchMenu(_ item: NSMenuItem) { actions[item.tag]?() }
    func buildMenu() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            bar.addItem(item)
            return menu
        }
        func add(
            _ menu: NSMenu, _ title: String, _ key: String = "", _ mods: NSEvent.ModifierFlags = .command,
            _ callback: @escaping @MainActor () -> Void
        ) {
            let item = NSMenuItem(title: title, action: #selector(dispatchMenu(_:)), keyEquivalent: key)
            item.keyEquivalentModifierMask = mods
            item.target = self
            item.tag = actions.count + 1
            actions[item.tag] = callback
            menu.addItem(item)
        }
        let app = menu("Orbita")
        let s = studio
        app.addItem(
            withTitle: "About Orbita", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "")
        add(app, "Settings…", ",") { s.panel = .options }
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Orbita", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Orbita", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        add(file, "New Project", "n") { s.choose(Session()) }
        add(file, "Open…", "o") { s.openProject() }
        add(file, "Examples & Starting Points…", "o", [.command, .shift]) { s.panel = .library }
        add(file, "Import Audio…", "i") { s.importAudio() }
        let audio = NSMenuItem(title: "Extract MIDI from Audio", action: nil, keyEquivalent: "")
        let extract = NSMenu(title: audio.title)
        audio.submenu = extract
        file.addItem(audio)
        add(extract, "Melody…") { s.importAudio(mode: .melody) }
        add(extract, "Bass Line…") { s.importAudio(mode: .bass) }
        add(extract, "Chord Rhythm…") { s.importAudio(mode: .rhythm) }
        add(file, "Save", "s") { s.save() }
        add(file, "Save As…", "s", [.command, .shift]) { s.save(as: true) }
        file.addItem(.separator())
        add(file, "Export…", "e") { s.panel = .save }
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("Edit")
        add(edit, "Undo", "z") {
            if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
                text.undoManager?.undo()
            } else {
                s.undo()
            }
        }
        add(edit, "Redo", "z", [.command, .shift]) {
            if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
                text.undoManager?.redo()
            } else {
                s.redo()
            }
        }
        edit.addItem(.separator())
        for (name, key, selector) in [
            ("Cut", "x", "cut:"), ("Copy", "c", "copy:"), ("Paste", "v", "paste:"),
            ("Select All", "a", "selectAll:"),
        ] {
            edit.addItem(withTitle: name, action: Selector(selector), keyEquivalent: key)
        }
        add(edit, "Add Track…", "t") { s.panel = .instruments(nil) }
        add(edit, "Harmony & Loop…", "j") { s.panel = .harmony(s.bar) }
        add(edit, "Duplicate Track", "d", [.command, .shift]) { if let t = s.selected { s.duplicate(t) } }
        edit.addItem(.separator())
        add(edit, "Focus Composer", "k") { s.focusComposer() }
        let play = menu("Transport")
        add(play, "Play / Pause   ␣") { s.toggle() }
        add(play, "Stop and Rewind   ⇧␣") { s.stop() }
        add(play, "Metronome   K") { s.click.toggle() }
        add(play, "Loop   L") { s.loop.toggle() }
        add(play, "Tap Tempo", "t", [.command, .shift]) { s.tap() }
        add(play, "Voice Command   V") { s.listen() }
        add(play, "Hands-Free Commands   ⇧V") { s.listen(.command, handsFree: true) }
        add(play, "Record…   R") { s.panel = .capture }
        let view = menu("View")
        add(view, "Toggle Tracks", "0") { s.tracksHidden.toggle() }
        add(view, "Track Controls   I") { if s.inspector { s.inspector = false } else { s.inspect(s.selected) } }
        add(view, "Arrangement   1") { s.reveal(.arrangement) }
        add(view, "Piano Roll   2") { if let id = s.selected { s.openEditor(id) } }
        add(view, "Mixer   3") { s.reveal(.mixer) }
        add(view, "Toggle Editor   E") { s.toggleEditor() }
        add(view, "Expand Editor   ⇧E") {
            s.editorVisible = true
            s.stageHidden.toggle()
        }
        add(view, "Close All Panels   Esc") { s.collapse() }
        add(view, "Immersive Stage   F") { s.immersive.toggle() }
        add(view, "Open Projection Window", "p", [.command, .shift]) { s.projection() }
        view.addItem(
            withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"
        )
        .keyEquivalentModifierMask = [.command, .control]
        let window = menu("Window")
        window.addItem(
            withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let help = menu("Help")
        add(help, "Orbita Guide", "/") { s.panel = .guide }
        NSApp.helpMenu = help
        NSApp.windowsMenu = window
        NSApp.mainMenu = bar
    }
}
