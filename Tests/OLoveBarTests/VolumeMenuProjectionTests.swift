import CoreAudio
import Foundation
import Testing
@testable import OLoveBar

@Test func soundMenuKeepsBuiltInOutputFirstIndependentOfDeviceEnumeration() {
    let builtIn = AudioDevice(id: 8, name: "MacBook Pro Speakers", transport: kAudioDeviceTransportTypeBuiltIn)
    let airPods = AudioDevice(id: 2, name: "AirPods Pro", transport: kAudioDeviceTransportTypeBluetooth)
    let display = AudioDevice(id: 3, name: "Display", transport: kAudioDeviceTransportTypeHDMI)
    let expected = [builtIn, airPods, display]
    #expect(VolumeMenuProjection.orderedDevices([airPods, display, builtIn]) == expected)
    #expect(VolumeMenuProjection.orderedDevices([display, builtIn, airPods]) == expected)
}

@Test func soundMenuUsesExplicitSelectedModeIndicatorAndBatteryGlyphs() {
    #expect(VolumeMenuProjection.listeningModeOrder == [.transparency, .adaptive, .cancellation, .off])
    #expect(VolumeMenuProjection.modeIcon(.cancellation) == "waveform.badge.minus")
    #expect(VolumeMenuProjection.modeIcon(.transparency) == "ear.badge.waveform")
    #expect(VolumeMenuProjection.modeIcon(.adaptive) == "waveform.badge.magnifyingglass")
    #expect(VolumeMenuProjection.selectionIcon(selected: true) == "checkmark")
    #expect(VolumeMenuProjection.selectionIcon(selected: false) == nil)
    #expect(VolumeMenuProjection.batteryIcon(100) == "battery.100percent")
    #expect(VolumeMenuProjection.batteryIcon(75) == "battery.75percent")
    #expect(VolumeMenuProjection.batteryIcon(0) == "battery.0percent")
}

@Test func soundMenuSpatialStatusRequiresConfirmedAvailability() {
    #expect(VolumeMenuProjection.spatialAudioStatus(nil) == nil)
    #expect(VolumeMenuProjection.spatialAudioStatus(false) == "Not Available")
    #expect(VolumeMenuProjection.spatialAudioStatus(true) == "Available in Settings…")
}

@Test func soundMenuConversationChoicesRequireConfirmedState() {
    #expect(VolumeMenuProjection.conversationAwarenessOptions(nil).isEmpty)
    #expect(VolumeMenuProjection.conversationAwarenessOptions(false) == [false, true])
    #expect(VolumeMenuProjection.conversationAwarenessOptions(true) == [false, true])
}

@Test func soundMenuFormatsBatteryPercentageForLocale() {
    #expect(VolumeMenuProjection.batteryPercentageText(100, locale: Locale(identifier: "en_US")) == "100%")
    let french = VolumeMenuProjection.batteryPercentageText(100, locale: Locale(identifier: "fr_FR"))
    #expect(french != "100%")
    #expect(french.contains("100"))
    #expect(french.contains("%"))
}
