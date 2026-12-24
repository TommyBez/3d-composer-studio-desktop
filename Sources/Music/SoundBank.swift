import AVFoundation
import CStudio
import Foundation
import Synchronization

package final class SoundBank: @unchecked Sendable {
    private struct Map: Decodable {
        struct Region: Decodable {
            let key, velocity, offset, length, loop: UInt32
            let cents: Float
        }
        let sound: String
        let regions: [Region]
        var frames: Int { regions.reduce(0) { $0 + Int($1.length) } }

        func decode(_ instrument: Instrument) throws -> AVAudioPCMBuffer {
            let file = try AVAudioFile(forReading: Assets.url("Studio/\(sound).flac"))
            let format = file.processingFormat
            guard format.sampleRate == Double(ORB_BANK_RATE), (1...2).contains(format.channelCount),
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
                                key: r.key, velocity: r.velocity, offset: r.offset, length: r.length,
                                loop_at: r.loop, cents: r.cents)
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
