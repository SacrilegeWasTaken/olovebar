import AppKit
import ApplicationServices
import Testing
@testable import OLoveBar

@Test func menuPathPreservesDuplicateTitlesByPosition() {
    let first = MenuPathComponent(index: 1, title: "Open", role: "AXMenuItem", identifier: nil, duplicate: true)
    let second = MenuPathComponent(index: 2, title: "Open", role: "AXMenuItem", identifier: nil, duplicate: true)
    #expect(first.identity != second.identity)
    #expect(first.matches(title: "Open", role: "AXMenuItem", identifier: nil))
    #expect(!first.matches(title: "Close", role: "AXMenuItem", identifier: nil))
    #expect(!first.matches(title: "Open", role: "AXMenuItem", identifier: "other"))
}

@Test func menuModifierBitsFollowAccessibilityContract() {
    #expect(MenuShortcut.modifiers(0) == .command)
    #expect(MenuShortcut.modifiers(1 | 2 | 4) == [.command, .shift, .option, .control])
    #expect(MenuShortcut.modifiers(8 | 2) == .option)
    #expect(MenuShortcut.modifiers(8).isEmpty)
}

@Test func menuShortcutsPreserveNativeSpecialKeys() {
    #expect(MenuShortcut.decode(character: nil, glyph: 0x64, virtualKey: nil).key == "\u{F702}")
    #expect(MenuShortcut.decode(character: nil, glyph: 0x0A, virtualKey: nil).key == "\u{7F}")
    #expect(MenuShortcut.decode(character: nil, glyph: 0x6F, virtualKey: nil).key == "\u{F704}")
    #expect(MenuShortcut.decode(character: "A", glyph: nil, virtualKey: nil).key == "a")
    #expect(MenuShortcut.decode(character: nil, glyph: nil, virtualKey: 119).key == "\u{F72B}")
    #expect(MenuShortcut.decode(character: nil, glyph: nil, virtualKey: nil).key.isEmpty)
}

@Test func menuReadBudgetStopsQueuedWorkImmediatelyOnCancellation() {
    let budget = MenuReadBudget(duration: .seconds(1), nodeLimit: 5)
    budget.cancel()
    budget.start()
    #expect(budget.isCancelled)
    #expect(!budget.canContinue)
    #expect(!budget.consumeNode())
}

@Test func menuReadBudgetBoundsReadCount() {
    let budget = MenuReadBudget(duration: .seconds(10), nodeLimit: 2)
    budget.start()
    #expect(budget.consumeNode())
    #expect(budget.consumeNode())
    #expect(!budget.consumeNode())
    #expect(!budget.canContinue)
}

@Test func menuReadBudgetRejectsExpiredReads() {
    let budget = MenuReadBudget(duration: .zero, nodeLimit: 10)
    budget.start()
    #expect(!budget.canContinue)
    #expect(!budget.consumeNode())
}

@Test func systemAppleMenuFilterPreservesApplicationAndLaterTitles() {
    #expect(MenuRootIdentity.isSystemAppleMenu(title: "Apple", role: "AXMenuBarItem", position: 0, appName: "Safari"))
    #expect(MenuRootIdentity.isSystemAppleMenu(title: "", role: "AXMenuBarItem", position: 0, appName: "Safari"))
    #expect(!MenuRootIdentity.isSystemAppleMenu(title: "Apple", role: "AXMenuBarItem", position: 0, appName: "Apple"))
    #expect(!MenuRootIdentity.isSystemAppleMenu(title: "Apple", role: "AXMenuBarItem", position: 2, appName: "Safari"))
    #expect(!MenuRootIdentity.isSystemAppleMenu(title: "Apple", role: "AXMenuItem", position: 0, appName: "Safari"))
    #expect(!MenuRootIdentity.isSystemAppleMenu(title: "Safari", role: "AXMenuBarItem", position: 0, appName: "Safari"))
}

@Test func menuReadBudgetDistinguishesPartialFromCancelledReads() {
    let budget = MenuReadBudget(duration: .seconds(10), nodeLimit: 1)
    budget.start()
    #expect(budget.consumeNode())
    #expect(!budget.isIncomplete)
    #expect(!budget.consumeNode())
    #expect(budget.isIncomplete)
    let cancelled = MenuReadBudget(duration: .seconds(10), nodeLimit: 1)
    cancelled.cancel()
    cancelled.start()
    #expect(!cancelled.consumeNode())
    #expect(!cancelled.isIncomplete)
}

@Test func duplicatedMenuRowsCompareUnderlyingAXIdentity() {
    let session = UUID()
    let first = AXUIElementCreateApplication(100)
    let replacement = AXUIElementCreateApplication(200)
    func row(element: AXUIElement, duplicate: Bool) -> MenuItemData {
        let path = [MenuPathComponent(index: 2, title: "Open", role: "AXMenuItem", identifier: nil, duplicate: duplicate)]
        return MenuItemData(pid: 100, session: session, path: path, pathElements: [element],
                            isApplicationMenu: false, title: "Open", submenu: nil,
                            keyEquivalent: "", keyModifiers: [], shortcutGlyph: nil,
                            markCharacter: nil, isEnabled: true, isSeparator: false, isHidden: false,
                            imageData: nil, element: element)
    }
    #expect(row(element: first, duplicate: true) == row(element: first, duplicate: true))
    #expect(row(element: first, duplicate: true) != row(element: replacement, duplicate: true))
    #expect(row(element: first, duplicate: false) == row(element: replacement, duplicate: false))
}

@Test @MainActor func menuBranchRequestCancelsOnlyLastConsumer() {
    let budget = MenuReadBudget(duration: .seconds(2), nodeLimit: 10)
    var request = MenuBranchRequest(budget: budget)
    let hover = request.addConsumer { _ in }
    let openMenu = request.addConsumer { _ in }
    #expect(hover != openMenu)
    #expect(request.removeConsumer(hover) != nil)
    #expect(!budget.isCancelled)
    #expect(request.completions.count == 1)
    #expect(request.removeConsumer(hover) == nil)
    #expect(!budget.isCancelled)
    #expect(request.removeConsumer(openMenu) != nil)
    #expect(request.completions.isEmpty)
    #expect(budget.isCancelled)
}

@Test func volatileMenuPathTitleRequiresTheSameAXElement() {
    let element = AXUIElementCreateApplication(100)
    let replacement = AXUIElementCreateApplication(200)
    let component = MenuPathComponent(index: 3, title: "Working", role: "AXMenuItem", identifier: "window", duplicate: false)
    #expect(component.matches(title: "Working updated", role: "AXMenuItem", identifier: "window",
                              originalElement: element, candidateElement: element))
    #expect(!component.matches(title: "Working updated", role: "AXMenuItem", identifier: "window",
                               originalElement: element, candidateElement: replacement))
    #expect(!component.matches(title: "Working updated", role: "AXMenu", identifier: "window",
                               originalElement: element, candidateElement: element))
    #expect(!component.matches(title: "Working updated", role: "AXMenuItem", identifier: "other",
                               originalElement: element, candidateElement: element))
    #expect(component.matches(title: "Working", role: "AXMenuItem", identifier: "window",
                              originalElement: element, candidateElement: replacement))
}

@Test func nativeMenuReconcilesVolatileTitleOnlyWithMatchingPathAndElement() {
    let session = UUID()
    let element = AXUIElementCreateApplication(100)
    let replacement = AXUIElementCreateApplication(200)
    func row(title: String, identity: AXUIElement, index: Int = 2,
             duplicate: Bool = false, pid: pid_t = 100, sessionID: UUID = session) -> MenuItemData {
        let path = [MenuPathComponent(index: index, title: title, role: "AXMenuItem", identifier: nil, duplicate: duplicate)]
        return MenuItemData(pid: pid, session: sessionID, path: path, pathElements: [identity],
                            isApplicationMenu: false, title: title, submenu: nil,
                            keyEquivalent: "", keyModifiers: [], shortcutGlyph: nil,
                            markCharacter: nil, isEnabled: true, isSeparator: false, isHidden: false,
                            imageData: nil, element: identity)
    }
    let previous = row(title: "Working", identity: element)
    #expect(previous.hasSamePresentationIdentity(as: row(title: "Working updated", identity: element)))
    #expect(!previous.hasSamePresentationIdentity(as: row(title: "Working updated", identity: replacement)))
    #expect(!previous.hasSamePresentationIdentity(as: row(title: "Working updated", identity: element, index: 3)))
    #expect(!previous.hasSamePresentationIdentity(as: row(title: "Working updated", identity: element, pid: 200)))
    #expect(!previous.hasSamePresentationIdentity(as: row(title: "Working updated", identity: element, sessionID: UUID())))
    #expect(previous.hasSamePresentationIdentity(as: row(title: "Working", identity: replacement)))
    #expect(!previous.hasSamePresentationIdentity(as: row(title: "Working", identity: replacement, duplicate: true)))
    #expect(previous.hasSamePresentationIdentity(as: row(title: "Working updated", identity: element, duplicate: true)))
}

@Test @MainActor func notchMenuStripIncludesApplicationRootInOriginalOrder() {
    let session = UUID()
    func root(_ title: String, index: Int, applicationMenu: Bool = false,
              hidden: Bool = false, separator: Bool = false) -> MenuItemData {
        MenuItemData(pid: 100, session: session,
                     path: [MenuPathComponent(index: index, title: title, role: "AXMenuBarItem",
                                              identifier: nil, duplicate: false)],
                     pathElements: [], isApplicationMenu: applicationMenu, title: title, submenu: [],
                     keyEquivalent: "", keyModifiers: [], shortcutGlyph: nil, markCharacter: nil,
                     isEnabled: true, isSeparator: separator, isHidden: hidden, imageData: nil, element: nil)
    }
    let app = root("Kitty", index: 1, applicationMenu: true)
    let file = root("File", index: 2)
    let edit = root("Edit", index: 5)
    let projected = ApplicationMenuStrip.visibleRoots(in: [app, file, root("Hidden", index: 3, hidden: true),
                                                            root("", index: 4, separator: true), edit])
    #expect(projected == [app, file, edit])
    #expect(projected.first?.isApplicationMenu == true)
    #expect(projected.first?.hasSubmenu == true)
}
