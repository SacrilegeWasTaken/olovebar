import AppKit
import Foundation

@MainActor
final class NotionAvatarCache {
    static let shared = NotionAvatarCache()
    private var memory: [String: NSImage] = [:]
    private var attempted: [String: Date] = [:]

    private func file(for id: String) -> URL? {
        guard let uuid = UUID(uuidString: id),
              let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        return directory.appendingPathComponent("OLoveBar/Avatars", isDirectory: true)
            .appendingPathComponent(uuid.uuidString.lowercased() + ".image")
    }

    func cached(id: String) -> NSImage? {
        if let image = memory[id] { return image }
        guard let file = file(for: id), let data = try? Data(contentsOf: file),
              data.count <= 2_000_000, let image = NSImage(data: data) else { return nil }
        memory[id] = image
        return image
    }

    func update(id: String, url: URL) async -> NSImage? {
        guard url.scheme?.lowercased() == "https", file(for: id) != nil else { return cached(id: id) }
        if let date = attempted[id], Date().timeIntervalSince(date) < 3600 { return cached(id: id) }
        attempted[id] = Date()
        do {
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                  data.count <= 2_000_000, let image = NSImage(data: data), let file = file(for: id) else {
                return cached(id: id)
            }
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try data.write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            memory[id] = image
            return image
        } catch { return cached(id: id) }
    }
}
