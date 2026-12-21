import Foundation
import CoreAudio
import IOBluetooth
import ObjectiveC

/// Battery values reported by the connected Bluetooth output, when available.
struct BluetoothAudioBattery: Equatable, Sendable {
    let left: Int?
    let right: Int?
    let chargingCase: Int?
    let combined: Int?
    let single: Int?

    static func percentage(_ raw: UInt8) -> Int? {
        // The meaning of zero is ambiguous in this undocumented telemetry.
        // Suppress it until the empty-battery sentinel is validated on hardware.
        (1...100).contains(raw) ? Int(raw) : nil
    }

    var displayPercentage: Int? {
        combined ?? [left, right].compactMap { $0 }.min() ?? single
    }

    var description: String? {
        var components: [String] = []
        if let left { components.append("Left \(left)%") }
        if let right { components.append("Right \(right)%") }
        if components.isEmpty, let value = combined ?? single {
            components.append("\(value)%")
        }
        if let chargingCase { components.append("Case \(chargingCase)%") }
        return components.isEmpty ? nil : "Battery: " + components.joined(separator: " · ")
    }
}

struct BluetoothAudioBatteryTarget: Equatable, Sendable {
    let device: AudioDevice
    let allowsNameFallback: Bool
}

enum BluetoothAudioBatteryReader {
    private static let queue = DispatchQueue(label: "OLoveBar.BluetoothBattery", qos: .utility)

    /// Reads cached telemetry for an already-connected Bluetooth output.
    /// No connection or discovery session is initiated.
    static func read(for target: BluetoothAudioBatteryTarget, completion: @escaping @Sendable (BluetoothAudioBattery?) -> Void) {
        queue.async {
            guard target.device.isBluetooth, let device = connectedDevice(for: target) else {
                completion(nil)
                return
            }
            completion(readBattery(from: device))
        }
    }

    static func uniqueMatchIndex(name: String, connectedNames: [String]) -> Int? {
        let matches = connectedNames.indices.filter { connectedNames[$0] == name }
        return matches.count == 1 ? matches.first : nil
    }

    private enum DeviceMapping {
        case unavailable
        case rejected
        case found(IOBluetoothDevice)
    }

    private static func mappedDevice(for id: AudioDeviceID) -> DeviceMapping {
        let selector = NSSelectorFromString("bluetoothDevice:")
        guard let manager = NSClassFromString("IOBluetoothAudioManager"),
              let method = class_getClassMethod(manager, selector),
              let encoding = method_getTypeEncoding(method),
              String(cString: encoding) == "@20@0:8I16" else { return .unavailable }

        typealias Getter = @convention(c) (AnyObject, Selector, UInt32) -> Unmanaged<AnyObject>?
        let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        guard let device = getter(manager as AnyObject, selector, id)?.takeUnretainedValue() as? IOBluetoothDevice,
              device.isConnected() else { return .rejected }
        return .found(device)
    }

    private static func connectedDevice(for target: BluetoothAudioBatteryTarget) -> IOBluetoothDevice? {
        switch mappedDevice(for: target.device.id) {
        case .found(let device): return device
        case .rejected: return nil
        case .unavailable: break
        }
        guard target.allowsNameFallback else { return nil }
        let connected = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? [])
            .compactMap { device -> (name: String, device: IOBluetoothDevice)? in
                guard device.isConnected(), let name = device.name, !name.isEmpty else { return nil }
                return (name, device)
            }
        guard let index = uniqueMatchIndex(name: target.device.name, connectedNames: connected.map(\.name)) else {
            return nil
        }
        return connected[index].device
    }

    private static func readBattery(from device: IOBluetoothDevice) -> BluetoothAudioBattery? {
        let multi = booleanProperty("isMultiBatteryDevice", of: device) == true
        let isAirPods = device.name?.localizedCaseInsensitiveContains("AirPods") == true
        let battery = reportedBattery(isMultiBatteryDevice: multi, isAirPods: isAirPods) {
            batteryProperty($0, of: device)
        }
        return device.isConnected() ? battery : nil
    }

    static func reportedBattery(
        isMultiBatteryDevice: Bool,
        isAirPods: Bool,
        read: (String) -> Int?
    ) -> BluetoothAudioBattery? {
        guard isMultiBatteryDevice || isAirPods else { return nil }
        // Connected AirPods can report valid component charges even when the multi-battery flag is false.
        return BluetoothAudioBattery(
            left: read("batteryPercentLeft"),
            right: read("batteryPercentRight"),
            chargingCase: read("batteryPercentCase"),
            combined: read("batteryPercentCombined"),
            single: read("batteryPercentSingle")
        )
    }

    private static func batteryProperty(_ name: String, of device: IOBluetoothDevice) -> Int? {
        let selector = NSSelectorFromString(name)
        guard device.responds(to: selector),
              let method = class_getInstanceMethod(type(of: device), selector),
              let encoding = method_getTypeEncoding(method),
              String(cString: encoding) == "C16@0:8" else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector) -> UInt8
        let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        return BluetoothAudioBattery.percentage(getter(device, selector))
    }

    private static func booleanProperty(_ name: String, of device: IOBluetoothDevice) -> Bool? {
        let selector = NSSelectorFromString(name)
        guard device.responds(to: selector),
              let method = class_getInstanceMethod(type(of: device), selector),
              let encoding = method_getTypeEncoding(method) else { return nil }
        switch String(cString: encoding) {
        case "B16@0:8":
            typealias Getter = @convention(c) (AnyObject, Selector) -> Bool
            return unsafeBitCast(method_getImplementation(method), to: Getter.self)(device, selector)
        case "c16@0:8":
            typealias Getter = @convention(c) (AnyObject, Selector) -> Int8
            return unsafeBitCast(method_getImplementation(method), to: Getter.self)(device, selector) != 0
        default:
            return nil
        }
    }
}
