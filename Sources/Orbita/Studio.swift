import AVFoundation
import AppKit
import Music
import StageKit

struct Message: Identifiable {
    let id = UUID()
    let title: String
    let error: Bool
}
@MainActor @Observable
final class Monitor {
    var position: Double = 0
    var levels = [Float](repeating: 0, count: AudioDevice.meterCount)
    func sample(_ audio: AudioDevice?, framesPerBeat: Double, playing: Bool) {
        guard let audio else { return }
        if playing { position = Double(audio.frame) / framesPerBeat }
        var values = levels
        for i in values.indices {
            let read = audio.peak(i)
            values[i] = max(values[i] * 0.868, read)
            if values[i] < 0.0001 { values[i] = 0 }
        }
        if values != levels { levels = values }
    }
}
private struct Snapshot {
    let session: Session
    let name: String
    let focus: String?
    let group: String?
    let time: Date
}

/// The document (song, history and selection), its playback, and the owners of everything around it.
@MainActor @Observable
final class Studio {
    private(set) var song: Session
    private(set) var revision: UInt64 = 1
    var selected: String?
    var selectedNotes = Set<UUID>()
    private(set) var document: URL?
    private(set) var dirty = false
    @ObservationIgnored private var pristine: Session?
    @ObservationIgnored private var before: [Snapshot] = []
    @ObservationIgnored private var after: [Snapshot] = []
    @ObservationIgnored private(set) var inFlightGeneration = UUID()
    @ObservationIgnored var loadingProject = false

    let environment: AppEnvironment
    let layout = Layout()
    let recovery: RecoveryAutosave
    let publisher = ScorePublisher()
    let exportJob = ExportJob()
    @ObservationIgnored private(set) lazy var voice = VoiceSession(self)
    @ObservationIgnored private(set) lazy var keyboard = Keyboard(studio: self)
    let monitor = Monitor()
    @ObservationIgnored var importJob: Task<Void, Never>?

    var lens = Lens()
    var focusLens = false
    var hoverNote: StageHit?
    var quantize: Double = 0.25
    var snap = true
    var noteLength: Double = 0.5
    var pen = false
    var zoom: CGFloat = 1
    @ObservationIgnored var clipboard: [Note] = []
    var prompt = ""
    /// The part the composer talked about last.
    var subject: String?
    var notice: Message?
    @ObservationIgnored private var notifier: Task<Void, Never>?

    var loop = true { didSet { syncTransport() } }
    var click = false { didSet { syncTransport() } }
    private(set) var playing = false
    private(set) var loadingInstruments = false
    private var playRequested = false
    var transportActive: Bool { playing || playRequested }
    private(set) var playback: Playback?
    var engineReady: Bool { playback != nil }
    @ObservationIgnored private(set) var bank: SoundBank?
    var device: AudioDevice? { publisher.device }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var configurationObserver: NSObjectProtocol?
    @ObservationIgnored private var preview: [Int: UUID] = [:]
    @ObservationIgnored private var lastTap = [Date]()

    var microphoneID: String { didSet { environment.settings?.set(microphoneID, forKey: "microphone") } }
    var inputCorrection: Double {
        didSet { environment.settings?.set(inputCorrection, forKey: "inputCorrection") }
    }
    var midiSources = 0
    private(set) var recordMIDI = false
    var followChords = false
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var projectScreen: NSWindow?

    init(_ environment: AppEnvironment) {
        self.environment = environment
        recovery = RecoveryAutosave(environment.recovery)
        microphoneID = environment.settings?.string(forKey: "microphone") ?? ""
        inputCorrection = environment.settings?.double(forKey: "inputCorrection") ?? 0
        song = Sessions.opening
        selected = song.tracks.first?.id
        pristine = song
    }
    var track: Track? { song.tracks.first(where: { $0.id == selected }) }
    /// The selected track, unless it is a recording.
    var noteTrack: Track? { track.flatMap { $0.isAudio ? nil : $0 } }
    var index: Int? { song.index(selected) }
    var canUndo: Bool {
        _ = revision
        return !before.isEmpty
    }
    var canRedo: Bool {
        _ = revision
        return !after.isEmpty
    }
    var bar: Int { min(song.bars - 1, max(0, Int(monitor.position / song.meter.bar))) }
    var grid: Double { snap ? quantize : 0 }

    func boot() {
        reopen()
        loadInstruments()
        let pulse = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(pulse, forMode: .common)
        timer = pulse
        if environment.usesInputs { keyboard.open() }
    }
    private func loadInstruments() {
        guard !loadingInstruments, !engineReady else { return }
        loadingInstruments = true
        Task { [weak self] in
            do {
                let (bank, device) =
                    try await Task.detached(priority: .userInitiated) {
                        let bank = try SoundBank()
                        return (bank, AudioDevice(bank: bank))
                    }
                    .value
                guard let self else { return }
                self.bank = bank
                self.publisher.device = device
                if self.monitor.position > 0 {
                    device.seek(frame: Int((self.monitor.position * self.song.framesPerBeat).rounded()))
                }
                let play = Playback(device)
                self.schedule()
                self.syncTransport()
                self.playback = play
                self.loadingInstruments = false
                self.registerAudio()
                try play.start(silent: self.environment.isSilent)
                self.resumePendingPlay()
            } catch {
                self?.loadingInstruments = false
                self?.playRequested = false
                self?.fail(error)
            }
        }
    }
    private func registerAudio() {
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let playback = self.playback, !playback.running else { return }
                do { try playback.start(silent: self.environment.isSilent) } catch {
                    self.pause()
                    self.fail(error)
                }
            }
        }
    }
    func shutdown() {
        if let configurationObserver { NotificationCenter.default.removeObserver(configurationObserver) }
        timer?.invalidate()
        voice.cancel()
        exportJob.cancel()
        publisher.cancel()
        keyboard.disconnect()
        playback?.stop()
        recovery.cancel()
    }
    private func tick() {
        device?.collect()
        if playing && device?.playing == false {
            stopMIDIRecording()
            playing = false
            monitor.position = 0
        }
        monitor.sample(device, framesPerBeat: song.framesPerBeat, playing: playing)
        voice.update()
    }
    private func schedule() {
        publisher.publish(song) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .ready: self.resumePendingPlay()
            case .failed(let error, let mustStop):
                self.playRequested = false
                if mustStop { self.stop() }
                self.fail(error)
            }
        }
    }
    /// A running take needs the loop, and its count-in needs the click, whatever the musician chose.
    func syncTransport() {
        device?.setLoop(loop || voice.isTakeRunning)
        device?.click(click || voice.isCountingIn)
    }

    func show(_ title: String, error: Bool = false) {
        notifier?.cancel()
        notice = Message(title: title, error: error)
        notifier = Task { [weak self] in
            try? await Task.sleep(for: .seconds(error ? 7 : 2.7))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
    func fail(_ error: Error) {
        guard !(error is CancellationError) else { return }
        show(error.localizedDescription, error: true)
    }
    func select(_ id: String?) {
        if selected != id { selectedNotes = [] }
        selected = id
        if layout.inspection == .master { layout.inspection = .track }
    }
    func inspect(_ id: String?) {
        if let id { select(id) }
        layout.inspection = id == nil ? .master : .track
    }
    func focusComposer() {
        layout.stageHidden = false
        layout.immersive = false
        // The bar has no text field while it shows a capture or an edit.
        if !voice.isActive { layout.composerWantsFocus = true }
    }
    func edit(_ name: String, group: String? = nil, _ mutation: (inout Session) throws -> Void) {
        var next = song
        do {
            try mutation(&next)
            try apply(next, name: name, group: group)
        } catch { fail(error) }
    }
    func editTrack(_ id: String, _ name: String, group: String? = nil, _ body: (inout Track) -> Void) {
        guard let i = song.index(id) else { return }
        edit(name, group: group) { body(&$0.tracks[i]) }
    }
    private func canApply(_ next: Session) -> Bool {
        !(voice.isRecording || recordMIDI)
            || (next.meter == song.meter && next.bars == song.bars && next.bpm == song.bpm)
    }
    func apply(_ next: Session, name: String, group: String? = nil) throws {
        if song == next { return }
        guard canApply(next) else {
            throw StudioError.message("Finish recording before changing tempo, meter or loop length.")
        }
        _ = try next.validated(against: song)
        let now = Date()
        if group == nil || before.last?.group != group || now.timeIntervalSince(before.last?.time ?? now) > 3.5 {
            before.append(Snapshot(session: song, name: name, focus: selected, group: group, time: now))
        }
        if before.count > 160 { before.removeFirst() }
        after.removeAll()
        replace(next)
    }
    private func replace(_ session: Session) {
        let previous = song
        song = session
        if index == nil { select(song.tracks.first?.id) }
        if layout.tab == .piano && noteTrack == nil { layout.tab = .arrangement }
        if !selectedNotes.isEmpty {
            selectedNotes.formIntersection(Set(track?.notes.map(\.id) ?? []))
        }
        if previous.meter != session.meter || previous.bars != session.bars {
            monitor.position = min(monitor.position, max(0, session.beats - 0.01))
        }
        revision &+= 1
        dirty = pristine != song
        schedule()
        queueRecovery()
    }
    func undo() {
        if let next = before.last, !canApply(next.session) {
            show("Finish recording before undoing a timing change.")
            return
        }
        guard let state = before.popLast() else { return }
        after.append(Snapshot(session: song, name: state.name, focus: selected, group: nil, time: Date()))
        select(state.focus)
        replace(state.session)
        show("Undid \(state.name)")
    }
    func redo() {
        if let next = after.last, !canApply(next.session) {
            show("Finish recording before redoing a timing change.")
            return
        }
        guard let state = after.popLast() else { return }
        before.append(Snapshot(session: song, name: state.name, focus: selected, group: nil, time: Date()))
        select(state.focus)
        replace(state.session)
        show("Redid \(state.name)")
    }
    func load(_ session: Session, from url: URL? = nil, restored: Bool = false, modified: Bool = false) {
        voice.reset()
        importJob?.cancel()
        pause()
        seek(0)
        inFlightGeneration = UUID()
        before.removeAll()
        after.removeAll()
        subject = nil
        selectedNotes = []
        zoom = 1
        hoverNote = nil
        layout.reset()
        pen = false
        focusLens = false
        prompt = ""
        notice = nil
        song = session
        do { try publisher.open(session) } catch { fail(error) }
        selected = song.tracks.first?.id
        revision &+= 1
        schedule()
        document = url
        pristine = modified ? nil : session
        dirty = pristine != song
        if !restored { queueRecovery() }
    }
    func markSaved(to url: URL) {
        document = url
        pristine = song
        dirty = false
    }
    func toggle() { if transportActive { pause() } else { play() } }
    private func resumePendingPlay() {
        if playRequested && engineReady && !publisher.preparing { play() }
    }
    func play() {
        guard !playing else { return }
        guard let playback, !publisher.preparing else {
            playRequested = true
            loadInstruments()
            return
        }
        playRequested = false
        do {
            if !playback.running { try playback.start(silent: environment.isSilent) }
            device?.playing = true
            playing = true
        } catch { fail(error) }
    }
    private func finishTake() { if voice.isRecording { voice.finish(resuming: false) } }
    /// Held MIDI notes enter the song only when released, with the length they have at that moment. Call this before
    /// moving or stopping the transport, and before reading the song to save, close or replace it.
    func commitHeldNotes() { keyboard.releaseAll() }
    func startMIDIRecording() {
        recordMIDI = true
        play()
    }
    func stopMIDIRecording() {
        commitHeldNotes()
        recordMIDI = false
    }
    func pause() {
        playRequested = false
        finishTake()
        stopMIDIRecording()
        device?.playing = false
        playing = false
    }
    func stop() {
        pause()
        seek(0)
    }
    func seek(_ beat: Double, countIn: Bool = false) {
        if !countIn {
            finishTake()
            commitHeldNotes()
        }
        let value = beat.clamped(0, max(0, song.beats - 0.0001))
        monitor.position = value
        device?.seek(frame: Int((value * song.framesPerBeat).rounded()))
    }
    func tap() {
        let now = Date()
        if let previous = lastTap.last, now.timeIntervalSince(previous) > 2.05 { lastTap = [] }
        lastTap.append(now)
        if lastTap.count > 6 { lastTap.removeFirst() }
        guard lastTap.count >= 2, let first = lastTap.first else { return }
        let bpm = (Double(lastTap.count - 1) * 60 / now.timeIntervalSince(first)).rounded()
            .clamped(to: Session.tempoRange)
        edit("tap tempo", group: "bpm") { $0.bpm = bpm }
    }
    func audition(
        _ sound: Instrument, pitch: Int? = nil, velocity: Int = 90, duration: Double = 0.46, samples: Bool = true
    ) {
        let p = pitch ?? (sound.isKit ? Catalog.kick : sound.typicalKey)
        let token = UUID()
        preview[p] = token
        device?.key(p, velocity: velocity, instrument: sound, samples: samples)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            if self?.preview[p] == token {
                self?.device?.key(p, velocity: 0, instrument: sound)
                self?.preview[p] = nil
            }
        }
    }
    func addTrack(_ instrument: Instrument, replace: String?) {
        let id = replace ?? song.nextID()
        edit(replace == nil ? "add track" : "change instrument") { s in
            if let i = s.index(replace) {
                s.tracks[i].changeSound(to: instrument)
            } else {
                s.tracks.append(Track(id: id, sound: instrument.id, color: s.tracks.count))
            }
        }
        if song.index(id) != nil { select(id) }
        layout.panel = nil
    }
    func duplicate(_ id: String) {
        guard let index = song.index(id) else { return }
        var copy = song.tracks[index]
        copy.id = song.nextID()
        let suffix = " copy"
        copy.name = String(copy.name.prefix(Track.maxName - suffix.count)) + suffix
        copy.color = song.tracks.count
        copy.notes = copy.notes.map { $0.copied(at: $0.at) }
        edit("duplicate track") { $0.tracks.insert(copy, at: index + 1) }
        if song.index(copy.id) != nil { select(copy.id) }
    }
    func remove(_ id: String) { edit("delete track") { s in s.tracks.removeAll { $0.id == id } } }
}
