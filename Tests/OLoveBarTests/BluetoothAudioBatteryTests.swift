import Testing
@testable import OLoveBar

@Test func bluetoothBatteryOmitsUnknownPercentageValues() {
    #expect(BluetoothAudioBattery.percentage(0) == nil)
    #expect(BluetoothAudioBattery.percentage(1) == 1)
    #expect(BluetoothAudioBattery.percentage(100) == 100)
    #expect(BluetoothAudioBattery.percentage(101) == nil)
    #expect(BluetoothAudioBattery.percentage(255) == nil)
}

@Test func bluetoothBatteryUsesUniqueExactConnectedName() {
    #expect(BluetoothAudioBatteryReader.uniqueMatchIndex(name: "AirPods", connectedNames: ["Other", "AirPods"]) == 1)
    #expect(BluetoothAudioBatteryReader.uniqueMatchIndex(name: "AirPods", connectedNames: ["AirPods", "AirPods"]) == nil)
    #expect(BluetoothAudioBatteryReader.uniqueMatchIndex(name: "AirPods", connectedNames: ["AirPods Pro"]) == nil)
    #expect(BluetoothAudioBatteryReader.uniqueMatchIndex(name: "AirPods", connectedNames: []) == nil)
}

@Test func bluetoothBatteryDescriptionPrefersIndividualComponents() {
    let components = BluetoothAudioBattery(left: 90, right: 80, chargingCase: 70, combined: 85, single: nil)
    #expect(components.description == "Battery: Left 90% · Right 80% · Case 70%")
    let combined = BluetoothAudioBattery(left: nil, right: nil, chargingCase: nil, combined: 85, single: nil)
    #expect(combined.description == "Battery: 85%")
    let unknown = BluetoothAudioBattery(left: nil, right: nil, chargingCase: nil, combined: nil, single: nil)
    #expect(unknown.description == nil)
}
