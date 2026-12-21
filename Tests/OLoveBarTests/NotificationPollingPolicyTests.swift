import Testing
@testable import OLoveBar

@Test func notificationPollingResumesForProvidersWithoutObserver() {
    var policy = NotificationPollingPolicy()
    for _ in 0..<14 {
        #expect(policy.record(bannerCount: 0) == .unchanged)
    }
    #expect(policy.record(bannerCount: 0) == .fallback)
    #expect(policy.record(bannerCount: 0) == .fallback)
    #expect(policy.record(bannerCount: 1) == .fast)
    #expect(policy.record(bannerCount: 0) == .unchanged)
}

@Test func notificationPollingReturnsToSafetyScanAfterIdle() {
    var policy = NotificationPollingPolicy()
    for _ in 0..<15 { _ = policy.record(bannerCount: 0) }
    #expect(policy.record(bannerCount: 0) == .fallback)
    policy.reset()
    #expect(policy.record(bannerCount: 0) == .unchanged)
    #expect(policy.record(bannerCount: 1) == .fast)
}
