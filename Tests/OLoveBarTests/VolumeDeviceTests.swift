import CoreAudio
import Testing
@testable import OLoveBar

@Test func audioDeviceIconsPreferTransportOverDisplayName() {
    // User-renamed devices and localized labels do not identify their connection.
    #expect(AudioDevice(id: 1, name: "Studio", transport: kAudioDeviceTransportTypeBuiltIn).icon == "laptopcomputer")
    #expect(AudioDevice(id: 2, name: "Headphones", transport: kAudioDeviceTransportTypeHDMI).icon == "display")
    #expect(AudioDevice(id: 3, name: "Living Room", transport: kAudioDeviceTransportTypeAirPlay).icon == "airplay.audio")
    #expect(AudioDevice(id: 4, name: "Virtual Mix", transport: kAudioDeviceTransportTypeVirtual).icon == "waveform")
}

@Test func bluetoothDeviceIconsRecognizeAirPodsAndGenericHeadphones() {
    #expect(AudioDevice(id: 1, name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth).icon == "airpodspro")
    #expect(AudioDevice(id: 2, name: "AirPods Max", transport: kAudioDeviceTransportTypeBluetooth).icon == "airpodsmax")
    #expect(AudioDevice(id: 3, name: "Renamed headset", transport: kAudioDeviceTransportTypeBluetoothLE).icon == "headphones")
}
