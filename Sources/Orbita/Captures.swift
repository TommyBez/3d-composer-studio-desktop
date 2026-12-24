import Foundation
import Music

struct SpokenRequest {
    let pcm: [Float]
    let recognition: Task<String, Error>
}

/// Finds spoken commands in the input and starts transcribing each one while it is still being said.
@MainActor
final class CommandCapture {
    enum Progress { case listening, finished, timedOut }
    private let partial: (String) -> Void
    private var gate = SpeechGate()
    private var encoder = SpeechEncoder()
    private var phrase = UUID()
    private var pipe: AsyncStream<Data>.Continuation?
    private var speech: Task<String, Error>?

    init(partial: @escaping (String) -> Void) { self.partial = partial }

    func hear(_ input: SpeechActivity.Packet, continuous: Bool) -> Progress {
        let packet = gate.process(input.samples, probability: input.probability, continuous: continuous)
        if packet.timedOut { return .timedOut }
        if !packet.data.isEmpty {
            if packet.opening { openStream() }
            pipe?.yield(encoder.encode(packet.data))
        }
        return packet.finished ? .finished : .listening
    }
    private func openStream() {
        let (source, sink) = AsyncStream<Data>.makeStream()
        pipe = sink
        let token = phrase
        speech = Task { [weak self] in
            try await Gateway.transcribe(source) { [weak self] text in
                Task { @MainActor in
                    guard let self, self.phrase == token else { return }
                    self.partial(text)
                }
            }
        }
    }
    /// Closes the current phrase, or drops it when it is too short to be a command.
    func finish() -> SpokenRequest? {
        let pcm = gate.finish()
        let recognition = speech
        pipe?.finish()
        speech = nil
        pipe = nil
        phrase = UUID()
        encoder = SpeechEncoder()
        guard pcm.count >= 4096, let recognition else {
            recognition?.cancel()
            return nil
        }
        return SpokenRequest(pcm: pcm, recognition: recognition)
    }
    func cancel() {
        phrase = UUID()
        pipe?.finish()
        speech?.cancel()
    }
}

/// Collects a sung part from the downbeat after the count-in to the end of the loop.
@MainActor
final class TakeCapture {
    let mode: CaptureMode
    /// The track selected when the first audio arrived.
    private(set) var track: String?
    private(set) var started = false
    private(set) var samples = [Float]()
    private var countIn: CountIn?
    private var frameLimit = 0

    init(mode: CaptureMode) { self.mode = mode }

    var isCountingIn: Bool { started && countIn?.ready != true }
    var beatsLeft: Int { countIn?.beatsLeft ?? 0 }

    func start(_ score: Session, on track: String?) {
        started = true
        self.track = track
        frameLimit = min(score.frames, Recording.maxFrames)
    }
    func count(_ countIn: CountIn) { self.countIn = countIn }
    /// True once the take fills the loop.
    func append(_ buffer: [Float], host: Double?, outputHost: Double?) -> Bool {
        let skip = countIn?.skip(frames: buffer.count, inputHost: host, outputHost: outputHost) ?? 0
        guard !isCountingIn else { return false }
        samples.append(contentsOf: buffer.dropFirst(skip))
        guard samples.count >= frameLimit else { return false }
        samples.removeLast(samples.count - frameLimit)
        return true
    }
}
