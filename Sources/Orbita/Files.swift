import AppKit
import Music
import StageKit
import UniformTypeIdentifiers

extension UTType {
    static let orbita = UTType(exportedAs: "studio.orbita.project", conformingTo: .data)
}
enum Deliverable: String, CaseIterable {
    case wave = "WAV mix"
    case stems = "WAV stems"
    case midi = "MIDI"
    case performed = "MIDI with feel"
    case movie = "Video"
    var ext: String {
        switch self {
        case .wave, .stems: "wav"
        case .midi, .performed: "mid"
        case .movie: "mp4"
        }
    }
    var symbol: String {
        switch self {
        case .wave: "waveform"
        case .stems: "square.stack.3d.up"
        case .midi, .performed: "pianokeys"
        case .movie: "film"
        }
    }
}
enum FileSupport {
    static var recovery: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Orbita Studio/Last Session.orbita")
    }
    static let store = RecoveryStore(recovery)
}
extension Studio {
    func reopen() {
        let url = FileSupport.recovery
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let restored = try Project.open(url).project
                load(restored.session, restored: true, modified: restored.recoveryModified ?? true)
            } catch {
                let copy = url.deletingLastPathComponent()
                    .appendingPathComponent("Unopened \(UUID().uuidString).orbita")
                do {
                    try FileManager.default.copyItem(at: url, to: copy)
                    show("The last session could not be opened. A recovery copy was kept.", error: true)
                } catch {
                    recoveryBlocked = true
                    show("Cannot back up the previous recovery file. Use Save As to keep new edits.", error: true)
                }
            }
        }
    }
    func queueRecovery() {
        if testing || recoveryBlocked { return }
        saved = false
        autosave?.cancel()
        let project = Project(song, recoveryModified: dirty)
        let ticket = FileSupport.store.reserve()
        autosave = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(850))
                let writer = Task.detached(priority: .utility) {
                    try FileSupport.store.persist(project, ticket: ticket)
                }
                try await withTaskCancellationHandler(
                    operation: { try await writer.value }, onCancel: { writer.cancel() })
                if !Task.isCancelled { self?.saved = true }
            } catch { if !Task.isCancelled { self?.fail(error) } }
        }
    }
    func canClose() -> Bool {
        guard !testing else { return true }
        if recordingTake || processingSpeech || composing || exportProgress != nil {
            let question = NSAlert()
            question.messageText = "Quit while work is in progress?"
            question.informativeText =
                "Quitting cancels unfinished recordings, commands and exports. Completed edits will be kept."
            question.addButton(withTitle: "Keep Working")
            question.addButton(withTitle: "Quit")
            guard question.runModal() == .alertSecondButtonReturn else { return false }
        }
        keyboard?.releaseAll()
        autosave?.cancel()
        if recoveryBlocked { return !dirty || askToReplace(switching: false) }
        guard !saved else { return true }
        do {
            try FileSupport.store.persist(
                Project(song, recoveryModified: dirty), ticket: FileSupport.store.reserve())
            saved = true
            return true
        } catch {
            if !dirty { return true }
            let alert = NSAlert()
            alert.messageText = "Automatic recovery failed. Save your changes before closing?"
            alert.informativeText = error.localizedDescription
            alert.alertStyle = .warning
            alert.addButton(withTitle: "Save As…")
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Discard Changes")
            switch alert.runModal() {
            case .alertFirstButtonReturn: return save(as: true)
            case .alertThirdButtonReturn: return true
            default: return false
            }
        }
    }
    func askToReplace(switching: Bool = true) -> Bool {
        if testing { return true }
        if switching {
            if recordingTake || processingSpeech || composing {
                let question = NSAlert()
                question.messageText = "Switch projects while work is in progress?"
                question.informativeText =
                    "This cancels the pending recording or command. You can save completed edits before switching."
                question.addButton(withTitle: "Keep Working")
                question.addButton(withTitle: "Switch Projects")
                guard question.runModal() == .alertSecondButtonReturn else { return false }
            }
            keyboard?.releaseAll()
        }
        guard dirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Save “\(song.title)” before switching projects?"
        alert.informativeText = "Switching projects replaces the automatic recovery copy."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Discard Changes")
        alert.alertStyle = .informational
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func choose(_ session: Session) {
        guard askToReplace() else { return }
        load(session)
    }
    @discardableResult
    func save(as rename: Bool = false) -> Bool {
        keyboard?.releaseAll()
        var url = rename ? nil : document
        if url == nil {
            let dialog = NSSavePanel()
            dialog.title = "Save Orbita Project"
            dialog.nameFieldStringValue = OutputFile.title(song.title) + ".orbita"
            dialog.allowedContentTypes = [.orbita]
            dialog.canCreateDirectories = true
            guard dialog.runModal() == .OK, let chosen = dialog.url else { return false }
            url = chosen
        }
        guard let url else { return false }
        do {
            try Project(song).write(to: url)
            document = url
            dirty = false
            pristine = song
            queueRecovery()
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
            show("Saved \(url.lastPathComponent)")
            return true
        } catch {
            fail(error)
            return false
        }
    }
    func openProject(_ given: URL? = nil) {
        let url: URL
        if let given {
            url = given
        } else {
            let dialog = NSOpenPanel()
            dialog.title = "Open a project or MIDI sequence"
            dialog.allowedContentTypes = [
                .orbita, UTType(filenameExtension: "mid") ?? .midi, UTType(filenameExtension: "midi") ?? .midi,
            ]
            dialog.allowsMultipleSelection = false
            guard dialog.runModal() == .OK, let chosen = dialog.url else { return }
            url = chosen
        }
        guard !loadingProject, askToReplace() else { return }
        let generation = inFlightGeneration
        let originalRevision = revision
        loadingProject = true
        Task { [weak self] in
            do {
                let file = try await Task.detached(priority: .userInitiated) { try Project.open(url) }.value
                if let self, self.inFlightGeneration == generation {
                    guard self.revision == originalRevision || self.askToReplace() else {
                        self.loadingProject = false
                        return
                    }
                    self.load(
                        file.project.session,
                        from: !file.imported && url.pathExtension.lowercased() == "orbita" ? url : nil)
                    NSDocumentController.shared.noteNewRecentDocumentURL(url)
                }
            } catch { self?.fail(error) }
            self?.loadingProject = false
        }
    }

    func importAudio(_ given: URL? = nil, mode: CaptureMode = .vocal) {
        let url: URL
        if let given {
            url = given
        } else {
            let dialog = NSOpenPanel()
            dialog.title = "Choose an audio recording"
            dialog.allowedContentTypes = [.audio]
            if dialog.runModal() != .OK { return }
            guard let file = dialog.url else { return }
            url = file
        }
        let epoch = inFlightGeneration
        importJob?.cancel()
        importJob = Task { [weak self] in
            guard let self else { return }
            self.show("Reading audio…")
            do {
                let pcm = try await Task.detached(priority: .userInitiated) { try AudioInput.read(url) }.value
                guard !Task.isCancelled, self.inFlightGeneration == epoch else { return }
                try await self.acceptTake(
                    pcm, mode: mode, offset: 0,
                    name: String(url.deletingPathExtension().lastPathComponent.prefix(100)), expand: true)
            } catch { if !Task.isCancelled { self.fail(error) } }
        }
    }
    func export(
        _ type: Deliverable, loops: Int = 1, seamless: Bool = true, width: Int = 1920, fps: Int = 30,
        target: Double? = nil
    ) {
        guard exportProgress == nil, let bank else { return }
        panel = nil
        let location: URL
        if type == .stems {
            let dialog = NSOpenPanel()
            dialog.title = "Choose a destination for the stems"
            dialog.canChooseFiles = false
            dialog.canChooseDirectories = true
            dialog.canCreateDirectories = true
            dialog.prompt = "Export Stems"
            guard dialog.runModal() == .OK, let url = dialog.url else { return }
            var path = url.appendingPathComponent(OutputFile.title(song.title) + " Stems")
            var n = 1
            while FileManager.default.fileExists(atPath: path.path) {
                n += 1
                path = url.appendingPathComponent(OutputFile.title(song.title) + " Stems \(n)")
            }
            location = path
        } else {
            let dialog = NSSavePanel()
            dialog.title = "Export \(type.rawValue)"
            dialog.nameFieldStringValue = OutputFile.title(song.title) + "." + type.ext
            if let ut = UTType(filenameExtension: type.ext) { dialog.allowedContentTypes = [ut] }
            dialog.canCreateDirectories = true
            guard dialog.runModal() == .OK, let url = dialog.url else { return }
            location = url
        }
        let score = song
        let lens = lens
        exportLabel = "Exporting \(type.rawValue)"
        exportProgress = 0
        let onProgress: @Sendable (Double) -> Void = { [weak self] value in
            Task { @MainActor in if self?.exportProgress != nil { self?.exportProgress = value } }
        }
        exporting = Task { [weak self, clipLibrary] in
            defer {
                self?.exportProgress = nil
                self?.exporting = nil
            }
            do {
                let clips = type == .midi || type == .performed ? [:] : try await clipLibrary.clips(score)
                try Task.checkCancellation()
                let job = Task.detached(priority: .userInitiated) { () async throws -> String in
                    var report = ""
                    let temp = OutputFile.staging(location)
                    defer { try? FileManager.default.removeItem(at: temp) }
                    switch type {
                    case .midi, .performed:
                        try MIDI.encode(score, performed: type == .performed).write(to: temp)
                    case .wave:
                        var mix = try Bounce.render(
                            score, bank: bank, clips: clips, loops: loops, seamless: seamless)
                        onProgress(0.7)
                        let meter: Loudness
                        if let target {
                            meter = try mix.match(target, seamless: seamless)
                        } else {
                            meter = try Loudness(mix, seamless: seamless)
                        }
                        report = " · " + meter.description
                        onProgress(0.9)
                        try mix.write(to: temp)
                    case .stems:
                        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
                        let stems = try Bounce.stems(
                            score, bank: bank, clips: clips, loops: loops, seamless: seamless, to: temp,
                            progress: onProgress)
                        report = " · \(stems.count) files"
                    case .movie:
                        var audio = try Bounce.render(score, bank: bank, clips: clips, loops: loops, seamless: true)
                        if let target {
                            let meter = try audio.match(target, seamless: true, ceiling: -2)
                            report = " · Pre-AAC " + meter.description
                        }
                        try await Movie.render(
                            score: score, audio: audio, lens: lens, to: temp, width: width, fps: fps,
                            progress: onProgress)
                    }
                    try Task.checkCancellation()
                    try OutputFile.install(temp, to: location)
                    return report
                }
                let report = try await withTaskCancellationHandler(
                    operation: { try await job.value }, onCancel: { job.cancel() })
                self?.show("Exported \(location.lastPathComponent)\(report)")
                NSWorkspace.shared.activateFileViewerSelecting([location])
            } catch {
                if Task.isCancelled { self?.show("Export cancelled") } else { self?.fail(error) }
            }
        }
    }
}
