import Foundation
import CoreAudio
import Security
import Darwin

/// Keeps the optional Conversation Awareness routing helper isolated from the application process.
enum BluetoothConversationAwarenessReader {
    enum Failure: LocalizedError, Sendable, Equatable {
        case unavailable
        case failed
        case timeout
        case unconfirmed

        var errorDescription: String? {
            switch self {
            case .unavailable: "Conversation Awareness is unavailable for the current output."
            case .failed: "Unable to change Conversation Awareness."
            case .timeout: "Conversation Awareness did not respond."
            case .unconfirmed: "The Conversation Awareness change could not be confirmed."
            }
        }
    }

    private struct HelperPaths: Sendable {
        let executable: URL
        let contextLibrary: URL
    }

    private static let queue = DispatchQueue(label: "OLoveBar.ConversationAwareness", qos: .utility)
    private static let helperPaths = resolveHelperPaths()

    /// Reads only the already active output. Unknown or unsupported states are absent.
    static func read(for device: AudioDevice, completion: @escaping @Sendable (Bool?) -> Void) {
        queue.async {
            let result = checkedRequest(for: device, enabled: nil, activeOutput: activeOutput) {
                runHelper(arguments: ["read", String(device.id)])
            }
            completion(try? result.get())
        }
    }

    /// Requests a change only for the active output and reports the confirmed state.
    static func set(_ enabled: Bool, for device: AudioDevice,
                    completion: @escaping @Sendable (Result<Bool, Failure>) -> Void) {
        queue.async {
            completion(checkedRequest(for: device, enabled: enabled, activeOutput: activeOutput) {
                runHelper(arguments: ["set", String(device.id), enabled ? "1" : "0"])
            })
        }
    }

    static func checkedRequest(
        for device: AudioDevice,
        enabled: Bool?,
        activeOutput: () -> AudioDeviceID?,
        operation: () -> Result<Bool, Failure>
    ) -> Result<Bool, Failure> {
        guard device.transport == kAudioDeviceTransportTypeBluetooth,
              device.name.localizedCaseInsensitiveContains("AirPods"),
              activeOutput() == device.id else { return .failure(.unavailable) }
        let result = operation()
        guard activeOutput() == device.id else { return .failure(.unavailable) }
        if case .success(let confirmed) = result, let enabled, confirmed != enabled {
            return .failure(.unconfirmed)
        }
        return result
    }

    static func parseOutput(_ data: Data, exitStatus: Int32) -> Bool? {
        guard exitStatus == 0 else { return nil }
        switch data {
        case Data([0x30, 0x0A]): return false
        case Data([0x31, 0x0A]): return true
        default: return nil
        }
    }

    private static func resolveHelperPaths() -> HelperPaths? {
        let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath()
        let helpers = bundle.appendingPathComponent("Contents/Helpers", isDirectory: true)
        let executable = helpers.appendingPathComponent("ConversationAwarenessHelper")
        let library = helpers.appendingPathComponent("ConversationAwarenessContext.dylib")
        guard helpers.resolvingSymlinksInPath() == helpers,
              executable.resolvingSymlinksInPath() == executable,
              library.resolvingSymlinksInPath() == library,
              FileManager.default.isExecutableFile(atPath: executable.path),
              isValidSignedFile(executable), isValidSignedFile(library) else { return nil }
        return HelperPaths(executable: executable, contextLibrary: library)
    }

    private static func isValidSignedFile(_ url: URL) -> Bool {
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return false }
        var code: SecStaticCode?
        let flags = SecCSFlags()
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess,
              let code else { return false }
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    private static func runHelper(arguments: [String]) -> Result<Bool, Failure> {
        guard let paths = helperPaths else { return .failure(.unavailable) }
        let process = Process()
        process.executableURL = paths.executable
        process.arguments = arguments
        process.environment = ["DYLD_INSERT_LIBRARIES": paths.contextLibrary.path]
        process.standardInput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        let output = Pipe()
        process.standardOutput = output
        let descriptor = output.fileHandleForReading.fileDescriptor
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0, fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0 else {
            return .failure(.failed)
        }
        do {
            try process.run()
        } catch {
            return .failure(.unavailable)
        }
        try? output.fileHandleForWriting.close()
        defer {
            stopIfRunning(process)
            try? output.fileHandleForReading.close()
        }

        let deadline = ContinuousClock.now.advanced(by: .seconds(4))
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 8)
        while ContinuousClock.now < deadline {
            let count = buffer.withUnsafeMutableBytes {
                Darwin.read(descriptor, $0.baseAddress, $0.count)
            }
            if count > 0 {
                data.append(contentsOf: buffer.prefix(count))
                guard data.count <= 2 else { return .failure(.failed) }
            } else if count == 0 && !process.isRunning {
                guard process.terminationReason == .exit,
                      let confirmed = parseOutput(data, exitStatus: process.terminationStatus) else {
                    return .failure(.failed)
                }
                return .success(confirmed)
            } else if count < 0 && errno != EAGAIN && errno != EINTR {
                return .failure(.failed)
            } else {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        return .failure(.timeout)
    }

    private static func stopIfRunning(_ process: Process) {
        guard process.isRunning else { return }
        process.terminate()
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(200))
        while process.isRunning && ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        if process.isRunning {
            Darwin.kill(process.processIdentifier, SIGKILL)
        }
    }

    private static func activeOutput() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &id) == noErr,
              size == MemoryLayout<AudioDeviceID>.size, id != 0 else { return nil }
        return id
    }
}
