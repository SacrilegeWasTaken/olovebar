import Foundation
import CoreGraphics

/// Geometry expressed entirely in global Quartz screen coordinates (positive y points down).
enum NotificationPlacementGeometry {
    static func display(containing frame: CGRect, displays: [CGRect]) -> CGRect? {
        guard isValid(frame) else { return nil }
        var best: CGRect?
        var bestArea: CGFloat = 0
        var ambiguous = false
        for display in displays where isValid(display) {
            let intersection = display.intersection(frame)
            guard isValid(intersection) else { continue }
            let area = intersection.width * intersection.height
            guard area.isFinite else { continue }
            if area > bestArea {
                best = display
                bestArea = area
                ambiguous = false
            } else if area == bestArea, best != display {
                ambiguous = true
            }
        }
        return ambiguous ? nil : best
    }

    static func isCompactTopRight(frame: CGRect, display: CGRect) -> Bool {
        guard isValid(frame), isValid(display), isValid(display.intersection(frame)) else { return false }
        return frame.width <= 520 && frame.height <= 260
            && frame.maxX >= display.maxX - display.width * 0.35
            && frame.midY <= display.midY + 10
    }

    /// Geometry check for a provider-authenticated stack after excluding expanded panels and widgets.
    static func isTransientStackTopRight(frame: CGRect, display: CGRect) -> Bool {
        guard isValid(frame), isValid(display), isValid(display.intersection(frame)) else { return false }
        return frame.width <= 520 && frame.height <= display.height * 0.75
            && frame.maxX >= display.maxX - display.width * 0.35
            && frame.minY <= display.minY + display.height * 0.25
    }

    /// The caller must independently verify a transient notification stack and its display.
    /// A matching host size and either native or previously shifted origin can establish a canonical baseline.
    static func canonicalHostOrigin(
        frame: CGRect, display: CGRect, verifiedStack: Bool, knownOffset: CGPoint, tolerance: CGFloat
    ) -> CGPoint? {
        guard verifiedStack, isValid(frame), isValid(display), tolerance.isFinite, tolerance >= 0,
              abs(frame.width - display.width) <= tolerance,
              abs(frame.height - display.height) <= tolerance else { return nil }
        let shifted = CGPoint(x: display.minX + knownOffset.x, y: display.minY + knownOffset.y)
        guard isValid(shifted),
              isNear(frame.origin, display.origin, tolerance: tolerance)
                || isNear(frame.origin, shifted, tolerance: tolerance) else { return nil }
        return display.origin
    }

    static func isValid(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite && isValid(rect.origin) && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.size.width > 0 && rect.size.height > 0
            && rect.maxX.isFinite && rect.maxY.isFinite
    }

    static func isValid(_ point: CGPoint) -> Bool {
        point.x.isFinite && point.y.isFinite
    }

    static func isNear(_ lhs: CGPoint, _ rhs: CGPoint, tolerance: CGFloat) -> Bool {
        abs(lhs.x - rhs.x) <= tolerance && abs(lhs.y - rhs.y) <= tolerance
    }
}

/// One state per authenticated live window identity, retained across temporary inventory errors.
/// The caller controls lifetime and writes. Observing an already displaced frame never rebases a committed origin.
struct NotificationPlacementState {
    struct Configuration {
        let stableSampleCount: Int
        let stableInterval: TimeInterval
        let positionTolerance: CGFloat
        let retryInterval: TimeInterval
        let maxWrites: Int
    }

    private let configuration: Configuration
    private(set) var baseline: CGPoint?
    private var sampleOrigin: CGPoint?
    private var sampleStart: TimeInterval?
    private var sampleCount = 0
    private var lastOffset: CGPoint?
    private var lastWrite: TimeInterval?
    private var writeCount = 0
    private var absenceSince: TimeInterval?
    private var confirmedAbsence = false

    var hasRemainingWrites: Bool { writeCount < configuration.maxWrites }

    init(configuration: Configuration) {
        precondition(configuration.stableSampleCount > 0 && configuration.maxWrites > 0)
        precondition(configuration.stableInterval.isFinite && configuration.stableInterval >= 0)
        precondition(configuration.positionTolerance.isFinite && configuration.positionTolerance >= 0)
        precondition(configuration.retryInterval.isFinite && configuration.retryInterval >= 0)
        self.configuration = configuration
    }

    /// Returns an eligible write target. A verified baseline is an explicit, independently authenticated native origin.
    /// Record the write immediately before issuing the system request; a rejected request still consumes an attempt.
    mutating func observe(
        frame: CGRect, verifiedBaseline: CGPoint? = nil, offset: CGPoint, now: TimeInterval
    ) -> CGPoint? {
        guard NotificationPlacementGeometry.isValid(frame), NotificationPlacementGeometry.isValid(offset),
              now.isFinite else { return nil }
        if let verifiedBaseline {
            guard NotificationPlacementGeometry.isValid(verifiedBaseline) else { return nil }
            if baseline != verifiedBaseline {
                baseline = verifiedBaseline
                resume()
            }
        }
        if baseline == nil {
            acquireStableBaseline(origin: frame.origin, now: now)
        }
        guard let baseline else { return nil }

        if lastOffset != offset {
            lastOffset = offset
            resetWriteBudget()
        }
        let target = CGPoint(x: baseline.x + offset.x, y: baseline.y + offset.y)
        guard NotificationPlacementGeometry.isValid(target),
              !NotificationPlacementGeometry.isNear(frame.origin, target, tolerance: configuration.positionTolerance),
              hasRemainingWrites else { return nil }
        if let lastWrite, now - lastWrite < configuration.retryInterval { return nil }
        return target
    }

    mutating func recordWrite(at now: TimeInterval) {
        guard now.isFinite, hasRemainingWrites else { return }
        lastWrite = now
        writeCount += 1
    }

    /// Returns true once two definitive non-banner observations establish an absent presentation.
    mutating func recordDefinitiveAbsence(at now: TimeInterval) -> Bool {
        guard now.isFinite, !confirmedAbsence else { return false }
        if let since = absenceSince, now >= since {
            guard now - since >= 0.1 else { return false }
            confirmedAbsence = true
            return true
        }
        absenceSince = now
        return false
    }

    /// An unavailable observation cannot establish an absent presentation.
    mutating func recordIndeterminateObservation() {
        if !confirmedAbsence { absenceSince = nil }
    }

    /// A compact presentation may reopen its bounded retry budget once after confirmed absence.
    /// A host with independently verified stack identity manages its own budget separately.
    mutating func recordAuthenticatedPresence(reopenBudget: Bool) -> Bool {
        let shouldResume = confirmedAbsence && reopenBudget
        confirmedAbsence = false
        absenceSince = nil
        if shouldResume { resume() }
        return shouldResume
    }

    /// Starts a new placement attempt budget, preserving an established baseline across disable/re-enable.
    mutating func resume() {
        sampleOrigin = nil
        sampleStart = nil
        sampleCount = 0
        resetWriteBudget()
    }

    private mutating func acquireStableBaseline(origin: CGPoint, now: TimeInterval) {
        if let sampleOrigin, let sampleStart, now >= sampleStart,
           NotificationPlacementGeometry.isNear(origin, sampleOrigin, tolerance: configuration.positionTolerance) {
            sampleCount += 1
        } else {
            sampleOrigin = origin
            sampleStart = now
            sampleCount = 1
        }
        guard sampleCount >= configuration.stableSampleCount,
              let sampleStart, now - sampleStart >= configuration.stableInterval else { return }
        baseline = origin
    }

    private mutating func resetWriteBudget() {
        lastWrite = nil
        writeCount = 0
    }
}
