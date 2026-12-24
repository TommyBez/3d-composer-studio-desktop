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
    let inspect: Bool
    static let inspectionSize = NSSize(width: 1440, height: 900)
    init(inspect: Bool) {
        self.inspect = inspect
        studio = Studio(inspect ? AppEnvironment() : .live)
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
        buildMenu()
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1500, height: 950)
        let width = min(1580, max(1100, screen.width - 70))
        let height = min(956, max(690, screen.height - 58))
        let size = inspect ? Self.inspectionSize : NSSize(width: width, height: height)
        let win = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .resizable, .closable, .miniaturizable, .fullSizeContentView],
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
                        self.studio.layout.panel = nil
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
            !(win.firstResponder is NSTextView), studio.layout.panel == nil
        else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if flags.isDisjoint(with: [.command, .control]) {
            if (123...126).contains(event.keyCode) {
                move(event.keyCode, flags)
                return true
            }
            if event.isARepeat { return true }
        }
        guard let command = Command.pressed(event), !command.needsNotes || studio.layout.isEditingNotes else {
            return false
        }
        command.run(studio)
        return true
    }
    private func move(_ arrow: UInt16, _ flags: NSEvent.ModifierFlags) {
        let x = arrow == 123 ? -1 : arrow == 124 ? 1 : 0
        let y = arrow == 125 ? -1 : arrow == 126 ? 1 : 0
        if studio.layout.isEditingNotes && !studio.selectedNotes.isEmpty {
            studio.nudge(x, y * (flags.contains(.shift) ? 12 : 1), resize: flags.contains(.option))
        } else if x != 0 {
            studio.seek(studio.monitor.position + studio.song.meter.bar * Double(x))
        } else if let i = studio.index {
            studio.select(studio.song.tracks[(i - y).clamped(0, studio.song.tracks.count - 1)].id)
        }
    }
    @objc func dispatchMenu(_ item: NSMenuItem) { (item.representedObject as? Command)?.run(studio) }
    func buildMenu() {
        let bar = NSMenu()
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let menu = NSMenu(title: title)
            item.submenu = menu
            bar.addItem(item)
            return menu
        }
        func add(_ menu: NSMenu, _ commands: Command...) {
            for command in commands {
                let claimed = command.shortcuts.first { $0.modifiers.contains(.command) }
                let printed = claimed == nil ? command.shortcuts.first.map { "   " + $0.inMenu } : nil
                assert(
                    printed == nil || Command.keys.contains { $0.shortcut.inMenu == command.shortcut.inMenu },
                    "The key handler does not know the key printed for \(command.title)")
                let item = NSMenuItem(
                    title: command.title + (printed ?? ""), action: #selector(dispatchMenu(_:)),
                    keyEquivalent: claimed?.key.lowercased() ?? "")
                item.keyEquivalentModifierMask = claimed?.modifiers ?? .command
                item.target = self
                item.representedObject = command
                menu.addItem(item)
            }
        }
        let app = menu("Orbita")
        app.addItem(
            withTitle: "About Orbita", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)),
            keyEquivalent: "")
        add(app, .settings)
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Orbita", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Orbita", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = menu("File")
        add(file, .newProject, .open, .library, .importAudio)
        let audio = NSMenuItem(title: "Extract MIDI from Audio", action: nil, keyEquivalent: "")
        let extract = NSMenu(title: audio.title)
        audio.submenu = extract
        file.addItem(audio)
        for (mode, part) in CaptureMode.extractions {
            add(extract, Command([], part.capitalized + "…") { $0.importAudio(mode: mode) })
        }
        add(file, .save, .saveAs)
        file.addItem(.separator())
        add(file, .export)
        file.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = menu("Edit")
        add(edit, .undo, .redo)
        edit.addItem(.separator())
        for (command, selector) in [
            (Command.cut, "cut:"), (.copy, "copy:"), (.paste, "paste:"), (.selectAll, "selectAll:"),
        ] {
            edit.addItem(
                withTitle: command.title, action: Selector(selector),
                keyEquivalent: command.shortcut.key.lowercased())
        }
        add(edit, .addTrack, .harmony, .duplicateTrack)
        edit.addItem(.separator())
        add(edit, .composer)
        add(menu("Transport"), .play, .stop, .metronome, .loop, .tapTempo, .voice, .handsFree, .recordPanel)
        let view = menu("View")
        add(
            view, .tracks, .inspector, .arrangement, .pianoRoll, .mixer, .editor, .expandEditor, .closePanels,
            .immersive, .projection)
        view.addItem(
            withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f"
        )
        .keyEquivalentModifierMask = [.command, .control]
        let window = menu("Window")
        window.addItem(
            withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        let help = menu("Help")
        add(help, .guidebook)
        NSApp.helpMenu = help
        NSApp.windowsMenu = window
        NSApp.mainMenu = bar
    }
}
