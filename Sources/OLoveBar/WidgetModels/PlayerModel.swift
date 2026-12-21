import SwiftUI

@MainActor
public final class PlayerModel: ObservableObject {
    public static let shared = PlayerModel()

    @Published public var title: String = "Not Playing"
    @Published public var artist: String = ""
    @Published public var album: String = ""
    @Published public var artwork: NSImage? = nil
    @Published public var isPlaying: Bool = false
    @Published public var duration: Double = 0
    @Published public var elapsedTime: Double = 0
    @Published public private(set) var isServiceAvailable = false

    private var helperProcess: Process?
    private var progressTimer: Timer?
    private var scriptURL: URL?
    private var lineBuffer = Data()
    private var startupTimeout: Task<Void, Never>?
    private var toolchainCheck: Task<Void, Never>?
    private var restartTask: Task<Void, Never>?
    private var hasReceivedSnapshot = false
    private var consecutiveFailures = 0
    private let maxConsecutiveFailures = 3

    private var helperStartedAt: Date?
    private var helperRestartDelay: TimeInterval = 2
    private let helperRestartDelayMax: TimeInterval = 60

    private init() {
        startHelper()
    }

    deinit {
        helperProcess?.terminate()
        startupTimeout?.cancel()
        toolchainCheck?.cancel()
        restartTask?.cancel()
        if let url = scriptURL { try? FileManager.default.removeItem(at: url) }
    }

    // MARK: - Helper Process

    private func startHelper() {
        guard helperProcess == nil, toolchainCheck == nil, consecutiveFailures < maxConsecutiveFailures else { return }
        toolchainCheck = Task { [weak self] in
            let available = await Task.detached(priority: .utility) { Self.hasSwiftToolchain() }.value
            guard let self, !Task.isCancelled else { return }
            self.toolchainCheck = nil
            guard available else { self.markUnavailable(); return }
            self.launchHelper()
        }
    }

    private func launchHelper() {
        let executableURL = URL(fileURLWithPath: "/usr/bin/swift")
        guard FileManager.default.isExecutableFile(atPath: executableURL.path) else {
            markUnavailable()
            return
        }
        let scriptPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("olovebar_mr_helper-\(UUID().uuidString).swift")
        do {
            try MediaRemote.helperScript.write(to: scriptPath, atomically: true, encoding: .utf8)
        } catch {
            markUnavailable()
            return
        }
        scriptURL = scriptPath
        lineBuffer.removeAll(keepingCapacity: true)
        hasReceivedSnapshot = false
        let process = Process()
        process.executableURL = executableURL
        process.arguments = [scriptPath.path]
        process.standardError = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            DispatchQueue.main.async { [weak self, weak process] in
                guard let self, let process, self.helperProcess === process else { return }
                self.consume(data)
            }
        }

        process.terminationHandler = { [weak self] proc in
            Task { @MainActor [weak self] in
                guard let self, self.helperProcess === proc else { return }
                self.helperExited(proc, pipe: pipe)
            }
        }

        do {
            try process.run()
            helperProcess = process
            helperStartedAt = Date()
            startupTimeout = Task { [weak self, weak process] in
                do { try await Task.sleep(for: .seconds(20)) } catch { return }
                guard let self, let process, self.helperProcess === process, !self.hasReceivedSnapshot else { return }
                self.markUnavailable()
                if process.isRunning { process.terminate() }
            }
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            removeScript()
            markUnavailable()
        }
    }

    private nonisolated static func hasSwiftToolchain() -> Bool {
        // /usr/bin/swift is a system shim even if no developer toolchain is installed.
        // xcode-select -p reports configuration without requesting tool installation.
        let selector = Process()
        selector.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        selector.arguments = ["-p"]
        let output = Pipe()
        selector.standardOutput = output
        selector.standardError = FileHandle.nullDevice
        do { try selector.run() } catch { return false }
        selector.waitUntilExit()
        guard selector.terminationStatus == 0,
              let path = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return false }
        let developer = URL(fileURLWithPath: path, isDirectory: true)
        return ["usr/bin/swift", "Toolchains/XcodeDefault.xctoolchain/usr/bin/swift"].contains {
            FileManager.default.isExecutableFile(atPath: developer.appendingPathComponent($0).path)
        }
    }

    private func consume(_ data: Data) {
        lineBuffer.append(data)
        while let newline = lineBuffer.firstIndex(of: 10) {
            let line = Data(lineBuffer[..<newline])
            lineBuffer.removeSubrange(...newline)
            guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            if json["unavailable"] as? Bool == true {
                consecutiveFailures = maxConsecutiveFailures
                markUnavailable()
                continue
            }
            hasReceivedSnapshot = true
            startupTimeout?.cancel()
            startupTimeout = nil
            isServiceAvailable = true
            applyUpdate(json)
        }
    }

    private func helperExited(_ process: Process, pipe: Pipe) {
        pipe.fileHandleForReading.readabilityHandler = nil
        helperProcess = nil
        startupTimeout?.cancel()
        startupTimeout = nil
        removeScript()
        markUnavailable()
        let uptime = helperStartedAt.map { Date().timeIntervalSince($0) } ?? 0
        if process.terminationStatus == 78 { return }
        if hasReceivedSnapshot && uptime > 60 {
            consecutiveFailures = 0
            helperRestartDelay = 2
        } else {
            consecutiveFailures += 1
            helperRestartDelay = min(helperRestartDelay * 2, helperRestartDelayMax)
        }
        guard consecutiveFailures < maxConsecutiveFailures else { return }
        let delay = helperRestartDelay
        restartTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.startHelper()
        }
    }

    private func removeScript() {
        if let scriptURL { try? FileManager.default.removeItem(at: scriptURL) }
        scriptURL = nil
    }

    private func markUnavailable() {
        isServiceAvailable = false
        title = "Now Playing unavailable"
        artist = ""
        album = ""
        artwork = nil
        isPlaying = false
        duration = 0
        elapsedTime = 0
        syncProgressTimer()
    }

    private func applyUpdate(_ info: [String: Any]) {
        let newTitle = info["title"] as? String ?? ""
        let newArtist = info["artist"] as? String ?? ""
        let trackChanged = newTitle != title || newArtist != artist

        self.title = newTitle.isEmpty ? "Not Playing" : newTitle
        self.artist = newArtist
        self.album = info["album"] as? String ?? ""
        self.duration = info["duration"] as? Double ?? 0
        self.elapsedTime = info["elapsedTime"] as? Double ?? 0
        self.isPlaying = info["isPlaying"] as? Bool ?? false
        syncProgressTimer()

        if let b64 = info["artworkBase64"] as? String,
           let artData = Data(base64Encoded: b64) {
            self.artwork = NSImage(data: artData)
        } else if trackChanged {
            self.artwork = nil
        }
    }

    /// Keeps the 1s progress ticker alive only while something is playing.
    private func syncProgressTimer() {
        if isPlaying && duration > 0 {
            guard progressTimer == nil else { return }
            progressTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    self?.updateProgress()
                }
            }
        } else {
            progressTimer?.invalidate()
            progressTimer = nil
        }
    }

    private func updateProgress() {
        guard isPlaying && duration > 0 else { return }
        if elapsedTime < duration {
            elapsedTime += 1
        }
    }

    // MARK: - Controls (direct — works from compiled binaries)

    public func playPause() {
        sendCommand(.togglePlayPause)
    }

    public func next() {
        sendCommand(.nextTrack)
    }

    public func previous() {
        sendCommand(.previousTrack)
    }

    private func sendCommand(_ command: MediaRemote.Command) {
        if !MediaRemote.sendCommand(command) {
            print("[warn]:[PlayerModel] Media command unavailable")
        }
    }

    /// Seek to position; fraction in 0...1 (0 = start, 1 = end).
    public func seek(to fraction: Double) {
        guard isServiceAvailable, duration.isFinite, duration > 0, fraction.isFinite else { return }
        let clamped = max(0, min(1, fraction))
        let seconds = duration * clamped
        guard MediaRemote.setElapsedTime(seconds) else { return }
        elapsedTime = seconds
    }
}
