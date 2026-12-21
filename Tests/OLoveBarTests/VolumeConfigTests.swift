import Foundation
import Testing
@testable import OLoveBar

@Test @MainActor
func volumePercentageDefaultsToHiddenForExistingConfigs() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("config.toml")
    try "[widget]\nvolume_width = 48\n".write(to: url, atomically: true, encoding: .utf8)
    #expect(!Config(configURL: url).showVolumePercentage)
}

@Test @MainActor
func volumePercentagePersistsInDisplayConfig() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("display.toml")
    let config = Config(configURL: url)
    config.showVolumePercentage = true
    config.save()
    for _ in 0..<100 {
        if FileManager.default.fileExists(atPath: url.path) { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let reloaded = Config(configURL: url)
    #expect(reloaded.showVolumePercentage)
    #expect(!Config(configURL: root.appendingPathComponent("other-display.toml")).showVolumePercentage)
}
