import AVFoundation
import CStudio
import Foundation
import Synchronization

/// A read-only native bank. Players and export workers retain the same PCM allocation.
package final class SoundBank: @unchecked Sendable {
    private struct Map: Decodable {
        struct Region: Decodable {
            let key, velocity, rr, offset, length, loop: UInt32
            let cents: Float
        }
        let sound: String
        let regions: [Region]
        var frames: Int { regions.reduce(0) { $0 + Int($1.length) } }

        func decode(_ instrument: Instrument) throws -> AVAudioPCMBuffer {
            let file = try AVAudioFile(forReading: Assets.url("Studio/\(sound).flac"))
            let format = file.processingFormat
            guard format.sampleRate == 44100, (1...2).contains(format.channelCount),
                file.length > 0, file.length <= 60_000_000,
                let buffer = AVAudioPCMBuffer(
                    pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length))
            else {
                throw StudioError.message("Could not allocate the \(instrument.name) sample bank.")
            }
            try file.read(into: buffer)
            guard buffer.frameLength == file.length else {
                throw StudioError.message("The \(instrument.name) sample bank is incomplete.")
            }
            return buffer
        }
    }
    private struct Queue {
        var maps: [Map]
        var count = 0
        var failure: (any Error)?
    }
    let raw: OpaquePointer
    package private(set) var sampleCount = 0

    package init(loadSamples: Bool = true) throws {
        raw = orb_bank_create()
        guard loadSamples else { return }
        let maps = try JSONDecoder().decode([Map].self, from: Data(contentsOf: Assets.url("Studio/Bank.json")))
        // Start the longest takes first. Each worker owns a decoder and a single
        // temporary PCM buffer. Only the copy into the unique native bank is serial.
        let queue = Mutex(Queue(maps: maps.sorted { $0.frames < $1.frames }))
        DispatchQueue.concurrentPerform(iterations: min(maps.count, 4)) { _ in
            while let map = queue.withLock({ $0.failure == nil ? $0.maps.popLast() : nil }) {
                do {
                    try autoreleasepool {
                        guard let instrument = Catalog.byID[map.sound] else {
                            throw StudioError.message("Unknown sample map.")
                        }
                        let buffer = try map.decode(instrument)
                        let zones = map.regions.map { r in
                            SampleZone(
                                key: r.key, velocity: r.velocity, rr: r.rr, offset: r.offset, length: r.length,
                                loop: r.loop, cents: r.cents)
                        }
                        try queue.withLock { state in
                            guard let f = buffer.floatChannelData,
                                orb_bank_add(
                                    self.raw, UInt32(instrument.index), f[0],
                                    buffer.format.channelCount > 1 ? f[1] : nil,
                                    buffer.frameLength, zones, UInt32(zones.count))
                            else {
                                throw StudioError.message("The \(instrument.name) sample bank is incomplete.")
                            }
                            state.count += zones.count
                        }
                    }
                } catch {
                    queue.withLock { if $0.failure == nil { $0.failure = error } }
                }
            }
        }
        sampleCount = try queue.withLock {
            if let error = $0.failure { throw error }
            return $0.count
        }
    }
    deinit { orb_bank_free(raw) }
}

package struct PlayedNote: Sendable {
    package let note: Note
    package let frame, length, seed: UInt32
    package let velocity: Float
    func native(points: inout [ExpressionPoint]) -> ScoreEvent {
        let start = UInt32(points.count)
        if let values = note.expression {
            for sample in values { points.append(ExpressionPoint(cents: sample.cents, pressure: sample.pressure)) }
        }
        return ScoreEvent(
            frame: frame, length: length, pitch: UInt32(note.pitch), seed: seed, velocity: velocity,
            point_start: start, point_count: UInt32(points.count) - start)
    }
}
extension Session {
    package func performance(_ track: Track) -> [PlayedNote] {
        let span = framesPerBeat
        let total = frames
        let kit = track.instrument.isKit
        let grid = 4 / Double(swingGrid)
        let identity = track.identity
        return track.notes.enumerated()
            .map { i, n in
                var seed = identity &+ UInt32(truncatingIfNeeded: i) &* 0x9E37_79B9
                seed ^= seed >> 16
                seed &*= 0x7feb_352d
                seed ^= seed >> 15
                let noise = Double(seed & 65535) / 32767.5 - 1
                let subdivisions = n.at / grid
                let late =
                    (subdivisions.rounded().truncatingRemainder(dividingBy: 2) == 1
                        && abs(subdivisions - subdivisions.rounded()) < 0.0001)
                let swingOffset = late ? grid * swing / 3 : 0
                let loose = kit && n.pitch == 36 ? 0.0016 : 0.014
                let behind = kit && n.pitch == 38 ? 0.009 : 0
                let shift = humanize * (loose * noise + behind)
                let t = Int(((n.at + swingOffset) * span + shift * 48000).rounded()).clamped(0, total - 1)
                let vel = (Double(n.velocity) / 127 * (1 + humanize * 0.085 * noise)).clamped(0.005, 1)
                return PlayedNote(
                    note: n, frame: UInt32(t), length: UInt32(max(1, (span * n.length).rounded())), seed: seed,
                    velocity: Float(vel))
            }
            .sorted { $0.frame == $1.frame ? $0.note.pitch < $1.note.pitch : $0.frame < $1.frame }
    }
}

extension Track {
    fileprivate var identity: UInt32 { id.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 } }
    fileprivate func settings(audible: Bool) -> StripSettings {
        let flags: UInt32 = (samples ? 1 : 0) | (instrument.isKit ? 2 : 0) | (instrument.family == "Basses" ? 4 : 0)
        let trim = take?.trimDB.map { pow(10, $0 / 20) } ?? 1
        return StripSettings(
            identity: identity, sound: UInt32(instrument.index), flags: flags,
            level: audible ? Float(level * level * 1.25 * trim) : 0, pan: Float(pan), tone: Float(tone),
            reverb: Float(reverb), delay: Float(delay), attack: Float(attack), release: Float(release),
            touch: Float(touch), motion: Float(motion), rotary: Float(rotary), phaser: Float(phaser),
            low: Float(low), high: Float(high), width: Float(width), drive: Float(drive))
    }
}

package final class NativeClip: @unchecked Sendable {
    let raw: OpaquePointer
    package init(samples: [Float], right: [Float]? = nil, start: Int = 0) throws {
        guard !samples.isEmpty, samples.count <= 115_200_000, start >= 0,
            right == nil || right?.count == samples.count
        else { throw StudioError.message("Invalid audio clip.") }
        let count = UInt32(samples.count)
        let offset = UInt32(clamping: start)
        let ptr = (right ?? [])
            .withUnsafeBufferPointer { channel in
                orb_clip_create(samples, channel.isEmpty ? nil : channel.baseAddress, count, offset)
            }
        guard let ptr else { throw StudioError.message("Cannot prepare audio clip.") }
        raw = ptr
    }
    package convenience init(_ take: Recording, in song: Session) throws {
        let pcm = try Singing.prepare(take, in: song)
        try self.init(samples: pcm.left, right: pcm.right, start: pcm.start)
    }
    deinit { orb_clip_free(raw) }
}

/// The writer prepares a complete, validated plan. The Rust side retires the
/// previous score on the writer's queue, after the audio callback has let it go.
package final class AudioDevice: @unchecked Sendable {
    package static var engineDigest: String { String(cString: orb_engine_digest()) }
    private let raw: OpaquePointer
    private final class Plan: @unchecked Sendable {
        let session: Session
        let pointer: OpaquePointer
        init(_ value: Session, _ raw: OpaquePointer) {
            session = value
            pointer = orb_score_snapshot(raw)
        }
        deinit { orb_score_free(pointer) }
    }
    // Only the writer uses this gate. Rendering never reads it.
    private let cache = Mutex<Plan?>(nil)
    package init(bank: SoundBank) { raw = orb_device_create(bank.raw) }
    deinit { orb_device_free(raw) }
    package func update(_ session: Session, clips: [String: NativeClip] = [:]) throws {
        try cache.withLock { previous in
            let reusable = previous.flatMap { session.hasSameTiming(as: $0.session) ? $0 : nil }
            let info = ScoreSettings(
                length: UInt32(session.frames), numerator: UInt32(session.meter.numerator),
                denominator: UInt32(session.meter.denominator), bpm: Float(session.bpm),
                master: Float(session.master), duck: Float(session.duck))
            guard let score = orb_score_create(info) else {
                throw StudioError.message("Cannot prepare the transport.")
            }
            let solo = session.hasSolo
            for (i, t) in session.tracks.enumerated() {
                let active = !t.mute && (!solo || t.solo)
                let strip = t.settings(audible: active)
                let clip = clips[t.id]?.raw
                if let reusable, reusable.session.tracks.indices.contains(i) {
                    let prior = reusable.session.tracks[i]
                    if prior.id == t.id && prior.sound == t.sound && prior.notes == t.notes,
                        orb_score_reuse(score, strip, reusable.pointer, UInt32(i), clip)
                    {
                        continue
                    }
                }
                var points = [ExpressionPoint]()
                let events = session.performance(t).map { $0.native(points: &points) }
                guard
                    orb_score_append(score, strip, events, UInt32(events.count), points, UInt32(points.count), clip)
                else {
                    orb_score_free(score)
                    throw StudioError.message("Cannot play \(t.name).")
                }
            }
            previous = Plan(session, score)
            orb_publish(raw, score)
        }
    }
    package var playing: Bool {
        get { orb_playing(raw) }
        set { orb_play(raw, newValue) }
    }
    package func setLoop(_ value: Bool) { orb_loop(raw, value) }
    package func click(_ value: Bool) { orb_click(raw, value) }
    package func seek(frame: Int) { orb_seek(raw, UInt32(clamping: frame)) }
    package var frame: Int { Int(orb_position(raw)) }
    package static var latency: Int { Int(orb_latency()) }
    package func peak(_ index: Int) -> Float { orb_meter(raw, UInt32(index)) }
    package func collect() { orb_collect(raw) }
    package func key(_ note: Int, velocity: Int, instrument: Instrument, samples: Bool = true) {
        orb_key(
            raw, UInt32(instrument.index), UInt32(note.clamped(0, 127)), UInt32(velocity.clamped(0, 127)), samples)
    }
    /// Only call on a dedicated offline device. A live device is driven by Core Audio.
    package func render(_ left: inout [Float], _ right: inout [Float], count: Int) {
        precondition(count <= min(left.count, right.count))
        orb_render(raw, &left, &right, UInt32(count))
    }
    func renderStems(_ tap: OpaquePointer, count: Int) throws {
        guard orb_stems_render(raw, tap, UInt32(count)) else {
            throw StudioError.message("The stem layout did not match the session.")
        }
    }
    package var transportStart: Double? {
        let host = orb_transport_host(raw)
        return host > 0 ? AVAudioTime.seconds(forHostTime: host) : nil
    }
    package func supply(
        _ stamp: UnsafePointer<AudioTimeStamp>, frames: AVAudioFrameCount,
        into buffer: UnsafeMutablePointer<AudioBufferList>
    ) -> OSStatus {
        let list = UnsafeMutableAudioBufferListPointer(buffer)
        guard list.count == 2, let l = list[0].mData, let r = list[1].mData else { return kAudio_ParamError }
        let host = stamp.pointee.mFlags.contains(.hostTimeValid) ? stamp.pointee.mHostTime : 0
        orb_render_at(
            raw, l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self), frames, host)
        return noErr
    }
    func makeSource() -> AVAudioSourceNode {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        return AVAudioSourceNode(format: format) { @Sendable [self] _, stamp, frames, buffer in
            supply(stamp, frames: frames, into: buffer)
        }
    }
}

@MainActor
package final class Playback {
    private let engine = AVAudioEngine()
    private let source: AVAudioSourceNode
    package let device: AudioDevice
    package var running: Bool { engine.isRunning }
    package var latency: Int {
        let seconds = engine.outputNode.presentationLatency
        return AudioDevice.latency + Int((seconds.clamped(0, 1.5) * 48000).rounded())
    }
    package init(_ device: AudioDevice) {
        self.device = device
        source = device.makeSource()
        engine.attach(source)
        engine.connect(
            source, to: engine.mainMixerNode,
            format: AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2))
    }
    package func start(silent: Bool = false) throws {
        guard !engine.isRunning else { return }
        guard engine.outputNode.outputFormat(forBus: 0).channelCount > 0 else {
            throw StudioError.message("Connect an audio output and press Play.")
        }
        engine.mainMixerNode.outputVolume = silent ? 0 : 1
        engine.prepare()
        try engine.start()
    }
    package func stop() { engine.stop() }
}

package struct RenderedAudio: Sendable {
    package init(left: [Float], right: [Float]) {
        self.left = left
        self.right = right
    }
    package var left, right: [Float]
    package var frames: Int { left.count }
    package var duration: Double { Double(frames) / 48000 }
    package func write(to url: URL) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        let file = try AVAudioFile(
            forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw StudioError.message("Out of memory while writing audio.")
        }
        for i in stride(from: 0, to: frames, by: 8192) {
            try Task.checkCancellation()
            let n = min(frames - i, 8192)
            buffer.frameLength = AVAudioFrameCount(n)
            left.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress! + i, count: n) }
            right.withUnsafeBufferPointer {
                buffer.floatChannelData![1].update(from: $0.baseAddress! + i, count: n)
            }
            try file.write(from: buffer)
        }
    }
}
