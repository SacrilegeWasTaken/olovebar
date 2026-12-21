import Foundation
import Testing
@testable import OLoveBar

@Test @MainActor
func existingConnectionBecomesDefaultDatabase() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("config.toml")
    let id = "11111111-1111-1111-1111-111111111111"
    try "[notion]\nenabled = true\ndata_source_id = '\(id)'\n".write(to: url, atomically: true, encoding: .utf8)
    let config = Config(configURL: url)
    #expect(config.notionDataSourceID == id)
    #expect(config.notionLocalSourceID == id)
    #expect(config.notionSources[id] == "Default")
}

@Test @MainActor
func databaseListPersists() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("config.toml")
    let config = Config(configURL: url)
    config.notionDataSourceID = "second"
    config.notionLocalSourceID = "first"
    config.notionSources = ["first": "Personal", "second": "Work"]
    config.save()
    for _ in 0..<100 {
        if FileManager.default.fileExists(atPath: url.path) { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let reloaded = Config(configURL: url)
    #expect(reloaded.notionDataSourceID == "second")
    #expect(reloaded.notionLocalSourceID == "first")
    #expect(reloaded.notionSources == ["first": "Personal", "second": "Work"])
}

@Test @MainActor
func removingDatabaseKeepsLocalOwnershipAndSelectsRemainingSource() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let config = Config(configURL: url)
    config.notionSources = ["first": "Personal", "second": "Work"]
    config.notionDataSourceID = "first"
    config.notionLocalSourceID = "first"

    #expect(config.removeNotionSource("first"))
    #expect(config.notionDataSourceID == "second")
    #expect(config.notionLocalSourceID == "first")
    #expect(config.notionSources == ["second": "Work"])
    #expect(config.removeNotionSource("second"))
    #expect(config.notionDataSourceID.isEmpty)
    #expect(config.notionLocalSourceID == "first")
    #expect(!config.removeNotionSource("missing"))
}

@Test @MainActor
func notesStayWithTheirDatabaseAfterReloading() async throws {
    let first = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    let second = "22222222-2222-2222-2222-222222222222"
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = directory.appendingPathComponent("notes.toml")
    let model = NotesModel(storageURL: url, localSourceID: first)
    try await waitForLoad(model)

    var linked = Note(title: "Second database")
    linked.notionSourceID = second
    linked.notionDirty = true
    var preserved = Note(title: "Preserved copy")
    preserved.notionLocalOnly = true
    preserved.localSourceID = second
    let legacy = Note(title: "Existing local note")
    model.notes[model.dateString] = [legacy, linked, preserved]

    model.displayedSourceID = first
    #expect(model.notesForSelectedDate().map(\.title) == ["Existing local note"])
    model.displayedSourceID = second
    #expect(model.notesForSelectedDate().map(\.title) == ["Second database", "Preserved copy"])
    let saved = await withCheckedContinuation { continuation in
        model.save { continuation.resume(returning: $0) }
    }
    #expect(saved)

    let reloaded = NotesModel(storageURL: url, localSourceID: first)
    try await waitForLoad(reloaded)
    reloaded.displayedSourceID = second
    #expect(reloaded.notesForSelectedDate().map(\.title) == ["Second database", "Preserved copy"])
    #expect(reloaded.notesForSelectedDate().first?.notionDirty == true)
    reloaded.displayedSourceID = first.replacingOccurrences(of: "-", with: "").uppercased()
    #expect(reloaded.notesForSelectedDate().map(\.title) == ["Existing local note"])
}

@MainActor
private func waitForLoad(_ model: NotesModel) async throws {
    for _ in 0..<100 {
        if model.loadFinished { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("Notes did not finish loading")
    throw CancellationError()
}
