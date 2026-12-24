import AVFoundation
import AppKit
import Music
import StageKit
import SwiftUI

enum WorkspaceTab: String, CaseIterable {
    case arrangement = "Arrangement"
    case piano = "Piano Roll"
    case mixer = "Mixer"
    var icon: String {
        switch self {
        case .arrangement: "rectangle.split.3x1"
        case .piano: "pianokeys"
        case .mixer: "slider.vertical.3"
        }
    }
}
enum Panel: Identifiable, Equatable {
    case instruments(String?)
    case library
    case harmony(Int)
    case inspector, options, save, name, capture, input, guide
    var id: String { String(describing: self) }
}
struct Message: Identifiable {
    let id = UUID()
    let title: String
    let error: Bool
}
@MainActor @Observable
final class Monitor {
    var position: Double = 0
    var levels = [Float](repeating: 0, count: 66)
    var input = InputMeter().peaks
    var countdown = 0
    var recordingSeconds: Double = 0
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
struct ClipKey: Hashable {
    let id: UUID
    // Copy-on-write PCM protects against two different projects reusing a take ID.
    // Hash only its stable ID. Equality also compares the actual data.
    let source: Data
    let originalTempo: Double
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
    let start, bpm, bar: Double
    let frames: Int
    let style: VocalStyle
    let chords: [String]
    init(_ take: Recording, _ session: Session) {
        source = take.source
        originalTempo = take.sourceBPM
        id = take.id
        start = take.start
        bpm = session.bpm
        frames = session.frames
        style = take.style
        bar = session.meter.bar
        chords = take.style == .choir ? session.chords : []
    }
}
actor ClipLibrary {
    private var prepared: [ClipKey: NativeClip] = [:]
    func clips(_ song: Session) throws -> [String: NativeClip] {
        var next = [ClipKey: NativeClip]()
        var result = [String: NativeClip]()
        for t in song.tracks {
            guard let take = t.take else { continue }
            try Task.checkCancellation()
            let key = ClipKey(take, song)
            if let clip = prepared[key] ?? next[key] {
                next[key] = clip
            } else {
                next[key] = try NativeClip(take, in: song)
            }
            result[t.id] = next[key]
        }
        try Task.checkCancellation()
        prepared = next
        return result
    }
}
private struct Snapshot {
    let session: Session
    let name: String
    let focus: String?
    let group: String?
    let time: Date
}

@MainActor @Observable
final class Studio {
    private(set) var song: Session
    private(set) var revision: UInt64 = 1
    var selected: String?
    var selectedNotes = Set<UUID>()
    var tab: WorkspaceTab = .arrangement
    var panel: Panel?
    var inspector = false
    var masterInspector = false
    var immersive = false
    var stageHidden = false
    var tracksHidden = true
    var editorVisible = false
    func focusComposer() {
        stageHidden = false
        immersive = false
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(75))
            self?.promptFocus &+= 1
        }
    }
    func toggleEditor() {
        editorVisible.toggle()
        if !editorVisible { stageHidden = false }
    }
    func reveal(_ mode: WorkspaceTab) {
        tab = mode
        editorVisible = true
        immersive = false
    }
    func collapse() {
        tracksHidden = true
        editorVisible = false
        inspector = false
        stageHidden = false
        masterInspector = false
        panel = nil
    }
    var editorHeight: CGFloat = 254
    var lens = Lens()
    var focusLens = false
    var hoverNote: StageHit?
    var quantize: Double = 0.25
    var snap = true
    var noteLength: Double = 0.5
    var pen = false
    var zoom: CGFloat = 1
    var loop = true { didSet { if !recordingTake { device?.setLoop(loop) } } }
    var click = false { didSet { if microphone?.countingIn != true { device?.click(click) } } }
    private(set) var engineReady = false
    private(set) var loadingInstruments = false
    private var playRequested = false
    var transportActive: Bool { playing || playRequested }
    var playing = false
    var processingTakes = false
    var notice: Message?
    var document: URL?
    var dirty = false
    var saved = true
    var recoveryBlocked = false
    @ObservationIgnored var pristine: Session?
    var prompt = ""
    var promptFocus: UInt = 0
    var composing = false
    var subject: String?
    #if DEBUG
        @ObservationIgnored var completedTestCommands = 0
    #endif
    var microphoneID = UserDefaults.standard.string(forKey: "microphone") ?? "" {
        didSet { if !testing { UserDefaults.standard.set(microphoneID, forKey: "microphone") } }
    }
    var exportProgress: Double?
    var exportLabel = ""
    var captureMode: CaptureMode?
    var recordingTake: Bool { captureMode != nil && captureMode != .command }
    var lastTake: DryTake?
    var continuous = false
    var processingSpeech = false
    var voiceQueue = [SpokenRequest]()
    var transcript = ""
    var midiSources = 0
    var recordMIDI = false
    var followChords = false
    var inputCorrection = UserDefaults.standard.double(forKey: "inputCorrection") {
        didSet { if !testing { UserDefaults.standard.set(inputCorrection, forKey: "inputCorrection") } }
    }
    var monitor = Monitor()
    let testing: Bool
    let clipLibrary = ClipLibrary()
    @ObservationIgnored var playback: Playback?
    @ObservationIgnored var bank: SoundBank?
    @ObservationIgnored var device: AudioDevice?
    @ObservationIgnored private var clipMap: [String: NativeClip] = [:]
    @ObservationIgnored private var preparing: [String: ClipKey]?
    @ObservationIgnored private var clipSignature: [String: ClipKey] = [:]
    @ObservationIgnored private var before: [Snapshot] = []
    @ObservationIgnored private var after: [Snapshot] = []
    @ObservationIgnored private var taken: URL?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var notifier: Task<Void, Never>?
    @ObservationIgnored private var prepare: Task<Void, Never>?
    @ObservationIgnored private var captures: [NSObjectProtocol] = []
    @ObservationIgnored var autosave: Task<Void, Never>?
    @ObservationIgnored var editJob: Task<Void, Never>?
    @ObservationIgnored var exporting: Task<Void, Never>?
    @ObservationIgnored var importJob: Task<Void, Never>?
    @ObservationIgnored var speechJob: Task<Void, Never>?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var microphone: Microphone?
    @ObservationIgnored var keyboard: Keyboard?
    @ObservationIgnored var projectScreen: NSWindow?
    @ObservationIgnored var clipboard: [Note] = []
    @ObservationIgnored private var preview: [Int: UUID] = [:]
    @ObservationIgnored private var lastTap = [Date]()
    @ObservationIgnored var loadingProject = false
    @ObservationIgnored var inFlightGeneration = UUID()

    init(testing: Bool = false) {
        self.testing = testing
        self.song = Sessions.opening
        self.selected = song.tracks.first?.id
        self.pristine = song
    }
    var track: Track? { song.tracks.first(where: { $0.id == selected }) }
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
    var readyForEdit: Bool { !processingTakes && !loadingProject }

    func boot() {
        if !testing { reopen() }
        loadInstruments()
        let pulse = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(pulse, forMode: .common)
        timer = pulse
        if !testing { keyboard = Keyboard(studio: self) }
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
                self.device = device
                if self.monitor.position > 0 {
                    device.seek(frame: Int((self.monitor.position * self.song.framesPerBeat).rounded()))
                }
                let play = Playback(device)
                self.playback = play
                self.schedule()
                device.setLoop(self.loop)
                device.click(self.click)
                self.engineReady = true
                self.loadingInstruments = false
                self.registerAudio()
                try play.start(silent: self.testing)
                self.resumePendingPlay()
            } catch {
                self?.loadingInstruments = false
                self?.playRequested = false
                self?.fail(error)
            }
        }
    }
    private func registerAudio() {
        let config = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, let playback = self.playback, !playback.running else { return }
                do { try playback.start(silent: self.testing) } catch {
                    self.pause()
                    self.fail(error)
                }
            }
        }
        captures.append(config)
    }
    func shutdown() {
        for observer in captures { NotificationCenter.default.removeObserver(observer) }
        timer?.invalidate()
        cancelCommand()
        exporting?.cancel()
        prepare?.cancel()
        keyboard?.disconnect()
        playback?.stop()
        autosave?.cancel()
    }
    private func tick() {
        device?.collect()
        if playing && device?.playing == false {
            keyboard?.releaseAll()
            recordMIDI = false
            playing = false
            monitor.position = 0
        }
        monitor.sample(device, framesPerBeat: song.framesPerBeat, playing: playing)
        if let mic = microphone { mic.update() }
    }
    func schedule() {
        let newMap = Dictionary(
            uniqueKeysWithValues: song.tracks.compactMap { track in
                track.take.map { (track.id, ClipKey($0, song)) }
            })
        if newMap == clipSignature {
            prepare?.cancel()
            prepare = nil
            preparing = nil
            processingTakes = false
            do {
                try device?.update(song, clips: clipMap)
                resumePendingPlay()
            } catch {
                playRequested = false
                fail(error)
            }
            return
        }
        guard preparing != newMap else { return }
        prepare?.cancel()
        preparing = newMap
        let current = song
        processingTakes = true
        prepare = Task { [weak self, clipLibrary] in
            do {
                let map = try await clipLibrary.clips(current)
                guard let self, !Task.isCancelled else { return }
                self.clipMap = map
                self.clipSignature = newMap
                try self.device?.update(self.song, clips: map)
                self.processingTakes = false
                self.prepare = nil
                self.preparing = nil
                self.resumePendingPlay()
            } catch {
                if !Task.isCancelled, let self {
                    self.processingTakes = false
                    self.prepare = nil
                    self.preparing = nil
                    self.playRequested = false
                    // A broken recording must never leave the old project's audio playing.
                    let usable = self.clipMap.filter { newMap[$0.key] == self.clipSignature[$0.key] }
                    do { try self.device?.update(self.song, clips: usable) } catch { self.stop() }
                    self.fail(error)
                }
            }
        }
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
        masterInspector = false
    }
    func inspect(_ id: String?) {
        if let id { select(id) } else { masterInspector = true }
        inspector = true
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
        !(recordingTake || recordMIDI)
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
        if tab == .piano && (track?.isAudio != false) { tab = .arrangement }
        if !selectedNotes.isEmpty {
            selectedNotes.formIntersection(Set(track?.notes.map(\.id) ?? []))
        }
        if previous.meter != session.meter || previous.bars != session.bars {
            monitor.position = min(monitor.position, max(0, session.beats - 0.01))
        }
        revision &+= 1
        dirty = pristine != session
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
        cancelCommand()
        importJob?.cancel()
        pause()
        seek(0)
        inFlightGeneration = UUID()
        before.removeAll()
        after.removeAll()
        lastTake = nil
        subject = nil
        selectedNotes = []
        tab = .arrangement
        zoom = 1
        hoverNote = nil
        collapse()
        pen = false
        immersive = false
        focusLens = false
        prompt = ""
        transcript = ""
        notice = nil
        prepare?.cancel()
        preparing = nil
        prepare = nil
        clipSignature = [:]
        clipMap = [:]
        processingTakes = false
        song = session
        if session.tracks.contains(where: \.isAudio) {
            do { try device?.update(session) } catch { fail(error) }
        }
        selected = song.tracks.first?.id
        revision &+= 1
        document = url
        schedule()
        dirty = modified
        pristine = modified ? nil : session
        if !restored { queueRecovery() }
    }
    func toggle() { if transportActive { pause() } else { play() } }
    private func resumePendingPlay() {
        if playRequested && engineReady && !processingTakes { play() }
    }
    func play() {
        guard !playing else { return }
        guard engineReady, let playback, !processingTakes else {
            playRequested = true
            loadInstruments()
            return
        }
        playRequested = false
        do {
            if !playback.running { try playback.start(silent: testing) }
            device?.playing = true
            playing = true
        } catch { fail(error) }
    }
    func finishTake() {
        if recordingTake {
            continuous = false
            microphone?.stop()
        }
    }
    func pause() {
        playRequested = false
        finishTake()
        keyboard?.releaseAll()
        device?.playing = false
        playing = false
        recordMIDI = false
    }
    func stop() {
        pause()
        seek(0)
    }
    func seek(_ beat: Double, countIn: Bool = false) {
        if !countIn {
            finishTake()
            keyboard?.releaseAll()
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
        let bpm = (Double(lastTap.count - 1) * 60 / now.timeIntervalSince(first)).rounded().clamped(30, 260)
        edit("tap tempo", group: "bpm") { $0.bpm = bpm }
    }
    func audition(
        _ sound: Instrument, pitch: Int? = nil, velocity: Int = 90, duration: Double = 0.46, samples: Bool = true
    ) {
        let p = pitch ?? (sound.isKit ? 36 : sound.typicalKey)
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
        panel = nil
    }
    func duplicate(_ id: String) {
        guard let index = song.index(id) else { return }
        var copy = song.tracks[index]
        copy.id = song.nextID()
        copy.name = String(copy.name.prefix(123)) + " copy"
        copy.color = song.tracks.count
        copy.notes = copy.notes.map { $0.copied(at: $0.at) }
        edit("duplicate track") { $0.tracks.insert(copy, at: index + 1) }
        if song.index(copy.id) != nil { select(copy.id) }
    }
    func remove(_ id: String) { edit("delete track") { s in s.tracks.removeAll { $0.id == id } } }
}
