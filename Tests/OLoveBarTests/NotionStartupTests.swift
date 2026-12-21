import Foundation
import Testing
@testable import OLoveBar

@Test @MainActor
func notionStartupCredentialReadDoesNotBlockMainActor() async {
    let source = "11111111-1111-1111-1111-111111111111"
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let model = NotesModel(storageURL: url, localSourceID: source)
    // Keep the fake token out of network sync while testing the startup handoff.
    model.notesMenuOpen = true
    defer { model.configureNotion(token: nil, dataSourceID: nil) }
    let (started, emitter) = AsyncStream<Void>.makeStream()
    let release = DispatchSemaphore(value: 0)
    let task = model.restoreNotionConfiguration(dataSourceID: source, loadCredentials: {
        #expect(!Thread.isMainThread)
        emitter.yield(())
        emitter.finish()
        guard release.wait(timeout: .now() + 5) == .success else {
            Issue.record("Main actor did not make progress during credential loading")
            return nil
        }
        return "fixture-token"
    }) { true }
    for await _ in started { break }
    #expect(model.notionToken == nil)
    #expect(model.notionStatus == "Loading Notion credentials…")
    release.signal()
    await task.value
    #expect(model.notionToken == "fixture-token")
    #expect(model.notionSourceID == source)
}

@Test @MainActor
func notionStartupCredentialReadCannotRestoreAnObsoleteConnection() async {
    let source = "11111111-1111-1111-1111-111111111111"
    let newer = "22222222-2222-2222-2222-222222222222"
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let model = NotesModel(storageURL: url, localSourceID: source)
    model.notesMenuOpen = true
    defer { model.configureNotion(token: nil, dataSourceID: nil) }
    let (started, emitter) = AsyncStream<Void>.makeStream()
    let release = DispatchSemaphore(value: 0)
    let task = model.restoreNotionConfiguration(dataSourceID: source, loadCredentials: {
        emitter.yield(())
        emitter.finish()
        guard release.wait(timeout: .now() + 5) == .success else { return nil }
        return "stale-token"
    }) { true }
    for await _ in started { break }
    model.configureNotion(token: "new-token", dataSourceID: newer)
    release.signal()
    await task.value
    #expect(model.notionToken == "new-token")
    #expect(model.notionSourceID == newer)
}

@Test @MainActor
func notionStartupCredentialReadRespectsChangedConfiguration() async {
    let source = "11111111-1111-1111-1111-111111111111"
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let model = NotesModel(storageURL: url, localSourceID: source)
    var enabled = true
    let (started, emitter) = AsyncStream<Void>.makeStream()
    let release = DispatchSemaphore(value: 0)
    let task = model.restoreNotionConfiguration(dataSourceID: source, loadCredentials: {
        emitter.yield(())
        emitter.finish()
        guard release.wait(timeout: .now() + 5) == .success else { return nil }
        return "stale-token"
    }) { enabled }
    for await _ in started { break }
    enabled = false
    release.signal()
    await task.value
    #expect(model.notionToken == nil)
    #expect(model.notionSourceID == nil)
    #expect(model.notionStatus == "Not connected")
}

@Test @MainActor
func notionStartupCredentialReadPreservesReadOnlyNotesStatus() async {
    let source = "11111111-1111-1111-1111-111111111111"
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let model = NotesModel(storageURL: url, localSourceID: source)
    model.loadFailed = true
    model.notionStatus = "Notes could not be loaded; sync is disabled"
    let task = model.restoreNotionConfiguration(dataSourceID: source, loadCredentials: { nil }) { true }
    await task.value
    #expect(!model.notesWritable)
    #expect(model.notionStatus == "Notes could not be loaded; sync is disabled")
}
