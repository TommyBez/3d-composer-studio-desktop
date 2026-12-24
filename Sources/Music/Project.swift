import Foundation
import Synchronization

/// A single, atomic binary property list. The take contains source PCM and
/// processing decisions, never a path that could initiate another read on open.
package struct Project: Codable, Sendable {
    private let format: String
    private let version: Int
    package var session: Session
    // Only private recovery snapshots include this flag. No project stores a writable path.
    package private(set) var recoveryModified: Bool?

    package init(_ session: Session, recoveryModified: Bool? = nil) {
        self.recoveryModified = recoveryModified
        format = "studio.orbita.project"
        version = 1
        self.session = session
    }
    package func data() throws -> Data {
        _ = try session.validated()
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let result = try encoder.encode(self)
        guard result.count <= 750_000_000 else {
            throw StudioError.message("The project exceeds 750 MB. Export some recordings separately first.")
        }
        return result
    }
    package func write(to url: URL) throws {
        try data().write(to: url, options: .atomic)
    }
    package static func decode(_ data: Data) throws -> Session {
        try checked(data).session
    }
    private static func checked(_ data: Data) throws -> Project {
        guard data.count <= 750_000_000 else {
            throw StudioError.message("This project is too large to open safely.")
        }
        let value = try PropertyListDecoder().decode(Self.self, from: data)
        guard value.format == "studio.orbita.project", value.version == 1 else {
            throw StudioError.message("This project was created with an incompatible version of Orbita.")
        }
        let result = try value.session.validated()
        for track in result.tracks {
            guard let clip = track.take else { continue }
            let valid = clip.source.withUnsafeBytes { bytes in
                stride(from: 0, to: bytes.count, by: 4)
                    .allSatisfy {
                        let x = bytes.loadUnaligned(fromByteOffset: $0, as: Float.self)
                        return x.isFinite && abs(x) <= 16
                    }
            }
            if !valid { throw StudioError.message("The audio recording contains invalid samples.") }
        }
        return value
    }
    package static func read(from url: URL) throws -> Session {
        try open(url).project.session
    }
    package static func open(_ url: URL) throws -> (project: Project, imported: Bool) {
        let info = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, (info.fileSize ?? Int.max) <= 750_000_000 else {
            throw StudioError.message("Choose an Orbita project or MIDI file up to 750 MB.")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if data.starts(with: [0x4D, 0x54, 0x68, 0x64]) {
            return (
                Project(
                    try MIDI.decode(data, title: String(url.deletingPathExtension().lastPathComponent.prefix(80)))),
                true
            )
        }
        return (try checked(data), false)
    }
}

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

    /// Stage a new media file beside its destination to preserve the original on cancellation.
    package static func staging(_ url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".orbita-\(UUID().uuidString)")
            .appendingPathExtension(url.pathExtension)
    }
    package static func install(_ temp: URL, to url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } else {
            try FileManager.default.moveItem(at: temp, to: url)
        }
    }
}

/// Encode without holding the gate. The final atomic replacement and the
/// issuing of a newer ticket are serialized, including the last write at quit.
package final class RecoveryStore: Sendable {
    private let generation = Mutex<UInt64>(0)
    private let destination: URL

    package init(_ destination: URL) { self.destination = destination }

    package func reserve() -> UInt64 {
        generation.withLock {
            $0 &+= 1
            return $0
        }
    }

    package func persist(_ project: Project, ticket: UInt64) throws {
        try Task.checkCancellation()
        let temporary = OutputFile.staging(destination)
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let bytes = try project.data()
        try Task.checkCancellation()
        try bytes.write(to: temporary, options: .withoutOverwriting)
        try generation.withLock { current in
            try Task.checkCancellation()
            guard ticket == current else { throw CancellationError() }
            try OutputFile.install(temporary, to: destination)
        }
    }
}
