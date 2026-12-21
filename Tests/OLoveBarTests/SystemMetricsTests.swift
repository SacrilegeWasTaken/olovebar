import Foundation
import AppKit
import Testing
@testable import OLoveBar

@Test func cpuUsageUsesTickDeltas() {
    let previous: [UInt32] = [100, 100, 800, 0]
    let current: [UInt32] = [130, 110, 860, 0]
    #expect(SystemMetricsSampler.cpuUsage(current: current, previous: previous) == 40)
    #expect(SystemMetricsSampler.cpuUsage(current: current, previous: current) == nil)
}

@Test func networkRatesHandleInterfacesAndResets() {
    let old = ["en0": SystemNetworkCounters(received: 100, sent: 200),
               "en1": SystemNetworkCounters(received: 5_000, sent: 6_000)]
    let new = ["en0": SystemNetworkCounters(received: 300, sent: 300),
               "en1": SystemNetworkCounters(received: 5, sent: 10),
               "en2": SystemNetworkCounters(received: 999, sent: 999)]
    let rates = SystemMetricsSampler.networkRates(current: new, previous: old, elapsed: 2)
    #expect(rates?.received == 100)
    #expect(rates?.sent == 50)
    #expect(SystemMetricsSampler.networkRates(current: new, previous: old, elapsed: 0) == nil)
}

@Test func networkRatesHandleCounterWrap() {
    let old = ["en0": SystemNetworkCounters(received: UInt32.max - 9, sent: 10)]
    let new = ["en0": SystemNetworkCounters(received: 10, sent: 20)]
    let rates = SystemMetricsSampler.networkRates(current: new, previous: old, elapsed: 1)
    #expect(rates?.received == 20)
    #expect(rates?.sent == 10)
}

@Test @MainActor func existingWidgetOrderGainsSystemMetrics() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let path = root.appendingPathComponent("config.toml")
    try "[widget]\nleft_order = 'apple,aerospace,active_app'\nright_order = 'notes,wifi,battery,language,volume,date_time'\n".write(to: path, atomically: true, encoding: .utf8)
    let config = Config(configURL: path)
    #expect(config.showSystemMetricsWidget)
    #expect(config.leftWidgetOrder == ["apple", "aerospace", "active_app"])
    #expect(config.rightWidgetOrder == ["notes", "wifi", "battery", "language", "volume", "date_time", "system_metrics"])
}

@Test func systemMetricsSamplerReturnsAvailableSystemValues() {
    let sample = SystemMetricsSampler().sample()
    #expect(sample.memoryTotal > 0)
    #expect(sample.uptime > 0)
    #expect(sample.diskTotal != nil)
    #expect(sample.memoryActive != nil)
}

@Test @MainActor func metricsMenuUpdatesWhileOpenAndStops() {
    let view = SystemMetricsMenuView()
    view.start()
    defer { view.stop() }
    let deadline = Date().addingTimeInterval(3)
    var labels: [String] = []
    repeat {
        _ = RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.1))
        labels = view.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
    } while Date() < deadline && !labels.contains(where: { $0.hasSuffix("%") })
    #expect(labels.contains { $0.hasSuffix("%") })
    #expect(labels.contains { $0.hasPrefix("Network down") })
    view.stop()
}

@Test @MainActor func systemMetricsSettingsPersist() async throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let path = root.appendingPathComponent("config.toml")
    let config = Config(configURL: path)
    config.showSystemMetricsWidget = false
    config.systemMetricsWidth = 62
    config.rightWidgetOrder.removeAll { $0 == "system_metrics" }
    config.leftWidgetOrder.append("system_metrics")
    config.save()
    for _ in 0..<100 {
        if FileManager.default.fileExists(atPath: path.path) { break }
        try await Task.sleep(for: .milliseconds(10))
    }
    let restored = Config(configURL: path)
    #expect(!restored.showSystemMetricsWidget)
    #expect(restored.systemMetricsWidth == 62)
    #expect(restored.leftWidgetOrder.last == "system_metrics")
}

@Test @MainActor func metricsMenuUsesNativeActivityMonitorFooter() {
    let view = SystemMetricsMenuView()
    let menu = view.makeMenu()
    #expect(menu.items.count == 3)
    #expect(menu.items.first?.view === view)
    #expect(menu.items.dropFirst().first?.isSeparatorItem == true)
    guard let footer = menu.items.last else { return }
    #expect(footer.title == "Open Activity Monitor")
    #expect(footer.view == nil)
    #expect(footer.target === view)
    #expect(footer.action == NSSelectorFromString("openActivityMonitor"))
    #expect(footer.keyEquivalent.isEmpty)
    #expect(footer.isEnabled)
    #expect(!menu.autoenablesItems)
    #expect(!menu.showsStateColumn)
    #expect(menu.minimumWidth == view.frame.width)
    #expect(view.frame.height == 386)
    #expect(view.subviews.contains { $0 is NSButton } == false)
}
