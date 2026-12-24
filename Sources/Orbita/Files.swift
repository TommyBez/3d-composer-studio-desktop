import AppKit
import Music
import UniformTypeIdentifiers

extension UTType {
    static let orbita = UTType(exportedAs: Project.identifier, conformingTo: .data)
}
extension Studio {
    func reopen() {
        do {
            if let last = try recovery.lastSession() {
                load(last.session, restored: true, modified: last.recoveryModified ?? true)
            }
        } catch { fail(error) }
    }
    func queueRecovery() {
        recovery.queue(Project(song, recoveryModified: dirty)) { [weak self] in self?.fail($0) }
    }
    private func ask(
        _ title: String, _ detail: String, style: NSAlert.Style, buttons: [String]
    ) -> NSApplication.ModalResponse {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.alertStyle = style
        for button in buttons { alert.addButton(withTitle: button) }
        return alert.runModal()
    }
    /// The step before the song is closed or replaced: asks about unfinished work, then commits held notes.
    private func settle(unfinished: Bool, _ title: String, _ detail: String, proceed: String) -> Bool {
        if unfinished && environment.asksBeforeDiscarding {
            let answer = ask(title, detail, style: .warning, buttons: ["Keep Working", proceed])
            guard answer == .alertSecondButtonReturn else { return false }
        }
        commitHeldNotes()
        return true
    }
    private func confirmUnsavedChanges(before step: String, _ detail: String) -> Bool {
        guard dirty && environment.asksBeforeDiscarding else { return true }
        let answer = ask(
            "Save “\(song.title)” before \(step)?", detail, style: .informational,
            buttons: ["Save", "Cancel", "Discard Changes"])
        switch answer {
        case .alertFirstButtonReturn: return save()
        case .alertThirdButtonReturn: return true
        default: return false
        }
    }
    func canClose() -> Bool {
        guard
            settle(
                unfinished: voice.isRecording || voice.isWorking || exportJob.progress != nil,
                "Quit while work is in progress?",
                "Quitting cancels unfinished recordings, commands and exports. Completed edits will be kept.",
                proceed: "Quit")
        else { return false }
        recovery.cancel()
        if recovery.blocked {
            return confirmUnsavedChanges(
                before: "quitting", "Automatic recovery is unavailable, so unsaved changes will be lost.")
        }
        do { try recovery.flush(Project(song, recoveryModified: dirty)) } catch {
            if !dirty { return true }
            let answer = ask(
                "Automatic recovery failed. Save your changes before closing?", error.localizedDescription,
                style: .warning, buttons: ["Save As…", "Cancel", "Discard Changes"])
            switch answer {
            case .alertFirstButtonReturn: return save(as: true)
            case .alertThirdButtonReturn: return true
            default: return false
            }
        }
        return true
    }
    private func canReplace() -> Bool {
        settle(
            unfinished: voice.isRecording || voice.isWorking, "Switch projects while work is in progress?",
            "This cancels the pending recording or command. You can save completed edits before switching.",
            proceed: "Switch Projects")
            && confirmUnsavedChanges(
                before: "switching projects", "Switching projects replaces the automatic recovery copy.")
    }
    func choose(_ session: Session) {
        guard canReplace() else { return }
        load(session)
    }
    @discardableResult
    func save(as rename: Bool = false) -> Bool {
        commitHeldNotes()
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
            markSaved(to: url)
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
            dialog.allowedContentTypes =
                [.orbita] + MIDI.fileExtensions.map { UTType(filenameExtension: $0) ?? .midi }
            dialog.allowsMultipleSelection = false
            guard dialog.runModal() == .OK, let chosen = dialog.url else { return }
            url = chosen
        }
        guard !loadingProject, canReplace() else { return }
        let generation = inFlightGeneration
        let originalRevision = revision
        loadingProject = true
        Task { [weak self] in
            do {
                let file = try await Task.detached(priority: .userInitiated) { try Project.open(url) }.value
                if let self, self.inFlightGeneration == generation {
                    guard self.revision == originalRevision || self.canReplace() else {
                        self.loadingProject = false
                        return
                    }
                    self.load(
                        file.project.session,
                        from: !file.imported && url.pathExtension.lowercased() == Project.fileExtension ? url : nil)
                    NSDocumentController.shared.noteNewRecentDocumentURL(url)
                }
            } catch { self?.fail(error) }
            self?.loadingProject = false
        }
    }
    func saveSource(_ t: Track) {
        guard let source = t.take else { return }
        let dialog = NSSavePanel()
        dialog.nameFieldStringValue = OutputFile.title(t.name) + " Original.wav"
        dialog.allowedContentTypes = [.wav]
        guard dialog.runModal() == .OK, let url = dialog.url else { return }
        do {
            try OutputFile.replacing(url) {
                try RenderedAudio(left: source.samples, right: source.samples).write(to: $0)
            }
            show("Original exported")
        } catch { fail(error) }
    }
}
