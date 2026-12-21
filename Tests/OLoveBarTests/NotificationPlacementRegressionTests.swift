import Foundation
import CoreGraphics
import Testing
@testable import OLoveBar

private func placementState() -> NotificationPlacementState {
    NotificationPlacementState(configuration: .init(
        stableSampleCount: 2, stableInterval: 0.1, positionTolerance: 1,
        retryInterval: 0.2, maxWrites: 3
    ))
}

private func bannerFrame(_ origin: CGPoint) -> CGRect {
    CGRect(origin: origin, size: CGSize(width: 344, height: 90))
}

@Test func notificationDisplayUsesQuartzCoordinatesOnStackedDisplays() {
    let primary = CGRect(x: 0, y: 0, width: 1920, height: 1080)
    let upper = CGRect(x: -200, y: -900, width: 1600, height: 900)
    let lower = CGRect(x: 400, y: 1080, width: 1600, height: 900)
    let displays = [primary, upper, lower]
    let primaryBanner = CGRect(x: 1560, y: 46, width: 344, height: 90)
    let upperBanner = CGRect(x: 1040, y: -854, width: 344, height: 90)
    let lowerBanner = CGRect(x: 1640, y: 1126, width: 344, height: 90)
    for (frame, display) in [(primaryBanner, primary), (upperBanner, upper), (lowerBanner, lower)] {
        #expect(NotificationPlacementGeometry.display(containing: frame, displays: displays) == display)
        #expect(NotificationPlacementGeometry.isCompactTopRight(frame: frame, display: display))
        #expect(!NotificationPlacementGeometry.isCompactTopRight(
            frame: frame.offsetBy(dx: 0, dy: display.height * 0.7), display: display
        ))
    }
}

@Test func notificationDisplayChoosesGreatestOverlapAndRejectsAmbiguousOrInvalidFrames() {
    let left = CGRect(x: -100, y: 0, width: 100, height: 100)
    let right = CGRect(x: 0, y: 0, width: 100, height: 100)
    let partial = CGRect(x: -10, y: 10, width: 40, height: 20)
    #expect(NotificationPlacementGeometry.display(containing: partial, displays: [left, right]) == right)
    #expect(NotificationPlacementGeometry.display(containing: partial, displays: [right, left]) == right)
    #expect(NotificationPlacementGeometry.display(containing: partial, displays: [right, right]) == right)
    let tie = CGRect(x: -20, y: 10, width: 40, height: 20)
    #expect(NotificationPlacementGeometry.display(containing: tie, displays: [left, right]) == nil)
    #expect(NotificationPlacementGeometry.display(containing: .null, displays: [left, right]) == nil)
    #expect(NotificationPlacementGeometry.display(containing: .zero, displays: [left, right]) == nil)
    #expect(NotificationPlacementGeometry.display(
        containing: CGRect(x: 300, y: 300, width: 10, height: 10), displays: [left, right]
    ) == nil)
    #expect(NotificationPlacementGeometry.display(containing: partial, displays: [.infinite, right]) == right)
}

@Test func notificationHostBaselineRequiresVerifiedStackAndMatchingDisplayGeometry() {
    let display = CGRect(x: -200, y: -900, width: 1600, height: 900)
    let offset = CGPoint(x: 2, y: 36)
    let moved = display.offsetBy(dx: offset.x, dy: offset.y)
    for frame in [display, moved] {
        #expect(NotificationPlacementGeometry.canonicalHostOrigin(
            frame: frame, display: display, verifiedStack: true, knownOffset: offset, tolerance: 1
        ) == display.origin)
        #expect(NotificationPlacementGeometry.canonicalHostOrigin(
            frame: frame, display: display, verifiedStack: false, knownOffset: offset, tolerance: 1
        ) == nil)
    }
    #expect(NotificationPlacementGeometry.canonicalHostOrigin(
        frame: display.insetBy(dx: 10, dy: 10), display: display,
        verifiedStack: true, knownOffset: offset, tolerance: 1
    ) == nil)
    #expect(NotificationPlacementGeometry.canonicalHostOrigin(
        frame: display.offsetBy(dx: 10, dy: 10), display: display,
        verifiedStack: true, knownOffset: offset, tolerance: 1
    ) == nil)
}

@Test func notificationCompactBaselineWaitsForStableNativeOrigin() {
    var state = placementState()
    let offset = CGPoint(x: 2, y: 36)
    let native = CGPoint(x: 1560, y: 46)
    #expect(state.observe(frame: bannerFrame(CGPoint(x: 1760, y: 46)), offset: offset, now: 0) == nil)
    #expect(state.observe(frame: bannerFrame(CGPoint(x: 1660, y: 46)), offset: offset, now: 0.15) == nil)
    #expect(state.observe(frame: bannerFrame(native), offset: offset, now: 0.3) == nil)
    #expect(state.observe(frame: bannerFrame(native), offset: offset, now: 0.35) == nil)
    #expect(state.baseline == nil)
    #expect(state.observe(frame: bannerFrame(native), offset: offset, now: 0.45) == CGPoint(x: 1562, y: 82))
    #expect(state.baseline == native)
}

@Test func notificationOwnDisplacementNeverBecomesNewBaselineAcrossResumeAndOffsetChanges() {
    var state = placementState()
    let native = CGPoint(x: 1560, y: 46)
    let offset = CGPoint(x: 2, y: 36)
    let target = CGPoint(x: 1562, y: 82)
    #expect(state.observe(frame: bannerFrame(native), verifiedBaseline: native, offset: offset, now: 0) == target)
    state.recordWrite(at: 0)
    for index in 1...150 {
        #expect(state.observe(frame: bannerFrame(target), offset: offset, now: Double(index)) == nil)
    }
    // Missing inventory supplies no sample. Resuming the same live identity must retain baseline.
    state.resume()
    #expect(state.observe(frame: bannerFrame(target), offset: offset, now: 300) == nil)
    let changed = CGPoint(x: 4, y: 12)
    let changedTarget = CGPoint(x: 1564, y: 58)
    #expect(state.observe(frame: bannerFrame(target), offset: changed, now: 301) == changedTarget)
    state.recordWrite(at: 301)
    #expect(state.observe(frame: bannerFrame(changedTarget), offset: changed, now: 302) == nil)
    #expect(state.observe(frame: bannerFrame(changedTarget), offset: .zero, now: 303) == native)
    #expect(state.baseline == native)
}

@Test func notificationWriteBudgetSurvivesRepeatedVerificationAndReopensForExplicitChange() {
    var state = placementState()
    let native = CGPoint(x: 1560, y: 46)
    let offset = CGPoint(x: 2, y: 36)
    let target = CGPoint(x: 1562, y: 82)
    for now in [0.0, 0.25, 0.5] {
        #expect(state.observe(frame: bannerFrame(native), verifiedBaseline: native, offset: offset, now: now) == target)
        state.recordWrite(at: now)
        #expect(state.observe(frame: bannerFrame(native), verifiedBaseline: native, offset: offset, now: now + 0.05) == nil)
    }
    #expect(state.observe(frame: bannerFrame(native), verifiedBaseline: native, offset: offset, now: 100) == nil)
    #expect(!state.hasRemainingWrites)
    state.resume()
    #expect(state.hasRemainingWrites)
    #expect(state.observe(frame: bannerFrame(native), offset: offset, now: 101) == target)
    state.recordWrite(at: 101)
    let reflow = CGPoint(x: 1560, y: 160)
    // Independent verified reflow may change the native origin and reopen the budget.
    #expect(state.observe(frame: bannerFrame(reflow), verifiedBaseline: reflow, offset: offset, now: 101.05)
        == CGPoint(x: 1562, y: 196))
    #expect(state.baseline == reflow)
}

@Test func notificationInvalidSamplesDoNotEstablishBaseline() {
    var state = placementState()
    let offset = CGPoint(x: 2, y: 36)
    let origin = CGPoint(x: 1560, y: 46)
    #expect(state.observe(frame: .zero, offset: offset, now: 0) == nil)
    #expect(state.observe(frame: .infinite, offset: offset, now: 1) == nil)
    #expect(state.observe(frame: bannerFrame(origin), verifiedBaseline: CGPoint(x: CGFloat.infinity, y: 0), offset: offset, now: 2) == nil)
    #expect(state.baseline == nil)
}

@Test func notificationPersistentHostCanPlaceMoreThanOneWriteBudgetOfNewPresentations() {
    var state = placementState()
    let display = CGRect(x: 400, y: 1080, width: 1600, height: 900)
    let offset = CGPoint(x: 2, y: 36)
    let shifted = display.offsetBy(dx: offset.x, dy: offset.y)
    for presentation in 0..<8 {
        let now = Double(presentation) * 10
        // The scanner independently verifies a new presentation on the same host identity.
        state.resume()
        #expect(state.observe(frame: display, verifiedBaseline: display.origin, offset: offset, now: now)
            == shifted.origin)
        state.recordWrite(at: now)
        for index in 1...4 {
            #expect(state.observe(frame: shifted, verifiedBaseline: display.origin, offset: offset,
                                  now: now + Double(index)) == nil)
        }
        #expect(state.baseline == display.origin)
    }
}


@Test func notificationTransientStackAdmitsMultipleRowsButRejectsExpandedOrLowerPanels() {
    let display = CGRect(x: -200, y: -900, width: 1600, height: 900)
    let stack = CGRect(x: 1040, y: -854, width: 344, height: 480)
    #expect(!NotificationPlacementGeometry.isCompactTopRight(frame: stack, display: display))
    #expect(NotificationPlacementGeometry.isTransientStackTopRight(frame: stack, display: display))
    #expect(!NotificationPlacementGeometry.isTransientStackTopRight(
        frame: CGRect(x: 1040, y: -854, width: 344, height: 800), display: display
    ))
    #expect(!NotificationPlacementGeometry.isTransientStackTopRight(
        frame: CGRect(x: 1040, y: -500, width: 344, height: 300), display: display
    ))
    #expect(!NotificationPlacementGeometry.isTransientStackTopRight(frame: display, display: display))
}

@Test func notificationCompactReuseReopensBudgetOnlyAfterConfirmedAbsence() {
    var state = placementState()
    let native = CGPoint(x: 1560, y: 46)
    let offset = CGPoint(x: 2, y: 36)
    let target = CGPoint(x: 1562, y: 82)
    #expect(state.observe(frame: bannerFrame(native), offset: offset, now: 0) == nil)
    for now in [0.2, 0.45, 0.7] {
        #expect(state.observe(frame: bannerFrame(native), offset: offset, now: now) == target)
        state.recordWrite(at: now)
    }
    #expect(!state.hasRemainingWrites)

    #expect(state.recordDefinitiveAbsence(at: 1) == false)
    state.recordIndeterminateObservation()
    #expect(state.recordDefinitiveAbsence(at: 1.2) == false)
    #expect(state.recordAuthenticatedPresence(reopenBudget: true) == false)
    #expect(!state.hasRemainingWrites)

    #expect(state.recordDefinitiveAbsence(at: 2) == false)
    #expect(state.recordDefinitiveAbsence(at: 2.05) == false)
    #expect(state.recordDefinitiveAbsence(at: 2.11) == true)
    #expect(state.recordDefinitiveAbsence(at: 2.3) == false)
    // Unknown after confirmed absence cannot erase its evidence; it does not resume writes by itself.
    state.recordIndeterminateObservation()
    #expect(!state.hasRemainingWrites)
    #expect(state.recordAuthenticatedPresence(reopenBudget: true) == true)
    #expect(state.baseline == native)
    #expect(state.observe(frame: bannerFrame(native), offset: offset, now: 3) == target)
    state.recordWrite(at: 3)
    #expect(state.recordAuthenticatedPresence(reopenBudget: true) == false)
    #expect(state.observe(frame: bannerFrame(target), offset: offset, now: 3.3) == nil)
    #expect(state.baseline == native)
}
