import CoreAudio
import Testing
@testable import OLoveBar

@Test func spatialAudioAvailabilityUsesBothRecognizedFlags() {
    let device = AudioDevice(id: 12, name: "AirPods", transport: kAudioDeviceTransportTypeBluetooth)
    let spatial: AudioObjectPropertySelector = 0x73706176
    let stereo: AudioObjectPropertySelector = 0x73707376

    func read(_ values: [AudioObjectPropertySelector: UInt32]) -> Bool? {
        BluetoothSpatialAudioReader.readAvailability(for: device, activeOutput: { device.id }) { id, selector in
            #expect(id == device.id)
            return values[selector]
        }
    }

    #expect(read([spatial: 0, stereo: 0]) == false)
    #expect(read([spatial: 1, stereo: 0]) == true)
    #expect(read([spatial: 0, stereo: 1]) == true)
    #expect(read([spatial: 1, stereo: 1]) == true)
    #expect(read([spatial: 0]) == nil)
    #expect(read([spatial: 2, stereo: 0]) == nil)
    #expect(read([spatial: 0, stereo: 255]) == nil)
}

@Test func spatialAudioAvailabilityRejectsInactiveAndChangedOutput() {
    let device = AudioDevice(id: 12, name: "AirPods", transport: kAudioDeviceTransportTypeBluetooth)
    var reads = 0
    let inactive = BluetoothSpatialAudioReader.readAvailability(for: device, activeOutput: { 13 }) { _, _ in
        reads += 1
        return 0
    }
    #expect(inactive == nil)
    #expect(reads == 0)
    var activeID = device.id
    let changed = BluetoothSpatialAudioReader.readAvailability(for: device, activeOutput: { activeID }) { _, _ in
        activeID = 13
        return 0
    }
    #expect(changed == nil)
    let unsupported = AudioDevice(id: 12, name: "Other Output", transport: kAudioDeviceTransportTypeBluetooth)
    #expect(BluetoothSpatialAudioReader.readAvailability(for: unsupported, activeOutput: { unsupported.id }) { _, _ in 0 } == nil)
}
