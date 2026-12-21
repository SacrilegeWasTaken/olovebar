import Darwin
import Foundation

struct SystemMetricsSnapshot: Sendable {
    var cpuPercent: Double?
    var memoryActive: UInt64?
    var memoryWired: UInt64?
    var memoryCompressed: UInt64?
    var memoryTotal: UInt64
    var swapUsed: UInt64?
    var diskAvailable: UInt64?
    var diskTotal: UInt64?
    var networkReceivedPerSecond: Double?
    var networkSentPerSecond: Double?
    var uptime: TimeInterval
}

struct SystemNetworkCounters: Sendable {
    let received: UInt32
    let sent: UInt32
}

/// Collects system statistics on a serial background queue while a menu is open.
final class SystemMetricsSampler: @unchecked Sendable {
    private var previousCPU: [UInt32]?
    private var previousNetwork: [String: SystemNetworkCounters]?
    private var previousTime: TimeInterval?

    func sample() -> SystemMetricsSnapshot {
        let now = ProcessInfo.processInfo.systemUptime
        let cpu = cpuTicks()
        let network = networkCounters()
        let elapsed = previousTime.map { now - $0 }
        let cpuPercent: Double?
        if let cpu, let previousCPU {
            cpuPercent = Self.cpuUsage(current: cpu, previous: previousCPU)
        } else {
            cpuPercent = nil
        }
        let networkRates = elapsed.flatMap { seconds in
            network.flatMap { current in previousNetwork.flatMap { previous in
                Self.networkRates(current: current, previous: previous, elapsed: seconds)
            } }
        }
        previousCPU = cpu
        previousNetwork = network
        previousTime = now
        let memory = memoryUsage()
        let disk = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        return SystemMetricsSnapshot(
            cpuPercent: cpuPercent,
            memoryActive: memory?.active,
            memoryWired: memory?.wired,
            memoryCompressed: memory?.compressed,
            memoryTotal: ProcessInfo.processInfo.physicalMemory,
            swapUsed: swapUsed(),
            diskAvailable: (disk?[.systemFreeSize] as? NSNumber)?.uint64Value,
            diskTotal: (disk?[.systemSize] as? NSNumber)?.uint64Value,
            networkReceivedPerSecond: networkRates?.received,
            networkSentPerSecond: networkRates?.sent,
            uptime: now
        )
    }

    static func cpuUsage(current: [UInt32], previous: [UInt32]) -> Double? {
        guard current.count == 4, previous.count == 4 else { return nil }
        let delta = zip(current, previous).map { UInt64($0 &- $1) }
        let total = delta.reduce(0, +)
        guard total > 0 else { return nil }
        return 100 * Double(total - delta[Int(CPU_STATE_IDLE)]) / Double(total)
    }

    static func networkRates(current: [String: SystemNetworkCounters], previous: [String: SystemNetworkCounters],
                             elapsed: TimeInterval) -> (received: Double, sent: Double)? {
        guard elapsed > 0 else { return nil }
        var received: UInt64 = 0
        var sent: UInt64 = 0
        var matched = false
        for (name, value) in current {
            guard let old = previous[name] else { continue }
            guard let receivedDelta = counterDelta(value.received, old.received),
                  let sentDelta = counterDelta(value.sent, old.sent) else { continue }
            matched = true
            received += receivedDelta
            sent += sentDelta
        }
        guard matched else { return nil }
        return (Double(received) / elapsed, Double(sent) / elapsed)
    }

    private static func counterDelta(_ current: UInt32, _ previous: UInt32) -> UInt64? {
        if current >= previous { return UInt64(current - previous) }
        guard previous > UInt32.max - 100_000_000, current < 100_000_000 else { return nil }
        return UInt64(current &- previous)
    }

    private func cpuTicks() -> [UInt32]? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        return [info.cpu_ticks.0, info.cpu_ticks.1, info.cpu_ticks.2, info.cpu_ticks.3]
    }

    private func memoryUsage() -> (active: UInt64, wired: UInt64, compressed: UInt64)? {
        var info = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let pageSize = UInt64(getpagesize())
        return (UInt64(info.active_count) * pageSize, UInt64(info.wire_count) * pageSize,
                UInt64(info.compressor_page_count) * pageSize)
    }

    private func swapUsed() -> UInt64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? usage.xsu_used : nil
    }

    private func networkCounters() -> [String: SystemNetworkCounters]? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0 else { return nil }
        defer { freeifaddrs(head) }
        var result: [String: SystemNetworkCounters] = [:]
        var cursor = head
        while let interface = cursor {
            let item = interface.pointee
            defer { cursor = item.ifa_next }
            guard item.ifa_addr?.pointee.sa_family == UInt8(AF_LINK),
                  item.ifa_flags & UInt32(IFF_UP) != 0,
                  item.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  let data = item.ifa_data, let name = item.ifa_name else { continue }
            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            result[String(cString: name)] = SystemNetworkCounters(received: stats.ifi_ibytes, sent: stats.ifi_obytes)
        }
        return result
    }
}
