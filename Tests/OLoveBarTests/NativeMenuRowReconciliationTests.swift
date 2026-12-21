import AppKit
import ApplicationServices
import Testing
@testable import OLoveBar

private func row(title: String, index: Int, element: AXUIElement, session: UUID,
                 hasSubmenu: Bool = false, enabled: Bool = true, key: String = "",
                 modifiers: NSEvent.ModifierFlags = [], mark: String? = nil) -> MenuItemData {
    let path = [MenuPathComponent(index: index, title: title, role: "AXMenuItem", identifier: nil, duplicate: false)]
    return MenuItemData(pid: 100, session: session, path: path, pathElements: [element],
                        isApplicationMenu: false, title: title, submenu: hasSubmenu ? [] : nil,
                        keyEquivalent: key, keyModifiers: modifiers, shortcutGlyph: nil,
                        markCharacter: mark, isEnabled: enabled, isSeparator: false, isHidden: false,
                        imageData: nil, element: element)
}

@Test func animatedWindowTitlePreservesNativeRowPosition() {
    let session = UUID()
    let handle = AXUIElementCreateApplication(100)
    let other = AXUIElementCreateApplication(200)
    let previous = [
        row(title: ":: wise-pigeon | ::", index: 0, element: handle, session: session),
        row(title: "Another Window", index: 1, element: other, session: session)
    ]
    let animated = [
        row(title: ":: wise-pigeon / ::", index: 0, element: handle, session: session),
        previous[1]
    ]
    let matches = NativeMenuRowReconciliation.matchingIndices(current: previous, next: animated)
    #expect(matches == [0, 1])
    #expect(NativeMenuRowReconciliation.isInPlace(matches, oldCount: previous.count))
}

@Test func structuralAdditionAndRemovalAreDistinguishedFromTitleChanges() {
    let session = UUID()
    let first = AXUIElementCreateApplication(100)
    let removed = AXUIElementCreateApplication(200)
    let replacement = AXUIElementCreateApplication(300)
    let previous = [
        row(title: "Window", index: 0, element: first, session: session),
        row(title: "Old", index: 1, element: removed, session: session)
    ]
    let fresh = [
        row(title: "Window updated", index: 0, element: first, session: session),
        row(title: "New", index: 1, element: replacement, session: session),
        row(title: "Additional", index: 2, element: removed, session: session)
    ]
    let additions = NativeMenuRowReconciliation.matchingIndices(current: previous, next: fresh)
    #expect(additions == [0, nil, nil])
    #expect(!NativeMenuRowReconciliation.isInPlace(additions, oldCount: previous.count))
    let removal = NativeMenuRowReconciliation.matchingIndices(current: previous, next: [fresh[0]])
    #expect(removal == [0])
    #expect(!NativeMenuRowReconciliation.isInPlace(removal, oldCount: previous.count))
}

@Test @MainActor func nativeMenuMetadataUpdatesInPlaceWithoutReplacingSubmenu() {
    let session = UUID()
    let handle = AXUIElementCreateApplication(100)
    let previous = row(title: "Window |", index: 0, element: handle, session: session,
                       hasSubmenu: true, mark: "•")
    let fresh = row(title: "Window /", index: 0, element: handle, session: session,
                    hasSubmenu: true, enabled: false, mark: "✓")
    let native = NSMenuItem(title: previous.title, action: nil, keyEquivalent: "")
    let submenu = NSMenu()
    native.submenu = submenu
    NativeMenuRowMetadata.update(native, previous: nil, item: previous, path: ["Window"], appName: "Example")
    let marker = native.onStateImage
    NativeMenuRowMetadata.update(native, previous: previous, item: fresh, path: ["Window"], appName: "Example")
    #expect(native.submenu === submenu)
    #expect(native.title == fresh.title)
    #expect(!native.isEnabled)
    #expect(native.state == .on)
    #expect(native.onStateImage !== marker)
    #expect((native.representedObject as? MenuItemData)?.title == fresh.title)
}

@Test @MainActor func nativeMenuMetadataClearsStaleSubtitleAndMark() {
    let session = UUID()
    let handle = AXUIElementCreateApplication(100)
    let previous = row(title: "Window\nOld subtitle", index: 0, element: handle, session: session,
                       key: "w", modifiers: .command, mark: "✓")
    let fresh = row(title: "Window", index: 0, element: handle, session: session,
                    key: "x", modifiers: [.command, .shift])
    let native = NSMenuItem()
    NativeMenuRowMetadata.update(native, previous: nil, item: previous, path: ["Window"], appName: "Example")
    #expect(native.subtitle == "Old subtitle")
    #expect(native.state == .on)
    NativeMenuRowMetadata.update(native, previous: previous, item: fresh, path: ["Window"], appName: "Example")
    #expect(native.subtitle == nil)
    #expect(native.state == .off)
    #expect(native.keyEquivalent.lowercased() == "x")
    #expect(native.keyEquivalentModifierMask == [.command, .shift])
}
