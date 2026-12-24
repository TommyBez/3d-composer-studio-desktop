import Foundation

package enum OutputFile {
    package static func title(_ text: String) -> String {
        let safe = text.components(separatedBy: CharacterSet(charactersIn: "\\/:").union(.controlCharacters))
            .joined(separator: "-")
        var result = ""
        for character in safe.prefix(60) {
            guard result.utf8.count + character.utf8.count <= 190 else { break }
            result.append(character)
        }
        return result.isEmpty || result.allSatisfy({ $0.isWhitespace || $0 == "." }) ? "Untitled" : result
    }

    package static func replacing<T>(_ url: URL, _ write: (_ temp: URL) throws -> T) throws -> T {
        let temp = staging(url)
        defer { try? FileManager.default.removeItem(at: temp) }
        let result = try write(temp)
        try install(temp, to: url)
        return result
    }
    package static func replacing<T>(
        _ url: URL, isolation: isolated (any Actor)? = #isolation, _ write: (_ temp: URL) async throws -> T
    ) async throws -> T {
        let temp = staging(url)
        defer { try? FileManager.default.removeItem(at: temp) }
        let result = try await write(temp)
        try install(temp, to: url)
        return result
    }
    /// Beside its destination, because a swap is atomic only within one volume.
    static func staging(_ url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".orbita-\(UUID().uuidString)")
            .appendingPathExtension(url.pathExtension)
    }
    static func install(_ temp: URL, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: url)
        }
    }
}
