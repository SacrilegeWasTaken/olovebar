import Testing
@testable import OLoveBar

@Test func remoteHotspotCredentialsRejectInvalidSSIDs() {
    #expect(RemoteHotspotCredentials.parse(ssid: nil, password: "example") == nil)
    #expect(RemoteHotspotCredentials.parse(ssid: "", password: "example") == nil)
    #expect(RemoteHotspotCredentials.parse(ssid: String(repeating: "a", count: 33), password: "example") == nil)
    #expect(RemoteHotspotCredentials.parse(ssid: "Phone", password: "example")?.ssid == "Phone")
    #expect(RemoteHotspotCredentials.parse(ssid: "Phone", password: "")?.password == nil)
}
