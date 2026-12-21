import Testing
@testable import OLoveBar

@Test func wifiConnectionDoesNotInventSSID() {
    var connection = WiFiConnection(available: true, powered: true, associated: true)
    #expect(connection.ssid == nil)
    #expect(connection.label == "Connected")
    #expect(connection.icon(hasRoute: false) == "wifi.exclamationmark")

    connection.associated = false
    #expect(connection.label == "Not connected")
    #expect(connection.icon(hasRoute: false) == "wifi")

    connection.powered = false
    #expect(connection.label == "Wi-Fi off")
    #expect(connection.icon(hasRoute: false) == "wifi.slash")
}

@Test func wifiSignalFractionIsClamped() {
    #expect(ScannedNetwork.signalFraction(-100) == 0)
    #expect(ScannedNetwork.signalFraction(-70) == 0.5)
    #expect(ScannedNetwork.signalFraction(-40) == 1)
}

@Test func wifiRescanRequiresMatchingSecurity() {
    let saved = ScannedNetwork(ssid: "Office", rssi: -60, isSecure: true,
                               securityModes: [4, 11], isHotspot: false, isKnown: true)
    #expect(saved.matchesSecurity([4, 11]))
    #expect(!saved.matchesSecurity([0]))
    #expect(!saved.matchesSecurity([4]))
    let hiddenOpen = ScannedNetwork(ssid: "Hidden", rssi: nil, isSecure: false,
                                     securityModes: nil, isHotspot: false, isKnown: false)
    #expect(hiddenOpen.matchesSecurity([0]))
    #expect(!hiddenOpen.matchesSecurity([4]))
}
