import Foundation
import SwiftUI
import MacroAPI
import Network
import CoreWLAN


@MainActor
@LogFunctions(.Widgets([.wifiModel]))
final class WiFiModel: ObservableObject {
    @Published var ssid: String? = nil
    @Published var stateIcon: String = "wifi.slash"

    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "WiFiMonitor")

    init() {
        setupNetworkMonitoring()
        update()
    }

    deinit {
        monitor.cancel()
    }

    private func setupNetworkMonitoring() {
        monitor.pathUpdateHandler = { [weak self] path in
            let interfaceTypes = path.availableInterfaces.map(\.type)
            Task { @MainActor in
                self?.applyNetworkType(interfaceTypes: interfaceTypes)
                self?.update()
            }
        }
        monitor.start(queue: queue)
    }

    private func applyNetworkType(interfaceTypes: [NWInterface.InterfaceType]) {
        let icon: String
        if interfaceTypes.contains(.wifi) {
            icon = "wifi"
        } else if interfaceTypes.contains(.wiredEthernet) {
            icon = "cable.connector"
        } else if interfaceTypes.contains(.cellular) {
            icon = "personalhotspot"
        } else {
            icon = "wifi.slash"
        }
        if stateIcon != icon {
            stateIcon = icon
        }
    }

    func update() {
        Task.detached(priority: .utility) { [weak self] in
            // SSID may be unavailable without Location Services permission.
            let interface = CWWiFiClient.shared().interface()
            let wifiActive = interface?.powerOn() ?? false
            var ssid = interface?.ssid()

            if ssid == nil, wifiActive {
                ssid = Self.ssidViaNetworksetup()
            }

            let resolvedSSID = ssid
            Task { @MainActor [weak self] in
                guard let self, self.ssid != resolvedSSID else { return }
                self.ssid = resolvedSSID
            }
        }
    }

    private nonisolated static func ssidViaNetworksetup() -> String? {
        let cmd = """
        en="$(networksetup -listallhardwareports | awk '/Wi-Fi|AirPort/{getline; print $NF}')"; \
        ipconfig getsummary "$en" | grep -Fxq "  Active : FALSE" || \
        networksetup -listpreferredwirelessnetworks "$en" | sed -n '2s/^\\t//p'
        """
        let result = runShell(cmd)
        return result.isEmpty ? nil : result
    }

    /// Runs a shell command on the calling thread (must be called off MainActor).
    private nonisolated static func runShell(_ cmd: String) -> String {
        let task = Process()
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = Pipe()
        task.arguments = ["-c", cmd]
        task.launchPath = "/bin/zsh"
        do {
            try task.run()
            task.waitUntilExit()
        } catch {
            return ""
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
