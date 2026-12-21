import Foundation
import ObjectiveC
import Darwin

/// A nearby Continuity device eligible for the system's remote hotspot session.
struct RemoteHotspot: Equatable, Identifiable, Sendable {
    let id: String
    let name: String
}

/// Ephemeral credentials returned by the system for an explicitly selected hotspot.
struct RemoteHotspotCredentials: Equatable, Sendable {
    let ssid: String
    let password: String?

    static func parse(ssid: String?, password: String?) -> Self? {
        guard let ssid, !ssid.isEmpty, ssid.utf8.count <= 32 else { return nil }
        return Self(ssid: ssid, password: password.flatMap { $0.isEmpty ? nil : $0 })
    }
}

// The daemon's remote device objects are immutable handles for the lifetime of a browse result.
private struct RemoteHotspotHandle: @unchecked Sendable {
    let device: RemoteHotspot
    let object: NSObject
}

// Retain the callback's originating session until it reaches the main actor.
private struct RemoteHotspotCallbackSession: @unchecked Sendable {
    let object: AnyObject
}

/// Optional runtime-gated bridge to the system Continuity hotspot session.
@MainActor
final class RemoteHotspotBrowser: NSObject {
    private static let framework = dlopen("/System/Library/PrivateFrameworks/Sharing.framework/Versions/A/Sharing", RTLD_LAZY | RTLD_LOCAL)
    private typealias ActivationCallback = @convention(block) (AnyObject?, AnyObject?) -> Void
    private var session: NSObject?
    private var isBrowsing = false
    private var handles: [String: RemoteHotspotHandle] = [:]
    private var completion: ((RemoteHotspotCredentials?) -> Void)?
    private var activationID: UUID?
    private var activationTimer: Timer?
    var onDevicesChanged: (([RemoteHotspot]) -> Void)?

    func start() {
        guard !isBrowsing, activationID == nil, Self.framework != nil,
              let type = NSClassFromString("SFRemoteHotspotSession") as? NSObject.Type else { return }
        let session = type.init()
        guard Self.method(session, "startBrowsing", "v16@0:8") != nil,
              Self.method(session, "stopBrowsing", "v16@0:8") != nil,
              Self.method(session, "enableHotspotForDevice:withCompletionHandler:", "v32@0:8@16@?24") != nil,
              Self.setDelegate(self, on: session) else { return }
        self.session = session
        isBrowsing = true
        Self.browse("startBrowsing", on: session)
    }

    func stop() {
        isBrowsing = false
        handles.removeAll()
        onDevicesChanged?([])
        // Stopping the daemon browse may cancel an activation sent through this session.
        // Defer the physical stop until its callback or timeout has settled.
        if activationID == nil { releaseSession() }
    }

    func enable(id: String, completion: @escaping (RemoteHotspotCredentials?) -> Void) -> Bool {
        guard isBrowsing, activationID == nil, let session, let handle = handles[id],
              let method = Self.method(session, "enableHotspotForDevice:withCompletionHandler:", "v32@0:8@16@?24") else { return false }
        let id = UUID()
        activationID = id
        self.completion = completion
        let timer = Timer(timeInterval: 20, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(id: id, credentials: nil) }
        }
        RunLoop.main.add(timer, forMode: .common)
        activationTimer = timer

        typealias Action = @convention(c) (AnyObject, Selector, AnyObject, ActivationCallback) -> Void
        let callback = Self.makeActivationCallback { [weak self] credentials in
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated { self?.finish(id: id, credentials: credentials) }
            }
        }
        let enable = unsafeBitCast(method_getImplementation(method), to: Action.self)
        enable(session, NSSelectorFromString("enableHotspotForDevice:withCompletionHandler:"), handle.object, callback)
        return true
    }

    private func finish(id: UUID, credentials: RemoteHotspotCredentials?) {
        guard activationID == id else { return }
        activationID = nil
        activationTimer?.invalidate()
        activationTimer = nil
        let callback = completion
        completion = nil
        if !isBrowsing { releaseSession() }
        callback?(credentials)
    }

    private func releaseSession() {
        guard let session else { return }
        self.session = nil
        Self.browse("stopBrowsing", on: session)
        _ = Self.setDelegate(nil, on: session)
    }

    @objc nonisolated func session(_ session: AnyObject, updatedFoundDevices devices: [AnyObject]) {
        let origin = RemoteHotspotCallbackSession(object: session)
        let handles = devices.compactMap(Self.parseDevice)
        RunLoop.main.perform(inModes: [.common]) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.isBrowsing, let session = self.session,
                      session === origin.object else { return }
                self.handles = Dictionary(grouping: handles, by: { $0.device.id }).compactMapValues {
                    $0.count == 1 ? $0.first : nil
                }
                self.onDevicesChanged?(self.handles.values.map(\.device).sorted { lhs, rhs in
                    lhs.name == rhs.name ? lhs.id < rhs.id : lhs.name < rhs.name
                })
            }
        }
    }

    private nonisolated static func parseDevice(_ object: AnyObject) -> RemoteHotspotHandle? {
        guard let object = object as? NSObject, let type = NSClassFromString("SFRemoteHotspotDevice"),
              object.isKind(of: type),
              let rawID = objectProperty("deviceIdentifier", of: object),
              let name = objectProperty("deviceName", of: object) as? String, !name.isEmpty else { return nil }
        let identifier = (rawID as? String) ?? (rawID as? UUID)?.uuidString
        guard let identifier, !identifier.isEmpty else { return nil }
        return RemoteHotspotHandle(device: RemoteHotspot(id: identifier, name: name), object: object)
    }

    private nonisolated static func makeActivationCallback(
        _ completion: @escaping @Sendable (RemoteHotspotCredentials?) -> Void
    ) -> ActivationCallback {
        { first, second in completion(credentials(first: first, second: second)) }
    }

    private nonisolated static func credentials(first: AnyObject?, second: AnyObject?) -> RemoteHotspotCredentials? {
        // Both object strings are observed in existing implementations despite the nominal info/error callback types.
        if let ssid = first as? String {
            guard second == nil || second is String else { return nil }
            return RemoteHotspotCredentials.parse(ssid: ssid, password: second as? String)
        }
        guard second == nil, let info = first as? NSObject,
              let type = NSClassFromString("SFRemoteHotspotInfo"), info.isKind(of: type) else { return nil }
        return RemoteHotspotCredentials.parse(ssid: objectProperty("name", of: info) as? String,
                                              password: objectProperty("password", of: info) as? String)
    }

    private nonisolated static func method(_ object: NSObject, _ name: String, _ encoding: String) -> Method? {
        let selector = NSSelectorFromString(name)
        guard object.responds(to: selector), let method = class_getInstanceMethod(type(of: object), selector),
              let rawEncoding = method_getTypeEncoding(method), String(cString: rawEncoding) == encoding else { return nil }
        return method
    }

    private nonisolated static func objectProperty(_ name: String, of object: NSObject) -> AnyObject? {
        guard let method = method(object, name, "@16@0:8") else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> Unmanaged<AnyObject>?
        let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        return getter(object, NSSelectorFromString(name))?.takeUnretainedValue()
    }

    private static func setDelegate(_ delegate: NSObject?, on object: NSObject) -> Bool {
        guard let method = method(object, "setDelegate:", "v24@0:8@16") else { return false }
        typealias Setter = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        unsafeBitCast(method_getImplementation(method), to: Setter.self)(object, NSSelectorFromString("setDelegate:"), delegate)
        return true
    }

    private static func browse(_ name: String, on object: NSObject) {
        guard let method = method(object, name, "v16@0:8") else { return }
        typealias Action = @convention(c) (AnyObject, Selector) -> Void
        unsafeBitCast(method_getImplementation(method), to: Action.self)(object, NSSelectorFromString(name))
    }
}
