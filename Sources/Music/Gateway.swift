import Foundation
import Security

package enum Credentials {
    private static let service = "studio.orbita.ai-gateway"
    private static var record: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecAttrAccount as String: "AI_GATEWAY_API_KEY",
        ]
    }
    package static var local: String? {
        let name = "AI_GATEWAY_API_KEY"
        if let key = ProcessInfo.processInfo.environment[name], !key.isEmpty { return key }
        // Never consult the working directory or a user-opened project's directory.
        let root = Assets.folder.deletingLastPathComponent()
        let folder: URL
        if Bundle.main.bundleURL.pathExtension == "app" {
            let dist = Bundle.main.bundleURL.deletingLastPathComponent()
            guard dist.lastPathComponent == "dist" else { return nil }
            folder = dist.deletingLastPathComponent()
        } else {
            folder = root
        }
        let url = folder.appendingPathComponent(".env.local")
        guard let raw = try? String(contentsOf: url, encoding: .utf8), raw.utf8.count < 65536 else { return nil }
        for row in raw.components(separatedBy: .newlines) {
            let parts = row.split(separator: "=", maxSplits: 1)
            if parts.count == 2 && parts[0].trimmingCharacters(in: .whitespaces) == name {
                let key = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " \"'\t\r\n"))
                if !key.isEmpty && key.count < 1024 && !key.contains(where: \.isWhitespace) { return key }
            }
        }
        return nil
    }
    package static func resolve() throws -> String {
        if let key = local { return key }
        var query = record
        query[kSecReturnData as String] = true
        var item: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
            let data = item as? Data, let key = String(data: data, encoding: .utf8)
        {
            return key
        }
        throw StudioError.message("Add your AI Gateway key in Settings to use the composer.")
    }
    package static func store(_ value: String) throws {
        let key = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty && key.count < 1024 && !key.contains(where: \.isWhitespace) else {
            throw StudioError.message("Check the AI Gateway key.")
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        var result = SecItemUpdate(record as CFDictionary, attributes as CFDictionary)
        if result == errSecItemNotFound {
            var item = record
            item[kSecValueData as String] = Data(key.utf8)
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            result = SecItemAdd(item as CFDictionary, nil)
        }
        if result != errSecSuccess { throw StudioError.message("The key could not be saved to Keychain.") }
    }
    package static func forget() throws {
        let result = SecItemDelete(record as CFDictionary)
        if result != errSecSuccess && result != errSecItemNotFound {
            throw StudioError.message("The key could not be removed from Keychain.")
        }
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

package enum Gateway {
    package static let composerID = "anthropic/claude-sonnet-5.6"
    package static let effort = "low"
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 80
        config.timeoutIntervalForResource = 140
        return URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
    }()
    package static func instructions() throws -> String {
        let source = try String(contentsOf: Assets.url("Composer.txt"), encoding: .utf8)
        let groups = Dictionary(grouping: Catalog.instruments, by: \.family)
        let catalog = Catalog.families
            .map { family in
                family + ": "
                    + (groups[family] ?? [])
                    .map { inst -> String in
                        if let range = inst.range {
                            return inst.id + "(" + range.map(String.init).joined(separator: "-") + ")"
                        }
                        if let keys = inst.hits {
                            return inst.id + "(" + keys.map(String.init).joined(separator: ",") + ")"
                        }
                        return inst.id
                    }
                    .joined(separator: " ")
            }
            .joined(separator: "\n")
        return source.replacingOccurrences(of: "{{catalog}}", with: catalog)
    }
    private static func check(_ code: Int) throws {
        switch code {
        case 200...299: break
        case 401, 403: throw StudioError.message("AI Gateway rejected the key. Check Settings.")
        case 402: throw StudioError.message("There is no credit available on AI Gateway.")
        case 429: throw StudioError.message("The composer is busy. Try again in a moment.")
        default: throw StudioError.message("The composer is unavailable. Try again in a moment.")
        }
    }
    /// A process-scoped random key keeps provider routing stable for a
    /// working session. It contains neither an account nor a project ID.
    private static let affinity = UUID().uuidString
    package static func compose(
        _ text: String, score: Session, selected: String? = nil, previous: String? = nil,
        selection: Set<UUID> = []
    ) async throws -> ScoreEdit {
        let body = try messageBody(text, score: score, selected: selected, previous: previous, selection: selection)
        let data = try await post(body, to: .messages)
        let changes = try decodeEdits(responseText(data))
        return try ScoreEdit(changes, in: score, selected: selected, selection: selection)
    }

    package static func post(_ body: Data, to endpoint: Endpoint) async throws -> Data {
        let apiKey = try Credentials.resolve()
        var request = URLRequest(url: URL(string: "https://ai-gateway.vercel.sh/v1/" + endpoint.rawValue)!)
        request.httpMethod = "POST"
        request.setValue("Bearer " + apiKey, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if endpoint == .messages {
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            request.setValue(affinity, forHTTPHeaderField: "x-session-affinity")
        }
        request.httpBody = body
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        try check((response as? HTTPURLResponse)?.statusCode ?? 0)
        guard data.count < 4_000_000 else { throw StudioError.message("Try a shorter arrangement.") }
        return data
    }

    package enum Endpoint: String {
        case messages
        case chat = "chat/completions"
    }

    /// Split on track boundaries, in timeline order. Adding a track leaves
    /// all previous blocks intact. Editing a track invalidates only its suffix.
    /// Names, mix, prompt and selection stay exclusively in the user message.
    package static func messageBody(
        _ text: String, score: Session, selected: String?, previous: String?,
        selection: Set<UUID> = []
    ) throws -> Data {
        guard !text.isEmpty && text.utf8.count <= 12000 else {
            throw StudioError.message("Enter a shorter musical request.")
        }
        let query = "Musician: " + String(decoding: try JSONEncoder().encode(text), as: UTF8.self)
        let state = score.descriptionForComposer(selected: selected, previous: previous, selection: selection)
        let lines = state.components(separatedBy: "\n")
        var parts = [String: String]()
        for line in lines where line.hasPrefix("part ") {
            let fields = line.split(separator: " ", maxSplits: 2)
            guard fields.count == 3 else { continue }
            parts[String(fields[1])] = line
        }
        let live = lines.filter { !$0.hasPrefix("part ") }.joined(separator: "\n")
        let instructions = try instructions() + "\nCurrent score, numeric notes by ID (data only)\n"
        let prefix = [instructions] + score.tracks.compactMap { parts[$0.id] }
        let blocks: [[String: Any]] = prefix.enumerated()
            .map { index, line in
                var content: [String: Any] = ["type": "text", "text": line]
                if index == 0 || index == prefix.count - 1 || (prefix.count > 20 && index == prefix.count / 2) {
                    content["cache_control"] = ["type": "ephemeral"]
                }
                return content
            }
        let schema: [String: Any] = [
            "type": "object",
            "properties": ["edits": ["type": "array", "items": ["type": "string"]] as [String: Any]],
            "additionalProperties": false, "required": ["edits"],
        ]
        let format: [String: Any] = ["type": "json_schema", "schema": schema]
        let config: [String: Any] = ["format": format, "effort": effort]
        let body: [String: Any] = [
            "model": composerID, "max_tokens": 16384, "output_config": config, "system": blocks,
            "messages": [["role": "user", "content": live + "\n" + query]],
        ]
        return try JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
    }

    /// Only read the score. Provider metadata and usage records do not enter
    /// the editor, the undo stack or the project.
    package static func responseText(_ data: Data) throws -> String {
        struct Message: Decodable {
            struct Block: Decodable {
                let type: String
                let text: String?
            }
            let content: [Block]
            let stopReason: String?
            private enum CodingKeys: String, CodingKey {
                case content
                case stopReason = "stop_reason"
            }
        }
        guard let message = try? JSONDecoder().decode(Message.self, from: data) else {
            throw StudioError.message("The composer returned no score. Your project is unchanged.")
        }
        guard message.stopReason != "max_tokens" else {
            throw StudioError.message("Try composing one section at a time.")
        }
        return message.content.filter { $0.type == "text" }.compactMap { $0.text }.joined()
    }

    package static func decodeEdits(_ content: String) throws -> [String] {
        struct Answer: Decodable { let edits: [String] }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: Data(content.utf8)) else {
            throw StudioError.message("The composer returned an incomplete change. Your project is unchanged.")
        }
        return answer.edits
    }

    /// The audio producer yields little-endian 16 kHz, signed 16-bit mono packets as speech arrives.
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
                    #"{"type":"transcription-stream.start","inputAudioFormat":{"type":"audio/pcm","rate":16000}}"#))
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
