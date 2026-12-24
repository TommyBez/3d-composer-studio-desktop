import AVFoundation
import CStudio
import Foundation
import Synchronization

extension PlayedNote {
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

extension Track {
    fileprivate func settings(audible: Bool) -> StripSettings {
        let trim = take?.trimDB.map { pow(10, $0 / 20) } ?? 1
        return StripSettings(
            identity: identity, sound: UInt32(instrument.index), samples: samples ? 1 : 0,
            level: audible ? Float(level * level * 1.25 * trim) : 0, pan: Float(pan), tone: Float(tone),
            reverb: Float(reverb), delay: Float(delay), attack: Float(attack), release: Float(release),
            touch: Float(touch), motion: Float(motion), rotary: Float(rotary), phaser: Float(phaser),
            low: Float(low), high: Float(high), width: Float(width), drive: Float(drive))
    }
}

/// The Rust side frees a replaced score on the queue of the writer, after the
/// audio callback has let it go.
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
    // Only writers take it. The audio callback must never wait.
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
            for (i, t) in session.tracks.enumerated() {
                let strip = t.settings(audible: session.audible(t))
                let clip = clips[t.id]?.raw
                if let reusable, reusable.session.tracks.indices.contains(i) {
                    let prior = reusable.session.tracks[i]
                    if prior.playsSameNotes(as: t),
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
    package static let meterCount = Int(ORB_METERS)
    package static let masterMeter = Int(ORB_MASTER_METER)
    /// Reading a meter resets it.
    package func masterPeaks() -> (left: Float, right: Float) {
        (peak(Self.masterMeter), peak(Self.masterMeter + 1))
    }
    package func collect() { orb_collect(raw) }
    package func key(_ note: Int, velocity: Int, instrument: Instrument, samples: Bool = true) {
        orb_key(
            raw, UInt32(instrument.index), UInt32(note.clamped(0, 127)), UInt32(velocity.clamped(0, 127)), samples)
    }
    /// Only call on a dedicated offline device. A live device is driven by Core Audio.
    package func render(_ left: inout [Float], _ right: inout [Float], count: Int) {
        precondition(count <= min(left.count, right.count))
        orb_render(raw, &left, &right, UInt32(count), 0)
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
        orb_render(
            raw, l.assumingMemoryBound(to: Float.self), r.assumingMemoryBound(to: Float.self), frames, host)
        return noErr
    }
    func makeSource() -> AVAudioSourceNode {
        let format = AVAudioFormat.studio(channels: 2)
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
        return AudioDevice.latency + Int((seconds.clamped(0, 1.5) * Double(Session.rate)).rounded())
    }
    package init(_ device: AudioDevice) {
        self.device = device
        source = device.makeSource()
        engine.attach(source)
        engine.connect(
            source, to: engine.mainMixerNode,
            format: .studio(channels: 2))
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
