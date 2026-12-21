import AppKit
import Testing
@testable import OLoveBar

@Test func canonicalMenuIconRequiresExactCommandContext() {
    #expect(StandardApplicationMenuIcon.selector(title: "Copy", path: ["Edit"], key: "c", modifiers: .command, appName: "Example") == "copy:")
    #expect(StandardApplicationMenuIcon.selector(title: "Copy", path: ["File"], key: "c", modifiers: .command, appName: "Example") == nil)
    #expect(StandardApplicationMenuIcon.selector(title: "Copy", path: ["Edit", "Special"], key: "c", modifiers: .command, appName: "Example") == nil)
    #expect(StandardApplicationMenuIcon.selector(title: "Copy", path: ["Edit"], key: "c", modifiers: [.control, .command], appName: "Example") == nil)
    #expect(StandardApplicationMenuIcon.selector(title: "Copy Link", path: ["Edit"], key: "c", modifiers: .command, appName: "Example") == nil)
}

@Test func canonicalMenuIconAllowsOnlyMatchingApplicationCommands() {
    #expect(StandardApplicationMenuIcon.selector(title: "Settings…", path: ["Example"], key: ",", modifiers: .command, appName: "Example") == "showPreferences:")
    #expect(StandardApplicationMenuIcon.selector(title: "Quit Example", path: ["Example"], key: "q", modifiers: .command, appName: "Example") == "terminate:")
    #expect(StandardApplicationMenuIcon.selector(title: "Quit Other", path: ["Example"], key: "q", modifiers: .command, appName: "Example") == nil)
    #expect(StandardApplicationMenuIcon.selector(title: "Settings…", path: ["View"], key: ",", modifiers: .command, appName: "Example") == nil)
}

@Test func canonicalMenuIconMatchesShiftedShortcut() {
    #expect(StandardApplicationMenuIcon.selector(title: "Redo", path: ["Edit"], key: "z", modifiers: [.shift, .command], appName: "Example") == "redo:")
    #expect(StandardApplicationMenuIcon.selector(title: "Redo", path: ["Edit"], key: "z", modifiers: .command, appName: "Example") == nil)
}
