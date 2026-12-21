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

@Test func airPodsReadComponentsWhenMultiBatteryFlagIsFalse() {
    let raw: [String: UInt8] = [
        "batteryPercentLeft": 100,
        "batteryPercentRight": 100,
        "batteryPercentCase": 0,
        "batteryPercentCombined": 0,
        "batteryPercentSingle": 0
    ]
    let battery = BluetoothAudioBatteryReader.reportedBattery(isMultiBatteryDevice: false, isAirPods: true) {
        raw[$0].flatMap(BluetoothAudioBattery.percentage)
    }
    #expect(battery?.left == 100)
    #expect(battery?.right == 100)
    #expect(battery?.chargingCase == nil)
    #expect(battery?.displayPercentage == 100)
    #expect(BluetoothAudioBatteryReader.reportedBattery(isMultiBatteryDevice: false, isAirPods: false) { _ in 100 } == nil)
}

@Test func bluetoothBatteryDisplayPercentageExcludesCaseCharge() {
    #expect(BluetoothAudioBattery(left: 90, right: 80, chargingCase: 100, combined: 85, single: nil).displayPercentage == 85)
    #expect(BluetoothAudioBattery(left: 90, right: 80, chargingCase: 100, combined: nil, single: nil).displayPercentage == 80)
    #expect(BluetoothAudioBattery(left: 90, right: nil, chargingCase: 100, combined: nil, single: nil).displayPercentage == 90)
    #expect(BluetoothAudioBattery(left: nil, right: nil, chargingCase: 100, combined: nil, single: 70).displayPercentage == 70)
    #expect(BluetoothAudioBattery(left: nil, right: nil, chargingCase: 100, combined: nil, single: nil).displayPercentage == nil)
}
