import SwiftUI
import AppKit
import Combine

/// Owns one native menu branch. Descendants stay as lightweight placeholders
/// until AppKit opens them, and only the active branch is refreshed.
@MainActor
final class NSMenuHosting: NSObject, NSMenuDelegate, NSSearchFieldDelegate {
    let menu = NSMenu()
    private let model: ActiveAppModel
    private var branch: MenuItemData?
    private var roots: [MenuItemData]
    private var path: [String]
    private let screenConfinement: NSRect?
    private let onAction: (MenuItemData) -> Void
    private let onClose: (() -> Void)?
    private struct NativeRow {
        var item: MenuItemData
        var renderPath: [String]
        let native: NSMenuItem
        let child: NSMenuHosting?
    }

    private var rows: [NativeRow] = []
    private var childMenus: [NSMenuHosting] { rows.compactMap(\.child) }
    private var currentItems: [MenuItemData]?
    private var pendingItems: [MenuItemData]?
    private var generation = 0
    private var branchRequest: (item: MenuItemData, consumer: UUID)?
    private var branchHasFreshSnapshot = false
    private var pinnedOpenWidth = false
    private var isReconciling = false
    private var rootObservation: AnyCancellable?
    private var rootUpdateScheduled = false
    private var messageTitle: String?
    private(set) var isOpen = false

    private var searchField: NSSearchField?
    private var searchItem: NSMenuItem?
    private var helpIndex: [SearchEntry]?
    private var loadingHelp = false
    private var helpGeneration = 0
    private var helpFailed = false

    private struct SearchEntry {
        let path: [String]
        let item: MenuItemData
        var title: String { path.joined(separator: " › ") }
    }

    init(model: ActiveAppModel, branch: MenuItemData?, roots: [MenuItemData],
         path: [String], isHelp: Bool = false, primeCache: Bool = false,
         screenConfinement: NSRect? = nil, onClose: (() -> Void)? = nil, onAction: @escaping (MenuItemData) -> Void) {
        self.model = model
        self.branch = branch
        self.roots = roots
        self.path = path
        self.screenConfinement = screenConfinement
        self.onAction = onAction
        self.onClose = onClose
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        if isHelp { installSearchField() }
        if let branch {
            if primeCache, let cached = model.cachedMenu(for: branch) {
                currentItems = cached
            }
        } else {
            currentItems = roots
        }
        render()
    }

    func confinementRect(for menu: NSMenu, on screen: NSScreen?) -> NSRect {
        // Zero retains AppKit's standard screen-fit behavior for all other menus.
        screenConfinement ?? .zero
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let properties = menu.propertiesToUpdate
        guard !isReconciling, properties.contains(.propertyItemTitle) || properties.contains(.propertyItemImage) else { return }
        if !isOpen { resetPinnedWidth() }
        if let branch {
            // Cache is opening-time hydration only. An incomplete fresh result may not
            // replace the cache, so rereading it mid-tracking would revert visible rows.
            guard !isOpen else { return }
            if let cached = model.cachedMenu(for: branch) {
                if cached != currentItems || pendingItems != nil { apply(cached) }
            } else if pendingItems != nil {
                render()
            }
        } else {
            updateRoots()
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard !isOpen else { return }
        isOpen = true
        generation += 1
        let request = generation
        guard let branch else {
            rootObservation = model.objectWillChange.sink { [weak self] _ in
                self?.scheduleRootUpdate()
            }
            scheduleRootUpdate()
            return
        }
        branchHasFreshSnapshot = false
        if let cached = model.cachedMenu(for: branch) {
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isOpen, self.generation == request,
                          !self.branchHasFreshSnapshot else { return }
                    self.apply(cached)
                }
            }
        }
        let consumer = model.loadMenu(for: branch) { [weak self] items in
            // AppKit forbids changing menu structure inside menuWillOpen/menuDidClose.
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isOpen, self.generation == request else { return }
                    self.branchRequest = nil
                    if let items {
                        self.branchHasFreshSnapshot = true
                        self.apply(items)
                    } else if self.currentItems == nil {
                        self.replaceWithMessage("Menu unavailable")
                    }
                }
            }
        }
        if let consumer { branchRequest = (branch, consumer) }
    }

    func menuDidClose(_ menu: NSMenu) {
        isOpen = false
        generation += 1
        cancelOutstandingRequests()
        let closedGeneration = generation
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.isOpen, self.generation == closedGeneration else { return }
                self.resetPinnedWidth()
            }
        }
        onClose?()
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        if item == nil { schedulePendingReconciliation() }
    }

    func invalidate() {
        isOpen = false
        generation += 1
        cancelOutstandingRequests()
        menu.delegate = nil
        childMenus.forEach { $0.invalidate() }
        rows.removeAll()
    }

    private func cancelOutstandingRequests() {
        if let request = branchRequest {
            branchRequest = nil
            model.cancelMenuLoad(for: request.item, consumer: request.consumer)
        }
        rootObservation?.cancel()
        rootObservation = nil
        rootUpdateScheduled = false
        cancelHelpRequest()
    }

    private func scheduleRootUpdate() {
        guard isOpen, !rootUpdateScheduled else { return }
        rootUpdateScheduled = true
        let request = generation
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isOpen, self.generation == request else { return }
                self.rootUpdateScheduled = false
                self.updateRoots()
            }
        }
    }

    private func updateRoots() {
        roots = model.menuItems
        apply(roots)
    }

    private var emptyRootMessage: String {
        model.menuError ?? (model.isLoadingMenus ? "Loading menus…" : "No application menus")
    }

    private func cancelHelpRequest() {
        helpGeneration += 1
        if loadingHelp {
            loadingHelp = false
            model.cancelHelpIndex()
        }
    }

    private func apply(_ items: [MenuItemData]) {
        currentItems = items
        // Search results are user-driven and separate from the branch snapshot.
        // A branch refresh must not rebuild them while the user is typing.
        if let query = searchField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
           !query.isEmpty {
            pendingItems = nil
            return
        }
        render()
    }

    private func childClosed() {
        schedulePendingReconciliation()
    }

    private func schedulePendingReconciliation() {
        guard pendingItems != nil else { return }
        let request = generation
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isOpen, self.generation == request,
                      !self.childMenus.contains(where: { $0.isOpen }),
                      self.menu.highlightedItem == nil, let items = self.pendingItems else { return }
                self.apply(items)
            }
        }
    }

    private func clearRows() {
        childMenus.forEach { $0.invalidate() }
        rows.removeAll()
        messageTitle = nil
        while menu.items.count > rowOffset {
            menu.removeItem(at: menu.items.count - 1)
        }
    }

    private var rowOffset: Int { searchItem == nil ? 0 : 1 }

    private func render() {
        if let query = searchField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines),
           !query.isEmpty {
            refreshHelpSearch()
            return
        }
        guard let currentItems else {
            replaceWithMessage("Loading…")
            return
        }
        reconcile(currentItems.filter { !$0.isHidden })
    }

    private func reconcile(_ items: [MenuItemData]) {
        guard !isReconciling else { return }
        isReconciling = true
        defer { isReconciling = false }
        let matches = NativeMenuRowReconciliation.matchingIndices(current: rows.map(\.item), next: items)
        if NativeMenuRowReconciliation.isInPlace(matches, oldCount: rows.count), !rows.isEmpty {
            pendingItems = nil
            for index in rows.indices {
                rows[index] = update(rows[index], with: items[index])
            }
            return
        }

        // Real structure changes can interrupt AppKit tracking. Keep matched rows
        // fresh, disable obsolete rows, and defer mutations while a row or child is active.
        if isOpen, !rows.isEmpty,
           menu.highlightedItem != nil || childMenus.contains(where: { $0.isOpen }) {
            pendingItems = currentItems
            let retained = Set(matches.compactMap { $0 })
            for (index, oldIndex) in matches.enumerated() {
                if let oldIndex { rows[oldIndex] = update(rows[oldIndex], with: items[index]) }
            }
            for index in rows.indices where !retained.contains(index) {
                if !rows[index].native.isSeparatorItem {
                    rows[index].native.isEnabled = false
                    rows[index].native.representedObject = nil
                }
            }
            return
        }

        pendingItems = nil
        if items.isEmpty {
            replaceWithMessage(branch == nil ? emptyRootMessage : "No menu items")
            return
        }

        if rows.isEmpty {
            clearRows() // Remove the initial loading/message or prior search results.
        } else {
            pinOpenWidth()
        }
        let previousRows = rows
        let retained = Set(matches.compactMap { $0 })
        for index in previousRows.indices where !retained.contains(index) {
            let row = previousRows[index]
            row.child?.invalidate()
            menu.removeItem(row.native)
        }

        var nextRows: [NativeRow] = []
        nextRows.reserveCapacity(items.count)
        for (index, item) in items.enumerated() {
            let row: NativeRow
            if let oldIndex = matches[index] {
                row = update(previousRows[oldIndex], with: item)
            } else {
                row = makeRow(item, path: path)
            }
            let targetIndex = rowOffset + index
            let existingIndex = menu.index(of: row.native)
            if existingIndex != targetIndex {
                if existingIndex >= 0 { menu.removeItem(row.native) }
                menu.insertItem(row.native, at: targetIndex)
            }
            nextRows.append(row)
        }
        rows = nextRows
        messageTitle = nil
    }

    private func update(_ row: NativeRow, with item: MenuItemData) -> NativeRow {
        var result = row
        if row.item.title != item.title || row.item.shortcutGlyph != item.shortcutGlyph ||
            row.item.keyEquivalent != item.keyEquivalent || row.item.keyModifiers != item.keyModifiers {
            pinOpenWidth()
        }
        NativeMenuRowMetadata.update(row.native, previous: row.item, item: item, path: path,
                                     previousPath: row.renderPath, appName: model.appName)
        result.item = item
        result.renderPath = path
        row.child?.updateContext(branch: item, roots: roots, path: path + [item.title])
        return result
    }

    private func updateContext(branch: MenuItemData, roots: [MenuItemData], path: [String]) {
        let pathChanged = self.path != path
        self.branch = branch
        self.roots = roots
        self.path = path
        let query = searchField?.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if pathChanged, !rows.isEmpty, query.isEmpty {
            render()
        }
        // Preserve any active request's exact original key for cancellation.
        // New opens use the fresh branch payload, and the model revalidates volatile AX paths.
    }

    private func pinOpenWidth() {
        guard isOpen, !rows.isEmpty, !pinnedOpenWidth else { return }
        pinnedOpenWidth = true
        let width = menu.size.width
        guard width > 0 else { return }
        menu.minimumWidth = max(menu.minimumWidth, width)
    }

    private func resetPinnedWidth() {
        guard pinnedOpenWidth else { return }
        pinnedOpenWidth = false
        menu.minimumWidth = 0
    }

    private func replaceWithMessage(_ message: String) {
        if let searchField, !searchField.stringValue.isEmpty { return }
        guard messageTitle != message || !rows.isEmpty else { return }
        clearRows()
        addMessage(message)
    }

    private func addMessage(_ message: String) {
        let item = NSMenuItem(title: message, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
        messageTitle = message
    }

    private func makeRow(_ item: MenuItemData, path: [String], displayTitle: String? = nil,
                         expandSubmenu: Bool = true) -> NativeRow {
        if item.isSeparator {
            return NativeRow(item: item, renderPath: path, native: .separator(), child: nil)
        }
        let native = NSMenuItem(title: "", action: #selector(performAction(_:)), keyEquivalent: "")
        native.target = self
        NativeMenuRowMetadata.update(native, previous: nil, item: item, path: path,
                                     appName: model.appName, displayTitle: displayTitle)
        let child: NSMenuHosting?
        if item.hasSubmenu && expandSubmenu {
            let host = NSMenuHosting(model: model, branch: item, roots: roots,
                                     path: path + [item.title],
                                     isHelp: path.isEmpty && Self.isHelpTitle(item.title),
                                     onClose: { [weak self] in self?.childClosed() }, onAction: onAction)
            native.action = nil
            native.target = nil
            native.submenu = host.menu
            native.isEnabled = item.isEnabled
            child = host
        } else {
            child = nil
        }
        return NativeRow(item: item, renderPath: path, native: native, child: child)
    }

    static func isHelpTitle(_ title: String) -> Bool {
        ["Help", "\u{421}\u{43F}\u{440}\u{430}\u{432}\u{43A}\u{430}"].contains(title)
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? MenuItemData, item.isEnabled, !item.hasSubmenu else { return }
        onAction(item)
    }

    private func installSearchField() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 32))
        let field = NSSearchField(frame: NSRect(x: 8, y: 5, width: 284, height: 22))
        field.placeholderString = "Search Menus"
        field.sendsSearchStringImmediately = true
        field.sendsWholeSearchString = false
        field.delegate = self
        container.addSubview(field)
        let item = NSMenuItem()
        item.view = container
        searchField = field
        searchItem = item
        menu.addItem(item)
    }

    func controlTextDidChange(_ notification: Notification) {
        guard isOpen else { return }
        refreshHelpSearch()
    }

    private func refreshHelpSearch() {
        guard let searchField else { return }
        let query = searchField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if query.isEmpty {
            cancelHelpRequest()
            helpFailed = false
            render()
            return
        }
        clearRows()
        if let helpIndex {
            let matches = helpIndex.lazy.filter { $0.title.localizedCaseInsensitiveContains(query) }.prefix(25)
            if matches.isEmpty {
                addMessage("No matches")
            } else {
                for entry in matches {
                    menu.addItem(makeRow(entry.item, path: Array(entry.path.dropLast()),
                                         displayTitle: entry.title, expandSubmenu: false).native)
                }
            }
        } else if helpFailed {
            addMessage("Search unavailable")
        } else {
            addMessage("Searching…")
            guard !loadingHelp else { return }
            loadingHelp = true
            helpGeneration += 1
            let request = helpGeneration
            model.loadHelpIndex(for: roots) { [weak self] tree in
                guard let self, self.isOpen, self.helpGeneration == request else { return }
                self.loadingHelp = false
                if let tree {
                    self.helpIndex = Self.searchEntries(tree, path: [])
                } else {
                    self.helpFailed = true
                }
                self.refreshHelpSearch()
            }
        }
    }

    private static func searchEntries(_ items: [MenuItemData], path: [String]) -> [SearchEntry] {
        items.flatMap { item -> [SearchEntry] in
            guard !item.isHidden, !item.isSeparator else { return [] }
            let itemPath = path + [item.title]
            if item.hasSubmenu {
                return searchEntries(item.submenu ?? [], path: itemPath)
            }
            return item.isEnabled ? [SearchEntry(path: itemPath, item: item)] : []
        }
    }
}

/// Matches displayed rows to current AX paths without treating volatile titles
/// as structural identity. The model performs the actual same-element validation.
enum NativeMenuRowReconciliation {
    static func matchingIndices(current: [MenuItemData], next: [MenuItemData]) -> [Int?] {
        let byPath = Dictionary(grouping: current.indices) { current[$0].path.map(\.index) }
        var used = Set<Int>()
        return next.map { item in
            let candidates = byPath[item.path.map(\.index), default: []].filter {
                !used.contains($0) && current[$0].hasSamePresentationIdentity(as: item)
            }
            guard candidates.count == 1, let match = candidates.first else { return nil }
            used.insert(match)
            return match
        }
    }

    static func isInPlace(_ matches: [Int?], oldCount: Int) -> Bool {
        matches.count == oldCount && matches.enumerated().allSatisfy { $0.offset == $0.element }
    }
}

/// Patches the existing AppKit row without replacing its action or submenu.
@MainActor
enum NativeMenuRowMetadata {
    static func update(_ native: NSMenuItem, previous: MenuItemData?, item: MenuItemData,
                       path: [String], previousPath: [String]? = nil,
                       appName: String, displayTitle: String? = nil) {
        guard !item.isSeparator else { return }
        let titleParts = (displayTitle ?? item.title).components(separatedBy: .newlines)
        let title = titleParts.first ?? item.title
        if native.title != title { native.title = title }
        var subtitle = titleParts.dropFirst().filter { !$0.isEmpty }.joined(separator: "\n")
        if item.keyEquivalent.isEmpty, let glyph = item.shortcutGlyph {
            if !subtitle.isEmpty { subtitle += "\n" }
            subtitle += shortcutModifiers(item.keyModifiers) + glyph
        }
        let subtitleValue = subtitle.isEmpty ? nil : subtitle
        if native.subtitle != subtitleValue { native.subtitle = subtitleValue }
        // AppKit does not retain a key equivalent on an item with a submenu.
        let key = item.hasSubmenu ? "" : item.keyEquivalent
        let modifiers = item.hasSubmenu ? [] : item.keyModifiers
        if native.keyEquivalent != key { native.keyEquivalent = key }
        if native.keyEquivalentModifierMask != modifiers { native.keyEquivalentModifierMask = modifiers }
        if native.isEnabled != item.isEnabled { native.isEnabled = item.isEnabled }
        // Even visually equal rows receive the latest action path/AX payload.
        native.representedObject = item

        if previous?.markCharacter != item.markCharacter {
            if let oldMark = previous?.markCharacter, !["", "✓", "✔", "-", "–", "—"].contains(oldMark) {
                native.onStateImage = NSMenuItem().onStateImage
            }
            switch item.markCharacter {
            case "✓", "✔": native.state = .on
            case "-", "–", "—": native.state = .mixed
            case let mark? where !mark.isEmpty:
                native.onStateImage = markImage(mark)
                native.state = .on
            default: native.state = .off
            }
        }

        let selector = semanticSelector(item, path: path, appName: appName)
        let previousSelector = previous.flatMap { semanticSelector($0, path: previousPath ?? path, appName: appName) }
        if previous == nil || previous?.imageData != item.imageData || previousSelector != selector {
            let image = menuImage(data: item.imageData, selector: selector)
            native.image = image
            native.setCompatibleImageVisibility(image == nil ? .hidden : .visible)
        }
    }

    private static func semanticSelector(_ item: MenuItemData, path: [String], appName: String) -> String? {
        guard !item.hasSubmenu else { return nil }
        return StandardApplicationMenuIcon.selector(title: item.title, path: path, key: item.keyEquivalent,
                                                    modifiers: item.keyModifiers, appName: appName)
    }

    private static func menuImage(data: Data?, selector: String?) -> NSImage? {
        if let data, let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 {
            let scale = min(1, 16 / max(image.size.width, image.size.height))
            image.size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
            return image
        }
        guard let selector else { return nil }
        // The scratch item is never attached or executed; AppKit supplies its standard image.
        let scratch = NSMenuItem(title: "", action: NSSelectorFromString(selector), keyEquivalent: "")
        return scratch.image?.copy() as? NSImage
    }

    private static func markImage(_ mark: String) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.menuFont(ofSize: 0),
            .foregroundColor: NSColor.black
        ]
        let size = (mark as NSString).size(withAttributes: attributes)
        let image = NSImage(size: size, flipped: false) { rect in
            (mark as NSString).draw(in: rect, withAttributes: attributes)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func shortcutModifiers(_ modifiers: NSEvent.ModifierFlags) -> String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        return result
    }
}

/// Restricts AppKit semantic icons to canonical commands with a matching root
/// and shortcut. App-provided images always take precedence.
enum StandardApplicationMenuIcon {
    private typealias Command = (key: String, modifiers: NSEvent.ModifierFlags, selector: String)

    private static let fileCommands: [String: Command] = [
        "New": ("n", .command, "newDocument:"),
        "New Document": ("n", .command, "newDocument:"),
        "Open…": ("o", .command, "openDocument:"),
        "Close": ("w", .command, "performClose:"),
        "Save": ("s", .command, "saveDocument:"),
        "Save As…": ("s", [.command, .shift], "saveDocumentAs:"),
        "Print…": ("p", .command, "print:")
    ]
    private static let editCommands: [String: Command] = [
        "Cut": ("x", .command, "cut:"),
        "Copy": ("c", .command, "copy:"),
        "Paste": ("v", .command, "paste:"),
        "Undo": ("z", .command, "undo:"),
        "Redo": ("z", [.command, .shift], "redo:"),
        "Select All": ("a", .command, "selectAll:")
    ]

    static func selector(title: String, path: [String], key: String, modifiers: NSEvent.ModifierFlags,
                         appName: String) -> String? {
        guard path.count == 1, let root = path.first else { return nil }
        let key = key.lowercased()
        if root == appName, !appName.isEmpty, modifiers == .command {
            if (title == "Settings…" || title == "Preferences…"), key == "," { return "showPreferences:" }
            if title == "Quit " + appName, key == "q" { return "terminate:" }
        }
        let command: Command?
        switch root {
        case "File": command = fileCommands[title]
        case "Edit": command = editCommands[title]
        default: return nil
        }
        guard let command, key == command.key, modifiers == command.modifiers else { return nil }
        return command.selector
    }
}
