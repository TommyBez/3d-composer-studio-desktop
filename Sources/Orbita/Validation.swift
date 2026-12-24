#if DEBUG || ORBITA_VALIDATION
    import AppKit
    import Music
    @preconcurrency import ScreenCaptureKit

    /// App-owned windows only. This mode never opens the mic, connects a MIDI
    /// source, reads a previous session or touches a document outside the test folder.
    extension Application {
        // Called synchronously before the first yield to the main run loop.
        func validateEarlyPlay() {
            precondition(!studio.engineReady && !studio.transportActive)
            studio.toggle()
            precondition(studio.transportActive)
            studio.toggle()
            precondition(!studio.transportActive)
            studio.play()
            studio.load(Sessions.opening, restored: true)
            precondition(!studio.transportActive)
            studio.seek(4)
            studio.toggle()
            precondition(studio.transportActive && !studio.playing)
        }

        func inspectWorkspace() async throws {
            let options = CommandLine.arguments
            let folder = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent(".build/ui-captures")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for _ in 0..<120 {
                if studio.engineReady { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard studio.engineReady, let device = studio.device else {
                throw StudioError.message("Audio did not start in the validation session.")
            }
            if options.contains("--validate") {
                for _ in 0..<50 where device.frame == 0 { try await Task.sleep(for: .milliseconds(10)) }
                guard studio.playing && device.playing && device.frame >= Int(4 * studio.song.framesPerBeat) else {
                    throw StudioError.message("Play from an early seek was lost during startup.")
                }
                studio.stop()
                print("Passed Play during startup, cancel, project switch and seek")
            }
            print("Engine", AudioDevice.engineDigest)
            print(
                "Orbita", studio.song.title, "bank", studio.bank?.sampleCount ?? 0, "frame",
                NSStringFromRect(mainWindow.frame))
            func find(_ v: NSView) -> SkyView? {
                if let sky = v as? SkyView { return sky }
                for child in v.subviews { if let sky = find(child) { return sky } }
                return nil
            }
            func shot(_ name: String) async throws {
                try await Task.sleep(for: .milliseconds(360))
                let frame = mainWindow!
                frame.contentView?.layoutSubtreeIfNeeded()
                let windows = try await SCShareableContent.currentProcess.windows
                guard let target = windows.first(where: { Int($0.windowID) == frame.windowNumber }) else {
                    throw StudioError.message("Validation window is not on screen.")
                }
                let filter = SCContentFilter(desktopIndependentWindow: target)
                let config = SCStreamConfiguration()
                config.width = Int(frame.frame.width)
                config.height = Int(frame.frame.height)
                config.showsCursor = false
                config.ignoreShadowsSingleWindow = true
                config.ignoreGlobalClipSingleWindow = true
                let capture = try await SCScreenshotManager.captureImage(
                    contentFilter: filter, configuration: config)
                let rep = NSBitmapImageRep(cgImage: capture)
                guard let png = rep.representation(using: .png, properties: [:]) else {
                    throw StudioError.message("Failed to capture \(name).")
                }
                try png.write(to: folder.appendingPathComponent(name + ".png"))
                print("Captured", name, config.width, config.height, "live frames", find(host)?.frameCount ?? 0)
            }
            guard studio.tracksHidden && !studio.editorVisible && !studio.inspector && studio.panel == nil else {
                throw StudioError.message("Every panel must start closed.")
            }
            if options.contains("--profile") {
                guard let stage = find(host) else { throw StudioError.message("The live stage was not created.") }
                try await testFrames(stage) { try await shot("Mixer64") }
                return
            }
            try await shot("Stage")
            if options.contains("--input-check") {
                try await testInputs { name in try await shot(name) }
                return
            }
            if options.contains("--audio-check") {
                try await testRecording { name in try await shot(name) }
                return
            }
            #if DEBUG
                if options.contains("--speech-check") {
                    try await testSpeech()
                    try await shot("Speech")
                    return
                }
            #endif
            if options.contains("--validate") {
                try await testControls(shot: { try await shot("Notes") })
                try await shot("Controls")
                return
            }
            studio.tracksHidden = false
            studio.reveal(.arrangement)
            try await shot("Studio")
            if options.contains("--fast") { return }
            studio.play()
            try await Task.sleep(for: .milliseconds(620))
            guard device.frame > 0 else { throw StudioError.message("Transport is stationary.") }
            studio.openEditor("keys")
            studio.inspect("keys")
            try await shot("Piano")
            studio.pause()
            studio.tab = .mixer
            try await shot("Mixer")
            studio.inspector = false
            studio.editorHeight = 224
            studio.tab = .arrangement
            studio.seek(0)
            mainWindow.setFrame(
                NSRect(x: mainWindow.frame.minX, y: mainWindow.frame.minY, width: 1100, height: 700), display: true)
            try await shot("Compact")
            studio.inspect("kit")
            try await shot("CompactMix")
            studio.inspector = false
            studio.panel = .instruments(nil)
            try await Task.sleep(for: .milliseconds(440))
            try await shot("Instruments")
            studio.panel = nil
            try await Task.sleep(for: .milliseconds(395))
            studio.panel = .options
            try await Task.sleep(for: .milliseconds(435))
            try await shot("Settings")
            studio.panel = nil
            try await Task.sleep(for: .milliseconds(410))
            studio.panel = .guide
            try await Task.sleep(for: .milliseconds(425))
            try await shot("Guide")
            studio.panel = nil
            try await Task.sleep(for: .milliseconds(400))
            studio.load(Session())
            guard studio.tracksHidden && !studio.editorVisible && !studio.inspector && studio.panel == nil else {
                throw StudioError.message("Project switch left a panel open.")
            }
            try await shot("Empty")
            studio.load(Sessions.opening, restored: true)
            guard studio.tracksHidden && !studio.editorVisible && !studio.inspector && studio.panel == nil else {
                throw StudioError.message("Recovered project left a panel open.")
            }
            studio.lens.mode = 3
            try await shot("Halo")
            print("Validated")
        }
    }

    extension Application {
        func click(_ x: CGFloat, _ y: CGFloat, count: Int = 1, drag: CGPoint? = nil, window: NSWindow? = nil)
            async throws
        {
            guard let win = window ?? mainWindow, inspect else { return }
            let height = win.frame.height
            func add(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, _ i: Int) {
                let time = ProcessInfo.processInfo.systemUptime
                if let event = NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: height - y), modifierFlags: [], timestamp: time,
                    windowNumber: win.windowNumber,
                    context: nil, eventNumber: i, clickCount: count, pressure: 1)
                {
                    NSApp.postEvent(event, atStart: false)
                }
            }
            let number = Int.random(in: 100...5000)
            add(.leftMouseDown, x, y, number)
            if let drag {
                for i in 1...8 {
                    let t = CGFloat(i) * 0.125
                    add(.leftMouseDragged, x * (1 - t) + drag.x * t, y * (1 - t) + drag.y * t, number + i)
                    try await Task.sleep(for: .milliseconds(9))
                }
            }
            add(.leftMouseUp, drag?.x ?? x, drag?.y ?? y, number + 10)
            try await Task.sleep(for: .milliseconds(y > 680 ? (drag == nil ? 160 : 620) : 180))
        }
        func testControls(shot: () async throws -> Void) async throws {
            guard let win = mainWindow, inspect else { return }
            win.makeKey()
            func verify(_ condition: Bool, _ label: String) throws {
                if !condition { throw StudioError.message("Control failed: \(label)") }
                print("Passed", label)
            }
            try await click(236, 459)
            try verify(
                studio.selected == "kit" && studio.tracksHidden && !studio.editorVisible && !studio.inspector,
                "Select a drum on the stage without opening a panel")
            try await click(236, 459, count: 2)
            try verify(
                studio.editorVisible && studio.tab == .piano && studio.selected == "kit",
                "Open a part by double-clicking its geometry")
            studio.collapse()
            studio.tab = .arrangement
            studio.editorHeight = 254
            studio.select("keys")
            try await Task.sleep(for: .milliseconds(220))
            try await click(301, 32)
            try verify(!studio.tracksHidden && !studio.editorVisible && !studio.inspector, "Open tracks alone")
            try await click(332, 32)
            try verify(studio.editorVisible && !studio.inspector, "Open arrangement")
            try await click(362, 32)
            try verify(studio.inspector, "Open inspector")
            try await click(362, 32)
            try verify(!studio.inspector, "Close inspector")
            try await click(636, 33)
            try verify(studio.playing && (studio.device?.frame ?? 0) > 0, "Play")
            try await click(681, 33)
            try verify(!studio.playing && (studio.device?.frame ?? 1) == 0, "Stop + rewind")
            try await click(757, 33)
            try verify(!studio.loop, "Loop off")
            try await click(220, 149)
            try verify(studio.song.tracks[0].mute, "Mute electric piano")
            try await click(110, 228)
            try verify(studio.selected == "bass", "Select bass")
            try await click(112, 302)
            try verify(studio.selected == "kit", "Select drums")
            try await click(165, 252)
            let bass = studio.song.tracks[1].level
            try verify(abs(bass - 0.69) < 0.02, "Set bass level")
            try await click(140, 249, drag: CGPoint(x: 195, y: 249))
            try verify(studio.song.tracks[1].level > 0.85, "Drag bass fader")
            try await click(221, 227)
            try verify(studio.song.tracks[1].mute, "Mute bass")
            try await click(116, 411)
            try verify(studio.selected == "guitar" && studio.song.tracks[3].level < 0.4, "Set guitar level")
            try await click(540, 668)
            try verify(studio.tab == .mixer, "Mixer")
            try await click(455, 665)
            try verify(studio.tab == .piano, "Piano roll")
            try await shot()
            let initial = studio.track!.notes
            try await click(405, 682)
            try await click(405, 682, count: 2)
            try verify(
                studio.track!.notes.count == initial.count + 1 && studio.selectedNotes.count == 1, "Insert a note")
            let id = studio.selectedNotes.first!
            let original = studio.track!.notes.first { $0.id == id }!
            try await click(405, 682, drag: CGPoint(x: 439, y: 714))
            let moved = studio.track!.notes.first { $0.id == id }!
            try verify(moved.at > original.at && moved.pitch == original.pitch - 2, "Move a note in time and pitch")
            studio.undo()
            try verify(studio.track!.notes.first { $0.id == id } == original, "Undo drag as one edit")
            studio.redo()
            try verify(studio.track!.notes.first { $0.id == id } == moved, "Redo drag")
            try await click(737, 521)
            try verify(win.firstResponder is NSTextView, "Focus composer")
            let command = "Porta il tempo a 122 BPM."
            if let field = win.firstResponder as? NSTextView {
                field.insertText(command, replacementRange: NSRange(location: 0, length: 0))
            }
            try await Task.sleep(for: .milliseconds(175))
            try verify(studio.prompt == command, "Enter Italian in the composer")
            win.makeFirstResponder(host)
            studio.selectedNotes = []
            if let esc = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: win.windowNumber, context: nil, characters: "\u{1B}",
                charactersIgnoringModifiers: "\u{1B}", isARepeat: false, keyCode: 53)
            {
                NSApp.postEvent(esc, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(250))
            try verify(studio.tracksHidden && !studio.editorVisible && !studio.inspector, "Escape closes panels")
        }
    }

    #if DEBUG
        extension Application {
            /// Synthetic requests are supplied by Benchmarks/rehearsal.py, never
            /// system audio. Only --speech-check explicitly performs paid requests.
            private func testSpeech() async throws {
                studio.load(Session())
                let live = Microphone(studio, mode: .command)
                var audio = [Float]()
                for index in [0, 1, 2] {
                    let url = URL(fileURLWithPath: ".build/rehearsal/\(index).aiff")
                    audio.append(contentsOf: try AudioInput.read(url))
                    audio += Array(repeating: 0, count: 36_000)
                }
                let watch = Task { @MainActor [weak studio] in
                    var maxQueued = 0
                    while !Task.isCancelled {
                        maxQueued = max(maxQueued, studio?.voiceQueue.count ?? 0)
                        try? await Task.sleep(for: .milliseconds(45))
                    }
                    return maxQueued
                }
                try await live.simulate(audio)
                for _ in 0..<650 {
                    if studio.completedTestCommands >= 3 || studio.notice?.error == true { break }
                    try await Task.sleep(for: .milliseconds(100))
                }
                watch.cancel()
                let maxQueued = await watch.value
                print("Completed", studio.completedTestCommands, "spoken edits")
                print("Peak queue", maxQueued, "playing", studio.playing, "frame", studio.device?.frame ?? 0)
                if let message = studio.notice, message.error { throw StudioError.message(message.title) }
                guard studio.completedTestCommands == 3, studio.song.bpm == 122, studio.playing,
                    studio.song.tracks.count == 2, studio.song.tracks[0].rotary > 0,
                    studio.song.tracks[0].phaser > 0,
                    studio.song.tracks[1].instrument.family == "Basses", studio.voiceQueue.isEmpty
                else {
                    throw StudioError.message("Unexpected result from simultaneous capture and composition.")
                }
                studio.cancelCommand()
                guard
                    studio.captureMode == nil && studio.microphone == nil && !studio.continuous && !studio.composing
                else {
                    throw StudioError.message("Cancel should end all speech activity.")
                }
            }
        }
    #endif

    extension Application {
        func testFrames(_ stage: SkyView, captureLastStrip: () async throws -> Void) async throws {
            let visible = CommandLine.arguments.contains("--present")
            let modes = ["Stage", "Console", "Mixer", "Mixer64"]
            if visible {
                // A background window may have zero presentation timestamps.
                // Keep the user's application active and let clicks pass through.
                mainWindow.ignoresMouseEvents = true
                mainWindow.orderFrontRegardless()
            }
            studio.play()
            for mode in modes {
                if mode == "Mixer64" {
                    var score = Sessions.opening
                    let originals = score.tracks
                    for i in originals.count..<64 {
                        var track = originals[i % originals.count]
                        track.id = "part\(i)"
                        track.level *= 0.41
                        score.tracks.append(track)
                    }
                    studio.load(try score.validated())
                    studio.play()
                }
                if mode != "Stage" {
                    studio.tracksHidden = false
                    studio.reveal(mode == "Console" ? .arrangement : .mixer)
                }
                if mode.hasPrefix("Mixer") { studio.inspect(studio.selected) }
                if mode == "Mixer64" {
                    studio.select("part63")
                }
                try await Task.sleep(for: .milliseconds(850))
                if mode == "Mixer64" {
                    try await captureLastStrip()
                }
                let probe = FrameProbe()
                let count = stage.frameCount
                let firstAudioFrame = studio.device?.frame
                let time = CACurrentMediaTime()
                stage.probe = probe
                try await Task.sleep(for: .seconds(5))
                stage.probe = nil
                let drawn = stage.frameCount - count
                let elapsed = CACurrentMediaTime() - time
                try await Task.sleep(for: .milliseconds(120))
                let shows = probe.timestamps.filter { $0 > 0 }
                let gpu = probe.completions.filter { $0 > 0 }
                print(
                    "Timing", mode, "requested fps", stage.targetHz, "occlusion",
                    mainWindow.occlusionState.rawValue,
                    "draws", drawn, "gpu", gpu.count, "presentation callbacks", probe.timestamps.count,
                    "positive timestamps", shows.count)
                guard studio.playing, studio.device?.frame != firstAudioFrame else {
                    throw StudioError.message("The audio transport stalled during the frame test.")
                }
                guard gpu.count >= 10 else {
                    throw StudioError.message("The live renderer did not complete enough frames.")
                }
                let displayed = shows.count >= 10
                if visible && !displayed {
                    throw StudioError.message("The system did not present the verification window.")
                }
                let cpu = probe.cpuCosts.sorted()
                let calls = probe.starts
                if cpu.count > 1 {
                    let intervals = zip(calls, calls.dropFirst()).map { ($1 - $0) * 1000 }.sorted()
                    print(
                        mode, "main draw ms p95", cpu[95 * cpu.count / 100], "max", cpu.last!,
                        "callback interval ms p95", intervals[95 * intervals.count / 100], "max", intervals.last!)
                }
                let samples = displayed ? shows : gpu
                let deltas = zip(samples, samples.dropFirst()).map { ($1 - $0) * 1000 }.sorted()
                let target = stage.targetHz
                let missed = deltas.filter { $0 > 1500.0 / Double(target) }.count
                let rate = Double(deltas.count) / (samples.last! - samples.first!)
                print(
                    mode, stage.drawableSize, "target", target, "submitted", drawn, "in", elapsed,
                    displayed ? "presented" : "gpu completions", samples.count,
                    "fps", rate, "median_ms", deltas[deltas.count / 2], "p95_ms", deltas[95 * deltas.count / 100],
                    "worst_ms", deltas.last!, "gaps_above_1.5_periods", missed)
            }
            studio.stop()
        }

        func testRecording(shot: (String) async throws -> Void) async throws {
            let path = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                .appendingPathComponent(".build/evidence/Vowels.wav")
            let pitches = [57, 60, 60, 62, 59, 57, 55, 59]
            let positions: [Double] = [0, 1.5, 2, 2.75, 4, 5, 5.75, 7]
            studio.load(Session())
            studio.importAudio(path)
            await studio.importJob?.value
            guard let vocal = studio.track, let take = vocal.take, !take.samples.isEmpty else {
                throw StudioError.message("Missing imported audio.")
            }
            studio.inspect(vocal.id)
            studio.tracksHidden = false
            studio.reveal(.arrangement)
            studio.editTrack(vocal.id, "vocal effect") { $0.take?.style = .bright }
            studio.edit("tempo change") { $0.bpm = 94 }
            for n in 0..<8 {
                studio.editTrack(vocal.id, "level", group: "trim") { $0.level = 0.63 + Double(n) * 0.02 }
            }
            for _ in 0..<200 where studio.processingTakes { try await Task.sleep(for: .milliseconds(40)) }
            guard !studio.processingTakes else { throw StudioError.message("The vocal effect never finished.") }
            studio.play()
            try await Task.sleep(for: .milliseconds(720))
            guard studio.monitor.position > 0,
                (studio.device?.peak(64) ?? 0) > 0 || (studio.monitor.levels.first ?? 0) > 0
            else {
                throw StudioError.message("Imported audio did not play.")
            }
            try await shot("Vocal")
            studio.stop()
            studio.extract(studio.song.tracks[0], as: .melody)
            await studio.importJob?.value
            guard studio.song.tracks.count == 2, studio.track?.notes.map(\.pitch) == pitches,
                studio.track?.notes.map(\.at) == positions,
                studio.song.tracks[0].take?.source == take.source, studio.tab == .piano
            else {
                throw StudioError.message("Dry source, notes or timing lost during extraction.")
            }
            try await shot("Extract")
            studio.undo()
            guard studio.song.tracks.count == 1, studio.song.tracks.first?.take?.style == .bright else {
                throw StudioError.message("Undo lost the recording.")
            }
            studio.redo()
            let file = try Project(studio.song).data()
            let session = try Project.decode(file)
            studio.load(session, restored: true, modified: true)
            guard studio.dirty, !studio.editorVisible && studio.tracksHidden && !studio.inspector,
                studio.song.tracks.last?.notes.map(\.pitch) == pitches
            else { throw StudioError.message("Session recovery failed.") }
            let first = Track(id: "lead", sound: "flute", color: 3)
            let second = Track(id: "pad", sound: "strings", color: 4)
            studio.load(Session(tracks: [first, second]))
            studio.inputCorrection = 0
            studio.loop = false
            let live = Microphone(studio, mode: .melody)
            let preRoll = Int(studio.song.framesPerBeat * studio.song.meter.bar) + (studio.playback?.latency ?? 0)
            try live.inspectRecording([Float](repeating: 0, count: 960))
            guard live.countingIn, studio.captureMode == .melody else {
                throw StudioError.message("The count-in did not start.")
            }
            let previous = studio.song.bpm
            studio.edit("tempo change") { $0.bpm = 111 }
            guard studio.song.bpm == previous else {
                throw StudioError.message("A recording changed tempo mid-take.")
            }
            studio.select(second.id)
            try live.inspectRecording([Float](repeating: 0, count: preRoll - 960))
            guard !live.countingIn else { throw StudioError.message("Recording did not start on the downbeat.") }
            let dry = take.samples
            for i in stride(from: 0, to: dry.count, by: 4096) {
                try live.inspectRecording(Array(dry[i..<min(dry.count, i + 4096)]))
            }
            studio.pause()
            await studio.speechJob?.value
            guard studio.captureMode == nil, !studio.loop, studio.lastTake?.samples == take.samples,
                studio.song.tracks[0].notes.map(\.pitch) == pitches, studio.song.tracks[1].notes.isEmpty
            else {
                throw StudioError.message("Recording lost the original instrument, pitches or audio during pause.")
            }
            studio.recoverRecording()
            await studio.speechJob?.value
            guard studio.song.tracks.count == 3, studio.lastTake == nil, studio.track?.take?.source == take.source
            else {
                throw StudioError.message("Last take recovery did not restore the source audio.")
            }
            print(
                "Validated frame count-in, tempo protection, selection change, pause and byte-exact last take recovery."
            )
            print(
                "Validated import, clip gain", take.trimDB ?? 0,
                "dB, voice processing, faders, 120 to 94 BPM, original audio, eight notes and attacks, undo, redo, saved project and closed panels after recovery."
            )
        }
    }

    extension Application {
        private var curveWindow: NSWindow? {
            NSApp.windows.first {
                $0 !== mainWindow && $0.isVisible && (410...480).contains($0.frame.width) && $0.frame.height > 210
            }
        }
        func testInputs(shot: (String) async throws -> Void) async throws {
            mainWindow.makeKey()
            let board = Keyboard(studio: studio)
            let part = Track(id: "lead", sound: "violin", color: 3)
            studio.load(Session(tracks: [part]))
            studio.snap = false
            studio.recordMIDI = true
            studio.play()
            try await Task.sleep(for: .milliseconds(170))
            board.perform(62, velocity: 99)
            board.pedal(true)
            try await Task.sleep(for: .milliseconds(140))
            board.perform(62, velocity: 0)
            try await Task.sleep(for: .milliseconds(145))
            guard studio.song.tracks[0].notes.isEmpty else { throw StudioError.message("MIDI sustain failed.") }
            board.perform(62, velocity: 67)
            try await Task.sleep(for: .milliseconds(260))
            board.perform(62, velocity: 0)
            board.pedal(false)
            studio.pause()
            let notes = studio.song.tracks[0].notes
            guard notes.map(\.pitch) == [62, 62], notes.map(\.velocity) == [99, 67],
                notes[0].length > 0.38, notes[1].length > 0.32
            else { throw StudioError.message("MIDI recording interrupted.") }
            print(
                "Simulated MIDI", notes.map(\.pitch), notes.map(\.velocity), notes.map(\.length),
                "beats, sustain and retrigger")
            studio.undo()
            guard studio.song.tracks[0].notes.isEmpty else {
                throw StudioError.message("The recorded chord was not grouped for Undo.")
            }
            studio.redo()
            studio.selectedNotes = [notes[0].id]
            studio.openEditor(part.id)
            try await shot("Input")
            try await click(1177, 884)
            try await shot("Curve")
            guard let panel = curveWindow else { throw StudioError.message("The expression graph did not open.") }
            print(
                "Panel offset", panel.frame.minX - mainWindow.frame.minX, mainWindow.frame.maxY - panel.frame.maxY,
                panel.frame.size)
            try await click(65, panel.frame.height - 59, window: panel)
            guard let curve = studio.track?.notes.first?.expression, curve.contains(where: { $0.cents > 10 }) else {
                throw StudioError.message("Vibrato preset did not reach the note.")
            }
            try await click(122, 161, drag: CGPoint(x: 377, y: 214), window: panel)
            try await shot("CurveDrawn")
            guard let drawn = studio.track?.notes.first?.expression, drawn != curve,
                studio.track?.notes.last?.expression == nil
            else { throw StudioError.message("Gesture drawing failed.") }
            studio.undo()
            guard studio.track?.notes.first?.expression == curve else {
                throw StudioError.message("Undo did not restore the preset.")
            }
            print(
                "Validated note inspection, vibrato, freehand curve, unaffected neighbor and single-gesture undo.")
            board.disconnect()
        }
    }
#endif
