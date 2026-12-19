import Foundation

struct NotionTask: Sendable, Equatable {
    var remoteID: String?
    var localID: String
    var title: String
    var body: String
    var dateKey: String
    var completed: Bool
    var lastEditedTime: String?
}

struct NotionComment: Identifiable, Sendable, Equatable, Codable {
    let id: String
    let discussionID: String
    let text: String
    let createdTime: String
    let authorID: String?
    let authorName: String?
    let attachmentCount: Int

    init(id: String, discussionID: String, text: String, createdTime: String,
         authorID: String?, authorName: String? = nil, attachmentCount: Int = 0) {
        self.id = id
        self.discussionID = discussionID
        self.text = text
        self.createdTime = createdTime
        self.authorID = authorID
        self.authorName = authorName
        self.attachmentCount = attachmentCount
    }
}

struct NotionCommentAuthor: Sendable {
    let name: String?
    let avatarURL: URL?
}

enum NotionClientError: LocalizedError {
    case invalidDataSourceID
    case invalidPageID
    case invalidResponse
    case invalidSchema(String)
    case invalidPagination
    case incompleteText(String)
    case textTooLong
    case unsupportedDate
    case unsupportedFormatting(String)
    case invalidDatabaseID
    case dataSourceCount(Int)
    case httpStatus(Int)
    case commentAccessDenied
    case emptyComment
    case commentDeliveryUncertain

    var errorDescription: String? {
        switch self {
        case .invalidDataSourceID: "The Notion data source ID is invalid."
        case .invalidPageID: "The Notion page ID is invalid."
        case .invalidResponse: "Notion returned an invalid response."
        case .invalidSchema(let property): "The Notion data source is missing the expected \(property) property."
        case .invalidPagination: "Notion returned an invalid pagination cursor."
        case .incompleteText(let property): "The Notion \(property) property may be truncated and cannot be synchronized safely."
        case .textTooLong: "The task text is too long to synchronize safely with Notion."
        case .unsupportedDate: "Only date-only Notion tasks without a time or date range can be synchronized."
        case .unsupportedFormatting(let property): "The Notion \(property) property contains formatting, links, or mentions that cannot be synchronized safely."
        case .invalidDatabaseID: "The Notion database ID is invalid."
        case .dataSourceCount(let count): "Expected exactly one data source in the Notion database; found \(count)."
        case .httpStatus(let status): "Notion request failed with HTTP status \(status)."
        case .commentAccessDenied: "Comment access was denied. Enable Read comments and Insert comments for the Notion integration."
        case .emptyComment: "Enter a comment before sending."
        case .commentDeliveryUncertain: "The comment may have been sent. Check Notion before trying again."
        }
    }
}

struct NotionClient: Sendable {
    private let token: String
    private let dataSourceID: String
    private let session: URLSession
    private let version = "2025-09-03"

    init(token: String, dataSourceID: String, session: URLSession = .shared) {
        self.token = token
        self.dataSourceID = dataSourceID
        self.session = session
    }

    func resolveSingleDataSourceID(databaseID: String) async throws -> String {
        guard let id = Self.parseID(databaseID) else { throw NotionClientError.invalidDatabaseID }
        let response = try await request(path: "databases/\(id.uuidString.lowercased())", method: "GET")
        guard let sources = response["data_sources"] as? [[String: Any]] else {
            throw NotionClientError.invalidResponse
        }
        guard sources.count == 1 else { throw NotionClientError.dataSourceCount(sources.count) }
        guard let source = sources[0]["id"] as? String, let sourceID = Self.parseID(source) else {
            throw NotionClientError.invalidResponse
        }
        return sourceID.uuidString.lowercased()
    }

    func fetchTasks() async throws -> [NotionTask] {
        guard let sourceID = Self.parseID(dataSourceID) else {
            throw NotionClientError.invalidDataSourceID
        }
        var tasks: [NotionTask] = []
        var cursor: String?
        var seenCursors = Set<String>()
        repeat {
            var body: [String: Any] = ["page_size": 100]
            if let cursor { body["start_cursor"] = cursor }
            let response = try await request(
                path: "data_sources/\(sourceID.uuidString.lowercased())/query", method: "POST", body: body
            )
            guard let results = response["results"] as? [[String: Any]],
                  let hasMore = response["has_more"] as? Bool else {
                throw NotionClientError.invalidResponse
            }
            tasks += try results.map(Self.decodeTask)
            if hasMore {
                guard let next = response["next_cursor"] as? String, !next.isEmpty,
                      seenCursors.insert(next).inserted else {
                    throw NotionClientError.invalidPagination
                }
                cursor = next
            } else {
                cursor = nil
            }
        } while cursor != nil
        return tasks
    }

    func createTask(_ task: NotionTask) async throws -> NotionTask {
        guard let sourceID = Self.parseID(dataSourceID) else {
            throw NotionClientError.invalidDataSourceID
        }
        let response = try await request(path: "pages", method: "POST", body: [
            "parent": ["type": "data_source_id", "data_source_id": sourceID.uuidString.lowercased()],
            "properties": try Self.properties(for: task)
        ])
        return try Self.decodeTask(response)
    }

    func updateTask(_ task: NotionTask) async throws -> NotionTask {
        guard let remoteID = task.remoteID, let pageID = Self.parseID(remoteID) else {
            throw NotionClientError.invalidPageID
        }
        let response = try await request(path: "pages/\(pageID.uuidString.lowercased())", method: "PATCH", body: [
            "properties": try Self.properties(for: task)
        ])
        return try Self.decodeTask(response)
    }

    func archiveTask(pageID: String) async throws {
        guard let id = Self.parseID(pageID) else { throw NotionClientError.invalidPageID }
        _ = try await request(path: "pages/\(id.uuidString.lowercased())", method: "PATCH", body: ["in_trash": true])
    }

    func listComments(pageID: String) async throws -> [NotionComment] {
        guard let id = Self.parseID(pageID) else { throw NotionClientError.invalidPageID }
        var comments: [NotionComment] = []
        var cursor: String?
        var seenCursors = Set<String>()
        repeat {
            var query = [URLQueryItem(name: "block_id", value: id.uuidString.lowercased()),
                         URLQueryItem(name: "page_size", value: "100")]
            if let cursor { query.append(URLQueryItem(name: "start_cursor", value: cursor)) }
            let response: [String: Any]
            do {
                response = try await request(path: "comments", method: "GET", query: query)
            } catch NotionClientError.httpStatus(403) {
                throw NotionClientError.commentAccessDenied
            }
            guard let results = response["results"] as? [[String: Any]],
                  let hasMore = response["has_more"] as? Bool else {
                throw NotionClientError.invalidResponse
            }
            comments += try results.map(Self.decodeComment)
            if hasMore {
                guard let next = response["next_cursor"] as? String, !next.isEmpty,
                      seenCursors.insert(next).inserted else {
                    throw NotionClientError.invalidPagination
                }
                cursor = next
            } else {
                cursor = nil
            }
        } while cursor != nil
        return comments
    }

    func fetchCommentAuthor(id: String) async throws -> NotionCommentAuthor {
        guard let id = Self.parseID(id) else { throw NotionClientError.invalidResponse }
        let user = try await request(path: "users/\(id.uuidString.lowercased())", method: "GET")
        let avatarURL = (user["avatar_url"] as? String).flatMap(URL.init(string:))
        return NotionCommentAuthor(name: user["name"] as? String, avatarURL: avatarURL)
    }

    func createComment(pageID: String, text: String) async throws -> NotionComment {
        guard let id = Self.parseID(pageID) else { throw NotionClientError.invalidPageID }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NotionClientError.emptyComment
        }
        let body: [String: Any] = ["parent": ["page_id": id.uuidString.lowercased()],
                                   "rich_text": try Self.richText(text)]
        do {
            let response = try await request(path: "comments", method: "POST", body: body)
            do { return try Self.decodeComment(response) }
            catch { throw NotionClientError.commentDeliveryUncertain }
        } catch NotionClientError.httpStatus(403) {
            throw NotionClientError.commentAccessDenied
        } catch NotionClientError.httpStatus(let status) where status < 500 && status != 408 {
            throw NotionClientError.httpStatus(status)
        } catch {
            throw NotionClientError.commentDeliveryUncertain
        }
    }

    private static func decodeComment(_ comment: [String: Any]) throws -> NotionComment {
        guard comment["object"] as? String == "comment",
              let id = comment["id"] as? String,
              let discussionID = comment["discussion_id"] as? String,
              let createdTime = comment["created_time"] as? String,
              let richText = comment["rich_text"] as? [[String: Any]] else {
            throw NotionClientError.invalidResponse
        }
        let text = try richText.map { item in
            guard let value = item["plain_text"] as? String else { throw NotionClientError.invalidResponse }
            return value
        }.joined()
        let authorID = (comment["created_by"] as? [String: Any])?["id"] as? String
        let authorName = (comment["display_name"] as? [String: Any])?["resolved_name"] as? String
        let attachmentCount = (comment["attachments"] as? [Any])?.count ?? 0
        return NotionComment(id: id, discussionID: discussionID, text: text,
                             createdTime: createdTime, authorID: authorID,
                             authorName: authorName, attachmentCount: attachmentCount)
    }

    private func request(path: String, method: String, body: [String: Any]? = nil,
                         query: [URLQueryItem] = []) async throws -> [String: Any] {
        guard var components = URLComponents(string: "https://api.notion.com/v1/\(path)") else {
            throw NotionClientError.invalidResponse
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else { throw NotionClientError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(version, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw NotionClientError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw NotionClientError.httpStatus(response.statusCode) }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NotionClientError.invalidResponse
        }
        return object
    }

    private static func parseID(_ value: String) -> UUID? {
        if let uuid = UUID(uuidString: value) { return uuid }
        guard value.utf8.count == 32, value.utf8.allSatisfy({
            (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0)
        }) else { return nil }
        let characters = Array(value)
        let formatted = "\(String(characters[0..<8]))-\(String(characters[8..<12]))-\(String(characters[12..<16]))-\(String(characters[16..<20]))-\(String(characters[20..<32]))"
        return UUID(uuidString: formatted)
    }

    private static func properties(for task: NotionTask) throws -> [String: Any] {
        guard task.dateKey.isEmpty || isDateOnly(task.dateKey) else { throw NotionClientError.unsupportedDate }
        return [
            "Name": ["title": try richText(task.title)],
            "Date": ["date": task.dateKey.isEmpty ? NSNull() : ["start": task.dateKey] as Any],
            "Done": ["checkbox": task.completed],
            "Notes": ["rich_text": try richText(task.body)],
            "Local ID": ["rich_text": try richText(task.localID)]
        ]
    }

    private static func isDateOnly(_ date: String) -> Bool {
        let bytes = Array(date.utf8)
        return bytes.count == 10 && bytes[4] == 45 && bytes[7] == 45 &&
            bytes.enumerated().allSatisfy { index, byte in
                index == 4 || index == 7 || (48...57).contains(byte)
            }
    }

    private static func richText(_ text: String) throws -> [[String: Any]] {
        guard !text.isEmpty else { return [] }
        var result: [[String: Any]] = []
        var start = text.startIndex
        while start < text.endIndex {
            var end = start
            var units = 0
            while end < text.endIndex {
                let next = text.index(after: end)
                let count = text[end..<next].utf16.count
                guard count <= 2000 else { throw NotionClientError.textTooLong }
                if units + count > 2000 { break }
                units += count
                end = next
            }
            guard result.count < 24 else { throw NotionClientError.textTooLong }
            result.append(["type": "text", "text": ["content": String(text[start..<end])]])
            start = end
        }
        return result
    }

    private static func decodeTask(_ page: [String: Any]) throws -> NotionTask {
        guard page["object"] as? String == "page", let id = page["id"] as? String,
              let properties = page["properties"] as? [String: Any] else {
            throw NotionClientError.invalidResponse
        }
        func property(_ name: String, type: String) throws -> [String: Any] {
            guard let property = properties[name] as? [String: Any], property["type"] as? String == type else {
                throw NotionClientError.invalidSchema("\(name) (\(type))")
            }
            return property
        }
        func text(_ property: [String: Any], key: String, name: String) throws -> String {
            guard let items = property[key] as? [[String: Any]] else { throw NotionClientError.invalidResponse }
            guard property["has_more"] as? Bool != true, items.count < 25 else {
                throw NotionClientError.incompleteText(name)
            }
            return try items.map { item in
                guard item["type"] as? String == "text",
                      let object = item["text"] as? [String: Any],
                      let value = item["plain_text"] as? String,
                      object["content"] as? String == value,
                      object["link"] == nil || object["link"] is NSNull,
                      item["href"] == nil || item["href"] is NSNull else {
                    throw NotionClientError.unsupportedFormatting(name)
                }
                if let rawAnnotations = item["annotations"] {
                    guard let annotations = rawAnnotations as? [String: Any] else {
                        throw NotionClientError.unsupportedFormatting(name)
                    }
                    let flags = ["bold", "italic", "strikethrough", "underline", "code"]
                    guard flags.allSatisfy({ annotations[$0] as? Bool == false }),
                          annotations["color"] as? String == "default",
                          Set(annotations.keys).isSubset(of: Set(flags + ["color"])) else {
                        throw NotionClientError.unsupportedFormatting(name)
                    }
                }
                return value
            }.joined()
        }
        let title = try text(property("Name", type: "title"), key: "title", name: "Name")
        let notes = try text(property("Notes", type: "rich_text"), key: "rich_text", name: "Notes")
        let localID = try text(property("Local ID", type: "rich_text"), key: "rich_text", name: "Local ID")
        let dateProperty = try property("Date", type: "date")
        let date: String
        if let dateObject = dateProperty["date"] as? [String: Any], let start = dateObject["start"] as? String {
            guard isDateOnly(start), dateObject["end"] == nil || dateObject["end"] is NSNull,
                  dateObject["time_zone"] == nil || dateObject["time_zone"] is NSNull else {
                throw NotionClientError.unsupportedDate
            }
            date = start
        } else if dateProperty["date"] is NSNull {
            date = ""
        } else {
            throw NotionClientError.invalidResponse
        }
        let doneProperty = try property("Done", type: "checkbox")
        guard let completed = doneProperty["checkbox"] as? Bool else { throw NotionClientError.invalidResponse }
        return NotionTask(remoteID: id, localID: localID, title: title, body: notes, dateKey: date,
                          completed: completed, lastEditedTime: page["last_edited_time"] as? String)
    }
}
