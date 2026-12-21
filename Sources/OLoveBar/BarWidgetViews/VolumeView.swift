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

/// A native menu with standard actionable device rows and persistent slider controls.
@MainActor
final class VolumeMenuView: NSObject {
    let menu = NSMenu()
    private let model: VolumeModel
    private let includeInputs: Bool
    private let menuWidth: CGFloat = 300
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
    private let batteryItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let bluetoothSettingsItem = NSMenuItem(title: "Bluetooth Settings…", action: #selector(openBluetoothSettings), keyEquivalent: "")
    private var batteryDevice: BluetoothAudioBatteryTarget?
    private var accessoryTimer: Timer?
    private let modeTitle = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let modeItem = NSMenuItem()
    private let modeControl = NSSegmentedControl()
    private var modeDevice: AudioDevice?
    private var modeState: BluetoothListeningModeState?
    private var modeRequestID = 0
    private var modePending = false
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
        menu.minimumWidth = menuWidth
        menu.showsStateColumn = false
        let controls = NSMenuItem()
        controls.view = createControls()
        menu.addItem(controls)
        menu.addItem(.separator())
        errorItem.isEnabled = false
        errorItem.isHidden = true
        menu.addItem(errorItem)
        batteryItem.isEnabled = false
        batteryItem.isHidden = true
        menu.addItem(batteryItem)
        modeTitle.isEnabled = false
        modeTitle.isHidden = true
        menu.addItem(modeTitle)
        modeItem.view = createModeControl()
        modeItem.isHidden = true
        menu.addItem(modeItem)
        bluetoothSettingsItem.target = self
        if #available(macOS 27.0, *) {
            bluetoothSettingsItem.preferredImageVisibility = .hidden
        }
        bluetoothSettingsItem.isHidden = true
        menu.addItem(bluetoothSettingsItem)
        let settings = NSMenuItem(title: "Sound Settings…", action: #selector(openSettings), keyEquivalent: "")
        settings.target = self
        if #available(macOS 27.0, *) {
            settings.preferredImageVisibility = .hidden
        }
        menu.addItem(.separator())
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
        subscription?.cancel()
        subscription = nil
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
        let container = NSView(frame: NSRect(x: 0, y: 0, width: menuWidth, height: 52))

        let title = NSTextField(labelWithString: "Sound")
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        title.textColor = .labelColor
        title.frame = NSRect(x: horizontalInset, y: 29, width: menuWidth - 2 * horizontalInset, height: 18)
        container.addSubview(title)

        muteButton.frame = NSRect(x: horizontalInset, y: 2, width: 24, height: 24)
        muteButton.isBordered = false
        muteButton.imagePosition = .imageOnly
        muteButton.target = self
        muteButton.action = #selector(toggleMute)
        container.addSubview(muteButton)

        let sliderInset = horizontalInset + 30
        slider.frame = NSRect(x: sliderInset, y: 2, width: menuWidth - 2 * sliderInset, height: 24)
        slider.minValue = 0
        slider.maxValue = 1
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderChanged)
        slider.setAccessibilityLabel("Output volume")
        container.addSubview(slider)

        loudspeaker.frame = NSRect(x: menuWidth - horizontalInset - 20, y: 4, width: 20, height: 20)
        loudspeaker.image = NSImage(systemSymbolName: "speaker.wave.3.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: NSFont.systemFontSize, weight: .regular))
        loudspeaker.contentTintColor = .labelColor
        loudspeaker.setAccessibilityElement(false)
        container.addSubview(loudspeaker)
        return container
    }

    private func createSectionHeading(_ title: String) -> NSMenuItem {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: menuWidth, height: 20))
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .medium)
        label.textColor = .labelColor
        label.frame = NSRect(x: horizontalInset, y: 2, width: menuWidth - 2 * horizontalInset, height: 16)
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
            .withSymbolConfiguration(.init(pointSize: NSFont.systemFontSize, weight: .regular))
        muteButton.setAccessibilityLabel(model.isMuted ? "Unmute" : "Mute")
        muteButton.toolTip = model.isMuted ? "Unmute" : "Mute"
        muteButton.isEnabled = model.canMute
        errorItem.title = model.lastError ?? ""
        errorItem.isHidden = model.lastError == nil
        updateBluetoothOutput()

        if !hasBuiltDeviceItems || shownOutputs != model.outputDevices || (includeInputs && shownInputs != model.inputDevices) {
            rebuildDeviceItems()
        }
        for item in deviceItems {
            guard let device = item.representedObject as? AudioDeviceID else { continue }
            let isOutput = item.action == #selector(selectOutput)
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
        bluetoothSettingsItem.isHidden = activeBluetoothDevice == nil
        if candidate != batteryDevice {
            batteryDevice = candidate
            batteryRequestID += 1
            batteryPending = false
            batteryItem.isHidden = true
            batteryItem.title = ""
            requestBattery()
        }

        let listeningDevice = activeBluetoothDevice.flatMap {
            $0.transport == kAudioDeviceTransportTypeBluetooth ? $0 : nil
        }
        if listeningDevice != modeDevice {
            modeDevice = listeningDevice
            modeRequestID += 1
            modePending = false
            modeState = nil
            updateModeControl()
            requestListeningMode()
        }
        if candidate == nil && listeningDevice == nil {
            accessoryTimer?.invalidate()
            accessoryTimer = nil
        } else if accessoryTimer == nil {
            let timer = Timer(timeInterval: 10, repeats: true) { [weak self] timer in
                guard let self else { timer.invalidate(); return }
                MainActor.assumeIsolated {
                    self.requestBattery()
                    self.requestListeningMode()
                }
            }
            timer.tolerance = 2
            RunLoop.main.add(timer, forMode: .common)
            accessoryTimer = timer
        }
    }

    private func createModeControl() -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: menuWidth, height: 32))
        modeControl.frame = NSRect(x: horizontalInset, y: 4, width: menuWidth - 2 * horizontalInset, height: 24)
        modeControl.segmentStyle = .rounded
        modeControl.trackingMode = .selectOne
        modeControl.segmentDistribution = .fillEqually
        modeControl.target = self
        modeControl.action = #selector(selectListeningMode)
        modeControl.setAccessibilityLabel("Listening mode")
        container.addSubview(modeControl)
        return container
    }

    private func updateModeControl() {
        modeTitle.isHidden = modeState == nil
        modeItem.isHidden = modeState == nil
        guard let state = modeState else { return }
        modeTitle.title = "Listening Mode: \(state.current.title)"
        modeControl.segmentCount = state.supported.count
        for (index, mode) in state.supported.enumerated() {
            modeControl.setLabel(mode.segmentTitle, forSegment: index)
            modeControl.setEnabled(!modePending, forSegment: index)
        }
        modeControl.selectedSegment = state.supported.firstIndex(of: state.current) ?? -1
    }

    private func requestListeningMode() {
        guard isTracking, let device = modeDevice, !modePending else { return }
        modePending = true
        modeRequestID += 1
        let requestID = modeRequestID
        BluetoothListeningModeReader.read(for: device) { [weak self] state in
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.isTracking, self.modeRequestID == requestID else { return }
                    self.modePending = false
                    guard self.activeBluetoothDevice == device else { return }
                    self.modeState = state
                    self.updateModeControl()
                }
            }
        }
    }

    @objc private func selectListeningMode() {
        let index = modeControl.selectedSegment
        guard let state = modeState, let device = modeDevice,
              state.supported.indices.contains(index), !modePending else {
            updateModeControl()
            return
        }
        modePending = true
        modeRequestID += 1
        let requestID = modeRequestID
        updateModeControl()
        model.setListeningMode(state.supported[index], for: device) { [weak self] state in
            guard let self, self.isTracking, self.modeRequestID == requestID else { return }
            self.modePending = false
            guard self.activeBluetoothDevice == device else { return }
            if let state {
                self.modeState = state
                self.updateModeControl()
            } else {
                self.requestListeningMode()
            }
        }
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
                    guard self.eligibleBatteryDevice == device else {
                        self.batteryItem.title = ""
                        self.batteryItem.isHidden = true
                        return
                    }
                    self.batteryItem.title = battery?.description ?? ""
                    self.batteryItem.isHidden = battery?.description == nil
                }
            }
        }
    }

    private func rebuildDeviceItems() {
        for item in deviceItems { menu.removeItem(item) }
        deviceItems.removeAll()
        selectedDeviceItems.removeAll()
        shownOutputs = model.outputDevices
        shownInputs = model.inputDevices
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
        for device in devices {
            let item = NSMenuItem(title: device.name, action: action, keyEquivalent: "")
            // AppKit 27 can show a checkmark even with the menu state column hidden.
            // Selection is conveyed by the device badge and accessibility metadata.
            item.state = .off
            if #available(macOS 27.0, *) {
                item.preferredImageVisibility = .visible
            }
            item.representedObject = device.id
            item.target = self
            deviceItems.append(item)
        }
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
