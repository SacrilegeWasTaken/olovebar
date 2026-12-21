import AppKit
@preconcurrency import ApplicationServices
import Combine
import os
import Darwin

private let notificationCenterBundleID = "com.apple.notificationcenterui"

/// Opt-in, sanitized placement trace. File encoding/writes never run on the AX or main queue.
private final class NotificationPlacementTrace: @unchecked Sendable {
    private struct Entry: Encodable, Sendable {
        let timeNS: UInt64
        let event: String
        let fields: [String: String]
    }

    static let shared: NotificationPlacementTrace? = {
        guard let path = ProcessInfo.processInfo.environment["OLOVEBAR_NOTIFICATION_TRACE_PATH"],
              path.hasPrefix("/") else { return nil }
        return NotificationPlacementTrace(path: path)
    }()

    private let queue = DispatchQueue(label: "OLoveBar.NotificationTrace", qos: .utility)
    private var file: FileHandle?
    private let encoder = JSONEncoder()

    private init(path: String) {
        queue.async { [self] in
            let descriptor = open(path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, S_IRUSR | S_IWUSR)
            guard descriptor >= 0 else { return }
            file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        }
        record("run", ["schema": "1", "pid": String(getpid()),
                       "os": ProcessInfo.processInfo.operatingSystemVersionString])
    }

    func record(_ event: String, _ fields: [String: String] = [:]) {
        let entry = Entry(timeNS: clock_gettime_nsec_np(CLOCK_UPTIME_RAW), event: event, fields: fields)
        queue.async { [self] in
            guard let file, var data = try? encoder.encode(entry) else { return }
            data.append(10)
            do { try file.write(contentsOf: data) } catch { self.file = nil }
        }
    }

    func windowKey(_ window: AXUIElement) -> String {
        // Observe the existing scanner's CFHash key without exposing a raw object identity.
        var hasher = Hasher()
        hasher.combine(CFHash(window))
        return String(hasher.finalize())
    }
}

/// Serial scan admission. At most one active request and one latest pending request exist.
struct NotificationScanScheduler<Request: Sendable>: Sendable {
    private(set) var revision = 0
    private(set) var active = false
    private var pending: Request?

    mutating func submit(_ request: Request, merge: (Request, Request) -> Request) -> Request? {
        if active {
            pending = pending.map { merge($0, request) } ?? request
            return nil
        }
        active = true
        return request
    }

    mutating func finish() -> Request? {
        let next = pending
        pending = nil
        active = next != nil
        return next
    }

    mutating func cancel() {
        revision += 1
        pending = nil
    }
}

/// Static provider markers used for classification, independently of private titles or content.
enum NotificationBannerEvidence {
    enum Marker: Equatable { case primary, stack, secondary }
    enum Unmatched: Equatable { case other, unknown }

    static func marker(_ subrole: String?) -> Marker? {
        switch subrole {
        case "AXNotificationCenterBanner", "AXNotificationCenterAlert": .primary
        case "AXNotificationCenterBannerStack", "AXNotificationCenterAlertStack": .stack
        case "AXBanner", "AXAlert": .secondary
        default: nil
        }
    }

    static func excludesWidget(_ identifier: String?) -> Bool {
        guard let identifier else { return false }
        return identifier == "widget" || identifier == "widget-editor-button" || identifier.hasPrefix("widget-local:")
    }

    static func permitsFullscreenHost(subrole: String?, hasVerifiedStack: Bool) -> Bool {
        subrole == "AXSystemDialog" && hasVerifiedStack
    }

    static func unmatched(complete: Bool, sawMarker: Bool) -> Unmatched {
        complete && !sawMarker ? .other : .unknown
    }

    /// Only a previously authenticated direct secondary root may reuse its canonical geometry after our own displacement.
    static func permitsDisplacedDirectSecondary(subrole: String, previousSubrole: String?, frame: CGRect,
                                                canonicalOrigin: CGPoint?, appliedOffset: CGPoint?, displays: [CGRect]) -> Bool {
        guard marker(subrole) == .secondary, previousSubrole == subrole,
              let canonicalOrigin, let appliedOffset, NotificationPlacementGeometry.isValid(frame),
              NotificationPlacementGeometry.isNear(frame.origin,
                  CGPoint(x: canonicalOrigin.x + appliedOffset.x, y: canonicalOrigin.y + appliedOffset.y), tolerance: 2) else { return false }
        let canonical = CGRect(origin: canonicalOrigin, size: frame.size)
        guard let display = NotificationPlacementGeometry.display(containing: canonical, displays: displays) else { return false }
        return NotificationPlacementGeometry.isCompactTopRight(frame: canonical, display: display)
    }

    static func displayForMarker(frame: CGRect, stack: Bool, displays: [CGRect],
                                 verifiedDisplacement: CGPoint? = nil, expectedDisplay: CGRect? = nil) -> CGRect? {
        let isCandidate = stack ? NotificationPlacementGeometry.isTransientStackTopRight : NotificationPlacementGeometry.isCompactTopRight
        var candidates = [frame]
        if let displacement = verifiedDisplacement {
            candidates.insert(frame.offsetBy(dx: -displacement.x, dy: -displacement.y), at: 0)
        }
        for candidate in candidates {
            guard let display = NotificationPlacementGeometry.display(containing: candidate, displays: displays),
                  expectedDisplay == nil || display == expectedDisplay,
                  isCandidate(candidate, display) else { continue }
            return display
        }
        return nil
    }
}

/// Performs bounded AX reads and placement on a serial queue.
private final class NotificationScanner: @unchecked Sendable {
    private struct WindowKey: Hashable, @unchecked Sendable {
        let element: AXUIElement

        static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    struct Observation: Sendable {
        let bannerCount: Int
        let needsFastPolling: Bool
    }

    private struct ScanRequest: @unchecked Sendable {
        let offset: CGPoint
        var hint: AXUIElement?
        var refreshClassification: Bool
        let revision: Int
        let scanID: String
        let completion: (@Sendable (Observation?) -> Void)?
    }

    private struct ReadBudget {
        let deadline = ProcessInfo.processInfo.systemUptime + 0.16
        var remainingNodes = 72

        mutating func takeNode() -> Bool {
            guard remainingNodes > 0, remainingTime > 0 else { return false }
            remainingNodes -= 1
            return true
        }

        var remainingTime: TimeInterval { deadline - ProcessInfo.processInfo.systemUptime }
    }

    private struct Presentation: Equatable {
        let stacks: Set<WindowKey>
        let children: Set<WindowKey>?
    }

    private struct WindowRecord {
        var placement = NotificationPlacementState(configuration: .init(
            stableSampleCount: 2, stableInterval: 0.05, positionTolerance: 1,
            retryInterval: 0.18, maxWrites: 4
        ))
        var lastAppliedOffset: CGPoint?
        var isHost = false
        var directMarker: String?
        var presentation: Presentation?
        var pendingPresentation: Presentation?
        var pendingPresentationSince: TimeInterval?
    }

    private enum Classification {
        case banner(frame: CGRect, verifiedBaseline: CGPoint?, presentation: Presentation?, directMarker: String?)
        case other
        case unknown
    }

    private struct Node {
        let attributes: [String: Any]

        var role: String? { attributes["AXRole"] as? String }
        var subrole: String? { attributes["AXSubrole"] as? String }
        var identifier: String? { attributes["AXIdentifier"] as? String }

        var children: [AXUIElement]? {
            if let children = attributes["AXChildren"] as? [AXUIElement] { return children }
            return isAbsent("AXChildren") ? [] : nil
        }

        func isAbsent(_ name: String) -> Bool {
            guard let raw = attributes[name] else { return false }
            if raw is NSNull { return true }
            let object = raw as AnyObject
            guard CFGetTypeID(object) == AXValueGetTypeID() else { return false }
            let value = object as! AXValue
            guard AXValueGetType(value) == .axError else { return false }
            var error = AXError.success
            guard AXValueGetValue(value, .axError, &error) else { return false }
            return error == .noValue || error == .attributeUnsupported
        }

        var frame: CGRect? {
            // AXPosition is the actual attribute we write; prefer its readback geometry.
            if let position = axValue("AXPosition", type: .cgPoint), let size = axValue("AXSize", type: .cgSize) {
                var origin = CGPoint.zero
                var extent = CGSize.zero
                if AXValueGetValue(position, .cgPoint, &origin), AXValueGetValue(size, .cgSize, &extent) {
                    let frame = CGRect(origin: origin, size: extent)
                    if NotificationPlacementGeometry.isValid(frame) { return frame }
                }
            }
            if let value = axValue("AXFrame", type: .cgRect) {
                var frame = CGRect.zero
                if AXValueGetValue(value, .cgRect, &frame), NotificationPlacementGeometry.isValid(frame) { return frame }
            }
            return nil
        }

        private func axValue(_ name: String, type: AXValueType) -> AXValue? {
            guard let raw = attributes[name] else { return nil }
            let object = raw as AnyObject
            guard CFGetTypeID(object) == AXValueGetTypeID() else { return nil }
            let value = object as! AXValue
            return AXValueGetType(value) == type ? value : nil
        }
    }

    private static let nodeAttributes = ["AXRole", "AXSubrole", "AXIdentifier", "AXChildren"]
    private static let geometryAttributes = ["AXFrame", "AXPosition", "AXSize"]

    private let queue = DispatchQueue(label: "NotificationScanner.ax", qos: .userInitiated)
    private let scheduler = OSAllocatedUnfairLock(initialState: NotificationScanScheduler<ScanRequest>())
    private let trace = NotificationPlacementTrace.shared
    private var providerPID: pid_t?
    private var inventoryCursor = 0
    private var records: [WindowKey: WindowRecord] = [:]
    private struct ProbeDelay {
        let deadline: TimeInterval
        let incomplete: Bool
    }

    private var nextUnknownProbe: [WindowKey: ProbeDelay] = [:]

    private let logger = Logger(subsystem: "OLoveBar", category: "NotificationPlacement")
    private let diagnosticsEnabled = ProcessInfo.processInfo.environment["OLOVEBAR_AX_DEBUG"] == "1"
    private let diagnosticsLogURL: URL = {
        let logsDir = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/OLoveBar", isDirectory: true)
        return logsDir.appendingPathComponent("notification-ax.log", isDirectory: false)
    }()
    private let diagnosticsMaxFileSizeBytes: UInt64 = 2 * 1024 * 1024
    private let diagnosticsDateFormatter = ISO8601DateFormatter()
    private var loggedWindowSignatures = Set<String>()

    /// Coalesces concurrent requests into one latest pending scan, retaining a relevant window event hint.
    func scheduleScan(offsetX: CGFloat, offsetY: CGFloat, hint: AXUIElement? = nil,
                      refreshClassification: Bool = false, completion: (@Sendable (Observation?) -> Void)? = nil) {
        let scanID = trace == nil ? "" : String(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
        trace?.record("request", ["scan": scanID, "offsetX": String(Double(offsetX)), "offsetY": String(Double(offsetY))])
        let request = scheduler.withLock { state -> ScanRequest? in
            let request = ScanRequest(offset: CGPoint(x: offsetX, y: offsetY), hint: hint,
                                      refreshClassification: refreshClassification, revision: state.revision,
                                      scanID: scanID, completion: completion)
            return state.submit(request) { older, latest in
                var merged = latest
                if merged.hint == nil { merged.hint = older.hint }
                merged.refreshClassification = merged.refreshClassification || older.refreshClassification
                return merged
            }
        }
        guard let request else {
            trace?.record("coalesce", ["scan": scanID, "reason": "busy"])
            return
        }
        queue.async { [weak self] in self?.run(request) }
    }

    private func run(_ request: ScanRequest) {
        trace?.record("scan_start", ["scan": request.scanID, "revision": String(request.revision)])
        let observation = isCurrent(request.revision) ? moveAllNotifications(request) : nil
        let current = isCurrent(request.revision)
        trace?.record("scan_end", ["scan": request.scanID, "banners": observation.map { String($0.bannerCount) } ?? "unknown",
                                   "canceled": String(!current), "needsFast": observation.map { String($0.needsFastPolling) } ?? "unknown"])
        if current { request.completion?(observation) }
        let next = scheduler.withLock { $0.finish() }
        if let next { queue.async { [weak self] in self?.run(next) } }
    }

    /// Cancels pending writes while retaining canonical positions for still-live identities.
    func reset(clearState: Bool = false) {
        scheduler.withLock { $0.cancel() }
        trace?.record("reset", ["clearState": String(clearState)])
        queue.async { [weak self] in
            guard let self else { return }
            if clearState {
                self.providerPID = nil
                self.inventoryCursor = 0
                self.records.removeAll()
            } else {
                for key in self.records.keys {
                    self.records[key]?.placement.recordIndeterminateObservation()
                    self.records[key]?.placement.resume()
                }
            }
            self.nextUnknownProbe.removeAll()
        }
    }

    private func isCurrent(_ revision: Int) -> Bool {
        scheduler.withLock { $0.revision == revision }
    }

    private func configureTimeout(_ element: AXUIElement, budget: ReadBudget, revision: Int) -> Bool {
        let remaining = budget.remainingTime
        guard isCurrent(revision), remaining > 0.005 else { return false }
        return AXUIElementSetMessagingTimeout(element, Float(min(0.06, remaining))) == .success
    }

    private func readNode(_ element: AXUIElement, names: [String], budget: inout ReadBudget, revision: Int) -> Node? {
        guard budget.takeNode(), configureTimeout(element, budget: budget, revision: revision) else { return nil }
        var result: CFArray?
        let status = AXUIElementCopyMultipleAttributeValues(element, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &result)
        if status == .success, let values = result as? [Any], values.count == names.count {
            return Node(attributes: Dictionary(uniqueKeysWithValues: zip(names, values)))
        }
        guard status != .cannotComplete, status != .invalidUIElement, status != .apiDisabled else { return nil }
        var values: [String: Any] = [:]
        for name in names {
            guard configureTimeout(element, budget: budget, revision: revision) else { return nil }
            var value: AnyObject?
            let status = AXUIElementCopyAttributeValue(element, name as CFString, &value)
            if status == .success, let value { values[name] = value }
            else if status == .noValue || status == .attributeUnsupported { values[name] = NSNull() }
            else { return nil }
        }
        return Node(attributes: values)
    }

    private func displayBounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }

    private func moveAllNotifications(_ request: ScanRequest) -> Observation? {
        guard MenuAccessPermission.isTrusted(targetBundleID: notificationCenterBundleID),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: notificationCenterBundleID).first else {
            for key in records.keys { records[key]?.placement.recordIndeterminateObservation() }
            trace?.record("inventory", ["scan": request.scanID, "status": "app_unavailable", "count": "unavailable"])
            return nil
        }
        let pid = app.processIdentifier
        if request.refreshClassification { nextUnknownProbe.removeAll() }
        if providerPID != pid {
            records.removeAll()
            nextUnknownProbe.removeAll()
            inventoryCursor = 0
            providerPID = pid
        }
        var budget = ReadBudget()
        let appElement = AXUIElementCreateApplication(pid)
        guard configureTimeout(appElement, budget: budget, revision: request.revision) else { return nil }
        var raw: AnyObject?
        let status = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &raw)
        let inventory = status == .success ? raw as? [AXUIElement] : nil
        if inventory == nil {
            for key in records.keys { records[key]?.placement.recordIndeterminateObservation() }
        }
        trace?.record("inventory", ["scan": request.scanID, "status": String(status.rawValue),
                                    "count": inventory.map { String($0.count) } ?? "unavailable"])
        var windows = inventory ?? []
        var eventWindow: AXUIElement?
        if let hint = request.hint {
            var hintPID: pid_t = 0
            if AXUIElementGetPid(hint, &hintPID) == .success, hintPID == pid {
                windows.removeAll { CFEqual($0, hint) }
                eventWindow = hint
                nextUnknownProbe.removeValue(forKey: WindowKey(element: hint))
            }
        }
        // Rotate the ordinary inventory so a large earlier tree cannot starve every later window.
        if !windows.isEmpty {
            let known = windows.filter { records[WindowKey(element: $0)] != nil }
            let unknown = windows.filter { records[WindowKey(element: $0)] == nil }
            let ordered = known + unknown
            let start = inventoryCursor % ordered.count
            windows = Array(ordered[start...]) + Array(ordered[..<start])
            inventoryCursor = (start + 1) % ordered.count
        }
        if let eventWindow { windows.insert(eventWindow, at: 0) }
        if inventory != nil {
            let live = Set(windows.map(WindowKey.init(element:)))
            records = records.filter { live.contains($0.key) }
            nextUnknownProbe = nextUnknownProbe.filter { live.contains($0.key) }
        }
        let displays = displayBounds()
        guard !displays.isEmpty else { return nil }
        var bannerCount = 0
        var needsFastPolling = false
        var complete = inventory != nil
        var visited = Set<WindowKey>()
        for window in windows {
            let key = WindowKey(element: window)
            guard visited.insert(key).inserted else { continue }
            guard isCurrent(request.revision), budget.remainingTime > 0, budget.remainingNodes > 0 else {
                complete = false
                break
            }
            if let next = nextUnknownProbe[key], ProcessInfo.processInfo.systemUptime < next.deadline {
                if next.incomplete { complete = false }
                continue
            }
            switch classify(window, key: key, displays: displays, request: request, budget: &budget) {
            case let .banner(frame, verifiedBaseline, presentation, directMarker):
                bannerCount += 1
                nextUnknownProbe.removeValue(forKey: key)
                let pending = reposition(window: window, key: key, frame: frame, verifiedBaseline: verifiedBaseline,
                                         presentation: presentation, directMarker: directMarker, request: request, budget: budget)
                needsFastPolling = needsFastPolling || pending
            case .other:
                if var record = records[key] {
                    let now = ProcessInfo.processInfo.systemUptime
                    if record.placement.recordDefinitiveAbsence(at: now) {
                        record.presentation = nil
                        record.directMarker = nil
                        record.pendingPresentation = nil
                        record.pendingPresentationSince = nil
                    }
                    records[key] = record
                }
                nextUnknownProbe[key] = ProbeDelay(deadline: ProcessInfo.processInfo.systemUptime + 0.5, incomplete: false)
            case .unknown:
                records[key]?.placement.recordIndeterminateObservation()
                complete = false
                nextUnknownProbe[key] = ProbeDelay(deadline: ProcessInfo.processInfo.systemUptime + 0.15, incomplete: true)
            }
        }
        guard bannerCount > 0 || complete else { return nil }
        return Observation(bannerCount: bannerCount, needsFastPolling: needsFastPolling)
    }

    private func isWidget(_ node: Node) -> Bool {
        NotificationBannerEvidence.excludesWidget(node.identifier)
    }

    private func traceClassification(window: AXUIElement, scanID: String, outcome: String, path: String, marker: String = "") {
        trace?.record("classification", ["scan": scanID, "window": trace?.windowKey(window) ?? "",
                                         "outcome": outcome, "path": path, "marker": marker])
        if diagnosticsEnabled {
            let signature = "\(outcome)|\(path)|\(marker)"
            if loggedWindowSignatures.insert(signature).inserted {
                emitDiagnosticsLine("AX classification outcome=\(outcome) path=\(path) marker=\(marker)")
            }
        }
    }

    private func traceFrame(_ frame: CGRect?, window: AXUIElement, scanID: String, path: String) {
        if let frame {
            trace?.record("frame", ["scan": scanID, "window": trace?.windowKey(window) ?? "", "path": path, "status": "0",
                                    "x": String(Double(frame.minX)), "y": String(Double(frame.minY)),
                                    "w": String(Double(frame.width)), "h": String(Double(frame.height))])
        } else {
            trace?.record("frame", ["scan": scanID, "window": trace?.windowKey(window) ?? "", "path": path,
                                    "status": "unavailable", "geometry": "unavailable"])
        }
    }

    private func markerDisplay(_ geometry: CGRect, stack: Bool, element: AXUIElement,
                               rootFrame: CGRect, record: WindowRecord?, displays: [CGRect]) -> CGRect? {
        if let record, let baseline = record.placement.baseline, let offset = record.lastAppliedOffset,
           NotificationPlacementGeometry.isNear(rootFrame.origin, CGPoint(x: baseline.x + offset.x, y: baseline.y + offset.y), tolerance: 2),
           (!stack || record.presentation?.stacks.contains(WindowKey(element: element)) == true) {
            let canonicalFrame = CGRect(origin: baseline, size: rootFrame.size)
            if let expectedDisplay = NotificationPlacementGeometry.display(containing: canonicalFrame, displays: displays) {
                return NotificationBannerEvidence.displayForMarker(frame: geometry, stack: stack, displays: displays,
                                                                    verifiedDisplacement: offset, expectedDisplay: expectedDisplay)
            }
        }
        return NotificationBannerEvidence.displayForMarker(frame: geometry, stack: stack, displays: displays)
    }

    private func classify(_ window: AXUIElement, key: WindowKey, displays: [CGRect], request: ScanRequest,
                          budget: inout ReadBudget) -> Classification {
        let scanID = request.scanID
        guard let root = readNode(window, names: Self.nodeAttributes + Self.geometryAttributes,
                                  budget: &budget, revision: request.revision), let role = root.role else { return .unknown }
        guard root.identifier != nil || root.isAbsent("AXIdentifier"),
              root.subrole != nil || root.isAbsent("AXSubrole") else { return .unknown }
        guard !isWidget(root), role == "AXWindow" else {
            traceClassification(window: window, scanID: scanID, outcome: "false", path: "excluded_root")
            return .other
        }
        traceFrame(root.frame, window: window, scanID: scanID, path: "root")
        guard let frame = root.frame else { return .unknown }
        let compact = NotificationPlacementGeometry.display(containing: frame, displays: displays).map {
            NotificationPlacementGeometry.isCompactTopRight(frame: frame, display: $0)
        } == true
        let previousCompact = frame.width <= 520 && frame.height <= 260 &&
            records[key].map { !$0.isHost && $0.placement.baseline != nil } == true
        if let subrole = root.subrole, let marker = NotificationBannerEvidence.marker(subrole) {
            let prior = records[key]
            let displacedSecondary = prior?.isHost == false && NotificationBannerEvidence.permitsDisplacedDirectSecondary(
                subrole: subrole, previousSubrole: prior?.directMarker, frame: frame,
                canonicalOrigin: prior?.placement.baseline, appliedOffset: prior?.lastAppliedOffset, displays: displays
            )
            if (marker == .primary && (compact || previousCompact)) || (marker == .secondary && (compact || displacedSecondary)) {
                traceClassification(window: window, scanID: scanID, outcome: "true", path: "direct", marker: subrole)
                return .banner(frame: frame, verifiedBaseline: nil, presentation: nil, directMarker: subrole)
            }
        }

        guard let children = root.children, !root.isAbsent("AXChildren") else { return .unknown }
        var pending = children.map { ($0, 1) }
        var index = 0
        var visited: Set<WindowKey> = [key]
        var sawMarker = NotificationBannerEvidence.marker(root.subrole) != nil
        var hasCompactMarker = false
        var stackDisplays: [CGRect] = []
        var stackKeys = Set<WindowKey>()
        var stackChildren = Set<WindowKey>()
        var completeStackChildren = true
        var complete = true
        while index < pending.count {
            let (element, depth) = pending[index]
            index += 1
            guard visited.insert(WindowKey(element: element)).inserted else { continue }
            guard depth <= 8, budget.remainingTime > 0, budget.remainingNodes > 0 else { complete = false; break }
            guard let node = readNode(element, names: Self.nodeAttributes, budget: &budget, revision: request.revision) else {
                complete = false
                continue
            }
            guard node.role != nil || node.isAbsent("AXRole"),
                  node.identifier != nil || node.isAbsent("AXIdentifier"),
                  node.subrole != nil || node.isAbsent("AXSubrole") else {
                complete = false
                continue
            }
            if isWidget(node) {
                traceClassification(window: window, scanID: scanID, outcome: "false", path: "widget_excluded")
                return .other
            }
            if let marker = node.subrole, let kind = NotificationBannerEvidence.marker(marker) {
                sawMarker = true
                trace?.record("marker", ["scan": scanID, "window": trace?.windowKey(window) ?? "",
                                         "marker": marker, "depth": String(depth)])
                if let geometry = readNode(element, names: Self.geometryAttributes, budget: &budget, revision: request.revision)?.frame,
                   let display = markerDisplay(geometry, stack: kind == .stack, element: element,
                                               rootFrame: frame, record: records[key], displays: displays) {
                    traceFrame(geometry, window: window, scanID: scanID, path: "marker")
                    hasCompactMarker = true
                    if kind == .stack {
                        stackDisplays.append(display)
                        stackKeys.insert(WindowKey(element: element))
                        if let children = node.children { stackChildren.formUnion(children.map(WindowKey.init(element:))) }
                        else { completeStackChildren = false }
                    }
                    // A confirmed transient notification stack is the terminal matching subtree.
                    continue
                }
                complete = false
            }
            guard let descendants = node.children else { complete = false; continue }
            if pending.count + descendants.count > 144 { complete = false; break }
            pending.append(contentsOf: descendants.map { ($0, depth + 1) })
        }
        guard complete else {
            traceClassification(window: window, scanID: scanID, outcome: "unknown", path: "incomplete")
            return .unknown
        }
        if hasCompactMarker, compact || previousCompact {
            traceClassification(window: window, scanID: scanID, outcome: "true", path: "nested_compact")
            return .banner(frame: frame, verifiedBaseline: nil, presentation: nil, directMarker: nil)
        }
        if let display = stackDisplays.first, stackDisplays.allSatisfy({ $0 == display }),
           NotificationBannerEvidence.permitsFullscreenHost(subrole: root.subrole, hasVerifiedStack: !stackKeys.isEmpty),
           let canonical = NotificationPlacementGeometry.canonicalHostOrigin(
               frame: frame, display: display, verifiedStack: true,
               knownOffset: records[key]?.lastAppliedOffset ?? request.offset, tolerance: 2
           ) {
            traceClassification(window: window, scanID: scanID, outcome: "true", path: "verified_stack_host")
            return .banner(frame: frame, verifiedBaseline: canonical,
                           presentation: Presentation(stacks: stackKeys,
                                                      children: completeStackChildren ? stackChildren : nil), directMarker: nil)
        }
        switch NotificationBannerEvidence.unmatched(complete: complete, sawMarker: sawMarker) {
        case .unknown:
            traceClassification(window: window, scanID: scanID, outcome: "unknown", path: "unverified_geometry")
            return .unknown
        case .other:
            traceClassification(window: window, scanID: scanID, outcome: "false", path: "no_match")
            return .other
        }
    }

    private func reposition(window: AXUIElement, key: WindowKey, frame: CGRect, verifiedBaseline: CGPoint?,
                            presentation: Presentation?, directMarker: String?, request: ScanRequest, budget: ReadBudget) -> Bool {
        var record = records[key] ?? WindowRecord()
        let isHost = verifiedBaseline != nil
        if record.isHost != isHost, record.placement.baseline != nil {
            guard isHost || record.presentation == nil else {
                trace?.record("placement_skip", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "",
                                                  "reason": "ambiguous_geometry_kind_change"])
                return false
            }
            record = WindowRecord()
            trace?.record("placement_resume", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "",
                                               "reason": "verified_geometry_kind_change"])
        }
        let now = ProcessInfo.processInfo.systemUptime
        if record.placement.recordAuthenticatedPresence(reopenBudget: !isHost) {
            trace?.record("placement_resume", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "",
                                               "reason": "verified_compact_reappearance"])
        }
        if let presentation {
            let changed = record.presentation?.stacks != presentation.stacks ||
                (presentation.children?.isEmpty == false && record.presentation?.children != presentation.children)
            if record.presentation == nil {
                record.placement.resume()
                record.presentation = presentation
                record.pendingPresentation = nil
                record.pendingPresentationSince = nil
                trace?.record("placement_resume", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "",
                                                   "reason": "verified_new_stack"])
            } else if changed {
                if record.pendingPresentation != presentation {
                    record.pendingPresentation = presentation
                    record.pendingPresentationSince = now
                } else if let since = record.pendingPresentationSince, now - since >= 0.1 {
                    record.presentation = presentation
                    record.pendingPresentation = nil
                    record.pendingPresentationSince = nil
                    record.placement.resume()
                    trace?.record("placement_resume", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "",
                                                       "reason": "verified_stack_change"])
                }
            } else {
                record.pendingPresentation = nil
                record.pendingPresentationSince = nil
            }
        } else {
            record.presentation = nil
            record.pendingPresentation = nil
            record.pendingPresentationSince = nil
        }
        record.isHost = isHost
        record.directMarker = directMarker
        let previousBaseline = record.placement.baseline
        let candidate = record.placement.observe(frame: frame, verifiedBaseline: verifiedBaseline,
                                                 offset: request.offset, now: now)
        var inPlace = false
        if let baseline = record.placement.baseline {
            if baseline != previousBaseline {
                trace?.record("baseline_capture", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "",
                                                   "baseX": String(Double(baseline.x)), "baseY": String(Double(baseline.y))])
            }
            let target = CGPoint(x: baseline.x + request.offset.x, y: baseline.y + request.offset.y)
            inPlace = NotificationPlacementGeometry.isNear(frame.origin, target, tolerance: 1)
            trace?.record("target", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "",
                                     "baseX": String(Double(baseline.x)), "baseY": String(Double(baseline.y)),
                                     "targetX": String(Double(target.x)), "targetY": String(Double(target.y)),
                                     "currentX": String(Double(frame.origin.x)), "currentY": String(Double(frame.origin.y)),
                                     "inPlace": String(inPlace)])
            if inPlace { record.lastAppliedOffset = request.offset }
        }
        records[key] = record
        guard let candidate, configureTimeout(window, budget: budget, revision: request.revision) else {
            return record.pendingPresentation != nil || (!inPlace && record.placement.hasRemainingWrites)
        }
        var pid: pid_t = 0
        guard AXUIElementGetPid(window, &pid) == .success, pid == providerPID else { return false }
        var settable = DarwinBoolean(false)
        let capability = AXUIElementIsAttributeSettable(window, kAXPositionAttribute as CFString, &settable)
        guard capability == .success, settable.boolValue else {
            trace?.record("write_skip", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "",
                                         "status": String(capability.rawValue), "settable": String(settable.boolValue)])
            record.placement.recordWrite(at: now)
            records[key] = record
            return record.placement.hasRemainingWrites
        }
        guard configureTimeout(window, budget: budget, revision: request.revision) else { return true }
        var point = candidate
        guard let value = AXValueCreate(.cgPoint, &point) else { return false }
        record.placement.recordWrite(at: ProcessInfo.processInfo.systemUptime)
        trace?.record("write_request", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "",
                                        "targetX": String(Double(candidate.x)), "targetY": String(Double(candidate.y))])
        guard isCurrent(request.revision) else { return false }
        let status = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, value)
        trace?.record("write_result", ["scan": request.scanID, "window": trace?.windowKey(window) ?? "", "status": String(status.rawValue)])
        if status == .success { record.lastAppliedOffset = request.offset }
        else if diagnosticsEnabled { logger.debug("Unable to reposition notification banner") }
        records[key] = record
        // Read back the attempted position promptly once, even when the retry budget is exhausted.
        return true
    }

    private func emitDiagnosticsLine(_ line: String) {
        guard diagnosticsEnabled else { return }
        logger.notice("\(line, privacy: .public)")
        appendDiagnosticsToFile(line)
    }

    private func appendDiagnosticsToFile(_ line: String) {
        guard diagnosticsEnabled else { return }
        let timestamp = diagnosticsDateFormatter.string(from: Date())
        let payload = "[\(timestamp)] \(line)\n"
        guard let data = payload.data(using: .utf8) else { return }

        do {
            let logsDir = diagnosticsLogURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: diagnosticsLogURL.path) {
                FileManager.default.createFile(atPath: diagnosticsLogURL.path, contents: nil)
            }
            let attrs = try FileManager.default.attributesOfItem(atPath: diagnosticsLogURL.path)
            let currentFileSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
            if currentFileSize >= diagnosticsMaxFileSizeBytes {
                try Data().write(to: diagnosticsLogURL, options: .atomic)
            }

            let handle = try FileHandle(forWritingTo: diagnosticsLogURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } catch {
            logger.error("Failed to append AX diagnostics log file: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Determines when active scans can yield to low-frequency safety reconciliation.
struct NotificationPollingPolicy {
    enum Decision: Equatable {
        case unchanged, fast, fallback
    }

    private var idleTicks = 0
    private let maxIdleTicks = 15

    mutating func reset() { idleTicks = 0 }

    mutating func record(bannerCount: Int) -> Decision {
        if bannerCount > 0 {
            reset()
            return .fast
        }
        idleTicks = min(idleTicks + 1, maxIdleTicks)
        guard idleTicks >= maxIdleTicks else { return .unchanged }
        return .fallback
    }
}

/// Moves notification banners with an event-driven fast timer and a slower fallback
/// when the target's window-created observer is unavailable.
@MainActor
final class NotificationPlacementController {
    private let config: Config
    private let scanner = NotificationScanner()
    private let trace = NotificationPlacementTrace.shared

    /// Polling interval for keeping notification windows pinned in place.
    private let repositionPollingInterval: TimeInterval = 0.07
    private let fallbackPollingInterval: TimeInterval = 0.5
    private let observerRetryInterval: Duration = .seconds(10)

    private var cancellables = Set<AnyCancellable>()
    private var pollingPolicy = NotificationPollingPolicy()
    private var timerInterval: TimeInterval?
    private var lastObserverAttempt: ContinuousClock.Instant?
    private var scanGeneration = 0
    private var observerPID: pid_t?
    private var registeredNotifications: [String] = []
    private var settingsWasActive = false
    private var uncertainScans = 0

    private struct SendableTimer: @unchecked Sendable {
        let timer: Timer
    }

    private let _timer = OSAllocatedUnfairLock<SendableTimer?>(initialState: nil)
    private let _axObserver = OSAllocatedUnfairLock<AXObserver?>(initialState: nil)

    init(config: Config) {
        self.config = config
        trace?.record("config", ["enabled": String(config.notificationsEnabled),
                                 "offsetX": String(Double(config.notificationsOffsetX)), "offsetY": String(Double(config.notificationsOffsetY))])
        settingsWasActive = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.systempreferences"
        observeConfig()
        observeWorkspace()
        updateRunningState()
    }

    deinit {
        let obs = _axObserver.withLock { let o = $0; $0 = nil; return o }
        let boxedTimer = _timer.withLock { let t = $0; $0 = nil; return t }

        Task { @MainActor in
            boxedTimer?.timer.invalidate()
        }

        if let o = obs {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .commonModes)
        }
    }

    private func observeConfig() {
        config.$notificationsEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateRunningState()
            }
            .store(in: &cancellables)
        config.$notificationsOffsetX.combineLatest(config.$notificationsOffsetY)
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.canAccessNotifications else { return }
                self.scanGeneration += 1
                self.scanner.reset()
                self.pollingPolicy.reset()
                self.startTimerIfNeeded(interval: self.repositionPollingInterval)
                self.requestScan(refreshClassification: true)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self, self.canAccessNotifications else { return }
                self.scanGeneration += 1
                self.scanner.reset()
                self.pollingPolicy.reset()
                self.requestScan(refreshClassification: true)
            }
            .store(in: &cancellables)
    }

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter
        center.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                guard let self else { return }
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                let settingsActive = app?.bundleIdentifier == "com.apple.systempreferences"
                if self.settingsWasActive || settingsActive { self.updateRunningState() }
                self.settingsWasActive = settingsActive
            }
            .store(in: &cancellables)
        center.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .merge(with: center.publisher(for: NSWorkspace.didTerminateApplicationNotification))
            .receive(on: RunLoop.main)
            .sink { [weak self] notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == notificationCenterBundleID else { return }
                self?.stopRunning(clearState: true)
                self?.updateRunningState()
            }
            .store(in: &cancellables)
    }

    private var canAccessNotifications: Bool {
        config.notificationsEnabled && MenuAccessPermission.isTrusted(targetBundleID: notificationCenterBundleID)
    }

    private func stopRunning(clearState: Bool = false) {
        scanGeneration += 1
        pollingPolicy.reset()
        uncertainScans = 0
        lastObserverAttempt = nil
        stopTimer()
        tearDownObserver()
        scanner.reset(clearState: clearState)
    }

    private func updateRunningState() {
        let canAccess = canAccessNotifications
        trace?.record("state", ["enabled": String(config.notificationsEnabled), "allowed": String(canAccess)])
        guard canAccess else {
            stopRunning()
            return
        }
        setupObserverIfNeeded()
        pollingPolicy.reset()
        uncertainScans = 0
        startTimerIfNeeded(interval: repositionPollingInterval)
        requestScan(refreshClassification: true)
    }

    private func startTimerIfNeeded(interval: TimeInterval) {
        guard timerInterval != interval else { return }
        stopTimer()
        timerInterval = interval
        let newTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.tick()
            }
        }
        newTimer.tolerance = interval == fallbackPollingInterval ? 0.1 : 0.01
        RunLoop.main.add(newTimer, forMode: .common)

        let sendableT = SendableTimer(timer: newTimer)
        _timer.withLock { $0 = sendableT }
    }

    private func stopTimer() {
        timerInterval = nil
        let boxedTimer = _timer.withLock { let t = $0; $0 = nil; return t }
        boxedTimer?.timer.invalidate()
    }

    private func setupObserverIfNeeded() {
        guard _axObserver.withLock({ $0 }) == nil else { return }
        lastObserverAttempt = .now
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: notificationCenterBundleID)
        guard let app = apps.first else { return }

        var observer: AXObserver?
        let result = AXObserverCreate(app.processIdentifier, notificationObserverCallback, &observer)
        trace?.record("observer_create", ["status": String(result.rawValue), "targetPID": String(app.processIdentifier)])
        guard result == .success, let observer else { return }

        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, 0.06)
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var accepted: [String] = []
        for name in [kAXWindowCreatedNotification as String, kAXLayoutChangedNotification as String] {
            let registration = AXObserverAddNotification(observer, appElement, name as CFString, selfPtr)
            trace?.record("observer_add", ["status": String(registration.rawValue), "targetPID": String(app.processIdentifier), "notification": name])
            if registration == .success { accepted.append(name) }
        }
        guard !accepted.isEmpty else { return }
        registeredNotifications = accepted
        observerPID = app.processIdentifier
        _axObserver.withLock { $0 = observer }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
    }

    private func tearDownObserver() {
        let pid = observerPID
        let notifications = registeredNotifications
        registeredNotifications.removeAll()
        observerPID = nil
        let observer = _axObserver.withLock { value in
            let existing = value
            value = nil
            return existing
        }
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            if let pid {
                let appElement = AXUIElementCreateApplication(pid)
                AXUIElementSetMessagingTimeout(appElement, 0.06)
                for name in notifications { AXObserverRemoveNotification(observer, appElement, name as CFString) }
            }
        }
    }

    private func tick() {
        if observerPID == nil,
           lastObserverAttempt.map({ $0.duration(to: .now) >= observerRetryInterval }) != false {
            guard canAccessNotifications else { stopRunning(); return }
            setupObserverIfNeeded()
        }
        requestScan()
    }

    private func requestScan(hint: AXUIElement? = nil, refreshClassification: Bool = false) {
        let canAccess = canAccessNotifications
        trace?.record("access", ["enabled": String(config.notificationsEnabled), "allowed": String(canAccess)])
        guard canAccess else { stopRunning(); return }
        let generation = scanGeneration
        scanner.scheduleScan(
            offsetX: config.notificationsOffsetX,
            offsetY: config.notificationsOffsetY,
            hint: hint, refreshClassification: refreshClassification
        ) { [weak self] observation in
            Task { @MainActor [weak self] in
                guard let self, self.scanGeneration == generation else { return }
                self.handleScanResult(observation)
            }
        }
    }

    private func handleScanResult(_ observation: NotificationScanner.Observation?) {
        guard let observation else {
            uncertainScans += 1
            if uncertainScans >= 3 { startTimerIfNeeded(interval: fallbackPollingInterval) }
            return
        }
        uncertainScans = 0
        if observation.bannerCount > 0 {
            pollingPolicy.reset()
            startTimerIfNeeded(interval: observation.needsFastPolling ? repositionPollingInterval : fallbackPollingInterval)
            return
        }
        switch pollingPolicy.record(bannerCount: observation.bannerCount) {
        case .unchanged: break
        case .fast: startTimerIfNeeded(interval: repositionPollingInterval)
        case .fallback: startTimerIfNeeded(interval: fallbackPollingInterval)
        }
    }

    fileprivate func handleObserverEvent(observer: AXObserver, element: AXUIElement, notification: String) {
        guard let current = _axObserver.withLock({ $0 }), CFEqual(current, observer),
              registeredNotifications.contains(notification) else { return }
        trace?.record("observer_event", ["window": trace?.windowKey(element) ?? "", "notification": notification])
        guard canAccessNotifications else { stopRunning(); return }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == observerPID else { return }
        let created = notification == kAXWindowCreatedNotification as String
        // Layout notifications can result from our own write; let the active scan cadence handle them.
        if !created, timerInterval == repositionPollingInterval { return }
        pollingPolicy.reset()
        uncertainScans = 0
        startTimerIfNeeded(interval: repositionPollingInterval)
        requestScan(hint: created ? element : nil, refreshClassification: !created)
    }
}

private func notificationObserverCallback(observer: AXObserver, element: AXUIElement, notification: CFString, context: UnsafeMutableRawPointer?) {
    guard let context = context else { return }
    let controller = Unmanaged<NotificationPlacementController>.fromOpaque(context).takeUnretainedValue()

    let name = notification as String
    Task { @MainActor [weak controller] in
        controller?.handleObserverEvent(observer: observer, element: element, notification: name)
    }
}
