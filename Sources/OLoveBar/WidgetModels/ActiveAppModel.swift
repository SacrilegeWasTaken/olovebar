import SwiftUI
import Foundation
import AppKit
@preconcurrency import ApplicationServices

/// An exact position within one accessibility menu hierarchy, including duplicate titles.
struct MenuPathComponent: Hashable, Sendable {
    let index: Int
    let title: String
    let role: String
    let identifier: String?
    let duplicate: Bool

    var identity: String {
        "\(index):\(title.utf8.count):\(title):\(role.utf8.count):\(role):\(identifier?.utf8.count ?? -1):\(identifier ?? "")"
    }

    func matches(title: String, role: String, identifier: String?,
                 originalElement: AXUIElement? = nil, candidateElement: AXUIElement? = nil) -> Bool {
        guard self.role == role, self.identifier == identifier else { return false }
        if self.title == title { return true }
        guard let originalElement, let candidateElement else { return false }
        return CFEqual(originalElement, candidateElement)
    }
}

struct MenuItemData: Identifiable, Hashable, @unchecked Sendable {
    let pid: pid_t
    let session: UUID
    let path: [MenuPathComponent]
    let pathElements: [AXUIElement]
    let isApplicationMenu: Bool
    let title: String
    /// An empty array indicates a branch whose children have not been loaded yet.
    let submenu: [MenuItemData]?
    let keyEquivalent: String
    let keyModifiers: NSEvent.ModifierFlags
    let shortcutGlyph: String?
    let markCharacter: String?
    let isEnabled: Bool
    let isSeparator: Bool
    let isHidden: Bool
    /// Image data is populated only when the accessibility provider exposes an image.
    let imageData: Data?
    let element: AXUIElement?

    var hasSubmenu: Bool { submenu != nil }
    var id: String { "\(pid)/\(session.uuidString)/" + path.map(\.identity).joined(separator: "/") }

    /// Reconciles a native menu row in place only when its path still represents the same
    /// command or branch. A volatile title may change only on the exact same AX element.
    func hasSamePresentationIdentity(as other: MenuItemData) -> Bool {
        guard pid == other.pid, session == other.session, path.count == other.path.count,
              hasSubmenu == other.hasSubmenu, isSeparator == other.isSeparator else { return false }
        for index in path.indices {
            let previous = path[index]
            let current = other.path[index]
            guard previous.index == current.index else { return false }
            let originalElement = pathElements.indices.contains(index) ? pathElements[index] : nil
            let candidateElement = other.pathElements.indices.contains(index) ? other.pathElements[index] : nil
            guard previous.matches(title: current.title, role: current.role, identifier: current.identifier,
                                   originalElement: originalElement, candidateElement: candidateElement) else { return false }
            if previous.duplicate || current.duplicate {
                // A separator has no action payload; other duplicated rows must keep their actual element.
                if isSeparator, index == path.count - 1 { continue }
                guard let originalElement, let candidateElement,
                      CFEqual(originalElement, candidateElement) else { return false }
            }
        }
        return true
    }

    static func == (lhs: MenuItemData, rhs: MenuItemData) -> Bool {
        guard lhs.id == rhs.id, lhs.path == rhs.path else { return false }
        // Identical-looking duplicated titles may refer to a replacement AX target.
        // Unique rows remain visually equal so refreshing them does not churn native menus.
        for index in lhs.path.indices where lhs.path[index].duplicate {
            guard lhs.pathElements.indices.contains(index), rhs.pathElements.indices.contains(index),
                  CFEqual(lhs.pathElements[index], rhs.pathElements[index]) else { return false }
        }
        return lhs.title == rhs.title && lhs.keyEquivalent == rhs.keyEquivalent
            && lhs.keyModifiers == rhs.keyModifiers && lhs.shortcutGlyph == rhs.shortcutGlyph
            && lhs.markCharacter == rhs.markCharacter && lhs.isEnabled == rhs.isEnabled
            && lhs.isSeparator == rhs.isSeparator && lhs.isHidden == rhs.isHidden
            && lhs.imageData == rhs.imageData && lhs.isApplicationMenu == rhs.isApplicationMenu && lhs.submenu == rhs.submenu
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    func replacingSubmenu(_ children: [MenuItemData]) -> Self {
        Self(pid: pid, session: session, path: path, pathElements: pathElements,
             isApplicationMenu: isApplicationMenu, title: title, submenu: children,
             keyEquivalent: keyEquivalent, keyModifiers: keyModifiers, shortcutGlyph: shortcutGlyph,
             markCharacter: markCharacter, isEnabled: isEnabled, isSeparator: isSeparator,
             isHidden: isHidden, imageData: imageData, element: element)
    }
}

/// Recognizes the optional system Apple menu without hiding an actual app-name root.
enum MenuRootIdentity {
    static func isSystemAppleMenu(title: String, role: String, position: Int, appName: String?) -> Bool {
        guard position == 0, role == "AXMenuBarItem" else { return false }
        if title == "" { return true }
        return title == "Apple" && appName != title
    }
}

/// Decodes the documented AX modifier and Carbon menu glyph constants to AppKit shortcuts.
enum MenuShortcut {
    static func modifiers(_ raw: Int?) -> NSEvent.ModifierFlags {
        guard let raw else { return .command }
        var result: NSEvent.ModifierFlags = []
        if raw & 1 != 0 { result.insert(.shift) }
        if raw & 2 != 0 { result.insert(.option) }
        if raw & 4 != 0 { result.insert(.control) }
        if raw & 8 == 0 { result.insert(.command) }
        return result
    }

    static func decode(character: String?, glyph: Int?, virtualKey: Int?) -> (key: String, display: String?) {
        if let glyph, let special = specialGlyph(glyph) { return special }
        // Documented Carbon glyphs for which AppKit exposes no equivalent key character.
        if glyph == 0x8C { return ("", "⏏") }
        if glyph == 0x6E { return ("", "⏻") }
        if let character, !character.isEmpty { return (character.lowercased(), nil) }
        if let virtualKey, let mapped = virtualKeys[virtualKey], let special = specialGlyph(mapped) { return special }
        return ("", nil)
    }

    private static let virtualKeys = [
        36: 0x0B, 76: 0x04, 48: 0x02, 51: 0x17, 117: 0x0A, 53: 0x1B,
        123: 0x64, 124: 0x65, 126: 0x68, 125: 0x6A, 116: 0x62, 121: 0x6B,
        115: 0x66, 119: 0x69, 122: 0x6F, 120: 0x70, 99: 0x71, 118: 0x72,
        96: 0x73, 97: 0x74, 98: 0x75, 100: 0x76, 101: 0x77, 109: 0x78,
        103: 0x79, 111: 0x7A, 105: 0x87, 107: 0x88, 113: 0x89, 106: 0x8F,
        64: 0x90, 79: 0x91, 80: 0x92
    ]

    private static func specialGlyph(_ glyph: Int) -> (String, String?)? {
        let scalarAndLabel: (UInt32, String)
        switch glyph {
        case 0x02: scalarAndLabel = (9, "⇥")
        case 0x03: scalarAndLabel = (25, "⇤")
        case 0x04: scalarAndLabel = (3, "⌤")
        case 0x0B: scalarAndLabel = (13, "↩")
        case 0x17: scalarAndLabel = (8, "⌫")
        case 0x0A: scalarAndLabel = (0x7F, "⌦")
        case 0x1B: scalarAndLabel = (27, "⎋")
        case 0x64: scalarAndLabel = (0xF702, "←")
        case 0x65: scalarAndLabel = (0xF703, "→")
        case 0x68: scalarAndLabel = (0xF700, "↑")
        case 0x6A: scalarAndLabel = (0xF701, "↓")
        case 0x62: scalarAndLabel = (0xF72C, "⇞")
        case 0x6B: scalarAndLabel = (0xF72D, "⇟")
        case 0x66: scalarAndLabel = (0xF729, "↖")
        case 0x69: scalarAndLabel = (0xF72B, "↘")
        case 0x09: scalarAndLabel = (32, "Space")
        case 0x6F...0x7A: scalarAndLabel = (UInt32(0xF704 + glyph - 0x6F), "F\(glyph - 0x6F + 1)")
        case 0x87...0x89: scalarAndLabel = (UInt32(0xF710 + glyph - 0x87), "F\(glyph - 0x87 + 13)")
        case 0x8F...0x92: scalarAndLabel = (UInt32(0xF713 + glyph - 0x8F), "F\(glyph - 0x8F + 16)")
        default: return nil
        }
        guard let scalar = UnicodeScalar(scalarAndLabel.0) else { return nil }
        // Native key equivalents display the correct system glyph; no fake text suffix is required.
        return (String(scalar), nil)
    }
}

/// Cooperative cancellation and a wall-clock/node budget for queued AX reads.
final class MenuReadBudget: @unchecked Sendable {
    private let lock = NSLock()
    private let duration: Duration
    private let nodeLimit: Int
    private var deadline: ContinuousClock.Instant?
    private var nodes = 0
    private var cancelled = false
    private var incomplete = false

    init(duration: Duration, nodeLimit: Int) {
        self.duration = duration
        self.nodeLimit = nodeLimit
    }

    func cancel() { lock.withLock { cancelled = true } }

    var isCancelled: Bool { lock.withLock { cancelled } }
    var isIncomplete: Bool { lock.withLock { incomplete } }

    func markIncomplete() { lock.withLock { incomplete = true } }

    func start() { lock.withLock { if deadline == nil { deadline = .now.advanced(by: duration) } } }

    var canContinue: Bool {
        lock.withLock { !cancelled && nodes < nodeLimit && (deadline.map { .now < $0 } ?? true) }
    }

    func consumeNode() -> Bool {
        lock.withLock {
            guard !cancelled else { return false }
            guard nodes < nodeLimit, deadline.map({ .now < $0 }) ?? true else {
                incomplete = true
                return false
            }
            nodes += 1
            return true
        }
    }
}

/// Synchronous IPC exclusively on background workers; each row uses one multi-attribute call.
private enum MenuTreeReader {
    private static let messagingTimeout: Float = 0.25
    private static let maxHelpDepth = 5
    private static let title = "AXTitle"
    private static let role = "AXRole"
    private static let identifier = "AXIdentifier"
    private static let children = "AXChildren"
    private static let enabled = "AXEnabled"
    private static let hidden = "AXHidden"
    private static let character = "AXMenuItemCmdChar"
    private static let glyph = "AXMenuItemCmdGlyph"
    private static let virtualKey = "AXMenuItemCmdVirtualKey"
    private static let modifiers = "AXMenuItemCmdModifiers"
    private static let mark = "AXMenuItemMarkChar"
    private static let identityAttributes = [title, role, identifier]
    private static let rootAttributes = identityAttributes + [enabled, hidden]
    private static let rowAttributes = rootAttributes + [children, character, glyph, virtualKey, modifiers, mark]

    static func roots(pid: pid_t, session: UUID, appName: String, budget: MenuReadBudget) -> [MenuItemData]? {
        budget.start()
        guard budget.canContinue, let elements = barChildren(pid, budget: budget) else { return nil }
        return readRows(elements, pid: pid, session: session, parent: [], parentElements: [], root: true, appName: appName, budget: budget)
    }

    static func branch(_ item: MenuItemData, budget: MenuReadBudget) -> [MenuItemData]? {
        budget.start()
        guard budget.canContinue, item.hasSubmenu,
              let resolved = resolve(item, budget: budget),
              let branch = resolved.elements.last,
              let elements = branchChildren(branch, budget: budget) else { return nil }
        return readRows(elements, pid: item.pid, session: item.session, parent: resolved.path, parentElements: resolved.elements,
                        root: false, budget: budget)
    }

    static func help(_ roots: [MenuItemData], budget: MenuReadBudget) -> [MenuItemData]? {
        budget.start()
        guard let first = roots.first, budget.canContinue, let elements = barChildren(first.pid, budget: budget) else { return nil }
        let appName = roots.first(where: { $0.isApplicationMenu })?.title
        guard let fresh = readRows(elements, pid: first.pid, session: first.session, parent: [],
                                   parentElements: [], root: true, appName: appName, budget: budget) else { return nil }
        func populate(_ item: MenuItemData, depth: Int) -> MenuItemData {
            guard item.hasSubmenu, depth < maxHelpDepth, budget.canContinue,
                  let element = item.element, let children = branchChildren(element, budget: budget),
                  let data = readRows(children, pid: item.pid, session: item.session, parent: item.path, parentElements: item.pathElements,
                                      root: false, budget: budget) else { return item }
            return item.replacingSubmenu(data.map { populate($0, depth: depth + 1) })
        }
        return fresh.map { populate($0, depth: 0) }
    }

    static func perform(_ item: MenuItemData, budget: MenuReadBudget) -> Bool {
        budget.start()
        guard budget.canContinue, !item.hasSubmenu, !item.isSeparator, item.isEnabled, !item.isHidden,
              let resolved = resolve(item, budget: budget), let element = resolved.elements.last,
              budget.canContinue else { return false }
        let attributes = attributes(element, [enabled, hidden, children], budget: budget)
        guard attributes[enabled] as? Bool == true, attributes[hidden] as? Bool != true,
              (attributes[children] as? [AXUIElement])?.isEmpty != false, budget.canContinue else { return false }
        var resolvedPID: pid_t = 0
        guard AXUIElementGetPid(element, &resolvedPID) == .success, resolvedPID == item.pid,
              budget.canContinue else { return false }
        // Never retry a failed press: IPC timeout does not prove that the action was not delivered.
        return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
    }

    private static func barChildren(_ pid: pid_t, budget: MenuReadBudget) -> [AXUIElement]? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, messagingTimeout)
        guard let raw = attribute(app, "AXMenuBar"), CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        let bar = raw as! AXUIElement
        guard budget.canContinue else { return nil }
        return attribute(bar, children) as? [AXUIElement]
    }

    private static func branchChildren(_ item: AXUIElement, budget: MenuReadBudget) -> [AXUIElement]? {
        guard budget.canContinue, let descendants = attribute(item, children) as? [AXUIElement] else { return nil }
        if descendants.isEmpty { return [] }
        // Native AX uses an AXMenu container; also accept direct AXMenuItem children.
        if descendants.count == 1, let first = descendants.first {
            guard budget.canContinue else { return nil }
            if attribute(first, role) as? String == "AXMenu" {
                guard budget.canContinue else { return nil }
                return attribute(first, children) as? [AXUIElement]
            }
        }
        return descendants
    }

    private struct ResolvedPath {
        var path: [MenuPathComponent] = []
        var elements: [AXUIElement] = []
    }

    private static func resolve(_ item: MenuItemData, budget: MenuReadBudget) -> ResolvedPath? {
        guard budget.canContinue, var siblings = barChildren(item.pid, budget: budget) else { return nil }
        var resolved = ResolvedPath()
        for (depth, component) in item.path.enumerated() {
            guard budget.canContinue, siblings.indices.contains(component.index),
                  item.pathElements.indices.contains(depth) else { return nil }
            let candidate = siblings[component.index]
            let original = item.pathElements[depth]
            let data = attributes(candidate, identityAttributes, budget: budget)
            guard let currentTitle = data[title] as? String, let currentRole = data[role] as? String,
                  component.matches(title: currentTitle, role: currentRole, identifier: data[identifier] as? String,
                                    originalElement: original, candidateElement: candidate) else { return nil }
            // Replacements still require the unchanged title and unique identity among siblings.
            // A title that animates on the very same AX element needs no sibling reads.
            if !CFEqual(original, candidate) {
                guard component.identifier != nil || !component.duplicate,
                      isUnique(component, in: siblings, budget: budget) else { return nil }
            }
            resolved.path.append(MenuPathComponent(index: component.index, title: currentTitle,
                                                   role: currentRole, identifier: data[identifier] as? String,
                                                   duplicate: component.duplicate || currentTitle != component.title))
            resolved.elements.append(candidate)
            if depth != item.path.count - 1 {
                guard let children = branchChildren(candidate, budget: budget) else { return nil }
                siblings = children
            }
        }
        return resolved.elements.isEmpty ? nil : resolved
    }

    private static func isUnique(_ component: MenuPathComponent, in siblings: [AXUIElement],
                                 budget: MenuReadBudget) -> Bool {
        for (index, sibling) in siblings.enumerated() where index != component.index {
            guard budget.consumeNode() else { return false }
            let data = attributes(sibling, identityAttributes, budget: budget)
            guard let siblingRole = data[role] as? String else { return false }
            if siblingRole == "AXSeparator" { continue }
            guard let siblingTitle = data[title] as? String else { return false }
            if siblingTitle == component.title && siblingRole == component.role {
                if component.identifier == nil || data[identifier] as? String == component.identifier { return false }
            }
        }
        return true
    }

    private struct RawRow {
        let index: Int
        let element: AXUIElement
        let attributes: [String: Any]
        var title: String { attributes["AXTitle"] as? String ?? "" }
        var role: String { attributes["AXRole"] as? String ?? "" }
        var identifier: String? { attributes["AXIdentifier"] as? String }
        var isHidden: Bool { attributes["AXHidden"] as? Bool == true }
    }

    private static func readRows(_ elements: [AXUIElement], pid: pid_t, session: UUID,
                                 parent: [MenuPathComponent], parentElements: [AXUIElement], root: Bool,
                                 appName: String? = nil, budget: MenuReadBudget) -> [MenuItemData]? {
        var raw: [RawRow] = []
        for (index, element) in elements.enumerated() {
            guard budget.consumeNode() else { break }
            let data = attributes(element, root ? rootAttributes : rowAttributes, budget: budget)
            raw.append(RawRow(index: index, element: element, attributes: data))
        }
        guard !budget.isCancelled, elements.isEmpty || !raw.isEmpty else { return nil }
        let readable = raw.filter { !$0.role.isEmpty && ($0.attributes[title] is String || $0.role == "AXSeparator") }
        if raw.count != elements.count || readable.count != raw.count { budget.markIncomplete() }
        guard !root || !budget.isIncomplete, elements.isEmpty || !readable.isEmpty else { return nil }
        let duplicateCounts = Dictionary(grouping: readable, by: { $0.title }).mapValues(\.count)
        let visible = readable.filter { row in
            !row.isHidden && !(root && MenuRootIdentity.isSystemAppleMenu(
                title: row.title, role: row.role, position: row.index, appName: appName
            ))
        }
        let applicationMenuIndex = root
            ? (visible.first { $0.title == appName && $0.role == "AXMenuBarItem" }
                ?? visible.first { $0.role == "AXMenuBarItem" && !$0.title.isEmpty })?.index
            : nil
        return visible.compactMap { row in
            let data = row.attributes
            let descendants = data[children] as? [AXUIElement]
            let branch = root ? row.role == "AXMenuBarItem" || descendants?.isEmpty == false : descendants?.isEmpty == false
            let shortcut = MenuShortcut.decode(character: data[character] as? String, glyph: data[glyph] as? Int,
                                               virtualKey: data[virtualKey] as? Int)
            let separator = row.role == "AXSeparator"
                || (row.title.isEmpty && !branch && shortcut.key.isEmpty && data[enabled] as? Bool == false)
            guard !root || !row.title.isEmpty else { return nil }
            guard !row.title.isEmpty || separator || branch else { return nil }
            let component = MenuPathComponent(index: row.index, title: row.title, role: row.role,
                                              identifier: row.identifier, duplicate: duplicateCounts[row.title, default: 0] > 1)
            return MenuItemData(pid: pid, session: session, path: parent + [component], pathElements: parentElements + [row.element],
                                isApplicationMenu: row.index == applicationMenuIndex, title: row.title,
                                submenu: branch ? [] : nil, keyEquivalent: shortcut.key,
                                keyModifiers: shortcut.key.isEmpty && shortcut.display == nil ? [] : MenuShortcut.modifiers(data[modifiers] as? Int),
                                shortcutGlyph: shortcut.display, markCharacter: (data[mark] as? String).flatMap { $0.isEmpty ? nil : $0 },
                                isEnabled: data[enabled] as? Bool ?? root, isSeparator: separator,
                                isHidden: row.isHidden, imageData: nil, element: row.element)
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private static func attributes(_ element: AXUIElement, _ names: [String], budget: MenuReadBudget) -> [String: Any] {
        AXUIElementSetMessagingTimeout(element, messagingTimeout)
        var result: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(element, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &result)
        if status == .success,
           let values = result as? [Any], values.count == names.count {
            return Dictionary(uniqueKeysWithValues: zip(names, values))
        }
        // Providers may not support batched calls; fetch only identity and enabled state as fallback.
        guard status != .cannotComplete, status != .invalidUIElement, status != .apiDisabled else { return [:] }
        let essential = names.filter { identityAttributes.contains($0) || $0 == enabled || $0 == children || $0 == hidden }
        var values: [String: Any] = [:]
        for name in essential {
            guard budget.canContinue else { break }
            values[name] = attribute(element, name)
        }
        return values
    }
}

/// Independent consumers share one AX read until the last consumer leaves.
@MainActor
struct MenuBranchRequest {
    typealias Completion = @MainActor @Sendable ([MenuItemData]?) -> Void

    let budget: MenuReadBudget
    private(set) var completions: [UUID: Completion] = [:]

    mutating func addConsumer(_ completion: @escaping Completion) -> UUID {
        let consumer = UUID()
        completions[consumer] = completion
        return consumer
    }

    mutating func removeConsumer(_ consumer: UUID) -> Completion? {
        guard let completion = completions.removeValue(forKey: consumer) else { return nil }
        if completions.isEmpty { budget.cancel() }
        return completion
    }
}

/// Owns active application identity and lazy menu snapshots. No external application is activated.
@MainActor
final class ActiveAppModel: ObservableObject {
    @Published private(set) var bundleID = ""
    @Published private(set) var appName = ""
    @Published private(set) var menuItems: [MenuItemData] = []
    @Published private(set) var targetPID: pid_t?
    @Published private(set) var isLoadingMenus = false
    @Published private(set) var menuError: String?

    private static let axQueue = DispatchQueue(label: "ActiveAppModel.ax", qos: .userInitiated)
    private static let helpQueue = DispatchQueue(label: "ActiveAppModel.help", qos: .utility)
    private typealias MenuCompletion = MenuBranchRequest.Completion

    private var currentApp: NSRunningApplication?
    private var session = UUID()
    private var rootRequest: MenuReadBudget?
    private var loadedRoots = false
    private var branchCache: [String: [MenuItemData]] = [:]
    private var branchCacheOrder: [String] = []
    private var branchRequests: [String: MenuBranchRequest] = [:]
    private var helpRequest: MenuReadBudget?
    private var helpCompletions: [MenuCompletion] = []
    private var presentationDepth = 0
    private var actionRequests: [UUID: MenuReadBudget] = [:]
    private var notificationTokens: [NSObjectProtocol] = []

    init() {
        update()
        setupWorkspaceNotifications()
    }

    isolated deinit {
        rootRequest?.cancel()
        branchRequests.values.forEach { request in
            request.budget.cancel()
            request.completions.values.forEach { $0(nil) }
        }
        helpRequest?.cancel()
        helpCompletions.forEach { $0(nil) }
        actionRequests.values.forEach { $0.cancel() }
        notificationTokens.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
    }

    private func setupWorkspaceNotifications() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didLaunchApplicationNotification,
                     NSWorkspace.didUnhideApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let activation = notification.name == NSWorkspace.didActivateApplicationNotification
                Task { @MainActor in self?.update(forceReload: activation) }
            }
            notificationTokens.append(token)
        }
    }

    func beginMenuPresentation() {
        presentationDepth += 1
        ensureMenuItemsLoaded(force: true)
    }

    func endMenuPresentation() {
        presentationDepth = max(0, presentationDepth - 1)
        if presentationDepth == 0 {
            cancelHelp()
            cancelBranches()
        }
    }

    func update(forceReload: Bool = false) {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            if currentApp?.isTerminated != false { resetTarget() }
            return
        }
        // Our transient panels can become frontmost without changing the app whose menu is represented.
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            if currentApp?.isTerminated == true { resetTarget() }
            return
        }
        let changed = targetPID != app.processIdentifier || currentApp?.launchDate != app.launchDate
        if changed {
            resetTarget()
            currentApp = app
            targetPID = app.processIdentifier
            appName = app.localizedName ?? ""
            bundleID = app.bundleIdentifier ?? ""
        }
        ensureMenuItemsLoaded(force: changed || forceReload)
    }

    private func resetTarget() {
        rootRequest?.cancel()
        rootRequest = nil
        session = UUID()
        targetPID = nil
        cancelHelp()
        cancelBranches()
        clearBranchCache()
        actionRequests.values.forEach { $0.cancel() }
        actionRequests.removeAll()
        isLoadingMenus = false
        menuError = nil
        currentApp = nil
        loadedRoots = false
        menuItems = []
        appName = "None"
        bundleID = ""
    }

    func ensureMenuItemsLoaded(force: Bool = false) {
        guard let pid = targetPID, currentApp?.isTerminated == false, verifyAccessibility(),
              rootRequest == nil, force || !loadedRoots else { return }
        isLoadingMenus = true
        menuError = nil
        let budget = MenuReadBudget(duration: .milliseconds(900), nodeLimit: 80)
        let token = session
        let name = appName
        rootRequest = budget
        Self.run(queue: Self.axQueue, budget: budget, work: { MenuTreeReader.roots(pid: pid, session: token, appName: name, budget: budget) }) { [weak self] result in
            guard let self, self.rootRequest === budget else { return }
            self.rootRequest = nil
            self.isLoadingMenus = false
            guard self.session == token, self.targetPID == pid, !budget.isCancelled, self.verifyAccessibility() else { return }
            if let result {
                self.loadedRoots = !result.isEmpty
                if self.menuItems != result { self.menuItems = result }
                self.menuError = result.isEmpty ? "No application menus available." : nil
            } else {
                self.loadedRoots = false
                self.menuError = "Unable to read application menus."
            }
        }
    }

    func cachedMenu(for item: MenuItemData) -> [MenuItemData]? {
        guard MenuAccessPermission.isTrusted(targetBundleID: bundleID), item.pid == targetPID, item.session == session else { return nil }
        return branchCache[item.id]
    }

    @discardableResult
    func loadMenu(for item: MenuItemData, completion: @escaping @MainActor @Sendable ([MenuItemData]?) -> Void) -> UUID? {
        guard verifyAccessibility(), matchesTarget(item), item.hasSubmenu else { completion(nil); return nil }
        if let consumer = branchRequests[item.id]?.addConsumer(completion) { return consumer }
        let budget = MenuReadBudget(duration: .milliseconds(1800), nodeLimit: 500)
        var request = MenuBranchRequest(budget: budget)
        let consumer = request.addConsumer(completion)
        branchRequests[item.id] = request
        Self.run(queue: Self.axQueue, budget: budget, work: { MenuTreeReader.branch(item, budget: budget) }) { [weak self] result in
            guard let self, let request = self.branchRequests[item.id], request.budget === budget else { return }
            self.branchRequests.removeValue(forKey: item.id)
            guard self.matchesTarget(item), !budget.isCancelled, self.verifyAccessibility() else {
                request.completions.values.forEach { $0(nil) }
                return
            }
            if let result, !budget.isIncomplete { self.cache(result, for: item.id) }
            request.completions.values.forEach { $0(result) }
        }
        return consumer
    }

    /// Cancels one hover/host consumer without cancelling another consumer of the same AX read.
    func cancelMenuLoad(for item: MenuItemData, consumer: UUID) {
        guard var request = branchRequests[item.id],
              let completion = request.removeConsumer(consumer) else { return }
        if request.completions.isEmpty {
            branchRequests.removeValue(forKey: item.id)
        } else {
            branchRequests[item.id] = request
        }
        completion(nil)
    }

    func cancelMenuLoad(for item: MenuItemData) {
        guard let request = branchRequests.removeValue(forKey: item.id) else { return }
        request.budget.cancel()
        request.completions.values.forEach { $0(nil) }
    }

    func loadHelpIndex(for roots: [MenuItemData], completion: @escaping @MainActor @Sendable ([MenuItemData]?) -> Void) {
        guard verifyAccessibility(), let first = roots.first, matchesTarget(first) else { completion(nil); return }
        helpCompletions.append(completion)
        guard helpRequest == nil else { return }
        let budget = MenuReadBudget(duration: .seconds(3), nodeLimit: 700)
        helpRequest = budget
        Self.run(queue: Self.helpQueue, budget: budget, work: { MenuTreeReader.help(roots, budget: budget) }) { [weak self] result in
            guard let self, self.helpRequest === budget else { return }
            self.helpRequest = nil
            let completions = self.helpCompletions
            self.helpCompletions = []
            let valid = self.matchesTarget(first) && !budget.isCancelled && self.verifyAccessibility()
            completions.forEach { $0(valid ? result : nil) }
        }
    }

    private func cancelBranches() {
        let requests = Array(branchRequests.values)
        branchRequests.removeAll()
        requests.forEach { request in
            request.budget.cancel()
            request.completions.values.forEach { $0(nil) }
        }
    }

    func cancelHelpIndex() { cancelHelp() }

    private func cache(_ items: [MenuItemData], for id: String) {
        branchCache[id] = items
        branchCacheOrder.removeAll { $0 == id }
        branchCacheOrder.append(id)
        // Keep recent branch snapshots only; dynamic menus can expose many transient identities.
        while branchCacheOrder.count > 24 || branchCache.values.reduce(0, { $0 + $1.count }) > 2_000 {
            guard !branchCacheOrder.isEmpty else { break }
            branchCache.removeValue(forKey: branchCacheOrder.removeFirst())
        }
    }

    private func invalidateBranchCache(for item: MenuItemData) {
        guard let root = item.path.first else { return }
        let prefix = "\(item.pid)/\(item.session.uuidString)/\(root.identity)"
        let affected = branchCacheOrder.filter { $0 == prefix || $0.hasPrefix(prefix + "/") }
        for id in affected { branchCache.removeValue(forKey: id) }
        branchCacheOrder.removeAll { affected.contains($0) }
    }

    private func clearBranchCache() {
        branchCache.removeAll()
        branchCacheOrder.removeAll()
    }

    private func cancelHelp() {
        helpRequest?.cancel()
        helpRequest = nil
        let completions = helpCompletions
        helpCompletions = []
        completions.forEach { $0(nil) }
    }

    func performAction(for item: MenuItemData) {
        guard verifyAccessibility(), matchesTarget(item), item.isEnabled, !item.isHidden, !item.isSeparator, !item.hasSubmenu else { return }
        cancelHelp()
        let budget = MenuReadBudget(duration: .milliseconds(1200), nodeLimit: 80)
        let requestID = UUID()
        actionRequests[requestID] = budget
        Self.run(queue: Self.axQueue, budget: budget, work: { MenuTreeReader.perform(item, budget: budget) }) { [weak self] _ in
            guard let self, self.actionRequests.removeValue(forKey: requestID) != nil,
                  self.matchesTarget(item) else { return }
            self.invalidateBranchCache(for: item)
            self.ensureMenuItemsLoaded(force: true)
        }
    }

    private func verifyAccessibility() -> Bool {
        guard MenuAccessPermission.isTrusted(targetBundleID: bundleID) else {
            let message = MenuAccessPermission.current.requiredMessage
            if menuError != message {
                menuError = message
                session = UUID()
                rootRequest?.cancel()
                rootRequest = nil
                cancelHelp()
                cancelBranches()
                clearBranchCache()
                actionRequests.values.forEach { $0.cancel() }
                actionRequests.removeAll()
                loadedRoots = false
                isLoadingMenus = false
                menuItems = []
            }
            return false
        }
        return true
    }

    private func matchesTarget(_ item: MenuItemData) -> Bool {
        targetPID == item.pid && session == item.session && currentApp?.isTerminated == false
    }

    /// The main run loop's common modes deliver results while NSMenu tracks input.
    private static func run<T: Sendable>(queue: DispatchQueue, budget: MenuReadBudget,
                                         work: @escaping @Sendable () -> T,
                                         completion: @escaping @MainActor @Sendable (T) -> Void) {
        queue.async {
            let result = work()
            RunLoop.main.perform(inModes: [.common]) {
                MainActor.assumeIsolated { completion(result) }
            }
        }
    }
}
