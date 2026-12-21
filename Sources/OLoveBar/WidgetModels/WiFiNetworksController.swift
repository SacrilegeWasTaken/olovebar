import Foundation
import CoreWLAN
import CoreLocation
import Network
import SystemConfiguration
import SwiftUI
import ObjectiveC

struct ScannedNetwork: Identifiable, Equatable, Sendable {
    let ssid: String
    let rssi: Int?
    let isSecure: Bool
    /// Supported concrete security modes; nil for a manually entered hidden SSID.
    let securityModes: Set<Int>?
    let isHotspot: Bool
    let isKnown: Bool

    var id: String {
        "\(ssid.utf8.count):\(ssid):\(securityModes?.sorted().map(String.init).joined(separator: ",") ?? "")"
    }

    func matchesSecurity(_ modes: Set<Int>) -> Bool {
        if let securityModes { return securityModes == modes }
        return isSecure != modes.contains(0)
    }
    var signalFraction: Double? { rssi.map(Self.signalFraction) }

    static func signalFraction(_ rssi: Int) -> Double {
        min(1, max(0, (Double(rssi) + 90) / 40))
    }
}

struct WiFiConnection: Equatable, Sendable {
    var available = false
    var powered = false
    var associated = false
    var ssid: String?
    var securityMode: Int?
    var rssi: Int?
    var details: [String] = []

    func icon(hasRoute: Bool) -> String {
        if !powered { return "wifi.slash" }
        if associated && !hasRoute { return "wifi.exclamationmark" }
        return "wifi"
    }

    var label: String {
        if !available { return "Wi-Fi unavailable" }
        if !powered { return "Wi-Fi off" }
        if let ssid { return ssid }
        if associated { return "Connected" }
        return "Not connected"
    }
}

private struct WiFiScan: Sendable {
    var connection: WiFiConnection
    var networks: [ScannedNetwork]?
    var error: String?
}

/// Owns the Wi-Fi interface state and serializes blocking CoreWLAN operations.
@MainActor
final class WiFiNetworksController: NSObject, ObservableObject, CLLocationManagerDelegate {
    static var shared: WiFiNetworksController { GlobalModels.shared.wifiModel }

    @Published private(set) var connection = WiFiConnection()
    @Published private(set) var networks: [ScannedNetwork] = []
    @Published private(set) var remoteHotspots: [RemoteHotspot] = []
    @Published private(set) var isScanning = false
    @Published private(set) var isChanging = false
    @Published private(set) var connectingSSID: String?
    @Published private(set) var operationError: String?
    @Published private(set) var scanError: String?
    var lastError: String? { operationError ?? scanError }
    @Published private(set) var hasRoute = false
    @Published private(set) var locationAuthorization: CLAuthorizationStatus = .notDetermined
    var locationRestricted: Bool { locationAuthorization == .denied || locationAuthorization == .restricted }
    var locationPending: Bool { locationAuthorization == .notDetermined }
    private var canScan: Bool { locationAuthorization == .authorizedAlways }
    @Published private(set) var retryNetwork: ScannedNetwork?

    var isPowerOn: Bool { connection.powered }
    var currentSSID: String? { connection.ssid }
    var ssid: String? { connection.ssid }
    var currentNetwork: ScannedNetwork? {
        networks.first {
            $0.ssid == currentSSID && $0.securityModes?.contains(connection.securityMode ?? -1) == true
        }
    }
    var hotspots: [ScannedNetwork] { networks.filter { $0.isHotspot && $0.id != currentNetwork?.id } }
    var known: [ScannedNetwork] { networks.filter { !$0.isHotspot && $0.isKnown && $0.id != currentNetwork?.id } }
    var others: [ScannedNetwork] { networks.filter { !$0.isHotspot && !$0.isKnown && $0.id != currentNetwork?.id } }
    var signalFraction: Double? { connection.rssi.map(ScannedNetwork.signalFraction) }

    var stateIcon: String { connection.icon(hasRoute: hasRoute) }
    var statusText: String {
        if let connectingSSID { return "Joining \(connectingSSID)…" }
        return connection.label
    }

    private nonisolated static let worker = DispatchQueue(label: "OLoveBar.WiFi", qos: .utility)
    private let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
    private let locationManager = CLLocationManager()
    private let hotspotBrowser = RemoteHotspotBrowser()
    private var refreshTask: Task<Void, Never>?
    private var refreshTimer: Timer?
    private var generation = 0
    private var menuActive = false

    override init() {
        super.init()
        locationManager.delegate = self
        hotspotBrowser.onDevicesChanged = { [weak self] devices in
            guard let self, self.remoteHotspots != devices else { return }
            self.remoteHotspots = devices
        }
        locationAuthorization = locationManager.authorizationStatus
        monitor.pathUpdateHandler = { [weak self] path in
            let hasRoute = path.status == .satisfied
            Task { @MainActor in
                self?.hasRoute = hasRoute
                self?.update()
            }
        }
        monitor.start(queue: Self.worker)
        scheduleRefresh(interval: 15)
        update()
    }

    deinit { monitor.cancel() }

    private func scheduleRefresh(interval: TimeInterval) {
        refreshTimer?.invalidate()
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated {
                self.refresh(scan: self.menuActive)
            }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.locationAuthorization = self.locationManager.authorizationStatus
            self.updateHotspotBrowsing()
            self.refresh(scan: self.menuActive)
        }
    }

    func menuOpened() {
        menuActive = true
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
        scheduleRefresh(interval: 6)
        updateHotspotBrowsing()
        refresh(scan: true)
    }

    func menuClosed() {
        menuActive = false
        hotspotBrowser.stop()
        scheduleRefresh(interval: 15)
    }

    private func updateHotspotBrowsing() {
        if menuActive && connection.powered && canScan && !isChanging {
            hotspotBrowser.start()
        } else {
            hotspotBrowser.stop()
        }
    }

    func update() { refresh(scan: false) }

    func refresh(scan: Bool = true) {
        guard refreshTask == nil, !isChanging else { return }
        locationAuthorization = locationManager.authorizationStatus
        let scan = scan && canScan
        isScanning = scan
        let token = generation
        refreshTask = Task { [weak self] in
            let result = await Self.onBackground { Self.readSnapshot(scan: scan) }
            guard let self, self.generation == token else { return }
            self.refreshTask = nil
            self.isScanning = false
            self.apply(result)
            if scan || result.error != nil { self.scanError = result.error }
            if self.menuActive && !scan && self.canScan {
                self.refresh(scan: true)
            }
        }
    }

    private func apply(_ snapshot: WiFiScan) {
        if connection != snapshot.connection { connection = snapshot.connection }
        if let networks = snapshot.networks, self.networks != networks { self.networks = networks }
        if (!connection.powered || locationRestricted), !networks.isEmpty { networks = [] }
        updateHotspotBrowsing()
    }

    func setPower(_ on: Bool) {
        performChange { interface in try interface.setPower(on) }
    }

    func disconnect() {
        performChange { interface in interface.disassociate() }
    }

    func connect(to network: ScannedNetwork, password: String? = nil) {
        performChange(network: network) { interface in
            let scanned = try interface.scanForNetworks(withName: network.ssid, includeHidden: true)
            guard let target = scanned.filter({
                $0.ssid == network.ssid && network.matchesSecurity(Self.securityModes($0))
            }).max(by: { $0.rssiValue < $1.rssiValue }) else {
                throw WiFiOperationError.networkUnavailable
            }
            try interface.associate(to: target, password: password)
        }
    }

    func connectHidden(ssid: String, password: String?) {
        connect(to: ScannedNetwork(ssid: ssid, rssi: nil, isSecure: password != nil,
                                   securityModes: nil, isHotspot: false, isKnown: false), password: password)
    }

    func connect(to hotspot: RemoteHotspot) {
        guard menuActive, connection.powered, canScan, remoteHotspots.contains(hotspot),
              let token = beginChange(connectingSSID: hotspot.name) else { return }
        let started = hotspotBrowser.enable(id: hotspot.id) { [weak self] credentials in
            guard let self, self.generation == token else { return }
            guard self.canScan, self.connection.powered,
                  let credentials, let password = credentials.password else {
                self.completeHotspotChange(token: token, result: nil, error: "Personal Hotspot activation was unavailable. Try Wi-Fi Settings.")
                return
            }
            Task { [weak self] in
                let result = await Self.onBackground {
                    Self.associateHotspot(ssid: credentials.ssid, password: password)
                }
                self?.completeHotspotChange(token: token, result: result, error: result.error)
            }
        }
        // Stop discovering devices immediately, keeping the in-flight activation alive until its bounded callback.
        hotspotBrowser.stop()
        if !started {
            completeHotspotChange(token: token, result: nil, error: "Personal Hotspot activation was unavailable. Try Wi-Fi Settings.")
        }
    }

    private func completeHotspotChange(token: Int, result: WiFiScan?, error: String?) {
        guard generation == token else { return }
        isChanging = false
        connectingSSID = nil
        if let result { apply(result) } else { updateHotspotBrowsing() }
        operationError = error
        refresh(scan: menuActive)
    }

    private nonisolated static func associateHotspot(ssid: String, password: String) -> WiFiScan {
        var errorMessage: String? = "Unable to join Personal Hotspot. Try Wi-Fi Settings."
        if let interface = CWWiFiClient.shared().interface() {
            for attempt in 0..<4 {
                guard interface.powerOn() else { break }
                if attempt > 0 { Thread.sleep(forTimeInterval: 2) }
                guard interface.powerOn() else { break }
                do {
                    let scanned = try interface.scanForNetworks(withName: ssid, includeHidden: true)
                    let personalModes: Set<Int> = [2, 3, 4, 11, 13]
                    guard let target = scanned.filter({
                        $0.ssid == ssid && !Self.securityModes($0).isDisjoint(with: personalModes)
                    }).max(by: { $0.rssiValue < $1.rssiValue }) else { continue }
                    try interface.associate(to: target, password: password)
                    errorMessage = nil
                    break
                } catch {
                    // Do not surface or log a framework error that might contain credentials.
                }
            }
        }
        var snapshot = readSnapshot(scan: false)
        snapshot.error = errorMessage
        return snapshot
    }

    private func beginChange(connectingSSID: String?) -> Int? {
        guard !isChanging else { return nil }
        generation += 1
        refreshTask?.cancel()
        refreshTask = nil
        isScanning = false
        isChanging = true
        self.connectingSSID = connectingSSID
        operationError = nil
        scanError = nil
        retryNetwork = nil
        return generation
    }

    private func performChange(network: ScannedNetwork? = nil, operation: @escaping @Sendable (CWInterface) throws -> Void) {
        guard let token = beginChange(connectingSSID: network?.ssid) else { return }
        hotspotBrowser.stop()
        Task { [weak self] in
            let result = await Self.onBackground {
                var errorMessage: String?
                do {
                    guard let interface = CWWiFiClient.shared().interface() else {
                        throw WiFiOperationError.interfaceUnavailable
                    }
                    try operation(interface)
                } catch { errorMessage = error.localizedDescription }
                var snapshot = Self.readSnapshot(scan: false)
                snapshot.error = errorMessage
                return snapshot
            }
            guard let self, self.generation == token else { return }
            self.isChanging = false
            self.connectingSSID = nil
            self.apply(result)
            self.operationError = result.error
            if result.error != nil { self.retryNetwork = network }
            self.refresh(scan: self.menuActive)
        }
    }

    private nonisolated static func onBackground<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            worker.async { continuation.resume(returning: work()) }
        }
    }

    private nonisolated static func readSnapshot(scan: Bool) -> WiFiScan {
        guard let interface = CWWiFiClient.shared().interface() else {
            return WiFiScan(connection: WiFiConnection(), networks: [], error: "Wi-Fi interface unavailable")
        }
        var state = WiFiConnection(available: true, powered: interface.powerOn())
        guard state.powered else { return WiFiScan(connection: state, networks: []) }

        state.ssid = interface.ssid()
        state.securityMode = Int(interface.security().rawValue)
        let rssi = interface.rssiValue()
        state.associated = state.ssid != nil || interface.bssid() != nil || rssi < 0
        if state.associated {
            state.rssi = rssi < 0 ? rssi : nil
            state.details = connectionDetails(interface)
        }
        guard scan else { return WiFiScan(connection: state) }

        let profiles = (interface.configuration()?.networkProfiles.array as? [CWNetworkProfile]) ?? []
        do {
            let scanned = try interface.scanForNetworks(withName: nil, includeHidden: false)
            var bestByNetwork: [String: ScannedNetwork] = [:]
            for network in scanned {
                guard let ssid = network.ssid, !ssid.isEmpty else { continue }
                let modes = securityModes(network)
                let matchingProfiles = profiles.filter {
                    $0.ssid == ssid && network.supportsSecurity($0.security)
                }
                let entry = ScannedNetwork(ssid: ssid, rssi: network.rssiValue,
                    isSecure: !modes.contains(0), securityModes: modes,
                    isHotspot: isPersonalHotspot(network) || matchingProfiles.contains { isPersonalHotspot($0) },
                    isKnown: !matchingProfiles.isEmpty)
                if let existing = bestByNetwork[entry.id], (existing.rssi ?? .min) >= network.rssiValue { continue }
                bestByNetwork[entry.id] = entry
            }
            var entries = Array(bestByNetwork.values)
            entries.sort { lhs, rhs in
                lhs.rssi == rhs.rssi ? lhs.ssid < rhs.ssid : (lhs.rssi ?? .min) > (rhs.rssi ?? .min)
            }
            return WiFiScan(connection: state, networks: entries)
        } catch {
            return WiFiScan(connection: state, error: error.localizedDescription)
        }
    }

    private nonisolated static func securityModes(_ network: CWNetwork) -> Set<Int> {
        // Exclude the generic Personal / Enterprise matchers; concrete security modes
        // distinguish otherwise identical SSIDs and prevent switching to a weaker AP.
        let concreteModes = [0, 1, 2, 3, 4, 6, 7, 8, 9, 11, 12, 13, 14, 15]
        return Set(concreteModes.filter {
            guard let mode = CWSecurity(rawValue: $0) else { return false }
            return network.supportsSecurity(mode)
        })
    }

    private nonisolated static func connectionDetails(_ interface: CWInterface) -> [String] {
        var details: [String] = []
        if let name = interface.interfaceName {
            details.append("Interface: \(name)")
            if let store = SCDynamicStoreCreate(nil, "OLoveBar" as CFString, nil, nil) {
                for family in ["IPv4", "IPv6"] {
                    if let info = SCDynamicStoreCopyValue(store, "State:/Network/Interface/\(name)/\(family)" as CFString) as? [String: Any],
                       let addresses = info["Addresses"] as? [String], !addresses.isEmpty {
                        details.append("\(family): \(addresses.joined(separator: ", "))")
                    }
                    if let info = SCDynamicStoreCopyValue(store, "State:/Network/Global/\(family)" as CFString) as? [String: Any],
                       info["PrimaryInterface"] as? String == name, let router = info["Router"] as? String {
                        details.append("\(family) Router: \(router)")
                    }
                }
            }
        }
        if let bssid = interface.bssid() { details.append("BSSID: \(bssid)") }
        if let channel = interface.wlanChannel() {
            let band = [1: "2.4 GHz", 2: "5 GHz", 3: "6 GHz"][Int(channel.channelBand.rawValue)] ?? "Unknown"
            details.append("Channel: \(channel.channelNumber) (\(band))")
        }
        let mode = [1: "802.11a", 2: "802.11b", 3: "802.11g", 4: "802.11n", 5: "802.11ac", 6: "802.11ax", 7: "802.11be"]
        if let mode = mode[Int(interface.activePHYMode().rawValue)] { details.append("PHY Mode: \(mode)") }
        let security = [0: "Open", 1: "WEP", 2: "WPA Personal", 3: "WPA Personal Mixed", 4: "WPA2 Personal", 5: "Personal", 6: "Dynamic WEP", 7: "WPA Enterprise", 8: "WPA Enterprise Mixed", 9: "WPA2 Enterprise", 10: "Enterprise", 11: "WPA3 Personal", 12: "WPA3 Enterprise", 13: "WPA3 Transition", 14: "OWE", 15: "OWE Transition"]
        details.append("Security: \(security[Int(interface.security().rawValue)] ?? "Unknown")")
        details.append("RSSI: \(interface.rssiValue()) dBm")
        details.append("Noise: \(interface.noiseMeasurement()) dBm")
        details.append("Transmit Rate: \(Int(interface.transmitRate())) Mbps")
        return details
    }

    // Existing optional hotspot metadata is unavailable on some OS releases.
    private nonisolated static func isPersonalHotspot(_ object: NSObject) -> Bool {
        let selector = NSSelectorFromString("isPersonalHotspot")
        guard object.responds(to: selector), let method = class_getInstanceMethod(type(of: object), selector),
              let encoding = method_getTypeEncoding(method) else { return false }
        switch String(cString: encoding) {
        case "B16@0:8":
            typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
            return unsafeBitCast(method_getImplementation(method), to: Getter.self)(object, selector)
        case "c16@0:8":
            typealias Getter = @convention(c) (AnyObject, Selector) -> Int8
            return unsafeBitCast(method_getImplementation(method), to: Getter.self)(object, selector) != 0
        default:
            return false
        }
    }
}

private enum WiFiOperationError: LocalizedError {
    case networkUnavailable, interfaceUnavailable
    var errorDescription: String? {
        switch self {
        case .networkUnavailable: "Network is not in range"
        case .interfaceUnavailable: "Wi-Fi interface unavailable"
        }
    }
}
