import Foundation
import CoreAudio

/// Values exposed by the private HAL listening-mode property on supported Bluetooth outputs.
enum BluetoothListeningMode: UInt32, Sendable {
    case off = 1
    case cancellation = 2
    case transparency = 3
    case adaptive = 4

    var title: String {
        switch self {
        case .off: "Off"
        case .cancellation: "Noise Cancellation"
        case .transparency: "Transparency"
        case .adaptive: "Adaptive"
        }
    }

    var segmentTitle: String {
        self == .cancellation ? "Cancellation" : title
    }
}

struct BluetoothListeningModeState: Equatable, Sendable {
    let current: BluetoothListeningMode
    let supported: [BluetoothListeningMode]

    init?(current: UInt32, mask: UInt32) {
        guard let current = BluetoothListeningMode(rawValue: current) else { return nil }
        let supported: [BluetoothListeningMode] = [
            (UInt32(1), BluetoothListeningMode.cancellation),
            (UInt32(2), BluetoothListeningMode.transparency),
            (UInt32(4), BluetoothListeningMode.adaptive)
        ].compactMap { mask & $0.0 != 0 ? $0.1 : nil }
        guard !supported.isEmpty else { return nil }
        self.current = current
        self.supported = supported
    }
}

/// Accesses the optional private HAL properties using checked public Core Audio property calls.
/// Unsupported devices expose no control. Source contract: pods-control HALListeningModeTransport.
enum BluetoothListeningModeReader {
    private static let currentSelector: AudioObjectPropertySelector = 0x6C73746D // lstm
    private static let supportedSelector: AudioObjectPropertySelector = 0x6C736D73 // lsms
    private static let queue = DispatchQueue(label: "OLoveBar.BluetoothListeningMode", qos: .userInitiated)

    enum Failure: LocalizedError, Sendable {
        case unavailable
        case writeFailed(OSStatus)
        case unconfirmed

        var errorDescription: String? {
            switch self {
            case .unavailable: "Listening mode is unavailable for the current output."
            case .writeFailed(let status): "Unable to change listening mode (\(status))."
            case .unconfirmed: "The listening mode change could not be confirmed."
            }
        }
    }

    static func read(for device: AudioDevice, completion: @escaping @Sendable (BluetoothListeningModeState?) -> Void) {
        queue.async {
            completion(readState(for: device))
        }
    }

    static func set(_ mode: BluetoothListeningMode, for device: AudioDevice,
                    completion: @escaping @Sendable (Result<BluetoothListeningModeState, Failure>) -> Void) {
        queue.async {
            completion(change(mode, for: device))
        }
    }

    private static func readState(for device: AudioDevice) -> BluetoothListeningModeState? {
        guard device.transport == kAudioDeviceTransportTypeBluetooth, activeOutput() == device.id,
              let current = value(device.id, selector: currentSelector),
              let supported = value(device.id, selector: supportedSelector) else { return nil }
        var address = propertyAddress(currentSelector)
        var writable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device.id, &address, &writable) == noErr,
              writable.boolValue else { return nil }
        return BluetoothListeningModeState(current: current, mask: supported)
    }

    private static func change(_ mode: BluetoothListeningMode, for device: AudioDevice)
        -> Result<BluetoothListeningModeState, Failure> {
        guard let state = readState(for: device), state.supported.contains(mode) else {
            return .failure(.unavailable)
        }
        if state.current == mode { return .success(state) }
        guard activeOutput() == device.id else { return .failure(.unavailable) }
        var address = propertyAddress(currentSelector)
        var value = mode.rawValue
        let status = AudioObjectSetPropertyData(device.id, &address, 0, nil,
                                                UInt32(MemoryLayout<UInt32>.size), &value)
        guard status == noErr else { return .failure(.writeFailed(status)) }
        for _ in 0..<16 {
            Thread.sleep(forTimeInterval: 0.05)
            guard activeOutput() == device.id else { return .failure(.unavailable) }
            if let state = readState(for: device), state.current == mode {
                return .success(state)
            }
        }
        return .failure(.unconfirmed)
    }

    private static func activeOutput() -> AudioDeviceID? {
        value(AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyDefaultOutputDevice)
    }

    private static func propertyAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func value(_ id: AudioObjectID, selector: AudioObjectPropertySelector) -> UInt32? {
        var address = propertyAddress(selector)
        let expected = UInt32(MemoryLayout<UInt32>.size)
        var size: UInt32 = 0
        guard AudioObjectHasProperty(id, &address),
              AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size == expected else { return nil }
        var value: UInt32 = 0
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              size == expected else { return nil }
        return value
    }
}
