import Foundation

/// The recognizer reads 16-bit little-endian mono.
package struct SpeechEncoder: Sendable {
    private var decimator = Decimator()
    package init() {}
    package mutating func encode(_ block: ArraySlice<Float>) -> Data {
        let words = decimator.push(Array(block))
            .map { Int16(($0.clamped(-1, 1) * 32767).rounded()).littleEndian }
        return words.withUnsafeBytes { Data($0) }
    }
}

extension Gateway {
    package static func transcribe(
        _ stream: AsyncStream<Data>,
        partial: @escaping @Sendable (String) -> Void = { _ in }
    ) async throws -> String {
        let key = try Credentials.resolve()
        let endpoint = URL(
            string:
                "wss://ai-gateway.vercel.sh/v4/ai/transcription-model?ai-model-id=google/gemini-transcribe-live-1")!
        let socket = session.webSocketTask(
            with: endpoint, protocols: ["ai-gateway-transcription.v1", "ai-gateway-auth." + key])
        socket.maximumMessageSize = 1_048_576
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        return try await withTaskCancellationHandler {
            try await socket.send(
                .string(
                    #"{"type":"transcription-stream.start","inputAudioFormat":{"type":"audio/pcm","rate":\#(Decimator.rate)}}"#
                ))
            return try await withThrowingTaskGroup(of: String?.self) { tasks in
                tasks.addTask {
                    for await packet in stream {
                        try Task.checkCancellation()
                        for i in stride(from: 0, to: packet.count, by: 32_000) {
                            try await socket.send(.data(packet.subdata(in: i..<min(i + 32_000, packet.count))))
                        }
                    }
                    try await socket.send(.string(#"{"type":"transcription-stream.audio-done"}"#))
                    return nil
                }
                tasks.addTask {
                    try await Task.sleep(for: .seconds(55))
                    throw StudioError.message("Speech recognition timed out.")
                }
                tasks.addTask {
                    var transcript = ""
                    while !Task.isCancelled {
                        let data: Data
                        switch try await socket.receive() {
                        case .string(let value): data = Data(value.utf8)
                        case .data(let value): data = value
                        @unknown default: continue
                        }
                        guard let packet = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                            continue
                        }
                        switch packet["type"] as? String {
                        case "finish":
                            return (packet["text"] as? String ?? transcript)
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                        case "error":
                            throw StudioError.message(
                                "Voice recognition is unavailable. Type the command or try again.")
                        case "text-delta", "transcript.text.delta":
                            if let delta = packet["delta"] as? String ?? packet["text"] as? String {
                                transcript += delta
                                partial(transcript)
                            }
                        default: break
                        }
                    }
                    throw CancellationError()
                }
                defer {
                    tasks.cancelAll()
                    socket.cancel(with: .normalClosure, reason: nil)
                }
                while let result = try await tasks.next() {
                    if let text = result { return text }
                }
                throw StudioError.message("The voice connection closed before a response.")
            }
        } onCancel: {
            socket.cancel(with: .goingAway, reason: nil)
        }
    }
}
