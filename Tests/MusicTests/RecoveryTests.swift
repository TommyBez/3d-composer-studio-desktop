import Foundation
import Music
import Testing

@Test func delayedAutosaveCannotOverwriteLastEditAtQuit() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let file = folder.appendingPathComponent("Last Session.orbita")
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = RecoveryStore(file)
    let earlier = store.reserve()
    let last = store.reserve()
    let old = Project(Session(title: "First"), recoveryModified: false)
    let edit = Project(Session(title: "Changed"), recoveryModified: true)
    try store.persist(edit, ticket: last)
    #expect(throws: CancellationError.self) { try store.persist(old, ticket: earlier) }
    let recovered = try Project.open(file).project
    #expect(recovered.session == edit.session)
    #expect(recovered.recoveryModified == true)
    try store.persist(old, ticket: store.reserve())
    #expect(try Project.open(file).project.recoveryModified == false)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Last Session.orbita"])
    try Project(recovered.session).write(to: file)
    #expect(try Project.open(file).project.recoveryModified == nil)
}

@Test func aFailedWriteLeavesTheOriginalAlone() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("mix.wav")
    try Data([1]).write(to: file)
    #expect(throws: CancellationError.self) {
        try OutputFile.replacing(file) {
            try Data([2]).write(to: $0)
            throw CancellationError()
        }
    }
    #expect(try Data(contentsOf: file) == Data([1]))
    try OutputFile.replacing(file) { try Data([3]).write(to: $0) }
    #expect(try Data(contentsOf: file) == Data([3]))
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["mix.wav"])
}
