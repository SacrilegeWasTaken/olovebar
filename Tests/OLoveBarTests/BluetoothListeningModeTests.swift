import Testing
@testable import OLoveBar

@Test func bluetoothListeningModeDecodesSupportedCapabilityBits() {
    let state = BluetoothListeningModeState(current: 3, mask: 0b111)
    #expect(state?.current == .transparency)
    #expect(state?.supported == [.cancellation, .transparency, .adaptive])
    let partial = BluetoothListeningModeState(current: 2, mask: 0b101)
    #expect(partial?.supported == [.cancellation, .adaptive])
}

@Test func bluetoothListeningModeOmitsUnverifiedOffCapability() {
    let state = BluetoothListeningModeState(current: 1, mask: 0b111)
    #expect(state?.current == .off)
    #expect(state?.supported.contains(.off) == false)
}

@Test func bluetoothListeningModeRejectsUnknownValuesAndEmptySupportedMask() {
    #expect(BluetoothListeningModeState(current: 0, mask: 7) == nil)
    #expect(BluetoothListeningModeState(current: 99, mask: 7) == nil)
    #expect(BluetoothListeningModeState(current: 2, mask: 0) == nil)
    #expect(BluetoothListeningModeState(current: 2, mask: 0b1000) == nil)
    #expect(BluetoothListeningModeState(current: 2, mask: 0b1001)?.supported == [.cancellation])
}
