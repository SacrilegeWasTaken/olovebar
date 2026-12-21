import SwiftUI
import CoreAudio
import AudioToolbox
import MacroAPI

struct AudioDevice: Identifiable, Equatable, Sendable {
    let id: AudioDeviceID
    let name: String
    let transport: UInt32

    var isBluetooth: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    var icon: String {
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return "laptopcomputer"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return "display"
        case kAudioDeviceTransportTypeAirPlay:
            return "airplay.audio"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate:
            return "waveform"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            let lower = name.lowercased()
            if lower.contains("airpods pro") { return "airpodspro" }
            if lower.contains("airpods max") { return "airpodsmax" }
            if lower.contains("airpods") { return "airpods" }
            return "headphones"
        default:
            return "speaker.wave.2"
        }
    }
}

private struct AudioProperty {
    let object: AudioObjectID
    var address: AudioObjectPropertyAddress

    init(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector,
         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) {
        self.object = object
        address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                              mElement: kAudioObjectPropertyElementMain)
    }

    var exists: Bool {
        var address = address
        return AudioObjectHasProperty(object, &address)
    }

    var writable: Bool {
        var address = address
        var settable = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(object, &address, &settable) == noErr && settable.boolValue
    }

    func read<T>(_ initial: T) -> T? {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafeMutableBytes(of: &value) { buffer in
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer.baseAddress!)
        }
        return status == noErr ? value : nil
    }

    func write<T>(_ value: T) -> OSStatus {
        var address = address
        var value = value
        return withUnsafeBytes(of: &value) { buffer in
            AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(buffer.count), buffer.baseAddress!)
        }
    }
}

/// Keeps the exact Core Audio registration alive until its owner releases it.
private final class AudioListener {
    private let property: AudioProperty
    private let block: AudioObjectPropertyListenerBlock
    private let queue: DispatchQueue

    init?(property: AudioProperty, queue: DispatchQueue, block: @escaping AudioObjectPropertyListenerBlock) {
        self.property = property
        self.queue = queue
        self.block = block
        var address = property.address
        guard AudioObjectAddPropertyListenerBlock(property.object, &address, queue, block) == noErr else {
            return nil
        }
    }

    deinit {
        var address = property.address
        AudioObjectRemovePropertyListenerBlock(property.object, &address, queue, block)
    }
}

/// The shared source of truth for system audio controls.
@MainActor
@LogFunctions(.Widgets([.volumeModel]))
public final class VolumeModel: ObservableObject {
    public static let shared = VolumeModel()

    @Published private(set) var level: Float = 0
    @Published private(set) var isMuted = false
    @Published private(set) var canSetVolume = false
    @Published private(set) var canMute = false
    @Published private(set) var outputDevices: [AudioDevice] = []
    @Published private(set) var inputDevices: [AudioDevice] = []
    @Published private(set) var currentDeviceID: AudioDeviceID = 0
    @Published private(set) var currentInputDeviceID: AudioDeviceID = 0
    @Published private(set) var lastError: String?

    private let listenerQueue = DispatchQueue(label: "OLoveBar.AudioListeners")
    private var systemListeners: [AudioListener] = []
    private var outputListeners: [AudioListener] = []
    private var outputRevision = 0
    private var errorOutputID: AudioDeviceID?

    private static let systemObject = AudioObjectID(kAudioObjectSystemObject)

    public init() {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            if let listener = observe(AudioProperty(Self.systemObject, selector), refreshDevices: true) {
                systemListeners.append(listener)
            }
        }
        refresh()
    }

    var icon: String {
        if currentDeviceID == 0 || isMuted || (canSetVolume && level == 0) { return "speaker.slash.fill" }
        if let device = outputDevices.first(where: { $0.id == currentDeviceID }),
           device.transport != kAudioDeviceTransportTypeBuiltIn,
           device.transport != kAudioDeviceTransportTypeUnknown {
            return device.icon
        }
        if !canSetVolume { return "speaker.wave.2.fill" }
        if level < 0.33 { return "speaker.wave.1.fill" }
        if level < 0.66 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func observe(_ property: AudioProperty, refreshDevices: Bool) -> AudioListener? {
        guard property.exists else { return nil }
        return AudioListener(property: property, queue: listenerQueue) { [weak self] _, _ in
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    if refreshDevices {
                        self?.refresh()
                    } else {
                        self?.refreshOutput()
                    }
                }
            }
        }
    }

    private func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioDeviceID {
        AudioProperty(Self.systemObject, selector).read(AudioDeviceID(0)) ?? 0
    }

    func refresh() {
        let ids = Self.deviceIDs()
        let outputs = Self.devices(ids, scope: kAudioDevicePropertyScopeOutput)
        let inputs = Self.devices(ids, scope: kAudioDevicePropertyScopeInput)
        if outputs != outputDevices { outputDevices = outputs }
        if inputs != inputDevices { inputDevices = inputs }
        let input = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        if input != currentInputDeviceID { currentInputDeviceID = input }
        refreshOutput()
    }

    private func refreshOutput() {
        let device = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        if currentDeviceID != device {
            outputListeners.removeAll()
            outputRevision += 1
            if let errorOutputID, errorOutputID != device {
                reportError(nil)
            }
            currentDeviceID = device
            if device != 0 {
                for property in volumeProperties(device) + [muteProperty(device)] {
                    if let listener = observe(property, refreshDevices: false) {
                        outputListeners.append(listener)
                    }
                }
            }
        }
        let properties = volumeProperties(device)
        let volume = properties.compactMap { $0.read(Float32(0)) }.first
        let mute = muteProperty(device)
        let muted = (mute.read(UInt32(0)) ?? 0) != 0
        let adjustable = properties.contains { $0.writable }
        let mutable = mute.writable
        let rawLevel = volume ?? 0
        let newLevel = muted || !rawLevel.isFinite ? 0 : min(max(rawLevel, 0), 1)
        if level != newLevel { level = newLevel }
        if isMuted != muted { isMuted = muted }
        if canSetVolume != adjustable { canSetVolume = adjustable }
        if canMute != mutable { canMute = mutable }
    }

    private func volumeProperties(_ device: AudioDeviceID) -> [AudioProperty] {
        [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar]
            .map { AudioProperty(device, $0, scope: kAudioDevicePropertyScopeOutput) }
    }

    private func muteProperty(_ device: AudioDeviceID) -> AudioProperty {
        AudioProperty(device, kAudioDevicePropertyMute, scope: kAudioDevicePropertyScopeOutput)
    }

    private static func deviceIDs() -> [AudioDeviceID] {
        var address = AudioProperty(systemObject, kAudioHardwarePropertyDevices).address
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &address, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        guard !ids.isEmpty else { return [] }
        let status = ids.withUnsafeMutableBytes { buffer in
            AudioObjectGetPropertyData(systemObject, &address, 0, nil, &size, buffer.baseAddress!)
        }
        guard status == noErr else { return [] }
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioDeviceID>.size))
    }

    private static func devices(_ ids: [AudioDeviceID], scope: AudioObjectPropertyScope) -> [AudioDevice] {
        ids.compactMap { id in
            guard AudioProperty(id, kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: scope)
                .read(UInt32(0)) == 1 else { return nil }
            let nameReference = AudioProperty(id, kAudioObjectPropertyName).read(nil as Unmanaged<CFString>?) ?? nil
            let name = nameReference?.takeRetainedValue() as String? ?? "Unknown"
            let transport = AudioProperty(id, kAudioDevicePropertyTransportType).read(UInt32(0)) ?? 0
            return AudioDevice(id: id, name: name, transport: transport)
        }
    }

    func setVolume(_ value: Float) {
        guard value.isFinite else { return }
        let device = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        let value = min(max(value, 0), 1)
        guard volumeProperties(device).contains(where: { $0.writable && $0.write(value) == noErr }) else {
            reportError("Unable to change output volume.")
            error("Unable to change output volume for device \(device)")
            refreshOutput()
            return
        }
        let mute = muteProperty(device)
        if value > 0, mute.read(UInt32(0)) == 1, mute.write(UInt32(0)) != noErr {
            reportError("Unable to unmute output.")
            error("Unable to unmute output for device \(device)")
        } else {
            reportError(nil)
        }
        refreshOutput()
    }

    func setMuted(_ muted: Bool) {
        let device = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        let property = muteProperty(device)
        if property.writable, property.write(UInt32(muted ? 1 : 0)) == noErr {
            reportError(nil)
        } else {
            reportError("Unable to change mute state.")
            error("Unable to change mute state for device \(device)")
        }
        refreshOutput()
    }

    func setOutputDevice(_ device: AudioDeviceID) {
        selectDevice(device, selector: kAudioHardwarePropertyDefaultOutputDevice)
    }

    func setInputDevice(_ device: AudioDeviceID) {
        selectDevice(device, selector: kAudioHardwarePropertyDefaultInputDevice)
    }

    func setListeningMode(_ mode: BluetoothListeningMode, for device: AudioDevice,
                          completion: @escaping @MainActor @Sendable (BluetoothListeningModeState?) -> Void) {
        reportError(nil)
        let revision = outputRevision
        BluetoothListeningModeReader.set(mode, for: device) { [weak self] result in
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.outputRevision == revision, self.currentDeviceID == device.id,
                          self.defaultDevice(kAudioHardwarePropertyDefaultOutputDevice) == device.id else {
                        completion(nil)
                        return
                    }
                    switch result {
                    case .success(let state):
                        completion(state)
                    case .failure(let failure):
                        self.reportError(failure.localizedDescription, output: device.id)
                        self.error(failure.localizedDescription)
                        completion(nil)
                    }
                }
            }
        }
    }

    private func reportError(_ message: String?, output: AudioDeviceID? = nil) {
        errorOutputID = output
        lastError = message
    }

    private func selectDevice(_ device: AudioDeviceID, selector: AudioObjectPropertySelector) {
        let property = AudioProperty(Self.systemObject, selector)
        if property.writable, property.write(device) == noErr {
            reportError(nil)
        } else {
            reportError("Unable to select audio device.")
            error("Unable to select audio device \(device)")
        }
        refresh()
    }
}
