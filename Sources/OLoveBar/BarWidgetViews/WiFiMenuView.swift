import AppKit
import Combine

/// Wi-Fi menu with rich custom rows (badge + SSID + lock) matching the volume
/// widget's idiom. Hover highlight is driven by a mouse-position poll on a
/// .common-mode timer, because NSView.mouseEntered doesn't fire inside an
/// NSMenu's tracking run loop.
@MainActor
final class WiFiMenuHandler: NSObject {
    let menu = NSMenu()

    private let controller: WiFiNetworksController
    private let rowWidth: CGFloat = 300
    private let rowInset: CGFloat = 12
    private let menuFont = NSFont.menuFont(ofSize: 0)
    private var othersExpanded = false

    private var observation: AnyCancellable?
    private var pendingRebuild = false
    private let showDetails: Bool
    private var hoverTimer: Timer?
    private var lastSignature: MenuSignature?
    private weak var scanSpinner: NSProgressIndicator?

    private struct MenuSignature: Equatable {
        let powered: Bool
        let connected: Bool
        let ssid: String?
        let restricted: Bool
        let pending: Bool
        let changing: Bool
        let hasRoute: Bool
        let connectingSSID: String?
        let expanded: Bool
        let error: String?
        let retrySSID: String?
        let signal: Int?
        let networks: [NetworkSignature]
        let remoteHotspots: [RemoteHotspot]
        let details: [String]
    }

    private struct NetworkSignature: Equatable {
        let id: String
        let signal: Int?
        let secure: Bool
        let hotspot: Bool
        let known: Bool
    }
    /// Rich rows currently in the menu (main list + expanded section), tracked
    /// for hover updates. Cleared and refilled on every rebuild.
    private var rows: [HoverRowView] = []
    /// Keeps switch/click targets alive across the current build.
    private var retainedTargets: [Any] = []

    init(controller: WiFiNetworksController, showDetails: Bool) {
        self.controller = controller
        self.showDetails = showDetails
        super.init()
        menu.autoenablesItems = false
        menu.minimumWidth = rowWidth
        rebuild()

        observation = controller.objectWillChange.sink { [weak self] in
            MainActor.assumeIsolated {
                self?.scheduleRebuild()
            }
        }

        // Drive hover highlight from the live cursor position.
        let hover = Timer(timeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        }
        RunLoop.main.add(hover, forMode: .common)
        hoverTimer = hover
    }

    func invalidate() {
        observation?.cancel()
        observation = nil
        hoverTimer?.invalidate()
        hoverTimer = nil
    }

    // MARK: - Hover

    private func updateHover() {
        let mouse = NSEvent.mouseLocation
        for row in rows {
            guard let window = row.window else { row.setHovered(false); continue }
            let inWindow = row.convert(row.bounds, to: nil)
            let onScreen = window.convertToScreen(inWindow)
            row.setHovered(row.onClick != nil && onScreen.contains(mouse))
        }
    }

    // MARK: - Change detection

    private func currentSignature() -> MenuSignature {
        let networks = controller.networks.map {
            NetworkSignature(id: $0.id, signal: $0.signalFraction.map { Int($0 * 3) },
                             secure: $0.isSecure, hotspot: $0.isHotspot, known: $0.isKnown)
        }
        return MenuSignature(
            powered: controller.isPowerOn, connected: controller.connection.associated,
            ssid: controller.currentSSID, restricted: controller.locationRestricted,
            pending: controller.locationPending, changing: controller.isChanging, hasRoute: controller.hasRoute,
            connectingSSID: controller.connectingSSID, expanded: othersExpanded,
            error: controller.lastError, retrySSID: controller.retryNetwork?.ssid,
            signal: controller.signalFraction.map { Int($0 * 3) }, networks: networks,
            remoteHotspots: controller.remoteHotspots,
            details: showDetails ? controller.connection.details : []
        )
    }

    private func updateSpinner() {
        if controller.isScanning || controller.isChanging {
            scanSpinner?.startAnimation(nil)
        } else {
            scanSpinner?.stopAnimation(nil)
        }
    }

    private func scheduleRebuild() {
        guard !pendingRebuild else { return }
        pendingRebuild = true
        // Coalesce a snapshot's published properties in the menu tracking run loop.
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.observation != nil else { return }
                self.pendingRebuild = false
                if self.currentSignature() != self.lastSignature { self.rebuild() }
                self.updateSpinner()
            }
        }
    }

    // MARK: - Build

    private func rebuild() {
        lastSignature = currentSignature()
        retainedTargets.removeAll()
        rows.removeAll()
        menu.removeAllItems()

        let header = NSMenuItem()
        header.view = headerView()
        menu.addItem(header)
        menu.addItem(.separator())

        if controller.isPowerOn {
            if !controller.connection.associated { addDisabledItem("Not connected") }
            if controller.connection.associated && !controller.hasRoute {
                addDisabledItem("No network route")
            }
            if controller.locationRestricted {
                addDisabledItem("Location Services access is required for network names")
                addActionItem("Location Services Settings…") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Location-Settings.extension")!)
                }
            }
            if controller.locationPending { addDisabledItem("Waiting for Location Services permission…") }
            addNetworkSections()
        } else {
            addDisabledItem(controller.statusText)
        }

        if let error = controller.lastError {
            addSectionSeparatorIfNeeded()
            addDisabledItem(error)
            if let network = controller.retryNetwork, !controller.isChanging {
                addActionItem("Retry \(network.ssid)…") { [weak self] in
                    guard let self else { return }
                    let controller = self.controller
                    self.menu.cancelTracking()
                    DispatchQueue.main.async {
                        if network.isSecure { Self.promptForPassword(network, controller: controller) }
                        else { controller.connect(to: network) }
                    }
                }
            }
        }

        if showDetails {
            addSectionSeparatorIfNeeded()
            for detail in controller.connection.details { addDisabledItem(detail) }
            if !controller.connection.details.isEmpty {
                addActionItem("Copy Connection Details") { [weak self] in
                    guard let self else { return }
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    pasteboard.setString(self.controller.connection.details.joined(separator: "\n"), forType: .string)
                }
            }
            addActionItem("Open Wireless Diagnostics…") {
                NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/Applications/Wireless Diagnostics.app"))
            }
        }

        addSectionSeparatorIfNeeded()
        addActionItem("Wi-Fi Settings…") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.wifi-settings-extension")!)
        }
    }

    private func addSectionSeparatorIfNeeded() {
        if menu.items.last?.isSeparatorItem == false { menu.addItem(.separator()) }
    }

    private func addNetworkSections() {
        if !controller.hotspots.isEmpty || !controller.remoteHotspots.isEmpty {
            addSectionSeparatorIfNeeded()
            menu.addItem(.sectionHeader(title: "Personal Hotspots"))
            for hotspot in controller.remoteHotspots {
                let row = networkRow(
                    ssid: hotspot.name, isSecure: true, isHotspot: true, signalFraction: nil,
                    isConnected: false, isConnecting: controller.connectingSSID == hotspot.name,
                    onClick: controller.isChanging ? nil : { [weak self] in
                        guard let self else { return }
                        self.controller.connect(to: hotspot)
                        self.menu.cancelTracking()
                    }
                )
                row.setAccessibilityLabel("\(hotspot.name), Instant Hotspot")
                addItem(row)
            }
            for network in controller.hotspots {
                addRow(for: network)
            }
        }

        if controller.connection.associated || !controller.known.isEmpty {
            addSectionSeparatorIfNeeded()
            menu.addItem(.sectionHeader(title: "Known Networks"))
            if controller.connection.associated {
                addConnectedRow(ssid: controller.currentSSID ?? "Connected")
            }
            for network in controller.known {
                addRow(for: network)
            }
        }

        let canJoinHiddenNetwork = !controller.locationRestricted && !controller.locationPending
        if !controller.others.isEmpty || canJoinHiddenNetwork {
            addSectionSeparatorIfNeeded()
            addDisclosureRow(expanded: othersExpanded) { [weak self] in
                guard let self else { return }
                self.othersExpanded.toggle()
                self.rebuild()
            }
            if othersExpanded {
                for network in controller.others {
                    addRow(for: network)
                }
                if canJoinHiddenNetwork && !controller.isChanging {
                    addActionItem("Join Other Network…") { [weak self] in
                        guard let self else { return }
                        let controller = self.controller
                        self.menu.cancelTracking()
                        DispatchQueue.main.async { Self.promptForHiddenNetwork(controller: controller) }
                    }
                }
            }
        }
    }

    // MARK: - Rows

    private func addConnectedRow(ssid: String) {
        let entry = controller.currentNetwork
        let row = networkRow(
            ssid: ssid,
            isSecure: entry?.isSecure ?? true,
            isHotspot: entry?.isHotspot ?? false,
            signalFraction: controller.signalFraction,
            isConnected: true,
            isConnecting: false,
            onClick: controller.isChanging ? nil : { [weak self] in self?.controller.disconnect() }
        )
        row.setAccessibilityLabel("\(ssid), connected")
        row.setAccessibilityHelp("Disconnect from this network")
        row.setAccessibilityEnabled(!controller.isChanging)
        addItem(row, title: "Disconnect", action: row.onClick)
    }

    private func addRow(for network: ScannedNetwork) {
        let controller = self.controller
        let row = networkRow(
            ssid: network.ssid,
            isSecure: network.isSecure,
            isHotspot: network.isHotspot,
            signalFraction: network.signalFraction,
            isConnected: false,
            isConnecting: controller.connectingSSID == network.ssid,
            onClick: controller.isChanging ? nil : { [weak self] in
                self?.menu.cancelTracking()
                DispatchQueue.main.async {
                    if network.isSecure && !network.isKnown {
                        WiFiMenuHandler.promptForPassword(network, controller: controller)
                    } else {
                        controller.connect(to: network)
                    }
                }
            }
        )
        addItem(row)
    }

    // MARK: - View builders

    private func networkRow(
        ssid: String,
        isSecure: Bool,
        isHotspot: Bool,
        signalFraction: Double?,
        isConnected: Bool,
        isConnecting: Bool,
        onClick: (() -> Void)?
    ) -> HoverRowView {
        let height: CGFloat = 34
        let row = HoverRowView(frame: NSRect(x: 0, y: 0, width: rowWidth, height: height))
        row.onClick = onClick
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.button)
        row.setAccessibilityLabel(ssid)
        rows.append(row)

        let badge = NSView(frame: NSRect(x: rowInset, y: (height - 26) / 2, width: 26, height: 26))
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 13
        badge.layer?.backgroundColor = (isConnected
            ? NSColor.controlAccentColor
            : NSColor.quaternaryLabelColor).cgColor

        let glyph = NSImageView(frame: NSRect(x: 5, y: 5, width: 16, height: 16))
        let name = isHotspot ? "personalhotspot" : "wifi"
        if let signalFraction, !isHotspot {
            glyph.image = NSImage(systemSymbolName: name, variableValue: signalFraction, accessibilityDescription: nil)
        } else {
            glyph.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        }
        glyph.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        glyph.contentTintColor = isConnected ? .white : .labelColor
        badge.addSubview(glyph)
        row.addSubview(badge)

        var trailing = rowWidth - rowInset

        if isConnecting {
            let spinner = NSProgressIndicator(frame: NSRect(x: trailing - 16, y: (height - 16) / 2, width: 16, height: 16))
            spinner.style = .spinning
            spinner.controlSize = .small
            spinner.startAnimation(nil)
            row.addSubview(spinner)
            trailing -= 22
        }

        if isSecure {
            let lock = NSImageView(frame: NSRect(x: trailing - 12, y: (height - 14) / 2, width: 12, height: 14))
            lock.image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: nil)
            lock.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
            lock.contentTintColor = .secondaryLabelColor
            row.addSubview(lock)
            trailing -= 20
        }

        let label = NSTextField(labelWithString: ssid)
        label.font = isConnected ? .systemFont(ofSize: menuFont.pointSize, weight: .medium) : menuFont
        label.textColor = .labelColor
        label.lineBreakMode = .byTruncatingTail
        let textOrigin = rowInset + 26 + 10
        let textHeight = label.intrinsicContentSize.height
        label.frame = NSRect(x: textOrigin, y: (height - textHeight) / 2,
                             width: max(0, trailing - textOrigin), height: textHeight)
        row.addSubview(label)

        return row
    }

    private func addDisclosureRow(expanded: Bool, onClick: @escaping () -> Void) {
        let height: CGFloat = 28
        let row = HoverRowView(frame: NSRect(x: 0, y: 0, width: rowWidth, height: height))
        row.onClick = onClick
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.button)
        row.setAccessibilityLabel(expanded ? "Collapse Other Networks" : "Expand Other Networks")
        rows.append(row)

        let label = NSTextField(labelWithString: "Other Networks")
        label.font = .systemFont(ofSize: menuFont.pointSize, weight: .semibold)
        label.textColor = .labelColor
        let textHeight = label.intrinsicContentSize.height
        label.frame = NSRect(x: rowInset, y: (height - textHeight) / 2,
                             width: rowWidth - 60, height: textHeight)
        row.addSubview(label)

        let chevron = NSImageView(frame: NSRect(x: rowWidth - rowInset - 12, y: (height - 12) / 2, width: 12, height: 12))
        chevron.image = NSImage(
            systemSymbolName: expanded ? "chevron.down" : "chevron.right",
            accessibilityDescription: nil
        )
        chevron.contentTintColor = .secondaryLabelColor
        row.addSubview(chevron)

        addItem(row)
    }

    private func headerView() -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: rowWidth, height: 34))

        let title = NSTextField(labelWithString: "Wi-Fi")
        title.font = .systemFont(ofSize: menuFont.pointSize, weight: .semibold)
        title.textColor = .labelColor
        let titleHeight = title.intrinsicContentSize.height
        title.frame = NSRect(x: rowInset, y: (34 - titleHeight) / 2, width: 120, height: titleHeight)
        container.addSubview(title)

        let spinner = NSProgressIndicator(frame: NSRect(x: 60, y: 9, width: 16, height: 16))
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        container.addSubview(spinner)
        scanSpinner = spinner
        updateSpinner()

        // Default control size renders as a proper switch (mini reads as a button).
        let toggle = NSSwitch()
        toggle.state = controller.isPowerOn ? .on : .off
        toggle.isEnabled = !controller.isChanging
        toggle.setAccessibilityLabel("Wi-Fi")
        let size = toggle.fittingSize
        toggle.frame = NSRect(x: rowWidth - size.width - rowInset, y: (34 - size.height) / 2, width: size.width, height: size.height)
        let target = SwitchTarget { [weak self] on in
            self?.controller.setPower(on)
        }
        toggle.target = target
        toggle.action = #selector(SwitchTarget.changed(_:))
        retainedTargets.append(target)
        container.addSubview(toggle)

        return container
    }

    private func addDisabledItem(_ title: String) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        menu.addItem(item)
    }

    private func addActionItem(_ title: String, action: @escaping () -> Void) {
        let item = NSMenuItem(title: title, action: #selector(ClickTarget.fire), keyEquivalent: "")
        let target = ClickTarget(action)
        item.target = target
        retainedTargets.append(target)
        menu.addItem(item)
    }

    private func addItem(_ view: NSView, title: String = "", action: (() -> Void)? = nil) {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.view = view
        if let action {
            let target = ClickTarget(action)
            item.target = target
            item.action = #selector(ClickTarget.fire)
            retainedTargets.append(target)
        }
        menu.addItem(item)
    }

    // MARK: - Password

    private static func promptForHiddenNetwork(controller: WiFiNetworksController) {
        let alert = NSAlert()
        alert.messageText = "Join Other Network"
        alert.informativeText = "Enter the network name and password. Leave the password blank for an open network."
        alert.addButton(withTitle: "Join")
        alert.addButton(withTitle: "Cancel")
        let fields = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 58))
        let name = NSTextField(frame: NSRect(x: 0, y: 32, width: 260, height: 24))
        name.placeholderString = "Network name"
        let password = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        password.placeholderString = "Password"
        fields.addSubview(name)
        fields.addSubview(password)
        alert.accessoryView = fields
        alert.window.initialFirstResponder = name
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn, !name.stringValue.isEmpty {
            controller.connectHidden(ssid: name.stringValue, password: password.stringValue.isEmpty ? nil : password.stringValue)
        }
    }

    private static func promptForPassword(_ network: ScannedNetwork, controller: WiFiNetworksController) {
        let alert = NSAlert()
        alert.messageText = "Enter the password for \u{201C}\(network.ssid)\u{201D}"
        alert.addButton(withTitle: "Join")
        alert.addButton(withTitle: "Cancel")

        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 240, height: 24))
        field.placeholderString = "Password"
        alert.accessoryView = field
        alert.window.initialFirstResponder = field

        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty {
            controller.connect(to: network, password: field.stringValue)
        }
    }
}

// MARK: - Interactive row

/// Custom menu row: light-gray hover fill (set externally by the handler's
/// cursor poll) and a click callback. Custom-view menu items don't dismiss the
/// menu on click, so interactive rows keep it open until the callback decides.
private final class HoverRowView: NSView {
    var onClick: (() -> Void)?
    private var hovered = false

    func setHovered(_ value: Bool) {
        guard value != hovered else { return }
        hovered = value
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard hovered else { return }
        NSColor.labelColor.withAlphaComponent(0.1).setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 9, yRadius: 9).fill()
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick()
        return true
    }

    override func mouseUp(with event: NSEvent) {
        guard let onClick, bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick()
    }
}

// MARK: - Control targets

@MainActor
private final class SwitchTarget: NSObject {
    private let handler: (Bool) -> Void
    init(_ handler: @escaping (Bool) -> Void) { self.handler = handler }
    @objc func changed(_ sender: NSSwitch) { handler(sender.state == .on) }
}

private final class ClickTarget: NSObject {
    private let handler: () -> Void
    init(_ handler: @escaping () -> Void) { self.handler = handler }
    @objc func fire() { handler() }
}

// MARK: - Presenter

/// Pops the Wi-Fi menu up centered below the widget, mirroring the volume
/// widget's NSMenu presentation.
@MainActor
final class WiFiMenuPresenter {
    static let shared = WiFiMenuPresenter()

    private var handler: WiFiMenuHandler?

    func toggle(below anchor: NSView) {
        // NSMenu.popUp runs its own tracking loop and dismisses on outside
        // clicks, so a plain open doubles as toggle.
        let controller = WiFiNetworksController.shared
        controller.menuOpened()

        let handler = WiFiMenuHandler(controller: controller, showDetails: NSEvent.modifierFlags.contains(.option))
        self.handler = handler

        let menu = handler.menu
        let point = NSPoint(x: anchor.bounds.midX - menu.size.width / 2, y: anchor.bounds.minY - 8)
        menu.popUp(positioning: nil, at: point, in: anchor)

        handler.invalidate()
        controller.menuClosed()
        self.handler = nil
    }
}
