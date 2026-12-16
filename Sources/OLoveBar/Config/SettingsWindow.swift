import AppKit
import SwiftUI

private enum SettingsPane: String, CaseIterable {
    case bar = "Bar & Notch"
    case widgets = "Widgets"
    case notifications = "Notifications"

    var toolbarIdentifier: NSToolbarItem.Identifier {
        NSToolbarItem.Identifier(rawValue)
    }

    var symbolName: String {
        switch self {
        case .bar: "macwindow"
        case .widgets: "square.grid.2x2"
        case .notifications: "bell"
        }
    }

    var contentHeight: CGFloat {
        switch self {
        case .bar: 420
        case .widgets: 500
        case .notifications: 240
        }
    }
}

/// Presents the settings window and temporarily enables keyboard focus for the accessory app.
@MainActor
final class ConfigWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private let config: Config
    private var window: NSWindow?
    private var restoresProhibitedActivation = false

    init(config: Config) {
        self.config = config
    }

    func show() {
        let window: NSWindow
        if let existingWindow = self.window {
            window = existingWindow
        } else {
            window = makeWindow()
            self.window = window
        }

        // The rest of OLoveBar runs with a prohibited activation policy.
        if NSApp.activationPolicy() == .prohibited {
            restoresProhibitedActivation = NSApp.setActivationPolicy(.accessory)
        }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if restoresProhibitedActivation, NSApp.activationPolicy() == .accessory {
            NSApp.setActivationPolicy(.prohibited)
        }
        restoresProhibitedActivation = false
    }

    private func makeWindow() -> NSWindow {
        let contentSize = NSSize(width: 520, height: SettingsPane.bar.contentHeight)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "OLoveBar Settings"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.contentViewController = NSHostingController(
            rootView: SettingsView(config: config, pane: .bar)
        )

        let toolbar = NSToolbar(identifier: "OLoveBarSettings")
        toolbar.delegate = self
        toolbar.displayMode = .iconAndLabel
        toolbar.allowsUserCustomization = false
        window.toolbarStyle = .preference
        window.toolbar = toolbar
        toolbar.selectedItemIdentifier = SettingsPane.bar.toolbarIdentifier
        window.setContentSize(contentSize)
        window.center()
        return window
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        SettingsPane.allCases.map(\.toolbarIdentifier)
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarAllowedItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard let pane = SettingsPane(rawValue: identifier.rawValue) else { return nil }
        let item = NSToolbarItem(itemIdentifier: identifier)
        item.label = pane.rawValue
        item.image = NSImage(systemSymbolName: pane.symbolName, accessibilityDescription: pane.rawValue)
        item.target = self
        item.action = #selector(selectPane(_:))
        return item
    }

    @objc private func selectPane(_ sender: NSToolbarItem) {
        guard let pane = SettingsPane(rawValue: sender.itemIdentifier.rawValue),
              let window,
              let hosting = window.contentViewController as? NSHostingController<SettingsView>,
              hosting.rootView.pane != pane else { return }
        hosting.rootView = SettingsView(config: config, pane: pane)
        window.toolbar?.selectedItemIdentifier = sender.itemIdentifier
        let currentFrame = window.frame
        let content = NSRect(x: 0, y: 0, width: currentFrame.width, height: pane.contentHeight)
        let height = window.frameRect(forContentRect: content).height
        let originY = max(window.screen?.visibleFrame.minY ?? currentFrame.minY, currentFrame.maxY - height)
        window.setFrame(
            NSRect(x: currentFrame.minX, y: originY, width: currentFrame.width, height: height),
            display: true,
            animate: window.isKeyWindow
        )
    }
}

private struct SettingsView: View {
    @ObservedObject var config: Config
    let pane: SettingsPane

    var body: some View {
        VStack(spacing: 0) {
            Form {
                switch pane {
                case .bar:
                    barSettings
                case .widgets:
                    widgetSettings
                case .notifications:
                    notificationSettings
                }
            }
            .formStyle(.grouped)
            .id(pane)

            Divider()
            HStack {
                Text("Version \(AppVersion.current)")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Save", action: config.save)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut("s", modifiers: .command)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder private var barSettings: some View {
        Section("Menu Bar") {
            SettingsStepper("Height", value: $config.barHeight, range: 20...80, step: 0.5)
            SettingsStepper("Horizontal Padding", value: $config.barHorizontalCut, range: 0...50, step: 0.5)
            SettingsStepper("Vertical Padding", value: $config.barVerticalCut, range: 0...50, step: 0.5)
            SettingsStepper("Corner Radius", value: $config.windowCornerRadius, range: 0...40)
            SettingsStepper("Glass Variant", value: $config.windowGlassVariant, range: 0...19)
        }

        Section("Notch") {
            SettingsStepper("Minimum Width", value: $config.notchMinimumWidth, range: 350...1200)
        }

        Section("Behavior") {
            Toggle("Hide in Full Screen", isOn: $config.hideWindowOnFullScreen)
        }
    }

    @ViewBuilder private var widgetSettings: some View {
        Section("Appearance") {
            SettingsStepper("Glass Variant", value: $config.widgetGlassVariant, range: 0...19)
            SettingsStepper("Height", value: $config.widgetHeight, range: 0...200, step: 0.5)
            SettingsStepper("Corner Radius", value: $config.widgetCornerRadius, range: 0...80)
        }

        Section("Widths") {
            SettingsStepper("Apple Logo", value: $config.appleLogoWidth, range: 20...100)
            SettingsStepper("AeroSpace", value: $config.aerospaceWidth, range: 20...100)
            SettingsStepper("Active App", value: $config.activeAppWidth, range: 20...100)
            SettingsStepper("Date & Time", value: $config.dateTimeWidth, range: 50...250)
            SettingsStepper("Wi-Fi", value: $config.wifiWidth, range: 2...150)
            SettingsStepper("Battery", value: $config.batteryWidth, range: 20...150)
            SettingsStepper("Language", value: $config.languageWidth, range: 20...100)
            SettingsStepper("Volume", value: $config.volumeWidth, range: 20...100)
        }

        Section("Spacing") {
            SettingsStepper("Right", value: $config.rightSpacing, range: 0...50)
            SettingsStepper("Left", value: $config.leftSpacing, range: 0...50)
        }

        Section("Options") {
            Toggle("Show Battery Percentage", isOn: $config.showBatteryPercentage)
            Toggle("Show Wi-Fi Name", isOn: $config.showWiFiName)
        }
    }

    private var notificationSettings: some View {
        Section("System Banners") {
            Toggle("Control System Notifications", isOn: $config.notificationsEnabled)
            SettingsStepper("Horizontal Offset", value: $config.notificationsOffsetX, range: -5000...5000)
            SettingsStepper("Vertical Offset", value: $config.notificationsOffsetY, range: -5000...5000)
        }
    }
}

private struct SettingsStepper<Value: Strideable>: View {
    let title: String
    @Binding var value: Value
    let range: ClosedRange<Value>
    let step: Value.Stride

    init(_ title: String, value: Binding<Value>, range: ClosedRange<Value>, step: Value.Stride = 1) {
        self.title = title
        self._value = value
        self.range = range
        self.step = step
    }

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Text(formattedValue)
                    .monospacedDigit()
                    .accessibilityHidden(true)
                Stepper(title, onIncrement: { increment() }, onDecrement: { decrement() })
                    .labelsHidden()
                    .accessibilityLabel(title)
                    .accessibilityValue(formattedValue)
            }
        }
    }

    private var formattedValue: String {
        if let points = value as? CGFloat {
            return Double(points).formatted(.number.precision(.fractionLength(1)))
        }
        return String(describing: value)
    }

    private func increment() {
        value = min(value.advanced(by: step), range.upperBound)
    }

    private func decrement() {
        value = max(value.advanced(by: -step), range.lowerBound)
    }
}
