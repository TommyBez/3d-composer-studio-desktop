import Foundation

/// Endpoint detection applies only to spoken commands. Sung and dry audio
/// always run from the count-in to the end of the loop, rests included.
package struct SpeechGate: Sendable {
    package struct Packet: Sendable {
        package var opening = false
        package var data: ArraySlice<Float> = []
        package var finished = false
        package var timedOut = false
    }
    private var pcm = [Float]()
    private var active = 0, silence = 0, waiting = 0
    private var start: Int?
    package init() {}
    package var speaking: Bool { start != nil }
    package mutating func process(_ input: [Float], probability: Float, continuous: Bool) -> Packet {
        guard !input.isEmpty else { return Packet() }
        let voice = probability >= (start == nil ? 0.55 : 0.32)
        let before = pcm.count
        pcm += input
        var packet = Packet()
        if start == nil {
            waiting += input.count
            active = voice ? active + input.count : 0
            if active >= 2 * SpeechActivity.frame {
                start = max(0, pcm.count - active - 14400)
                packet.opening = true
            } else {
                if pcm.count > 48000 { pcm = Array(pcm.suffix(19200)) }
                if !continuous && waiting >= 12 * 48000 { packet.timedOut = true }
                return packet
            }
        }
        let offset = start ?? 0
        packet.data = pcm[(packet.opening ? offset : before)...]
        silence = voice ? 0 : silence + input.count
        packet.finished =
            silence >= (continuous ? 17 : 21) * SpeechActivity.frame || pcm.count - offset >= 48_000 * 30
        return packet
    }
    package mutating func finish() -> [Float] {
        let captured = start.map { Array(pcm[$0...]) } ?? []
        pcm = []
        start = nil
        active = 0
        silence = 0
        waiting = 0
        return captured
    }
}
