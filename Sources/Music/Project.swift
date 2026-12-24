import Foundation
import Synchronization

package struct Project: Codable, Sendable {
    package static let identifier = "studio.orbita.project"
    package static let fileExtension = "orbita"
    private static let version = 1
    private static let maxBytes = 750_000_000
    private static let limit = "\(maxBytes / 1_000_000) MB"
    private let format: String
    private let version: Int
    package var session: Session
    package private(set) var recoveryModified: Bool?

    package init(_ session: Session, recoveryModified: Bool? = nil) {
        self.recoveryModified = recoveryModified
        format = Self.identifier
        version = Self.version
        self.session = session
    }
    package func data() throws -> Data {
        _ = try session.validated()
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        let result = try encoder.encode(self)
        guard result.count <= Self.maxBytes else {
            throw StudioError.message("The project exceeds \(Self.limit). Export some recordings separately first.")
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
        guard data.count <= maxBytes else {
            throw StudioError.message("This project is too large to open safely.")
        }
        let value = try PropertyListDecoder().decode(Self.self, from: data)
        guard value.format == identifier, value.version == version else {
            throw StudioError.message("This project was created with an incompatible version of Orbita.")
        }
        let result = try value.session.validated()
        for track in result.tracks {
            guard let clip = track.take else { continue }
            let valid = clip.source.withUnsafeBytes { bytes in
                stride(from: 0, to: bytes.count, by: MemoryLayout<Float>.size)
                    .allSatisfy {
                        Recording.amplitude.contains(bytes.loadUnaligned(fromByteOffset: $0, as: Float.self))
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
        guard info.isRegularFile == true, (info.fileSize ?? Int.max) <= maxBytes else {
            throw StudioError.message("Choose an Orbita project or MIDI file up to \(limit).")
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        if data.starts(with: MIDI.header) {
            return (
                Project(
                    try MIDI.decode(data, title: String(url.deletingPathExtension().lastPathComponent.prefix(80)))),
                true
            )
        }
        return (try checked(data), false)
    }
}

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
