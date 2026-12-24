package struct PlayedNote: Sendable {
    package let note: Note
    package let frame, length, seed: UInt32
    package let velocity: Float
}
extension Session {
    /// Compares everything `performance` reads from the session, and the bar
    /// layout. Players keep the events of an unchanged track by this test.
    package func hasSameTiming(as other: Self) -> Bool {
        bpm == other.bpm && meter == other.meter && bars == other.bars && swing == other.swing
            && swingGrid == other.swingGrid && humanize == other.humanize
    }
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
                let loose = kit && n.pitch == Catalog.kick ? 0.0016 : 0.014
                let behind = kit && n.pitch == Catalog.snare ? 0.009 : 0
                let shift = humanize * (loose * noise + behind)
                let t = Int(((n.at + swingOffset) * span + shift * Double(Self.rate)).rounded())
                    .clamped(0, total - 1)
                let vel = (Double(n.velocity) / 127 * (1 + humanize * 0.085 * noise)).clamped(0.005, 1)
                return PlayedNote(
                    note: n, frame: UInt32(t), length: UInt32(max(1, (span * n.length).rounded())), seed: seed,
                    velocity: Float(vel))
            }
            .sorted { $0.frame == $1.frame ? $0.note.pitch < $1.note.pitch : $0.frame < $1.frame }
    }
}

extension Track {
    /// Compares everything `performance` reads from the track.
    package func playsSameNotes(as other: Self) -> Bool {
        id == other.id && sound == other.sound && notes == other.notes
    }
    /// Seeds the humanization of its notes and names its strip in the engine.
    var identity: UInt32 { id.utf8.reduce(2_166_136_261) { ($0 ^ UInt32($1)) &* 16_777_619 } }
}
