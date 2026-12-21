import Foundation
import SwiftUI
import AppKit

struct WorkspaceInfo: Hashable, Identifiable {
    let id: String
    let apps: [AppInfo]
}

struct AppInfo: Hashable, Identifiable {
    let id: String
    let icon: NSImage?
}

private enum AerospaceAppIdentity: Hashable {
    case bundle(String)
    case process(pid_t)

    var id: String {
        switch self {
        case .bundle(let bundleID): "bundle:\(bundleID)"
        case .process(let pid): "pid:\(pid)"
        }
    }
}

private struct AerospaceWindowRow: Decodable {
    let workspace: String
    let bundleID: String
    let pid: pid_t?

    var app: AerospaceAppIdentity? {
        if !bundleID.isEmpty, bundleID != "NULL-APP-BUNDLE-ID" {
            return .bundle(bundleID)
        }
        return pid.map(AerospaceAppIdentity.process)
    }

    private enum CodingKeys: String, CodingKey {
        case workspace
        case bundleID = "app-bundle-id"
        case pid = "app-pid"
    }
}

private struct AerospaceWorkspaceRow: Decodable {
    let workspace: String
    let isFocused: Bool

    private enum CodingKeys: String, CodingKey {
        case workspace
        case isFocused = "workspace-is-focused"
    }
}

/// Resolves and caches app icons off the main thread, pre-scaled to display size
/// so SwiftUI does not resample full-resolution icons on every frame.
private actor AppIconCache {
    private var cache: [String: NSImage?] = [:]

    func icon(for app: AerospaceAppIdentity) -> NSImage? {
        switch app {
        case .bundle(let bundleId):
            return bundleIcon(for: bundleId)
        case .process(let pid):
            if let icon = NSRunningApplication(processIdentifier: pid)?.icon {
                return Self.downscale(icon, to: 32)
            }
            return NSImage(systemSymbolName: "app", accessibilityDescription: "Application")
        }
    }

    private func bundleIcon(for bundleId: String) -> NSImage? {
        if let cached = cache[bundleId] {
            return cached
        }

        var resolved: NSImage?
        if let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            resolved = Self.downscale(icon, to: 32)
        }
        if resolved == nil, let icon = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId).first?.icon {
            resolved = Self.downscale(icon, to: 32)
        }
        cache[bundleId] = resolved
        return resolved
    }

    private static func downscale(_ image: NSImage, to side: CGFloat) -> NSImage {
        var proposedRect = CGRect(origin: .zero, size: CGSize(width: side, height: side))
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            return image
        }

        let pixelSide = Int(side * 2)
        guard let context = CGContext(
            data: nil,
            width: pixelSide,
            height: pixelSide,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }

        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: pixelSide, height: pixelSide))
        guard let scaled = context.makeImage() else {
            return image
        }

        return NSImage(cgImage: scaled, size: NSSize(width: side, height: side))
    }
}

@MainActor
final class AerospaceModel: ObservableObject {
    @Published var workspaces: [WorkspaceInfo] = []
    @Published var focused: String?

    private let client = AerospaceClient.shared
    private let iconCache = AppIconCache()
    private var eventTask: Task<Void, Never>?
    private var reconciliationTask: Task<Void, Never>?
    private static let reconciliationInterval = Duration.seconds(10)
    private var lastRefreshRequest = ContinuousClock.now
    private var confirmedFocus: String?
    private var focusGeneration = 0
    private var updateTask: Task<Void, Never>?
    private var pendingUpdateRequested = false

    init() {
        eventTask = Task { [weak self, client] in
            let clock = ContinuousClock()
            var delay = 1
            while !Task.isCancelled {
                let started = clock.now
                do {
                    try await client.watchWorkspaces { [weak self] event in
                        await self?.handleWorkspaceEvent(event)
                    }
                } catch {
                    guard !Task.isCancelled else { return }
                }
                if clock.now - started >= .seconds(30) {
                    delay = 1
                }
                do {
                    try await Task.sleep(for: .seconds(delay))
                } catch {
                    return
                }
                delay = min(delay * 2, 30)
            }
        }
        setupWorkspaceNotifications()
        requestUpdate()
        startReconciliation()
    }

    deinit {
        eventTask?.cancel()
        reconciliationTask?.cancel()
    }

    private func handleWorkspaceEvent(_ event: AerospaceWorkspaceEvent) {
        switch event.kind {
        case "focused-workspace-changed", "focused-monitor-changed", "focus-changed":
            if let workspace = event.workspace {
                confirmWorkspaceFocus(workspace)
            }
        case "window-detected":
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled else { return }
                self?.requestUpdate()
            }
        default:
            return
        }
        requestUpdate()
        startReconciliation()
    }

    private func confirmWorkspaceFocus(_ workspace: String) {
        if confirmedFocus != workspace {
            confirmedFocus = workspace
            focusGeneration += 1
        }
        if focused != workspace {
            focused = workspace
        }
    }

    private var nextReconciliation: ContinuousClock.Instant {
        lastRefreshRequest + Self.reconciliationInterval
    }

    private func startReconciliation() {
        guard reconciliationTask == nil else { return }
        // AeroSpace has no subscription event for every close, move or config change.
        reconciliationTask = Task { [weak self] in
            let clock = ContinuousClock()
            while let deadline = self?.nextReconciliation {
                do {
                    try await clock.sleep(until: deadline)
                    try Task.checkCancellation()
                } catch {
                    return
                }
                guard let self else { return }
                if clock.now >= self.nextReconciliation {
                    self.requestUpdate()
                }
            }
        }
    }

    private func setupWorkspaceNotifications() {
        let notifications: [Notification.Name] = [
            NSWorkspace.didActivateApplicationNotification,
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didUnhideApplicationNotification,
            NSWorkspace.didHideApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.activeSpaceDidChangeNotification
        ]

        notifications.forEach { name in
            NSWorkspace.shared.notificationCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    self?.requestUpdate()
                }
            }
        }
    }

    /// Coalesces concurrent refresh requests: at most one update runs at a time,
    /// and at most one more is queued behind it.
    func requestUpdate() {
        lastRefreshRequest = .now
        if updateTask != nil {
            pendingUpdateRequested = true
            return
        }

        updateTask = Task { [weak self] in
            await self?.performUpdate()
            guard let self else { return }
            self.updateTask = nil
            if self.pendingUpdateRequested {
                self.pendingUpdateRequested = false
                self.requestUpdate()
            }
        }
    }

    private func performUpdate() async {
        let generation = focusGeneration
        do {
            let windowsAnswer = try await client.request(
                args: ["list-windows", "--all", "--format", "%{workspace}%{app-bundle-id}%{app-pid}", "--json"]
            )
            let workspacesAnswer = try await client.request(
                args: ["list-workspaces", "--all", "--format", "%{workspace}%{workspace-is-focused}", "--json"]
            )

            let decoder = JSONDecoder()
            let windows = try decoder.decode([AerospaceWindowRow].self, from: Data(windowsAnswer.stdout.utf8))
            let workspaces = try decoder.decode([AerospaceWorkspaceRow].self, from: Data(workspacesAnswer.stdout.utf8))
            var workspaceMap: [String: Set<AerospaceAppIdentity>] = [:]
            for window in windows {
                if let app = window.app {
                    workspaceMap[window.workspace, default: []].insert(app)
                }
            }

            let existingIcons = Dictionary(
                self.workspaces.flatMap(\.apps).compactMap { app in app.icon.map { (app.id, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
            let immediateWorkspaces = workspaces.map { row in
                WorkspaceInfo(id: row.workspace, apps: (workspaceMap[row.workspace] ?? [])
                    .sorted(by: { $0.id < $1.id })
                    .map { AppInfo(id: $0.id, icon: existingIcons[$0.id]) })
            }
            if self.workspaces != immediateWorkspaces {
                self.workspaces = immediateWorkspaces
            }
            if focusGeneration == generation {
                confirmedFocus = workspaces.first(where: \.isFocused)?.workspace
                focused = confirmedFocus
            }
            var workspaceInfos: [WorkspaceInfo] = []
            for row in workspaces {
                let identities = workspaceMap[row.workspace] ?? []
                var apps: [AppInfo] = []
                for identity in identities.sorted(by: { $0.id < $1.id }) {
                    let icon: NSImage?
                    if let existingIcon = existingIcons[identity.id] {
                        icon = existingIcon
                    } else {
                        icon = await iconCache.icon(for: identity)
                    }
                    apps.append(AppInfo(id: identity.id, icon: icon))
                }
                workspaceInfos.append(WorkspaceInfo(id: row.workspace, apps: apps))
            }

            if self.workspaces != workspaceInfos {
                self.workspaces = workspaceInfos
            }
            let focusedWorkspace = workspaces.first(where: \.isFocused)?.workspace
            if focusGeneration == generation {
                confirmedFocus = focusedWorkspace
                if focused != focusedWorkspace {
                    focused = focusedWorkspace
                }
            }
        } catch {
            fputs("[aerospace socket error] \(error)\n", stderr)
        }
    }

    func focus(_ id: String) {
        focusGeneration += 1
        let generation = focusGeneration
        focused = id
        Task { [weak self] in
            guard let self else { return }
            do {
                _ = try await self.client.request(args: ["workspace", id])
            } catch {
                if self.focusGeneration == generation {
                    self.focused = self.confirmedFocus
                }
            }
            self.requestUpdate()
        }
    }
}
