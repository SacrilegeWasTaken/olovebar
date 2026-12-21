import CoreAudio
import Foundation
import Testing
@testable import OLoveBar

@Test func conversationAwarenessRejectsMalformedOrUnsuccessfulHelperOutput() {
    #expect(BluetoothConversationAwarenessReader.parseOutput(Data("0\n".utf8), exitStatus: 0) == false)
    #expect(BluetoothConversationAwarenessReader.parseOutput(Data("1\n".utf8), exitStatus: 0) == true)
    for text in ["", "1", "2\n", "1\n0\n", "1\nextra", " 1\n"] {
        #expect(BluetoothConversationAwarenessReader.parseOutput(Data(text.utf8), exitStatus: 0) == nil)
    }
    #expect(BluetoothConversationAwarenessReader.parseOutput(Data("1\n".utf8), exitStatus: 1) == nil)
}

@Test func conversationAwarenessChecksActiveDeviceBeforeAndAfterRequest() {
    let device = AudioDevice(id: 12, name: "AirPods", transport: kAudioDeviceTransportTypeBluetooth)
    var executed = false
    let inactive = BluetoothConversationAwarenessReader.checkedRequest(for: device, enabled: nil, activeOutput: { 13 }) {
        executed = true
        return .success(true)
    }
    #expect(inactive == .failure(.unavailable))
    #expect(!executed)

    var activeID = device.id
    let changed = BluetoothConversationAwarenessReader.checkedRequest(for: device, enabled: nil, activeOutput: { activeID }) {
        activeID = 13
        return .success(true)
    }
    #expect(changed == .failure(.unavailable))

    let other = AudioDevice(id: 12, name: "Other Output", transport: kAudioDeviceTransportTypeBluetooth)
    let unsupported = BluetoothConversationAwarenessReader.checkedRequest(for: other, enabled: nil, activeOutput: { other.id }) {
        executed = true
        return .success(true)
    }
    #expect(unsupported == .failure(.unavailable))
    #expect(!executed)
}

@Test func conversationAwarenessRequiresConfirmedRequestedState() {
    let device = AudioDevice(id: 12, name: "AirPods", transport: kAudioDeviceTransportTypeBluetooth)
    let read = BluetoothConversationAwarenessReader.checkedRequest(for: device, enabled: nil, activeOutput: { device.id }) {
        .success(false)
    }
    #expect(read == .success(false))
    let confirmed = BluetoothConversationAwarenessReader.checkedRequest(for: device, enabled: true, activeOutput: { device.id }) {
        .success(true)
    }
    #expect(confirmed == .success(true))
    let unconfirmed = BluetoothConversationAwarenessReader.checkedRequest(for: device, enabled: true, activeOutput: { device.id }) {
        .success(false)
    }
    #expect(unconfirmed == .failure(.unconfirmed))
}
