import SwiftUI
import AppKit
import Combine
import CoreAudio

struct VolumeWidgetView: View {
    @ObservedObject var config: Config
    @ObservedObject var model = GlobalModels.shared.volumeModel
    @State private var anchor = VolumeMenuAnchor()

    var body: some View {
        Button(action: showVolumeMenu) {
            HStack(spacing: 4) {
                Image(systemName: model.icon)
                if config.showVolumePercentage, model.canSetVolume {
                    Text("\(Int((model.level * 100).rounded()))%")
                        .font(.system(size: 12))
                }
            }
            .foregroundColor(.white)
            .frame(width: config.showVolumePercentage && model.canSetVolume ? max(config.volumeWidth, 68) : config.volumeWidth,
                   height: config.widgetHeight)
            .background(
                LiquidGlassBackground(
                    variant: GlassVariant.safe(from: config.widgetGlassVariant),
                    cornerRadius: config.widgetCornerRadius
                ) {}
            )
            .cornerRadius(config.widgetCornerRadius)
            .contentShape(Rectangle())
            .animation(.easeInOut(duration: 0.3), value: model.icon)
        }
        .buttonStyle(.plain)
        .background(VolumeAnchorAccessor(anchor: anchor))
        .accessibilityLabel("Sound")
        .accessibilityValue(model.currentDeviceID == 0 ? "No output device" : model.canSetVolume ? "\(Int((model.level * 100).rounded()))%" : "Fixed volume")
        .help("Sound · Option-click for input devices")
    }

    private func showVolumeMenu() {
        guard let view = anchor.view else { return }
        model.refresh()
        let includeInputs = NSEvent.modifierFlags.contains(.option)
        let handler = VolumeMenuView(model: model, includeInputs: includeInputs)
        let menu = handler.menu
        let point = NSPoint(x: view.bounds.midX - menu.size.width / 2, y: view.bounds.minY - 8)
        menu.popUp(positioning: nil, at: point, in: view)
        handler.invalidate()
    }
}

private final class VolumeMenuAnchor {
    weak var view: NSView?
}

private struct VolumeAnchorAccessor: NSViewRepresentable {
    let anchor: VolumeMenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }
}

/// Stable output ordering and capability-specific mode choices for the native Sound menu.
enum VolumeMenuProjection {
    static func orderedDevices(_ devices: [AudioDevice]) -> [AudioDevice] {
        devices.sorted { lhs, rhs in
            let leftBuiltIn = lhs.transport == kAudioDeviceTransportTypeBuiltIn
            let rightBuiltIn = rhs.transport == kAudioDeviceTransportTypeBuiltIn
            if leftBuiltIn != rightBuiltIn { return leftBuiltIn }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
    }

    static let listeningModeOrder: [BluetoothListeningMode] = [.transparency, .adaptive, .cancellation, .off]

    static func modeIcon(_ mode: BluetoothListeningMode) -> String {
        switch mode {
        case .off: return "waveform.slash"
        case .cancellation: return "waveform.badge.minus"
        case .transparency: return "ear.badge.waveform"
        case .adaptive: return "waveform.badge.magnifyingglass"
        }
    }

    static func selectionIcon(selected: Bool) -> String? {
        selected ? "checkmark" : nil
    }

    static func spatialAudioStatus(_ availability: Bool?) -> String? {
        availability.map { $0 ? "Available in Settings…" : "Not Available" }
    }

    static func conversationAwarenessOptions(_ state: Bool?) -> [Bool] {
        state == nil ? [] : [false, true]
    }

    static func batteryPercentageText(_ percentage: Int, locale: Locale = .current) -> String {
        (Double(percentage) / 100).formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }

    static func batteryIcon(_ percentage: Int) -> String {
        switch percentage {
        case 76...100: return "battery.100percent"
        case 51...75: return "battery.75percent"
        case 26...50: return "battery.50percent"
        case 1...25: return "battery.25percent"
        default: return "battery.0percent"
        }
    }
}

/// The selected accessory has a single accessible disclosure control and aligned trailing battery information.
@MainActor
private final class VolumeAccessoryRow: NSView {
    private let button = NSButton()
    private let badge = NSImageView()
    private let nameField = NSTextField(labelWithString: "")
    private let batteryField = NSTextField(labelWithString: "")
    private let batteryImage = NSImageView()
    private let disclosureImage = NSImageView()
    private let inset: CGFloat

    init(width: CGFloat, inset: CGFloat, target: AnyObject, action: Selector) {
        self.inset = inset
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 34))
        autoresizingMask = [.width]
        button.frame = bounds
        button.autoresizingMask = [.width, .height]
        button.isBordered = false
        button.title = ""
        button.target = target
        button.action = action
        addSubview(button)
        badge.frame = NSRect(x: inset, y: 4, width: 26, height: 26)
        badge.imageScaling = .scaleProportionallyDown
        addSubview(badge)
        nameField.font = .menuFont(ofSize: 0)
        nameField.lineBreakMode = .byTruncatingTail
        nameField.textColor = .labelColor
        addSubview(nameField)
        batteryField.font = .menuFont(ofSize: 0)
        batteryField.textColor = .secondaryLabelColor
        batteryField.alignment = .right
        addSubview(batteryField)
        batteryImage.contentTintColor = .secondaryLabelColor
        addSubview(batteryImage)
        disclosureImage.contentTintColor = .secondaryLabelColor
        addSubview(disclosureImage)
        for view in [badge, nameField, batteryField, batteryImage, disclosureImage] {
            view.setAccessibilityElement(false)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : button
    }

    func update(device: AudioDevice, image: NSImage?, percentage: Int?, batteryDetails: String?, expanded: Bool) {
        badge.image = image
        nameField.stringValue = device.name
        disclosureImage.image = NSImage(systemSymbolName: expanded ? "chevron.down" : "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: NSFont.smallSystemFontSize, weight: .semibold))
        batteryField.isHidden = percentage == nil
        batteryImage.isHidden = percentage == nil
        if let percentage {
            batteryField.stringValue = VolumeMenuProjection.batteryPercentageText(percentage)
            batteryImage.image = NSImage(systemSymbolName: VolumeMenuProjection.batteryIcon(percentage), accessibilityDescription: nil)
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        button.setAccessibilityLabel("\(device.name), selected")
        let batteryValue = batteryDetails ?? percentage.map { "Battery \(VolumeMenuProjection.batteryPercentageText($0))" }
        let disclosureValue = expanded ? "Expanded" : "Collapsed"
        button.setAccessibilityValueDescription([batteryValue, disclosureValue].compactMap { $0 }.joined(separator: ", "))
        button.setAccessibilityHelp("Show or hide device controls")
        button.toolTip = batteryDetails ?? (expanded ? "Hide device controls" : "Show device controls")
    }

    override func layout() {
        super.layout()
        let arrowX = bounds.maxX - inset - 12
        disclosureImage.frame = NSRect(x: arrowX, y: 11, width: 12, height: 12)
        var nameEnd = arrowX - 6
        if !batteryField.isHidden {
            batteryField.sizeToFit()
            batteryImage.frame = NSRect(x: arrowX - 27, y: 10, width: 18, height: 16)
            batteryField.frame = NSRect(x: batteryImage.frame.minX - 5 - batteryField.frame.width, y: 9,
                                       width: batteryField.frame.width, height: 18)
            nameEnd = batteryField.frame.minX - 6
        }
        let nameX = inset + 33
        nameField.frame = NSRect(x: nameX, y: 9, width: max(0, nameEnd - nameX), height: 18)
    }
}

/// Standard AppKit controls inside a softly tinted accessory subsection.
@MainActor
private final class VolumeAccessoryPanelRow: NSView {
    enum Kind { case heading, action }

    private let kind: Kind
    private let inset: CGFloat
    private let label = NSTextField(labelWithString: "")
    private let mark = NSImageView()
    private let glyph = NSImageView()
    private let button: NSButton?
    private var hoverArea: NSTrackingArea?
    var hoverChanged: ((VolumeAccessoryPanelRow, Bool) -> Void)?
    private var highlighted = false
    private var roundTop = false
    private var roundBottom = false
    private var sectionDivider = false

    init(width: CGFloat, inset: CGFloat, kind: Kind, target: AnyObject? = nil, action: Selector? = nil, tag: Int = 0) {
        self.kind = kind
        self.inset = inset
        if let action {
            let button = NSButton()
            button.title = ""
            button.isBordered = false
            button.target = target
            button.action = action
            button.tag = tag
            self.button = button
        } else {
            self.button = nil
        }
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: kind == .heading ? 34 : 24))
        autoresizingMask = [.width]
        if let button { addSubview(button) }
        label.font = kind == .heading ? .systemFont(ofSize: NSFont.systemFontSize - 1, weight: .semibold) : .menuFont(ofSize: 0)
        label.lineBreakMode = .byTruncatingTail
        label.setAccessibilityElement(button == nil)
        addSubview(label)
        for image in [mark, glyph] {
            image.imageScaling = .scaleProportionallyDown
            image.setAccessibilityElement(false)
            addSubview(image)
        }
    }

    required init?(coder: NSCoder) { nil }

    private var panelRect: NSRect { bounds }

    override func layout() {
        super.layout()
        let panel = panelRect
        button?.frame = panel
        mark.frame = NSRect(x: panel.minX + inset, y: (bounds.height - 14) / 2, width: 14, height: 14)
        glyph.frame = NSRect(x: panel.minX + inset + 21, y: (bounds.height - 18) / 2, width: 18, height: 18)
        let x = panel.minX + inset + (kind == .heading ? 0 : 45)
        let labelY: CGFloat = kind == .heading ? (roundTop ? 3 : 4.5) : (bounds.height - 18) / 2
        label.frame = NSRect(x: x, y: labelY, width: max(0, panel.maxX - x - inset), height: 18)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard super.hitTest(point) != nil else { return nil }
        if let button, button.isEnabled, panelRect.contains(convert(point, from: superview)) { return button }
        return nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        guard button != nil else { return }
        let area = NSTrackingArea(rect: panelRect, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hoverChanged?(self, true)
    }

    override func mouseExited(with event: NSEvent) {
        hoverChanged?(self, false)
    }

    func setMenuHighlighted(_ highlighted: Bool) {
        self.highlighted = highlighted
        needsDisplay = true
    }

    func setPanelCorners(top: Bool, bottom: Bool, divider: Bool) {
        roundTop = top
        roundBottom = bottom
        sectionDivider = divider
        needsLayout = true
        layoutSubtreeIfNeeded()
        needsDisplay = true
    }

    func update(title: String, icon: String? = nil, image: NSImage? = nil,
                selected: Bool? = nil, enabled: Bool = false) {
        label.stringValue = title
        let isStatus = selected == nil && !enabled
        label.textColor = kind == .heading || isStatus ? .secondaryLabelColor : enabled ? .labelColor : .tertiaryLabelColor
        glyph.image = image ?? icon.flatMap {
            (NSImage(systemSymbolName: $0, accessibilityDescription: nil)
                ?? NSImage(systemSymbolName: "waveform", accessibilityDescription: nil))?
                .withSymbolConfiguration(.init(pointSize: NSFont.systemFontSize + 1, weight: .regular).applying(.preferringMonochrome()))
        }
        glyph.contentTintColor = enabled ? .secondaryLabelColor : .tertiaryLabelColor
        mark.image = VolumeMenuProjection.selectionIcon(selected: selected == true).flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: NSFont.systemFontSize + 1, weight: .medium))
        }
        mark.contentTintColor = .labelColor
        button?.isEnabled = enabled
        button?.setAccessibilityLabel(title)
        button?.setAccessibilityValueDescription(selected.map { $0 ? "Selected" : "Not selected" })
        needsLayout = true
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        let panel = panelRect
        let top: CGFloat = roundTop ? 7 : 0
        let bottom: CGFloat = roundBottom ? 7 : 0
        let active = button?.isEnabled == true && highlighted
        NSColor.secondaryLabelColor.withAlphaComponent(0.08).setFill()
        let path = NSBezierPath()
        let x = panel.minX, y = panel.minY, maxX = panel.maxX, maxY = panel.maxY
        path.move(to: NSPoint(x: x + bottom, y: y))
        path.line(to: NSPoint(x: maxX - bottom, y: y))
        path.curve(to: NSPoint(x: maxX, y: y + bottom), controlPoint1: NSPoint(x: maxX, y: y),
                   controlPoint2: NSPoint(x: maxX, y: y))
        path.line(to: NSPoint(x: maxX, y: maxY - top))
        path.curve(to: NSPoint(x: maxX - top, y: maxY), controlPoint1: NSPoint(x: maxX, y: maxY),
                   controlPoint2: NSPoint(x: maxX, y: maxY))
        path.line(to: NSPoint(x: x + top, y: maxY))
        path.curve(to: NSPoint(x: x, y: maxY - top), controlPoint1: NSPoint(x: x, y: maxY),
                   controlPoint2: NSPoint(x: x, y: maxY))
        path.line(to: NSPoint(x: x, y: y + bottom))
        path.curve(to: NSPoint(x: x + bottom, y: y), controlPoint1: NSPoint(x: x, y: y),
                   controlPoint2: NSPoint(x: x, y: y))
        path.close()
        path.fill()
        if sectionDivider {
            NSColor.separatorColor.withAlphaComponent(0.22).setFill()
            NSRect(x: panel.minX + 2, y: panel.maxY - 1,
                   width: max(0, panel.width - 4), height: 1).fill()
        }
        if active {
            NSColor.secondaryLabelColor.withAlphaComponent(0.15).setFill()
            NSBezierPath(roundedRect: panel.insetBy(dx: 4, dy: 2), xRadius: 5, yRadius: 5).fill()
        }
    }
}

/// A native menu with standard actionable device rows and persistent slider controls.
@MainActor
final class VolumeMenuView: NSObject, NSMenuDelegate {
    let menu = NSMenu()
    private let model: VolumeModel
    private let includeInputs: Bool
    private let menuWidth: CGFloat = 308
    private let horizontalInset: CGFloat = 12
    private let slider = NSSlider()
    private let muteButton = NSButton()
    private let loudspeaker = NSImageView()
    private var deviceItems: [NSMenuItem] = []
    private var selectedDeviceItems: Set<ObjectIdentifier> = []
    private var shownOutputs: [AudioDevice] = []
    private var shownInputs: [AudioDevice] = []
    private var hasBuiltDeviceItems = false
    private let errorItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let soundSettingsSeparator = NSMenuItem.separator()
    private var accessoryRow: VolumeAccessoryRow?
    private var accessoryMenuItem: NSMenuItem?
    private var shownAccessory: AudioDevice?
    private var accessoryExpanded = true
    private struct AccessoryPresentation: Equatable {
        let device: AudioDevice
        let battery: BluetoothAudioBattery?
        let modes: BluetoothListeningModeState?
        let modePending: Bool
        let spatialAvailable: Bool?
        let conversationState: Bool?
        let conversationPending: Bool
        let expanded: Bool
    }
    private var presentedAccessory: AccessoryPresentation?
    private var accessoryBattery: BluetoothAudioBattery?
    private let bluetoothSettingsItem = NSMenuItem(title: "Bluetooth Settings…", action: #selector(openBluetoothSettings), keyEquivalent: "")
    private var batteryDevice: BluetoothAudioBatteryTarget?
    private var accessoryTimer: Timer?
    private var accessorySectionSeparator: NSMenuItem?
    private var accessoryEndSeparator: NSMenuItem?
    private var modeTitle: NSMenuItem?
    private var modeRows: [(mode: BluetoothListeningMode, item: NSMenuItem)] = []
    private var panelItems: [NSMenuItem] = []
    private weak var highlightedPanelRow: VolumeAccessoryPanelRow?
    private var spatialTitle: NSMenuItem?
    private let spatialItem = NSMenuItem(title: "", action: #selector(openBluetoothSettings), keyEquivalent: "")
    private var spatialDevice: AudioDevice?
    private var spatialAvailable: Bool?
    private var spatialRequestID = 0
    private var spatialPending = false
    private var conversationTitle: NSMenuItem?
    private var conversationRows: [(enabled: Bool, item: NSMenuItem)] = []
    private var conversationDevice: AudioDevice?
    private var conversationState: Bool?
    private var conversationRequestID = 0
    private var conversationReadPending = false
    private var conversationWritePending = false
    private var accessoryError: String?
    private var modeDevice: AudioDevice?
    private var modeState: BluetoothListeningModeState?
    private var modeRequestID = 0
    private var modePending = false
    private var modeReadPending = false
    private var batteryRequestID = 0
    private var batteryPending = false
    private var subscription: AnyCancellable?
    private var updateScheduled = false
    private var isTracking = true

    init(model: VolumeModel, includeInputs: Bool) {
        self.model = model
        self.includeInputs = includeInputs
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
        menu.minimumWidth = menuWidth
        menu.showsStateColumn = false
        let controls = NSMenuItem()
        controls.view = createControls()
        menu.addItem(controls)
        menu.addItem(.separator())
        errorItem.isEnabled = false
        errorItem.isHidden = true
        menu.addItem(errorItem)
        bluetoothSettingsItem.target = self
        bluetoothSettingsItem.setCompatibleImageVisibility(.hidden)
        spatialItem.target = self
        spatialItem.setCompatibleImageVisibility(.hidden)
        spatialItem.isHidden = true
        bluetoothSettingsItem.isHidden = true
        let settings = NSMenuItem(title: "Sound Settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        settings.setCompatibleImageVisibility(.hidden)
        menu.addItem(soundSettingsSeparator)
        menu.addItem(settings)

        update()
        subscription = model.objectWillChange.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleUpdate() }
        }
    }

    func invalidate() {
        isTracking = false
        accessoryTimer?.invalidate()
        accessoryTimer = nil
        batteryRequestID += 1
        modeRequestID += 1
        spatialRequestID += 1
        conversationRequestID += 1
        subscription?.cancel()
        subscription = nil
        highlightPanelRow(nil)
    }

    func menu(_ menu: NSMenu, willHighlight item: NSMenuItem?) {
        highlightPanelRow(item?.view as? VolumeAccessoryPanelRow)
    }

    private func highlightPanelRow(_ row: VolumeAccessoryPanelRow?) {
        guard highlightedPanelRow !== row else { return }
        highlightedPanelRow?.setMenuHighlighted(false)
        highlightedPanelRow = row
        highlightedPanelRow?.setMenuHighlighted(true)
    }

    private func scheduleUpdate() {
        guard isTracking, !updateScheduled else { return }
        updateScheduled = true
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isTracking else { return }
                self.updateScheduled = false
                self.update()
            }
        }
    }

    private func createControls() -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: menuWidth, height: 58))

        let title = NSTextField(labelWithString: "Sound")
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.textColor = .labelColor
        title.frame = NSRect(x: horizontalInset, y: 35, width: menuWidth - 2 * horizontalInset, height: 18)
        container.addSubview(title)

        muteButton.frame = NSRect(x: horizontalInset, y: 5, width: 20, height: 24)
        muteButton.isBordered = false
        muteButton.imagePosition = .imageOnly
        muteButton.target = self
        muteButton.action = #selector(toggleMute)
        container.addSubview(muteButton)

        let sliderInset = horizontalInset + 22
        slider.frame = NSRect(x: sliderInset, y: 5, width: menuWidth - 2 * sliderInset, height: 24)
        slider.minValue = 0
        slider.maxValue = 1
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderChanged)
        slider.setAccessibilityLabel("Output volume")
        container.addSubview(slider)

        loudspeaker.frame = NSRect(x: menuWidth - horizontalInset - 22, y: 6, width: 22, height: 22)
        loudspeaker.image = NSImage(systemSymbolName: "speaker.wave.3.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: NSFont.systemFontSize + 4, weight: .regular))
        loudspeaker.contentTintColor = .labelColor
        loudspeaker.setAccessibilityElement(false)
        container.addSubview(loudspeaker)
        return container
    }

    private func createSectionHeading(_ title: String, inset: CGFloat? = nil) -> NSMenuItem {
        let leadingInset = inset ?? horizontalInset
        let container = NSView(frame: NSRect(x: 0, y: 0, width: menuWidth, height: 20))
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.systemFontSize - 1, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.frame = NSRect(x: leadingInset, y: 2, width: menuWidth - leadingInset - horizontalInset, height: 16)
        container.addSubview(label)
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.view = container
        item.isEnabled = false
        return item
    }

    private func update() {
        slider.doubleValue = Double(model.level)
        slider.isEnabled = model.canSetVolume
        loudspeaker.contentTintColor = model.canSetVolume ? .labelColor : .tertiaryLabelColor
        if model.currentDeviceID == 0 {
            slider.toolTip = "No output device is available"
            slider.setAccessibilityValueDescription("No output device")
        } else {
            slider.toolTip = model.canSetVolume ? nil : "Volume is controlled by the output device"
            slider.setAccessibilityValueDescription(model.canSetVolume ? "\(Int((model.level * 100).rounded()))%" : "Fixed volume")
        }
        muteButton.image = NSImage(systemSymbolName: model.isMuted ? "speaker.slash.fill" : "speaker.fill",
                                   accessibilityDescription: model.isMuted ? "Unmute" : "Mute")?
            .withSymbolConfiguration(.init(pointSize: NSFont.systemFontSize + 2, weight: .regular))
        muteButton.setAccessibilityLabel(model.isMuted ? "Unmute" : "Mute")
        muteButton.toolTip = model.isMuted ? "Unmute" : "Mute"
        muteButton.isEnabled = model.canMute
        let accessory = activeBluetoothDevice
        if shownAccessory != accessory { accessoryExpanded = true }
        updateBluetoothOutput()
        updateError()
        let outputs = VolumeMenuProjection.orderedDevices(model.outputDevices)
        let inputs = VolumeMenuProjection.orderedDevices(model.inputDevices)
        if !hasBuiltDeviceItems || shownOutputs != outputs || (includeInputs && shownInputs != inputs) || shownAccessory != accessory {
            rebuildDeviceItems(outputs: outputs, inputs: inputs, accessory: accessory)
        }
        for item in deviceItems {
            guard let device = item.representedObject as? AudioDeviceID else { continue }
            let isOutput = item.action == #selector(selectOutput)
            guard isOutput || item.action == #selector(selectInput) else { continue }
            let selected = device == (isOutput ? model.currentDeviceID : model.currentInputDeviceID)
            let identity = ObjectIdentifier(item)
            guard selectedDeviceItems.contains(identity) != selected || item.image == nil else { continue }
            if selected {
                selectedDeviceItems.insert(identity)
            } else {
                selectedDeviceItems.remove(identity)
            }
            item.setAccessibilityLabel(selected ? "\(item.title), selected" : item.title)
            item.setAccessibilityValueDescription(selected ? "Selected" : "Not selected")
            let icon = isOutput ? shownOutputs.first(where: { $0.id == device })?.icon ?? "speaker.wave.2" : "mic"
            item.image = deviceBadge(symbol: icon, selected: selected)
        }
        updateAccessoryPresentation()
        updateSettingsSeparator()
    }

    private var activeBluetoothDevice: AudioDevice? {
        model.outputDevices.first { $0.id == model.currentDeviceID && $0.isBluetooth }
    }

    private var eligibleBatteryDevice: BluetoothAudioBatteryTarget? {
        guard let device = activeBluetoothDevice else { return nil }
        let uniqueName = model.outputDevices.filter { $0.isBluetooth && $0.name == device.name }.count == 1
        return BluetoothAudioBatteryTarget(device: device, allowsNameFallback: uniqueName)
    }

    private func updateBluetoothOutput() {
        let candidate = eligibleBatteryDevice
        if candidate != batteryDevice {
            batteryDevice = candidate
            batteryRequestID += 1
            batteryPending = false
            accessoryBattery = nil
            requestBattery()
        }

        let listeningDevice = activeBluetoothDevice.flatMap {
            $0.transport == kAudioDeviceTransportTypeBluetooth ? $0 : nil
        }
        if listeningDevice != modeDevice {
            modeDevice = listeningDevice
            modeRequestID += 1
            modePending = false
            modeReadPending = false
            modeState = nil
            requestListeningMode()
        }
        let currentSpatialDevice = activeBluetoothDevice.flatMap {
            $0.transport == kAudioDeviceTransportTypeBluetooth && $0.name.localizedCaseInsensitiveContains("AirPods") ? $0 : nil
        }
        if currentSpatialDevice != spatialDevice {
            spatialDevice = currentSpatialDevice
            spatialRequestID += 1
            spatialPending = false
            spatialAvailable = nil
            requestSpatialAudio()
        }
        if currentSpatialDevice != conversationDevice {
            conversationDevice = currentSpatialDevice
            conversationRequestID += 1
            conversationReadPending = false
            conversationWritePending = false
            conversationState = nil
            accessoryError = nil
            requestConversationAwareness()
        }
        if candidate == nil && listeningDevice == nil && currentSpatialDevice == nil {
            accessoryTimer?.invalidate()
            accessoryTimer = nil
        } else if accessoryTimer == nil {
            let timer = Timer(timeInterval: 10, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                MainActor.assumeIsolated {
                    self.requestBattery()
                    self.requestListeningMode()
                    self.requestSpatialAudio()
                    self.requestConversationAwareness()
                }
            }
            timer.tolerance = 2
            RunLoop.main.add(timer, forMode: .common)
            accessoryTimer = timer
        }
    }

    private func updateAccessoryPresentation() {
        guard let device = shownAccessory, device == activeBluetoothDevice else { return }
        let presentation = AccessoryPresentation(device: device, battery: accessoryBattery, modes: modeState,
                                                 modePending: modePending, spatialAvailable: spatialAvailable,
                                                 conversationState: conversationState, conversationPending: conversationWritePending,
                                                 expanded: accessoryExpanded)
        guard presentation != presentedAccessory else { return }
        presentedAccessory = presentation
        accessoryRow?.update(device: device, image: deviceBadge(symbol: device.icon, selected: true),
                             percentage: accessoryBattery?.displayPercentage, batteryDetails: accessoryBattery?.description,
                             expanded: accessoryExpanded)
        accessoryMenuItem?.setAccessibilityLabel("\(device.name), selected")
        let disclosureValue = accessoryExpanded ? "Expanded" : "Collapsed"
        accessoryMenuItem?.setAccessibilityValueDescription([accessoryBattery?.description, disclosureValue]
            .compactMap { $0 }.joined(separator: ", "))
        let hasListeningDetails = modeState != nil
        let hasSpatialDetails = spatialAvailable != nil
        let conversationOptions = VolumeMenuProjection.conversationAwarenessOptions(conversationState)
        let hasConversationDetails = !conversationOptions.isEmpty
        let hasPanel = hasListeningDetails || hasSpatialDetails || hasConversationDetails
        accessorySectionSeparator?.isHidden = !accessoryExpanded || hasPanel
        spatialTitle?.isHidden = !accessoryExpanded || !hasSpatialDetails
        spatialItem.title = VolumeMenuProjection.spatialAudioStatus(spatialAvailable) ?? ""
        spatialItem.isHidden = !accessoryExpanded || !hasSpatialDetails
        spatialItem.isEnabled = spatialAvailable == true
        (spatialItem.view as? VolumeAccessoryPanelRow)?.update(title: spatialItem.title, icon: "person.spatialaudio.fill",
                                                               enabled: spatialItem.isEnabled)
        spatialItem.setAccessibilityLabel(spatialAvailable == true ? "Spatial Audio, available in Settings" : "Spatial Audio, not available")
        accessoryEndSeparator?.isHidden = !accessoryExpanded
        modeTitle?.isHidden = !accessoryExpanded || modeState == nil
        for row in modeRows {
            let supported = modeState?.supported.contains(row.mode) == true
            let selected = modeState?.current == row.mode
            row.item.isHidden = !accessoryExpanded || !supported
            row.item.isEnabled = supported && !modePending
            row.item.state = .off
            (row.item.view as? VolumeAccessoryPanelRow)?.update(title: row.mode.title,
                icon: VolumeMenuProjection.modeIcon(row.mode), image: SoundListeningModeGlyphs.image(for: row.mode),
                selected: selected, enabled: row.item.isEnabled)
            row.item.setAccessibilityLabel(selected ? "\(row.mode.title), selected" : row.mode.title)
            row.item.setAccessibilityValueDescription(selected ? "Selected" : "Not selected")
        }
        conversationTitle?.isHidden = !accessoryExpanded || !hasConversationDetails
        for row in conversationRows {
            let selected = conversationState == row.enabled
            let supported = conversationOptions.contains(row.enabled)
            row.item.isHidden = !accessoryExpanded || !supported
            row.item.isEnabled = supported && !conversationWritePending
            (row.item.view as? VolumeAccessoryPanelRow)?.update(title: row.item.title,
                icon: "person.wave.2.fill", selected: selected, enabled: row.item.isEnabled)
            row.item.setAccessibilityLabel(selected ? "\(row.item.title), selected" : row.item.title)
            row.item.setAccessibilityValueDescription(selected ? "Selected" : "Not selected")
        }
        if let highlightedPanelRow, panelItems.contains(where: { $0.isHidden && $0.view === highlightedPanelRow }) {
            highlightPanelRow(nil)
        }
        let visiblePanel = panelItems.filter { !$0.isHidden }
        for (index, item) in visiblePanel.enumerated() {
            let divider = index > 0 && (item === spatialTitle || item === conversationTitle)
            (item.view as? VolumeAccessoryPanelRow)?.setPanelCorners(top: index == 0,
                bottom: index == visiblePanel.count - 1, divider: divider)
        }
        bluetoothSettingsItem.title = device.icon.hasPrefix("airpods") ? "\(device.name) Settings…" : "Bluetooth Settings…"
        bluetoothSettingsItem.isHidden = !accessoryExpanded
        updateSettingsSeparator()
    }

    private func updateSettingsSeparator() {
        soundSettingsSeparator.isHidden = errorItem.isHidden && deviceItems.last(where: { !$0.isHidden }) === bluetoothSettingsItem
    }

    @objc private func toggleAccessory() {
        guard isTracking, shownAccessory == activeBluetoothDevice, shownAccessory != nil else { return }
        accessoryExpanded.toggle()
        updateAccessoryPresentation()
    }

    private func requestListeningMode() {
        guard isTracking, let device = modeDevice, !modePending, !modeReadPending else { return }
        modeReadPending = true
        modeRequestID += 1
        let requestID = modeRequestID
        BluetoothListeningModeReader.read(for: device) { [weak self] state in
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isTracking, self.modeRequestID == requestID else { return }
                    self.modeReadPending = false
                    guard self.activeBluetoothDevice == device else { return }
                    self.modeState = state
                    self.updateAccessoryPresentation()
                }
            }
        }
    }

    @objc private func selectListeningMode(_ sender: AnyObject) {
        let raw: UInt32?
        if let item = sender as? NSMenuItem {
            raw = item.representedObject as? UInt32
        } else if let button = sender as? NSButton {
            raw = UInt32(exactly: button.tag)
        } else {
            raw = nil
        }
        guard let state = modeState, let device = modeDevice, device == activeBluetoothDevice,
              let raw, let mode = BluetoothListeningMode(rawValue: raw),
              state.supported.contains(mode), !modePending else { return }
        guard state.current != mode else { return }
        modePending = true
        modeReadPending = false
        modeRequestID += 1
        let requestID = modeRequestID
        updateAccessoryPresentation()
        model.setListeningMode(mode, for: device) { [weak self] state in
            guard let self, self.isTracking, self.modeRequestID == requestID else { return }
            self.modePending = false
            guard self.activeBluetoothDevice == device else { return }
            if let state {
                self.modeState = state
                self.updateAccessoryPresentation()
            } else {
                self.requestListeningMode()
            }
        }
    }

    private func requestSpatialAudio() {
        guard isTracking, let device = spatialDevice, !spatialPending else { return }
        spatialPending = true
        spatialRequestID += 1
        let requestID = spatialRequestID
        BluetoothSpatialAudioReader.read(for: device) { [weak self] available in
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isTracking, self.spatialRequestID == requestID else { return }
                    self.spatialPending = false
                    guard self.activeBluetoothDevice == device else { return }
                    self.spatialAvailable = available
                    self.updateAccessoryPresentation()
                }
            }
        }
    }

    private func requestConversationAwareness() {
        guard isTracking, let device = conversationDevice, !conversationReadPending, !conversationWritePending else { return }
        conversationReadPending = true
        conversationRequestID += 1
        let requestID = conversationRequestID
        BluetoothConversationAwarenessReader.read(for: device) { [weak self] state in
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isTracking, self.conversationRequestID == requestID else { return }
                    self.conversationReadPending = false
                    guard self.activeBluetoothDevice == device else { return }
                    self.conversationState = state
                    self.updateAccessoryPresentation()
                }
            }
        }
    }

    @objc private func selectConversationAwareness(_ sender: AnyObject) {
        let enabled: Bool?
        if let item = sender as? NSMenuItem {
            enabled = item.representedObject as? Bool
        } else if let button = sender as? NSButton {
            enabled = button.tag == 1
        } else {
            enabled = nil
        }
        guard isTracking, let enabled, let current = conversationState, current != enabled,
              let device = conversationDevice, device == activeBluetoothDevice, !conversationWritePending else { return }
        conversationWritePending = true
        conversationReadPending = false
        conversationRequestID += 1
        let requestID = conversationRequestID
        accessoryError = nil
        updateError()
        updateAccessoryPresentation()
        BluetoothConversationAwarenessReader.set(enabled, for: device) { [weak self] result in
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isTracking, self.conversationRequestID == requestID else { return }
                    self.conversationWritePending = false
                    guard self.activeBluetoothDevice == device else { return }
                    switch result {
                    case .success(let state):
                        self.conversationState = state
                    case .failure(let failure):
                        self.accessoryError = failure.localizedDescription
                        self.conversationState = nil
                        self.requestConversationAwareness()
                    }
                    self.updateError()
                    self.updateAccessoryPresentation()
                }
            }
        }
    }

    private func updateError() {
        let error = accessoryError ?? model.lastError
        errorItem.title = error ?? ""
        errorItem.isHidden = error == nil
        updateSettingsSeparator()
    }

    private func requestBattery() {
        guard isTracking, let device = batteryDevice, !batteryPending else { return }
        batteryPending = true
        batteryRequestID += 1
        let requestID = batteryRequestID
        BluetoothAudioBatteryReader.read(for: device) { [weak self] battery in
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isTracking, self.batteryRequestID == requestID else { return }
                    self.batteryPending = false
                    guard self.eligibleBatteryDevice == device else { return }
                    self.accessoryBattery = battery
                    self.updateAccessoryPresentation()
                }
            }
        }
    }

    private func rebuildDeviceItems(outputs: [AudioDevice], inputs: [AudioDevice], accessory: AudioDevice?) {
        for item in deviceItems { menu.removeItem(item) }
        deviceItems.removeAll()
        selectedDeviceItems.removeAll()
        modeRows.removeAll()
        conversationRows.removeAll()
        conversationTitle = nil
        accessorySectionSeparator = nil
        accessoryEndSeparator = nil
        highlightPanelRow(nil)
        panelItems.removeAll()
        spatialTitle = nil
        modeTitle = nil
        accessoryRow = nil
        accessoryMenuItem = nil
        presentedAccessory = nil
        shownOutputs = outputs
        shownInputs = inputs
        shownAccessory = accessory
        hasBuiltDeviceItems = true
        appendSection("Output", devices: shownOutputs, action: #selector(selectOutput))
        if includeInputs {
            deviceItems.append(.separator())
            appendSection("Input", devices: shownInputs, action: #selector(selectInput))
        }
        for item in deviceItems.reversed() {
            menu.insertItem(item, at: 2)
        }
    }

    private func appendSection(_ title: String, devices: [AudioDevice], action: Selector) {
        deviceItems.append(createSectionHeading(title))
        if devices.isEmpty {
            let item = NSMenuItem(title: "No available devices", action: nil, keyEquivalent: "")
            item.isEnabled = false
            deviceItems.append(item)
        }
        for (index, device) in devices.enumerated() {
            if action == #selector(selectOutput), device == shownAccessory {
                appendAccessory(device, hasFollowingDevice: index < devices.count - 1)
                continue
            }
            let item = NSMenuItem(title: device.name, action: action, keyEquivalent: "")
            // AppKit 27 can show a checkmark even with the menu state column hidden.
            // Selection is conveyed by the device badge and accessibility metadata.
            item.state = .off
            item.setCompatibleImageVisibility(.visible)
            item.representedObject = device.id
            item.target = self
            deviceItems.append(item)
        }
    }

    private func appendAccessory(_ device: AudioDevice, hasFollowingDevice: Bool) {
        let item = NSMenuItem(title: device.name, action: #selector(toggleAccessory), keyEquivalent: "")
        item.target = self
        item.state = .off
        let row = VolumeAccessoryRow(width: menuWidth, inset: horizontalInset, target: self, action: #selector(toggleAccessory))
        item.view = row
        accessoryRow = row
        accessoryMenuItem = item
        deviceItems.append(item)
        let sectionSeparator = NSMenuItem.separator()
        accessorySectionSeparator = sectionSeparator
        deviceItems.append(sectionSeparator)
        let title = NSMenuItem(title: "Listening Mode", action: nil, keyEquivalent: "")
        title.isEnabled = false
        modeTitle = title
        appendPanelRow(title, kind: .heading)
        for mode in VolumeMenuProjection.listeningModeOrder {
            let row = NSMenuItem(title: mode.title, action: #selector(selectListeningMode(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = mode.rawValue
            row.setCompatibleImageVisibility(.hidden)
            modeRows.append((mode, row))
            appendPanelRow(row, kind: .action, tag: Int(mode.rawValue))
        }
        let spatialHeading = NSMenuItem(title: "Spatial Audio", action: nil, keyEquivalent: "")
        spatialHeading.isEnabled = false
        spatialTitle = spatialHeading
        appendPanelRow(spatialHeading, kind: .heading)
        appendPanelRow(spatialItem, kind: .action)
        let conversationHeading = NSMenuItem(title: "Conversation Awareness", action: nil, keyEquivalent: "")
        conversationHeading.isEnabled = false
        conversationTitle = conversationHeading
        appendPanelRow(conversationHeading, kind: .heading)
        for enabled in [false, true] {
            let row = NSMenuItem(title: enabled ? "On" : "Off", action: #selector(selectConversationAwareness(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = enabled
            row.setCompatibleImageVisibility(.hidden)
            conversationRows.append((enabled, row))
            appendPanelRow(row, kind: .action, tag: enabled ? 1 : 0)
        }
        deviceItems.append(bluetoothSettingsItem)
        if hasFollowingDevice {
            let endSeparator = NSMenuItem.separator()
            accessoryEndSeparator = endSeparator
            deviceItems.append(endSeparator)
        }
    }

    private func appendPanelRow(_ item: NSMenuItem, kind: VolumeAccessoryPanelRow.Kind, tag: Int = 0) {
        let row = VolumeAccessoryPanelRow(width: menuWidth, inset: horizontalInset, kind: kind,
                                          target: item.target, action: item.action, tag: tag)
        row.update(title: item.title)
        row.hoverChanged = { [weak self] row, entered in
            guard let self else { return }
            if entered {
                self.highlightPanelRow(row)
            } else if self.highlightedPanelRow === row {
                self.highlightPanelRow(nil)
            }
        }
        item.view = row
        deviceItems.append(item)
        panelItems.append(item)
    }

    private func deviceBadge(symbol: String, selected: Bool) -> NSImage? {
        let foreground: NSColor = selected ? .white : .labelColor
        let background: NSColor = selected ? .controlAccentColor : .secondaryLabelColor.withAlphaComponent(0.15)
        guard let glyph = deviceGlyph(symbol: symbol, foreground: foreground) else { return nil }

        let image = NSImage(size: NSSize(width: 26, height: 26), flipped: false) { rect in
            background.setFill()
            NSBezierPath(ovalIn: rect).fill()
            let glyphRect = NSRect(x: rect.midX - glyph.size.width / 2, y: rect.midY - glyph.size.height / 2,
                                   width: glyph.size.width, height: glyph.size.height)
            glyph.draw(in: glyphRect)
            return true
        }
        image.isTemplate = false
        return image
    }

    private func deviceGlyph(symbol: String, foreground: NSColor) -> NSImage? {
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) else { return nil }
        if symbol != "laptopcomputer" {
            return image.withSymbolConfiguration(.init(pointSize: NSFont.systemFontSize, weight: .medium)
                .applying(.init(paletteColors: [foreground])))
        }

        // Palette rendering colors the laptop's screen layer as well as its outline.
        // Tint the monochrome symbol instead, preserving the transparent screen.
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(.preferringMonochrome())
        guard let outline = image.withSymbolConfiguration(configuration) else { return nil }
        return NSImage(size: outline.size, flipped: false) { rect in
            outline.draw(in: rect)
            foreground.setFill()
            rect.fill(using: .sourceIn)
            return true
        }
    }

    @objc private func toggleMute() {
        model.setMuted(!model.isMuted)
        update()
    }

    @objc private func sliderChanged() {
        model.setVolume(Float(slider.doubleValue))
        update()
    }

    @objc private func selectOutput(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? AudioDeviceID else { return }
        model.setOutputDevice(id)
        update()
    }

    @objc private func selectInput(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? AudioDeviceID else { return }
        model.setInputDevice(id)
        update()
    }

    @objc private func openBluetoothSettings() {
        if activeBluetoothDevice?.icon.hasPrefix("airpods") == true,
           let url = URL(string: "x-apple.systempreferences:com.apple.HeadphoneSettings"),
           NSWorkspace.shared.open(url) { return }
        if let url = URL(string: "x-apple.systempreferences:com.apple.BluetoothSettings") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.sound") {
            NSWorkspace.shared.open(url)
        }
    }
}
