import Foundation
import Music

struct SpokenRequest {
    let pcm: [Float]
    let recognition: Task<String, Error>
}

extension Studio {
    /// Speech can arrive during an edit. Recognize it immediately, then apply
    /// each request against the score produced by the preceding sentence.
    func enqueue(_ request: SpokenRequest) {
        guard voiceQueue.count < 5 else {
            request.recognition.cancel()
            continuous = false
            microphone?.stop(cancel: true)
            show("Five requests queued. Listening paused.", error: true)
            return
        }
        voiceQueue.append(request)
        dispatchSpeech()
    }
    func dispatchSpeech() {
        guard !composing, !processingSpeech, !voiceQueue.isEmpty,
            captureMode == nil || captureMode == .command
        else { return }
        let request = voiceQueue.removeFirst()
        processingSpeech = true
        speechJob = Task { [weak self] in
            do {
                let text = try await withTaskCancellationHandler(
                    operation: { try await request.recognition.value },
                    onCancel: { request.recognition.cancel() })
                guard !Task.isCancelled, let self else { return }
                self.processingSpeech = false
                self.transcript = ""
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !self.continuous { self.show("No command detected") }
                    self.resumeHandsFree()
                } else {
                    self.send(text, utterance: request.pcm)
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.processingSpeech = false
                self.endDialogue()
                self.fail(error)
            }
        }
    }
    func endDialogue() {
        continuous = false
        microphone?.stop(cancel: true)
        for pending in voiceQueue { pending.recognition.cancel() }
        voiceQueue.removeAll()
    }
    func listen(_ mode: CaptureMode = .command, handsFree: Bool = false) {
        if let mic = microphone {
            if mode != .command && mic.mode == .command {
                mic.stop(cancel: true)
            } else {
                continuous = false
                mic.stop()
                return
            }
        }
        guard !testing, !composing, !processingSpeech, !loadingProject else { return }
        if mode != .command && !engineReady {
            show("Preparing instruments…")
            return
        }
        if mode == .command {
            continuous = handsFree
            do { _ = try Credentials.resolve() } catch {
                continuous = false
                fail(error)
                return
            }
        }
        panel = nil
        let live = Microphone(self, mode: mode)
        microphone = live
        live.start()
    }
    func resumeHandsFree() {
        if !voiceQueue.isEmpty {
            dispatchSpeech()
            return
        }
        if !continuous || microphone != nil { return }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            if let self, self.continuous, self.microphone == nil, !self.processingSpeech, !self.composing {
                self.listen(.command, handsFree: true)
            }
        }
    }
    func cancelCommand() {
        endDialogue()
        transcript = ""
        speechJob?.cancel()
        speechJob = nil
        editJob?.cancel()
        editJob = nil
        processingSpeech = false
        composing = false
    }
    func send(_ text: String, utterance: [Float]? = nil) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !composing, !q.isEmpty else { return }
        let score = song
        let focus = selected
        let previous = subject
        let generation = inFlightGeneration
        let selection = editorVisible && tab == .piano ? selectedNotes : Set<UUID>()
        if utterance == nil { prompt = "" }
        transcript = q
        composing = true
        editJob = Task { [weak self] in
            do {
                let edit = try await Gateway.compose(
                    q, score: score, selected: focus, previous: previous, selection: selection)
                guard !Task.isCancelled, let self, self.inFlightGeneration == generation else { return }
                let change = try edit.rebased(from: score, onto: self.song, selected: focus)
                try self.apply(change.session, name: "composer edit")
                #if DEBUG
                    if self.testing { self.completedTestCommands += 1 }
                #endif
                if let subject = change.subject, self.song.index(subject) != nil {
                    self.subject = subject
                    if self.selected == focus { self.select(subject) }
                }
                self.composing = false
                self.transcript = ""
                if !change.changes.isEmpty {
                    self.show(self.summary(edit, before: score))
                } else if !self.continuous {
                    self.show("No musical change detected")
                }
                for action in change.actions {
                    switch action {
                    case .record(let mode): self.listen(mode)
                    case .hum(let mode):
                        if let utterance {
                            self.processingSpeech = true
                            try await self.acceptTake(utterance, mode: mode)
                            self.processingSpeech = false
                        } else {
                            self.listen(mode)
                        }
                    case .play: self.play()
                    case .pause: self.pause()
                    case .stop: self.stop()
                    case .rewind: self.seek(0)
                    case .undo: self.undo()
                    case .redo: self.redo()
                    case .stopListening: self.endDialogue()
                    }
                }
                if !self.playing && score.tracks.isEmpty && !self.song.tracks.isEmpty && change.actions.isEmpty {
                    self.play()
                }
                self.resumeHandsFree()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.composing = false
                self.processingSpeech = false
                self.transcript = ""
                self.endDialogue()
                if self.prompt.isEmpty { self.prompt = q }
                self.fail(error)
            }
        }
    }
    private func summary(_ edit: ScoreEdit, before: Session) -> String {
        let next = edit.session
        var entries = [String]()
        let added = next.tracks.filter { before.index($0.id) == nil }
        if !added.isEmpty {
            entries.append(
                added.count <= 2
                    ? "Added " + added.map(\.name).joined(separator: " & ") : "Added \(added.count) tracks")
        }
        if before.bpm != next.bpm { entries.append("\(next.bpm.short) BPM") }
        if before.chords != next.chords { entries.append("\(next.bars) bars") }
        let changes = next.tracks.filter { t in
            if let i = before.index(t.id) { return t != before.tracks[i] }
            return false
        }
        if !changes.isEmpty {
            entries.append(
                changes.count <= 2
                    ? "Updated " + changes.map(\.name).joined(separator: " & ") : "Updated \(changes.count) tracks")
        }
        if entries.isEmpty {
            if let action = edit.actions.first {
                switch action {
                case .record(let m), .hum(let m): return m.label
                case .play: return "Playing"
                case .pause: return "Paused"
                case .stop: return "Stopped"
                case .undo: return "Undo"
                case .redo: return "Redo"
                case .rewind: return "Back to the start"
                case .stopListening: return "Microphone off"
                }
            }
            return next == before ? "No changes" : "Updated the arrangement"
        }
        return entries.joined(separator: " · ")
    }
    func extract(_ t: Track, as mode: CaptureMode) {
        guard let source = t.take else { return }
        let generation = inFlightGeneration
        importJob?.cancel()
        importJob = Task { [weak self] in
            guard let self else { return }
            self.show("Analyzing the original take…")
            do {
                let dry = await Task.detached(priority: .userInitiated) { source.samples }.value
                guard !Task.isCancelled, self.inFlightGeneration == generation,
                    self.song.tracks.first(where: { $0.id == t.id })?.take == source
                else { return }
                try await self.acceptTake(dry, mode: mode, offset: source.start, sourceTempo: source.sourceBPM)
                if let id = self.selected { self.openEditor(id) }
            } catch { if !Task.isCancelled { self.fail(error) } }
        }
    }
    func recoverRecording() {
        guard let dry = lastTake, !processingSpeech, !recordingTake else { return }
        processingSpeech = true
        speechJob = Task { [weak self] in
            guard let self else { return }
            defer { if !Task.isCancelled { self.processingSpeech = false } }
            do {
                try await self.acceptTake(dry.samples, mode: .vocal, expand: true, sourceTempo: dry.bpm)
                self.lastTake = nil
            } catch { if !Task.isCancelled { self.fail(error) } }
        }
    }
    func acceptTake(
        _ pcm: [Float], mode: CaptureMode, offset: Double = 0, name: String? = nil, expand: Bool = false,
        sourceTempo: Double? = nil, capture: DryTake? = nil
    ) async throws {
        let old = song
        let snap = grid
        let follow = followChords
        let epoch = inFlightGeneration
        let focus = capture != nil ? capture?.selected : sourceTempo == nil ? selected : nil
        let job = Task.detached(priority: .userInitiated) {
            try Performance(
                pcm, in: old, mode: mode, selected: focus, offset: offset, name: name,
                expand: expand, quantize: snap, follow: follow, sourceTempo: sourceTempo)
        }
        let take = try await withTaskCancellationHandler(
            operation: { try await job.value }, onCancel: { job.cancel() })
        try Task.checkCancellation()
        guard inFlightGeneration == epoch else { throw CancellationError() }
        let result = try take.merged(from: old, into: song)
        try apply(result.song, name: "recording")
        select(result.selected)
        subject = result.selected
        show(mode == .vocal ? "Vocal take added" : "Captured \(track?.notes.count ?? 0) notes")
    }
}
