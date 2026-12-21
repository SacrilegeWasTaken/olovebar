import AppKit
import Testing
@testable import OLoveBar

@Test func overlappingSelectedRootCannotNominateAnotherMenu() {
    let regions = [
        ApplicationMenuRootRegion(id: "File", rect: CGRect(x: 0, y: 0, width: 50, height: 24), canOpen: true),
        ApplicationMenuRootRegion(id: "View", rect: CGRect(x: 0, y: 0, width: 50, height: 24), canOpen: true)
    ]
    let point = CGPoint(x: 10, y: 12)
    var state = ApplicationMenuRootSwitch()
    state.commit("File", at: CGPoint(x: 2, y: 12))
    let start = ContinuousClock.now
    #expect(ApplicationMenuRootSwitch.uniqueOpenRoot(at: point, regions: regions) == nil)
    #expect(state.consider(at: point, regions: regions, now: start) == nil)
    #expect(state.consider(at: point, regions: regions, now: start.advanced(by: .milliseconds(150))) == nil)
}

@Test func stationaryMouseNeverSwitchesEvenIfGeometryChanges() {
    var state = ApplicationMenuRootSwitch()
    let point = CGPoint(x: 10, y: 12)
    state.commit("File", at: point)
    let movedRegions = [ApplicationMenuRootRegion(id: "View", rect: CGRect(x: 0, y: 0, width: 50, height: 24), canOpen: true)]
    let start = ContinuousClock.now
    #expect(state.consider(at: point, regions: movedRegions, now: start) == nil)
    #expect(state.consider(at: point, regions: movedRegions, now: start.advanced(by: .seconds(1))) == nil)
}

@Test func rootSwitchRequiresDwellAndFreshHitAtNonzeroScreenOrigin() {
    let regions = [
        ApplicationMenuRootRegion(id: "File", rect: CGRect(x: -900, y: 310, width: 50, height: 24), canOpen: true),
        ApplicationMenuRootRegion(id: "View", rect: CGRect(x: -850, y: 310, width: 50, height: 24), canOpen: true),
        ApplicationMenuRootRegion(id: "Help", rect: CGRect(x: -800, y: 310, width: 50, height: 24), canOpen: true)
    ]
    let file = CGPoint(x: -880, y: 322)
    let view = CGPoint(x: -830, y: 322)
    let help = CGPoint(x: -780, y: 322)
    let start = ContinuousClock.now
    var state = ApplicationMenuRootSwitch()
    state.commit("File", at: file)
    #expect(state.consider(at: file, regions: regions, now: start) == nil)
    #expect(state.consider(at: view, regions: regions, now: start) == nil)
    #expect(state.consider(at: view, regions: regions, now: start.advanced(by: .milliseconds(50))) == nil)
    #expect(state.consider(at: view, regions: regions, now: start.advanced(by: .milliseconds(100))) == "View")
    #expect(state.confirms("View", at: view, regions: regions))
    #expect(!state.confirms("View", at: help, regions: regions))
    #expect(!state.confirms("View", at: file, regions: regions))
    state.commit("View", at: view)
    #expect(state.consider(at: view, regions: regions, now: start.advanced(by: .seconds(1))) == nil)
    #expect(state.committedID == "View")
}

@Test func disabledRootParticipatesInOverlapDetection() {
    let regions = [
        ApplicationMenuRootRegion(id: "File", rect: CGRect(x: 0, y: 0, width: 40, height: 24), canOpen: true),
        ApplicationMenuRootRegion(id: "Disabled", rect: CGRect(x: 30, y: 0, width: 40, height: 24), canOpen: false)
    ]
    #expect(ApplicationMenuRootSwitch.uniqueOpenRoot(at: CGPoint(x: 10, y: 12), regions: regions) == "File")
    #expect(ApplicationMenuRootSwitch.uniqueOpenRoot(at: CGPoint(x: 35, y: 12), regions: regions) == nil)
    #expect(ApplicationMenuRootSwitch.uniqueOpenRoot(at: CGPoint(x: 60, y: 12), regions: regions) == nil)
}

@Test func stationaryPointerAfterMovementInsideRootDoesNotSwitchOnLayoutChange() {
    var state = ApplicationMenuRootSwitch()
    let fileRect = [ApplicationMenuRootRegion(id: "File", rect: CGRect(x: 0, y: 0, width: 50, height: 24), canOpen: true)]
    let viewRect = [ApplicationMenuRootRegion(id: "View", rect: CGRect(x: 0, y: 0, width: 50, height: 24), canOpen: true)]
    let start = ContinuousClock.now
    let moved = CGPoint(x: 15, y: 12)
    state.commit("File", at: CGPoint(x: 5, y: 12))
    #expect(state.consider(at: moved, regions: fileRect, now: start) == nil)
    #expect(state.consider(at: moved, regions: viewRect, now: start.advanced(by: .milliseconds(100))) == nil)
    #expect(state.consider(at: moved, regions: viewRect, now: start.advanced(by: .milliseconds(250))) == nil)
}

@Test func trackingUsesOneActiveHighlightAndIgnoresStaleIdleHover() {
    #expect(ApplicationMenuRootSwitch.highlightedRoot(tracking: true, selected: "File", hovered: "View") == "File")
    #expect(ApplicationMenuRootSwitch.highlightedRoot(tracking: true, selected: "View", hovered: "File") == "View")
    #expect(ApplicationMenuRootSwitch.highlightedRoot(tracking: false, selected: "File", hovered: "View") == "View")
    #expect(ApplicationMenuRootSwitch.highlightedRoot(tracking: false, selected: "File", hovered: nil) == nil)
}
