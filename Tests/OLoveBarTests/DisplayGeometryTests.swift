import Testing
import AppKit
@testable import OLoveBar

@Test func externalDisplayGeometryUsesGlobalOrigin() {
    let screen = NSRect(x: -1920, y: 300, width: 1920, height: 1080)
    let geometry = DisplayGeometry(screen: screen, barHeight: 35, horizontalCut: 10,
                                   verticalCut: 5, physicalNotchWidth: nil, physicalNotchHeight: nil)
    #expect(geometry.bar == NSRect(x: -1910, y: 1340, width: 1900, height: 30))
    #expect(geometry.notch == NSRect(x: -1015, y: 1377, width: 110, height: 3))
}

@Test func physicalNotchGeometryTracksDisplayTop() {
    let screen = NSRect(x: 200, y: -400, width: 1600, height: 1000)
    let geometry = DisplayGeometry(screen: screen, barHeight: 35, horizontalCut: 10,
                                   verticalCut: 5, physicalNotchWidth: 200, physicalNotchHeight: 32)
    #expect(geometry.notch == NSRect(x: 905, y: 573, width: 190, height: 27))
}

@Test @MainActor func displayConfigurationsAreIndependentAndRetained() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let source = root.appendingPathComponent("olovebar.toml")
    try "[window]\nbar_height = 42\n".write(to: source, atomically: true, encoding: .utf8)
    let store = DisplayConfigStore(directory: root.appendingPathComponent("displays"), original: source)
    let first = store.config(for: "first")
    #expect(first.barHeight == 42)
    first.barHeight = 55
    #expect(store.config(for: "first") === first)
    let second = store.config(for: "second")
    #expect(second.barHeight == 42)
    #expect(first.barHeight == 55)
    #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("displays/first.toml").path))
}
