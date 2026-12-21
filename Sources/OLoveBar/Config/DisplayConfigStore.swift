import Foundation

/// Loads independent display settings, initializing new displays from the existing configuration.
@MainActor
final class DisplayConfigStore {
    private let directory: URL
    private let original: URL
    private var configs: [String: Config] = [:]

    init(directory: URL, original: URL) {
        self.directory = directory
        self.original = original
    }

    func config(for id: String) -> Config {
        if let existing = configs[id] { return existing }
        let destination = directory.appendingPathComponent(id + ".toml")
        if !FileManager.default.fileExists(atPath: destination.path) {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                if FileManager.default.fileExists(atPath: original.path) {
                    try FileManager.default.copyItem(at: original, to: destination)
                }
            } catch {
                print("[error]:[DisplayConfigStore] Could not initialize display configuration: \(error)")
            }
        }
        let result = Config(configURL: destination)
        if !FileManager.default.fileExists(atPath: destination.path) { result.save() }
        configs[id] = result
        return result
    }
}
