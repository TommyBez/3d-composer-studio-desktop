import CoreMIDI
import Foundation
import Music

@MainActor
final class Keyboard {
    private weak var studio: Studio?
    private var client = MIDIClientRef(), port = MIDIPortRef()
    private var connected = Set<MIDIEndpointRef>()
    private var notes = [Int: (track: String, beat: Double, velocity: Int, sound: Instrument, armed: Bool)]()
    private var deferred = Set<Int>()
    private var sustain = false
    private var batch = UUID()
    private var lastTime = Date.distantPast
    init(studio: Studio) {
        self.studio = studio
        guard !studio.testing else { return }
        let status = MIDIClientCreateWithBlock("Orbita" as CFString, &client) { [weak self] notification in
            if notification.pointee.messageID == .msgSetupChanged {
                Task { @MainActor in self?.connect() }
            }
        }
        guard status == noErr else { return }
        let result = MIDIInputPortCreateWithProtocol(client, "Play a track" as CFString, ._1_0, &port) {
            [weak self] events, _ in
            guard let self else { return }
            withExtendedLifetime(self) {
                MIDIEventListForEachEvent(
                    events,
                    { context, _, message in
                        guard let context, message.type.rawValue == 2 else { return }
                        let board = Unmanaged<Keyboard>.fromOpaque(context).takeUnretainedValue()
                        let data = message.channelVoice1
                        let status = data.status.rawValue
                        let note = Int(data.note.number)
                        let velocity = Int(data.note.velocity)
                        if status == 8 || status == 9 {
                            let amount = status == 8 ? 0 : velocity
                            Task { @MainActor in board.perform(note, velocity: amount) }
                        } else if status == 11 && data.controlChange.index == 64 {
                            let on = data.controlChange.data >= 64
                            Task { @MainActor in board.pedal(on) }
                        }
                    }, Unmanaged.passUnretained(self).toOpaque())
            }
        }
        if result == noErr { connect() }
    }
    private func connect() {
        guard port != 0 else { return }
        let current = Set((0..<MIDIGetNumberOfSources()).map { MIDIGetSource($0) })
        if !connected.isSubset(of: current) { releaseAll() }
        for src in connected.subtracting(current) { MIDIPortDisconnectSource(port, src) }
        connected.formIntersection(current)
        for src in current.subtracting(connected) where src != 0 {
            if MIDIPortConnectSource(port, src, nil) == noErr { connected.insert(src) }
        }
        studio?.midiSources = connected.count
    }
    func disconnect() {
        releaseAll()
        if port != 0 {
            MIDIPortDispose(port)
            port = 0
        }
        if client != 0 {
            MIDIClientDispose(client)
            client = 0
        }
    }
    func pedal(_ on: Bool) {
        sustain = on
        if !on {
            for key in deferred { perform(key, velocity: 0) }
            deferred = []
        }
    }
    func releaseAll() {
        sustain = false
        deferred = []
        for key in Array(notes.keys) { perform(key, velocity: 0) }
    }
    func perform(_ key: Int, velocity: Int) {
        guard let studio, let device = studio.device else { return }
        if velocity == 0 && sustain {
            deferred.insert(key)
            return
        }
        deferred.remove(key)
        let song = studio.song
        let current = Double(device.frame) / song.framesPerBeat
        if let n = notes.removeValue(forKey: key) {
            device.key(key, velocity: 0, instrument: n.sound)
            if n.armed {
                let elapsed = current < n.beat ? current + song.beats - n.beat : current - n.beat
                let snapped = studio.grid > 0 ? (n.beat / studio.grid).rounded() * studio.grid : n.beat
                let at = snapped.truncatingRemainder(dividingBy: song.beats)
                if Date().timeIntervalSince(lastTime) > 2 { batch = UUID() }
                lastTime = Date()
                studio.editTrack(n.track, "MIDI recording", group: batch.uuidString) { t in
                    let note = Note(at, key, max(0.035, min(elapsed, song.beats)), n.velocity)
                    t.notes.append(note)
                    t.notes.sort(by: Note.order)
                }
            }
        }
        guard velocity > 0, let t = studio.track, !t.isAudio else { return }
        notes[key] = (t.id, current, velocity, t.instrument, studio.recordMIDI && studio.playing)
        device.key(key, velocity: velocity, instrument: t.instrument, samples: t.samples)
    }
}
