import Foundation
import Music

/// One recoverable local take. Cloud command buffers never go into this slot.
struct DryTake {
    let samples: [Float]
    let bpm: Double
}

/// Everything between the microphone and the score: what is being captured, the spoken requests waiting their turn,
/// and the work on them. Capture and work overlap on purpose, so that speech can arrive during an edit.
@MainActor @Observable
final class VoiceSession {
    private enum Capture {
        case command(CommandCapture)
        case take(TakeCapture)
    }
    private unowned let studio: Studio
    private var capture: Capture?
    @ObservationIgnored private var microphone: Microphone?
    @ObservationIgnored private var meter = InputMeter()
    /// Hands-free: listening starts again after each command and after a take.
    private(set) var continuous = false
    private(set) var queue = [SpokenRequest]()
    private(set) var composing = false
    private(set) var processing = false
    private(set) var transcript = ""
    private(set) var input = InputMeter().peaks
    private(set) var countdown = 0
    private(set) var recordingSeconds: Double = 0
    private(set) var lastTake: DryTake?
    @ObservationIgnored private(set) var audioJob: Task<Void, Never>?
    @ObservationIgnored private var editJob: Task<Void, Never>?

    init(_ studio: Studio) { self.studio = studio }

    var captureMode: CaptureMode? {
        switch capture {
        case nil: nil
        case .command: .command
        case .take(let take): take.mode
        }
    }
    private var take: TakeCapture? { if case .take(let take) = capture { take } else { nil } }
    /// A take is open, from the request for the microphone to its last sample.
    var isRecording: Bool { take != nil }
    /// Audio of the take is arriving, so the transport must loop.
    var isTakeRunning: Bool { take?.started == true }
    var isCountingIn: Bool { take?.isCountingIn == true }
    var isWorking: Bool { composing || processing }
    var isActive: Bool { capture != nil || isWorking }
    /// A take starts playback, which has to wait for the vocals unless it is already running.
    private var isWaitingForVocals: Bool { studio.publisher.preparing && !studio.playing }
    private static let vocalsNotReady = "Recording did not start because vocals were rendering. Try again."

    // MARK: Capture

    func listen(_ mode: CaptureMode = .command, handsFree: Bool = false) {
        if let current = captureMode {
            guard mode != .command && current == .command else {
                finish(resuming: false)
                return
            }
            discard()
        }
        guard studio.environment.usesInputs, !isWorking, !studio.loadingProject else { return }
        if mode != .command && !studio.engineReady {
            studio.show("Preparing instruments…")
            return
        }
        if mode != .command && isWaitingForVocals {
            studio.show(Self.vocalsNotReady, error: true)
            return
        }
        if mode == .command {
            do { _ = try Credentials.resolve() } catch {
                continuous = false
                studio.fail(error)
                return
            }
        }
        studio.layout.panel = nil
        open(mode, handsFree: handsFree)
        microphone = Microphone(
            id: studio.microphoneID, commands: mode == .command, receive: { [unowned self] in receive($0) },
            fail: { [unowned self] in fail($0) })
    }
    /// Makes room for a capture. Its audio comes in through `receive`.
    func open(_ mode: CaptureMode, handsFree: Bool = false) {
        meter = InputMeter()
        input = meter.peaks
        recordingSeconds = 0
        countdown = 0
        transcript = ""
        if mode == .command {
            continuous = handsFree
            capture = .command(CommandCapture { [unowned self] text in if !composing { transcript = text } })
        } else {
            capture = .take(TakeCapture(mode: mode))
        }
    }
    func receive(_ packet: Microphone.Packet) {
        switch (capture, packet) {
        case (.command(let command), .speech(let speech)) where !speech.samples.isEmpty:
            measure(speech.samples)
            hear(speech, in: command)
        case (.take(let take), .sound(let samples, let host)) where !samples.isEmpty:
            measure(samples)
            record(samples, host: host, in: take)
        default: break
        }
    }
    private func measure(_ samples: [Float]) {
        if meter.push(samples) { input = meter.peaks }
    }
    private func hear(_ speech: SpeechActivity.Packet, in command: CommandCapture) {
        switch command.hear(speech, continuous: continuous) {
        case .listening: break
        case .timedOut:
            discard()
            studio.show("No speech detected. Check the input level.")
        case .finished: if continuous { enqueue(command.finish()) } else { finish(resuming: false) }
        }
    }
    private func record(_ samples: [Float], host: Double?, in take: TakeCapture) {
        if !take.started {
            // An edit can start a render while the microphone opens.
            guard !isWaitingForVocals else {
                fail(Self.vocalsNotReady)
                return
            }
            // Loop and click must be on before the seek and before playback starts.
            let score = studio.song
            take.start(score, on: studio.selected)
            studio.syncTransport()
            studio.seek(score.beats - score.meter.bar, countIn: true)
            studio.play()
            take.count(
                CountIn(
                    score, correctionMS: studio.inputCorrection, fallbackLatency: studio.playback?.latency ?? 0))
            guard studio.playing else {
                fail("Start playback before recording.")
                return
            }
        }
        let wasCountingIn = take.isCountingIn
        let full = take.append(samples, host: host, outputHost: studio.device?.transportStart)
        if wasCountingIn && !take.isCountingIn { studio.syncTransport() }
        if full { finish(resuming: true) }
    }
    /// Called with every tick of the interface clock.
    func update() {
        guard let take else { return }
        recordingSeconds = Session.seconds(frames: take.samples.count)
        countdown = take.beatsLeft
    }
    private func fail(_ message: String) {
        endDialogue()
        studio.show(message, error: true)
    }

    // MARK: End of a capture

    private func close() -> Capture? {
        guard let ended = capture else { return nil }
        microphone?.close()
        microphone = nil
        capture = nil
        studio.syncTransport()
        input = InputMeter().peaks
        countdown = 0
        return ended
    }
    private func discard() {
        if case .command(let command) = close() { command.cancel() }
    }
    /// Uses what was captured so far. A take recorded during a hands-free session can go back to listening.
    func finish(resuming: Bool) {
        if !resuming { continuous = false }
        switch close() {
        case nil: break
        case .command(let command):
            continuous = false
            enqueue(command.finish())
        case .take(let take): keep(take)
        }
    }
    private func keep(_ take: TakeCapture) {
        guard take.samples.count >= 4096 else {
            studio.show("Recording too short.")
            resumeHandsFree()
            return
        }
        let dry = DryTake(samples: take.samples, bpm: studio.song.bpm)
        lastTake = dry
        process {
            try await self.studio.accept(IncomingTake(samples: dry.samples, mode: take.mode, target: take.track))
        } then: { result in
            do {
                try result.get()
                if take.mode == .vocal { self.lastTake = nil }
                self.resumeHandsFree()
            } catch {
                self.endDialogue()
                self.studio.show(error.localizedDescription + " Use Record to recover the audio.", error: true)
            }
        }
    }
    func recover() {
        guard let dry = lastTake, !isWorking, !isRecording else { return }
        process {
            try await self.studio.accept(
                IncomingTake(samples: dry.samples, mode: .vocal, target: nil, expand: true, tempo: dry.bpm))
        } then: { result in
            do {
                try result.get()
                self.lastTake = nil
            } catch { self.studio.fail(error) }
        }
    }
    func endDialogue() {
        continuous = false
        discard()
        for pending in queue { pending.recognition.cancel() }
        queue.removeAll()
    }
    func cancel() {
        endDialogue()
        transcript = ""
        audioJob?.cancel()
        audioJob = nil
        editJob?.cancel()
        editJob = nil
        processing = false
        composing = false
    }
    /// For another project: its audio must not be recoverable into this one.
    func reset() {
        cancel()
        lastTake = nil
    }

    // MARK: Work

    /// The only owner of `processing` outside an edit. A cancelled job reports nothing: `cancel` has already cleared
    /// the state, and another job may have started since.
    private func process<Value: Sendable>(
        _ work: @escaping @MainActor () async throws -> Value,
        then: @escaping @MainActor (Result<Value, Error>) -> Void
    ) {
        processing = true
        audioJob = Task {
            let result: Result<Value, Error>
            do { result = .success(try await work()) } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            processing = false
            then(result)
        }
    }
    /// Speech can arrive during an edit. Recognize it immediately, then apply
    /// each request against the score produced by the preceding sentence.
    private func enqueue(_ request: SpokenRequest?) {
        guard let request else {
            if !continuous && !isWorking { studio.show("No command detected") }
            return
        }
        guard queue.count < 5 else {
            request.recognition.cancel()
            continuous = false
            discard()
            studio.show("Five requests queued. Listening paused.", error: true)
            return
        }
        queue.append(request)
        dispatchSpeech()
    }
    private func dispatchSpeech() {
        guard !isWorking, !queue.isEmpty, !isRecording else { return }
        let request = queue.removeFirst()
        process {
            try await withTaskCancellationHandler(
                operation: { try await request.recognition.value }, onCancel: { request.recognition.cancel() })
        } then: { result in
            do {
                let text = try result.get()
                self.transcript = ""
                if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if !self.continuous { self.studio.show("No command detected") }
                    self.resumeHandsFree()
                } else {
                    self.send(text, utterance: request.pcm)
                }
            } catch {
                self.endDialogue()
                self.studio.fail(error)
            }
        }
    }
    private func resumeHandsFree() {
        if !queue.isEmpty {
            dispatchSpeech()
            return
        }
        if !continuous || capture != nil { return }
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            if continuous, capture == nil, !isWorking { listen(.command, handsFree: true) }
        }
    }
    func send(_ text: String, utterance: [Float]? = nil) {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !composing, !q.isEmpty else { return }
        let score = studio.song
        let focus = studio.selected
        let previous = studio.subject
        let generation = studio.inFlightGeneration
        let selection = studio.layout.isEditingNotes ? studio.selectedNotes : Set<UUID>()
        if utterance == nil { studio.prompt = "" }
        transcript = q
        composing = true
        editJob = Task {
            do {
                let edit = try await Gateway.compose(
                    q, score: score, selected: focus, previous: previous, selection: selection)
                guard !Task.isCancelled, studio.inFlightGeneration == generation else { return }
                let change = try edit.rebased(from: score, onto: studio.song, selected: focus)
                try studio.apply(change.session, name: "composer edit")
                if let subject = change.subject, studio.song.index(subject) != nil {
                    studio.subject = subject
                    if studio.selected == focus { studio.select(subject) }
                }
                composing = false
                transcript = ""
                if !change.changes.isEmpty {
                    studio.show(summary(edit, before: score))
                } else if !continuous {
                    studio.show("No musical change detected")
                }
                for action in change.actions { try await perform(action, utterance: utterance) }
                if !studio.playing && score.tracks.isEmpty && !studio.song.tracks.isEmpty && change.actions.isEmpty
                {
                    studio.play()
                }
                resumeHandsFree()
            } catch {
                guard !Task.isCancelled else { return }
                composing = false
                processing = false
                transcript = ""
                endDialogue()
                if studio.prompt.isEmpty { studio.prompt = q }
                studio.fail(error)
            }
        }
    }
    private func perform(_ action: Action, utterance: [Float]?) async throws {
        switch action {
        case .record(let mode): listen(mode)
        case .hum(let mode):
            guard let utterance else {
                listen(mode)
                return
            }
            processing = true
            try await studio.accept(IncomingTake(samples: utterance, mode: mode, target: studio.selected))
            processing = false
        case .play: studio.play()
        case .pause: studio.pause()
        case .stop: studio.stop()
        case .rewind: studio.seek(0)
        case .undo: studio.undo()
        case .redo: studio.redo()
        case .stopListening: endDialogue()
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
}
