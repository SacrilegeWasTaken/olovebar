import Foundation

struct CommentTarget: Codable, Equatable {
    let sourceID: String
    let pageID: String
}

struct SavedCommentState: Codable {
    var draft = ""
    var cachedTarget: CommentTarget?
    var comments: [NotionComment] = []
    var uncertainTarget: CommentTarget?
    var queuedTarget: CommentTarget?
    var queuedText: String?
}

struct NotionCommentStore {
    let noteID: UUID
    var directory: URL? = nil

    private var file: URL? {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("OLoveBar/CommentCache", isDirectory: true)
        return base?.appendingPathComponent(noteID.uuidString.lowercased() + ".json")
    }

    func load() -> SavedCommentState? {
        guard let file, let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(SavedCommentState.self, from: data)
    }

    func save(_ state: SavedCommentState) throws {
        guard let file else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let data = try JSONEncoder().encode(state)
        try data.write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
}
