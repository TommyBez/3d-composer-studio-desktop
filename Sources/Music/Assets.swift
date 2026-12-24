import Foundation

package enum StudioError: LocalizedError, Equatable, Sendable {
    case message(String)
    package var errorDescription: String? {
        switch self {
        case .message(let value): value
        }
    }
}

package enum Assets {
    static let inApplication = Bundle.main.bundleURL.pathExtension == "app"
    package static let folder: URL = {
        if inApplication, let resources = Bundle.main.resourceURL { return resources }
        #if ORBITA_BUNDLE
            preconditionFailure("Open Orbita from the application bundle.")
        #else
            return URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent().appendingPathComponent("Resources")
        #endif
    }()
    package static func url(_ path: String) -> URL { folder.appendingPathComponent(path) }
    static func model(_ name: String) throws -> URL {
        let path = name + ".mlmodelc"
        let bundled = url("Models").appendingPathComponent(path, isDirectory: true)
        if FileManager.default.fileExists(atPath: bundled.path) { return bundled }
        guard !inApplication else {
            throw StudioError.message("The application is missing the local voice models.")
        }
        let root = folder.deletingLastPathComponent().appendingPathComponent(".build/Models")
        let active = try String(contentsOf: root.appendingPathComponent("active"), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard active.count == 64, active.allSatisfy(\.isHexDigit) else {
            throw StudioError.message("Rebuild the local voice models.")
        }
        return root.appendingPathComponent(active).appendingPathComponent(path, isDirectory: true)
    }
    static func decode<T: Decodable>(_ path: String) -> T {
        require(path) { try JSONDecoder().decode(T.self, from: Data(contentsOf: url(path))) }
    }
    static func require<T>(_ name: String, _ load: () throws -> T) -> T {
        do { return try load() } catch { fatalError("Missing or damaged app resource \(name). \(error)") }
    }
}
