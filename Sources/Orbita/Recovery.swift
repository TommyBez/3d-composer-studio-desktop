import Foundation
import Music

/// Keeps the last session on disk shortly after every change.
@MainActor @Observable
final class RecoveryAutosave {
    private(set) var saved = true
    /// The previous file could not be opened or set aside, so it must not be replaced.
    private(set) var blocked = false
    @ObservationIgnored private let file: URL?
    @ObservationIgnored private let store: RecoveryStore?
    @ObservationIgnored private var pending: Task<Void, Never>?

    init(_ file: URL?) {
        self.file = file
        store = file.map(RecoveryStore.init)
    }
    func lastSession() throws -> Project? {
        guard let file, FileManager.default.fileExists(atPath: file.path) else { return nil }
        do { return try Project.open(file).project } catch {
            let copy = file.deletingLastPathComponent()
                .appendingPathComponent("Unopened \(UUID().uuidString).orbita")
            do { try FileManager.default.copyItem(at: file, to: copy) } catch {
                blocked = true
                throw StudioError.message(
                    "Cannot back up the previous recovery file. Use Save As to keep new edits.")
            }
            throw StudioError.message("The last session could not be opened. A recovery copy was kept.")
        }
    }
    func queue(_ project: Project, failed: @escaping (Error) -> Void) {
        guard let store, !blocked else { return }
        saved = false
        pending?.cancel()
        let ticket = store.reserve()
        pending = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(850))
                let writer = Task.detached(priority: .utility) { try store.persist(project, ticket: ticket) }
                try await withTaskCancellationHandler(
                    operation: { try await writer.value }, onCancel: { writer.cancel() })
                if !Task.isCancelled { self?.saved = true }
            } catch { if !Task.isCancelled { failed(error) } }
        }
    }
    func cancel() { pending?.cancel() }
    /// Writes at once what `queue` was still holding back.
    func flush(_ project: Project) throws {
        guard let store, !saved else { return }
        try store.persist(project, ticket: store.reserve())
        saved = true
    }
}
