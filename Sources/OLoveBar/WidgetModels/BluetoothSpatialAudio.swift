import Foundation
import CoreAudio

/// Reads Control Center's current spatial and spatialized-stereo availability for the active AirPods output.
enum BluetoothSpatialAudioReader {
    private static let spatialAvailabilitySelector: AudioObjectPropertySelector = 0x73706176 // spav
    private static let stereoAvailabilitySelector: AudioObjectPropertySelector = 0x73707376 // spsv
    private static let queue = DispatchQueue(label: "OLoveBar.BluetoothSpatialAudio", qos: .utility)

    /// Returns nil for unknown availability, or the current availability of either spatial mode.
    static func read(for device: AudioDevice, completion: @escaping @Sendable (Bool?) -> Void) {
        queue.async {
            completion(readAvailability(for: device, activeOutput: activeOutput, value: value))
        }
    }

    static func readAvailability(
        for device: AudioDevice,
        activeOutput: () -> AudioDeviceID?,
        value: (AudioObjectID, AudioObjectPropertySelector) -> UInt32?
    ) -> Bool? {
        guard device.transport == kAudioDeviceTransportTypeBluetooth,
              device.name.localizedCaseInsensitiveContains("AirPods"),
              activeOutput() == device.id,
              let spatial = value(device.id, spatialAvailabilitySelector),
              let stereo = value(device.id, stereoAvailabilitySelector),
              spatial <= 1, stereo <= 1,
              activeOutput() == device.id else { return nil }
        return spatial == 1 || stereo == 1
    }

    private static func activeOutput() -> AudioDeviceID? {
        value(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice)
    }

    private static func value(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let expected = UInt32(MemoryLayout<UInt32>.size)
        var size: UInt32 = 0
        guard AudioObjectHasProperty(id, &address),
              AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr,
              size == expected else { return nil }
        var result: UInt32 = 0
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &result) == noErr,
              size == expected else { return nil }
        return result
    }
}
