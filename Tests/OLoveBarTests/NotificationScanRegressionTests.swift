import CoreGraphics
import Testing
@testable import OLoveBar

@Test func verifiedStackAndWidgetPanelEvidence() {
    #expect(!NotificationBannerEvidence.excludesWidget("widgets-overlay-view"))
    #expect(NotificationBannerEvidence.excludesWidget("widget-editor-button"))
    #expect(NotificationBannerEvidence.excludesWidget("widget-local:weather"))
    #expect(NotificationBannerEvidence.marker("AXNotificationCenterAlertStack") == .stack)
    #expect(NotificationBannerEvidence.marker("AXNotificationCenterBannerStack") == .stack)
    #expect(NotificationBannerEvidence.marker("AXBanner") == .secondary)
    #expect(NotificationBannerEvidence.marker("AXSystemDialog") == nil)
    #expect(NotificationBannerEvidence.permitsFullscreenHost(subrole: "AXSystemDialog", hasVerifiedStack: true))
    #expect(!NotificationBannerEvidence.permitsFullscreenHost(subrole: "AXSystemDialog", hasVerifiedStack: false))
    #expect(!NotificationBannerEvidence.permitsFullscreenHost(subrole: "AXDialog", hasVerifiedStack: true))
}

@Test func incompleteOrUnverifiedMarkerIsNotConfirmedAbsent() {
    #expect(NotificationBannerEvidence.unmatched(complete: false, sawMarker: false) == .unknown)
    #expect(NotificationBannerEvidence.unmatched(complete: true, sawMarker: true) == .unknown)
    #expect(NotificationBannerEvidence.unmatched(complete: true, sawMarker: false) == .other)
}

@Test func busyScanKeepsOnlyLatestPendingRequest() {
    var scheduler = NotificationScanScheduler<Int>()
    #expect(scheduler.submit(1) { _, latest in latest } == 1)
    #expect(scheduler.submit(2) { _, latest in latest } == nil)
    #expect(scheduler.submit(3) { _, latest in latest } == nil)
    #expect(scheduler.finish() == 3)
    #expect(scheduler.active)
    #expect(scheduler.finish() == nil)
    #expect(!scheduler.active)
}

@Test func scanCancellationDropsObsoletePendingRequestAndKeepsNewRevision() {
    var scheduler = NotificationScanScheduler<Int>()
    let original = scheduler.revision
    #expect(scheduler.submit(1) { _, latest in latest } == 1)
    #expect(scheduler.submit(2) { _, latest in latest } == nil)
    scheduler.cancel()
    #expect(scheduler.revision != original)
    #expect(scheduler.active)
    #expect(scheduler.submit(3) { _, latest in latest } == nil)
    #expect(scheduler.finish() == 3)
    #expect(scheduler.finish() == nil)
}

@Test func displacedVerifiedStackUsesItsCanonicalDisplay() {
    let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let marker = CGRect(x: 1560, y: 46, width: 344, height: 90)
    let shift = CGPoint(x: 5000, y: 398)
    let shifted = marker.offsetBy(dx: shift.x, dy: shift.y)
    #expect(NotificationBannerEvidence.displayForMarker(frame: shifted, stack: true, displays: [display]) == nil)
    #expect(NotificationBannerEvidence.displayForMarker(frame: shifted, stack: true, displays: [display],
                                                         verifiedDisplacement: shift, expectedDisplay: display) == display)
    #expect(NotificationBannerEvidence.displayForMarker(frame: marker, stack: true, displays: [display],
                                                         verifiedDisplacement: shift, expectedDisplay: display) == display)
}

@Test func displacedDirectSecondaryRequiresSameAuthenticatedMarkerAndAppliedOffset() {
    let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let canonical = CGPoint(x: 1560, y: 46)
    let offset = CGPoint(x: 5000, y: 398)
    let shifted = CGRect(x: canonical.x + offset.x, y: canonical.y + offset.y, width: 344, height: 90)
    #expect(NotificationBannerEvidence.permitsDisplacedDirectSecondary(
        subrole: "AXBanner", previousSubrole: "AXBanner", frame: shifted,
        canonicalOrigin: canonical, appliedOffset: offset, displays: [display]))
    #expect(!NotificationBannerEvidence.permitsDisplacedDirectSecondary(
        subrole: "AXAlert", previousSubrole: "AXBanner", frame: shifted,
        canonicalOrigin: canonical, appliedOffset: offset, displays: [display]))
    #expect(!NotificationBannerEvidence.permitsDisplacedDirectSecondary(
        subrole: "AXBanner", previousSubrole: nil, frame: shifted,
        canonicalOrigin: canonical, appliedOffset: offset, displays: [display]))
    #expect(!NotificationBannerEvidence.permitsDisplacedDirectSecondary(
        subrole: "AXBanner", previousSubrole: "AXBanner", frame: shifted,
        canonicalOrigin: canonical, appliedOffset: .zero, displays: [display]))
}
