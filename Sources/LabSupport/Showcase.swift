import Foundation
import Music

/// One song delivered in dist/Examples, as listed in Benchmarks/showcase.json.
package struct ShowcaseSong: Decodable, Sendable {
    package let title: String
    /// Sung tracks the project must contain.
    package let takes: Int
    /// Integrated LUFS of the delivered mix. Without it the mix keeps its own level.
    package let loudness: Double?
    package let feature: Feature?

    /// Songs with a movie and stems.
    package struct Feature: Decodable, Sendable {
        /// Exported files, the shared effects return included.
        package let stems: Int
        /// One of the stage's light names.
        package let light: String
    }

    package static func all() throws -> [ShowcaseSong] {
        try readJSON("Benchmarks/showcase.json")
    }
    package static let bundled = [Sessions.opening] + Sessions.miniatures

    /// A song from the app, or the project its own lab command has published.
    package func session() throws -> Session {
        try Self.bundled.first { $0.title == title }
            ?? Project.read(from: Evidence.folder.appendingPathComponent(title + ".orbita"))
    }
}
