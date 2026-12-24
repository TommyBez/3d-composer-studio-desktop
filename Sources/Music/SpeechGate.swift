package struct SpeechGate: Sendable {
    package struct Packet: Sendable {
        package var opening = false
        package var data: ArraySlice<Float> = []
        package var finished = false
        package var timedOut = false
    }
    private static let onset = 2 * SpeechActivity.frame
    private static let preroll = 14400  // 300 ms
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
            if active >= Self.onset {
                start = max(0, pcm.count - active - Self.preroll)
                packet.opening = true
            } else {
                if pcm.count > Session.rate { pcm = Array(pcm.suffix(Self.preroll + Self.onset)) }
                if !continuous && waiting >= 12 * Session.rate { packet.timedOut = true }
                return packet
            }
        }
        let offset = start ?? 0
        packet.data = pcm[(packet.opening ? offset : before)...]
        silence = voice ? 0 : silence + input.count
        packet.finished =
            silence >= (continuous ? 17 : 21) * SpeechActivity.frame || pcm.count - offset >= 30 * Session.rate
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
