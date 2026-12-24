import Foundation

package typealias LabCommand = @Sendable (_ arguments: [String]) async throws -> Void

package func runLab(
    _ tool: String, _ commands: KeyValuePairs<String, LabCommand>, otherwise: LabCommand? = nil
) async {
    var arguments = Array(CommandLine.arguments.dropFirst())
    let named = commands.first { $0.key == arguments.first }?.value
    if named != nil { arguments.removeFirst() }
    guard let command = named ?? otherwise else {
        print(tool, commands.map(\.key).joined(separator: " | "))
        return
    }
    do {
        try FileManager.default.createDirectory(at: Evidence.folder, withIntermediateDirectories: true)
        try await command(arguments)
    } catch {
        print(error.localizedDescription)
        exit(1)
    }
}
