import Foundation

extension NotesModel {
    /// Restore the saved connection without blocking application startup on Keychain authentication.
    @discardableResult
    func restoreNotionConfiguration(
        dataSourceID: String,
        loadCredentials: @escaping @Sendable () throws -> String? = { try NotionCredentials.load() },
        isCurrent: @escaping @MainActor () -> Bool
    ) -> Task<Void, Never> {
        let generation = notionGeneration
        if notesWritable { notionStatus = "Loading Notion credentials…" }
        return Task { @MainActor [weak self] in
            let token = await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: try? loadCredentials())
                }
            }
            guard let self, !Task.isCancelled, self.notionGeneration == generation else { return }
            guard isCurrent() else {
                if self.notesWritable { self.notionStatus = "Not connected" }
                return
            }
            let storageStatus = self.notesWritable ? nil : self.notionStatus
            self.configureNotion(token: token, dataSourceID: dataSourceID)
            if let storageStatus { self.notionStatus = storageStatus }
        }
    }

    func configureNotion(token: String?, dataSourceID: String?) {
        notionGeneration += 1
        notionTask?.cancel()
        notionTask = nil
        notionTimer?.invalidate()
        notionDebounce?.invalidate()
        notionNeedsSync = false
        let trimmedToken = token?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let source = dataSourceID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let compact = source.replacingOccurrences(of: "-", with: "")
        let formatted = compact.count == 32 ? String(compact.prefix(8)) + "-" + String(compact.dropFirst(8).prefix(4)) + "-" + String(compact.dropFirst(12).prefix(4)) + "-" + String(compact.dropFirst(16).prefix(4)) + "-" + String(compact.dropFirst(20)) : source
        guard !trimmedToken.isEmpty, let sourceID = UUID(uuidString: formatted)?.uuidString.lowercased() else {
            notionToken = nil
            notionSourceID = nil
            displayedSourceID = nil
            notionStatus = "Not connected"
            return
        }
        notionToken = trimmedToken
        notionSourceID = sourceID
        displayedSourceID = sourceID
        notionStatus = "Waiting to sync"
        notionTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncNotion() }
        }
        syncNotion()
    }

    func importLocalNotes() {
        guard loadFinished, notesWritable, notionSourceID != nil, notionToken != nil else {
            notionStatus = "Connect Notion and wait for notes to load before syncing."
            return
        }
        syncNotion()
    }

    func retryUncertainNotionCreate(id: UUID) {
        guard loadFinished, notesWritable, let source = notionSourceID, notionToken != nil else { return }
        guard notionTask == nil else {
            notionStatus = "Wait for the current sync to finish before retrying."
            return
        }
        guard !notionCreateInFlight.contains(id) else {
            notionStatus = "Wait for the original creation request to finish before retrying."
            return
        }
        for key in Array(notes.keys) {
            guard let index = notes[key]?.firstIndex(where: {
                $0.id == id && $0.notionSourceID == source && $0.notionCreatePending
            }) else { continue }
            notes[key]![index].notionCreatePending = false
            save()
            syncNotion()
            return
        }
    }

    // These actions preserve the version that would otherwise be overwritten
    // as an ordinary local note. The caller must ask for explicit confirmation.
    func acceptRemoteConflicts() {
        resolveConflicts(preferLocal: false)
    }

    func retryLocalConflicts() {
        resolveConflicts(preferLocal: true)
    }

    private func resolveConflicts(preferLocal: Bool) {
        guard !notesMenuOpen, loadFinished, notesWritable,
              let token = notionToken, let source = notionSourceID else { return }
        notionGeneration += 1
        notionTask?.cancel()
        let generation = notionGeneration
        notionStatus = "Checking conflicts…"
        notionTask = Task { [weak self] in
            guard let self else { return }
            do {
                let remote = try await NotionClient(token: token, dataSourceID: source).fetchTasks()
                try self.checkNotionGeneration(generation)
                let conflicts = self.notes.flatMap { key, day in
                    day.filter { $0.notionSourceID == source && $0.notionConflict }.map { (key, $0) }
                }
                for (key, local) in conflicts {
                    let match = remote.first { item in
                        (local.notionPageID != nil && item.remoteID?.lowercased() == local.notionPageID?.lowercased()) ||
                        (!item.localID.isEmpty && item.localID.lowercased() == local.id.uuidString.lowercased())
                    }
                    if preferLocal {
                        if let match {
                            // Preserve the remote values before allowing a later upload.
                            var backup = Note(title: match.title, body: match.body, completed: match.completed)
                            backup.notionLocalOnly = true
                            backup.localSourceID = source
                            self.notes[self.displayDate(match.dateKey), default: []].append(backup)
                            self.updateLocal(id: local.id, source: source) { note in
                                note.notionConflict = false
                                note.notionEditedTime = match.lastEditedTime
                                note.notionPageID = match.remoteID
                                note.notionDirty = true
                            }
                        } else {
                            self.updateLocal(id: local.id, source: source) { note in
                                note.notionConflict = false
                                note.notionPageID = nil
                                note.notionEditedTime = nil
                                note.notionDirty = true
                            }
                        }
                    } else if let match {
                        var backup = Note(title: local.title, body: local.body, completed: local.completed)
                        backup.notionLocalOnly = true
                        backup.localSourceID = source
                        self.notes[key, default: []].append(backup)
                        self.applyRemote(match, to: local.id, source: source)
                        self.updateLocal(id: local.id, source: source) { $0.notionDirty = false }
                    } else {
                        // The remote task disappeared; retain the local copy.
                        self.updateLocal(id: local.id, source: source) { note in
                            note.notionSourceID = nil
                            note.notionPageID = nil
                            note.notionEditedTime = nil
                            note.notionRemoteDate = nil
                            note.notionConflict = false
                            note.notionDirty = false
                            note.notionLocalOnly = true
                            note.localSourceID = source
                        }
                    }
                }
                for (id, deleted) in Array(self.deletedNotes) where deleted.notionSourceID == source {
                    guard let task = remote.first(where: { $0.remoteID?.lowercased() == deleted.notionPageID?.lowercased() }),
                          let baseline = deleted.notionEditedTime, baseline != task.lastEditedTime else { continue }
                    if preferLocal {
                        var backup = Note(title: task.title, body: task.body, completed: task.completed)
                        backup.notionLocalOnly = true
                        backup.localSourceID = source
                        self.notes[self.displayDate(task.dateKey), default: []].append(backup)
                        self.deletedNotes[id]?.notionEditedTime = task.lastEditedTime
                    } else {
                        self.deletedNotes.removeValue(forKey: id)
                    }
                }
                try await self.persistForSync()
                try self.checkNotionGeneration(generation)
                self.notionStatus = "Conflict copies saved locally"
                self.notionTask = nil
                self.syncNotion()
            } catch {
                guard generation == self.notionGeneration else { return }
                self.notionTask = nil
                if let clientError = error as? NotionClientError {
                    self.notionStatus = "Conflict check failed: \(clientError.localizedDescription)"
                } else {
                    self.notionStatus = "Conflict check failed; local notes were retained."
                }
            }
        }
    }

    func markDirty(_ note: inout Note) {
        guard note.notionSourceID != nil else { return }
        note.notionDirty = true
    }

    func scheduleNotionSync() {
        guard notionToken != nil, notionSourceID != nil else { return }
        notionDebounce?.invalidate()
        notionDebounce = Timer.scheduledTimer(withTimeInterval: 1, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.syncNotion() }
        }
    }

    func beginNotesEditing() {
        notesMenuOpen = true
        notionGeneration += 1
        notionTask?.cancel()
        notionTask = nil
        notionDebounce?.invalidate()
    }

    func endNotesEditing() {
        notesMenuOpen = false
        syncNotion()
    }

    func syncNotion() {
        guard !notesMenuOpen else { notionNeedsSync = true; return }
        guard loadFinished, notesWritable, let token = notionToken, let source = notionSourceID else { return }
        guard notionTask == nil else { notionNeedsSync = true; return }
        let generation = notionGeneration
        notionStatus = "Syncing…"
        notionTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await self.performNotionSync(client: NotionClient(token: token, dataSourceID: source), source: source, generation: generation)
            } catch {
                guard generation == self.notionGeneration else { return }
                if let clientError = error as? NotionClientError {
                    self.notionStatus = "Sync failed: \(clientError.localizedDescription)"
                } else if let syncError = error as? SyncError {
                    self.notionStatus = "Sync failed: \(syncError.localizedDescription)"
                } else {
                    self.notionStatus = "Sync failed. Check your connection and try again."
                }
            }
            guard generation == self.notionGeneration else { return }
            self.notionTask = nil
            if self.notionNeedsSync {
                self.notionNeedsSync = false
                self.scheduleNotionSync()
            }
        }
    }

    private func persistForSync() async throws {
        let success = await withCheckedContinuation { continuation in
            save { success in continuation.resume(returning: success) }
        }
        guard success else { throw SyncError.storageFailure }
    }

    private func checkNotionGeneration(_ generation: Int) throws {
        guard !Task.isCancelled, notionGeneration == generation else { throw CancellationError() }
    }

    private func performNotionSync(client: NotionClient, source: String, generation: Int) async throws {
        let allNotes = Array(notes.values.joined())
        guard Set(allNotes.map(\.id)).count == allNotes.count else {
            throw SyncError.duplicateLocalIdentifier
        }
        guard !allNotes.contains(where: { $0.notionCreatePending && ($0.notionSourceID == nil || $0.notionLocalOnly) }) else {
            throw SyncError.invalidPendingSource
        }
        try await persistForSync()
        try checkNotionGeneration(generation)
        let remote = try await client.fetchTasks()
        try checkNotionGeneration(generation)
        var byPage: [String: NotionTask] = [:]
        var byLocal: [String: NotionTask] = [:]
        for task in remote {
            if let id = task.remoteID?.lowercased() {
                guard byPage[id] == nil else { throw SyncError.duplicateIdentifier }
                byPage[id] = task
            }
            if !task.localID.isEmpty {
                let id = task.localID.lowercased()
                guard byLocal[id] == nil else { throw SyncError.duplicateIdentifier }
                byLocal[id] = task
            }
        }

        var conflicts = 0
        var possibleDuplicates = 0
        var uncertainCreates = 0
        var matchedPages = Set<String>()

        for key in Array(notes.keys) {
            guard let day = notes[key] else { continue }
            for local in day where local.notionSourceID == nil && !local.notionLocalOnly &&
                Self.sameSource(source, localSourceID) {
                if let match = byLocal[local.id.uuidString.lowercased()] {
                    if let page = match.remoteID { matchedPages.insert(page.lowercased()) }
                    updateUnlinked(id: local.id) { note in
                        let matchesRemote = Self.matches(note, dateKey: key, remote: match)
                        note.notionSourceID = source
                        note.notionPageID = match.remoteID
                        note.notionEditedTime = match.lastEditedTime
                        note.notionRemoteDate = match.dateKey
                        note.notionPossibleDuplicate = false
                        if matchesRemote {
                            note.notionDirty = false
                        } else {
                            note.notionDirty = true
                            note.notionConflict = true
                        }
                    }
                    continue
                }

                let candidates = remote.filter {
                    $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        .localizedCaseInsensitiveCompare(local.title.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
                }
                if !candidates.isEmpty {
                    possibleDuplicates += 1
                    updateUnlinked(id: local.id) { $0.notionPossibleDuplicate = true }
                    for candidate in candidates {
                        if let page = candidate.remoteID { matchedPages.insert(page.lowercased()) }
                    }
                    continue
                }
                updateUnlinked(id: local.id) { note in
                    note.notionSourceID = source
                    note.notionDirty = true
                    note.notionPossibleDuplicate = false
                }
            }
        }
        try await persistForSync()
        try checkNotionGeneration(generation)
        for (id, deleted) in Array(deletedNotes) where deleted.notionSourceID == source {
            try checkNotionGeneration(generation)
            let match = deleted.notionPageID.flatMap { byPage[$0.lowercased()] } ?? byLocal[id.lowercased()]
            guard let task = match, let page = task.remoteID else {
                // A create response may have been lost. Keep an unlinked tombstone
                // until a later fetch can prove whether it was created.
                if deleted.notionPageID != nil { deletedNotes.removeValue(forKey: id); save() }
                continue
            }
            if let baseline = deleted.notionEditedTime, baseline != task.lastEditedTime {
                conflicts += 1
                continue
            }
            try await persistForSync()
            try checkNotionGeneration(generation)
            try await client.archiveTask(pageID: page)
            try checkNotionGeneration(generation)
            deletedNotes.removeValue(forKey: id)
            matchedPages.insert(page.lowercased())
            byPage.removeValue(forKey: page.lowercased())
            byLocal.removeValue(forKey: id.lowercased())
            save()
        }

        let localIDs = notes.flatMap { key, day in day.filter { $0.notionSourceID == source }.map { (key, $0.id) } }
        for (dateKey, id) in localIDs {
            try checkNotionGeneration(generation)
            guard let current = notes[dateKey]?.first(where: { $0.id == id }) else { continue }
            let match = current.notionPageID.flatMap { byPage[$0.lowercased()] } ?? byLocal[id.uuidString.lowercased()]
            if let page = match?.remoteID { matchedPages.insert(page.lowercased()) }
            if current.notionDirty {
                if current.notionConflict { conflicts += 1; continue }
                if current.notionCreatePending {
                    guard let match else {
                        uncertainCreates += 1
                        continue
                    }
                    let matchesRemote = Self.matches(current, dateKey: dateKey, remote: match)
                    updateLocal(id: id, source: source) { note in
                        note.notionPageID = match.remoteID
                        note.notionEditedTime = match.lastEditedTime
                        note.notionRemoteDate = match.dateKey
                        note.notionCreatePending = false
                        note.notionPossibleDuplicate = false
                        note.notionDirty = !matchesRemote
                        note.notionConflict = !matchesRemote
                    }
                    if !matchesRemote { conflicts += 1 }
                    try await persistForSync()
                    notionCreateInFlight.remove(id)
                    try checkNotionGeneration(generation)
                    continue
                }
                if let remoteTask = match, let baseline = current.notionEditedTime, baseline != remoteTask.lastEditedTime {
                    updateLocal(id: id, source: source) { $0.notionConflict = true }
                    conflicts += 1
                    save()
                    continue
                }
                if current.notionPageID != nil && match == nil {
                    updateLocal(id: id, source: source) { $0.notionConflict = true }
                    conflicts += 1
                    save()
                    continue
                }
                if match == nil && current.notionPageID == nil {
                    let candidates = remote.filter {
                        $0.title.trimmingCharacters(in: .whitespacesAndNewlines)
                            .localizedCaseInsensitiveCompare(current.title.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
                    }
                    if !candidates.isEmpty {
                        possibleDuplicates += 1
                        updateLocal(id: id, source: source) { $0.notionPossibleDuplicate = true }
                        for candidate in candidates {
                            if let page = candidate.remoteID { matchedPages.insert(page.lowercased()) }
                        }
                        continue
                    }
                    updateLocal(id: id, source: source) {
                        $0.notionPossibleDuplicate = false
                        $0.notionCreatePending = true
                    }
                }
                let outgoing = NotionTask(remoteID: match?.remoteID, localID: id.uuidString,
                                          title: current.title, body: current.body,
                                          dateKey: current.notionRemoteDate ?? dateKey,
                                          completed: current.completed, lastEditedTime: current.notionEditedTime)
                do {
                    try await persistForSync()
                } catch {
                    if match == nil {
                        updateLocal(id: id, source: source) { $0.notionCreatePending = false }
                    }
                    throw error
                }
                do {
                    try checkNotionGeneration(generation)
                } catch {
                    if match == nil {
                        updateLocal(id: id, source: source) { $0.notionCreatePending = false }
                        save()
                    }
                    throw error
                }
                let saved: NotionTask
                if match == nil {
                    notionCreateInFlight.insert(id)
                    do {
                        saved = try await client.createTask(outgoing)
                    } catch {
                        if Self.creationDefinitelyFailed(error) {
                            notionCreateInFlight.remove(id)
                            updateLocal(id: id, source: source) { $0.notionCreatePending = false }
                            try await persistForSync()
                        } else {
                            throw SyncError.uncertainCreation
                        }
                        throw error
                    }
                } else {
                    saved = try await client.updateTask(outgoing)
                }
                try checkNotionGeneration(generation)
                if let page = saved.remoteID { matchedPages.insert(page.lowercased()) }
                if var deleted = deletedNotes[id.uuidString] {
                    deleted.notionPageID = saved.remoteID
                    deleted.notionEditedTime = saved.lastEditedTime
                    deletedNotes[id.uuidString] = deleted
                    notionNeedsSync = true
                } else {
                    updateLocal(id: id, source: source) { note in
                        note.notionPageID = saved.remoteID
                        note.notionEditedTime = saved.lastEditedTime
                        note.notionRemoteDate = outgoing.dateKey
                        note.notionCreatePending = false
                        note.notionPossibleDuplicate = false
                        if note.title == current.title && note.body == current.body && note.completed == current.completed {
                            note.notionDirty = false
                        } else {
                            notionNeedsSync = true
                        }
                    }
                }
                if match == nil { notionCreateInFlight.remove(id) }
                save()
            } else if let task = match {
                applyRemote(task, to: id, source: source)
                save()
            } else if current.notionPageID != nil {
                updateLocal(id: id, source: source) { $0.notionConflict = true }
                conflicts += 1
                save()
            }
        }

        for task in remote {
            guard let page = task.remoteID, !matchedPages.contains(page.lowercased()) else { continue }
            if deletedNotes.values.contains(where: { $0.notionSourceID == source && $0.notionPageID?.lowercased() == page.lowercased() }) ||
                deletedNotes.keys.contains(where: { $0.lowercased() == task.localID.lowercased() }) { continue }
            let id = UUID(uuidString: task.localID) ?? UUID(uuidString: page)
            guard let id, !notes.values.joined().contains(where: { $0.id == id }) else {
                conflicts += 1
                continue
            }
            var note = Note(id: id, title: task.title, body: task.body, completed: task.completed)
            note.notionSourceID = source
            note.notionPageID = page
            note.notionEditedTime = task.lastEditedTime
            note.notionRemoteDate = task.dateKey
            let key = displayDate(task.dateKey)
            notes[key, default: []].append(note)
            save()
        }
        try await persistForSync()
        try checkNotionGeneration(generation)
        var issues: [String] = []
        if conflicts > 0 { issues.append("\(conflicts) conflict(s)") }
        if possibleDuplicates > 0 { issues.append("\(possibleDuplicates) possible duplicate(s); review matching titles in Notion") }
        if uncertainCreates > 0 { issues.append("\(uncertainCreates) uncertain creation(s); review in Notion") }
        notionStatus = issues.isEmpty ? "Synced" : "Sync needs attention: \(issues.joined(separator: ", "))"
    }

    private func displayDate(_ value: String) -> String {
        let day = String(value.prefix(10))
        if day.count == 10 { return day }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = .autoupdatingCurrent
        return formatter.string(from: Date())
    }

    private func updateLocal(id: UUID, source: String, change: (inout Note) -> Void) {
        for key in Array(notes.keys) {
            guard let index = notes[key]?.firstIndex(where: { $0.id == id && $0.notionSourceID == source }) else { continue }
            change(&notes[key]![index])
            return
        }
    }

    private func updateUnlinked(id: UUID, change: (inout Note) -> Void) {
        for key in Array(notes.keys) {
            guard let index = notes[key]?.firstIndex(where: { $0.id == id && $0.notionSourceID == nil }) else { continue }
            change(&notes[key]![index])
            return
        }
    }

    private static func matches(_ note: Note, dateKey: String, remote: NotionTask) -> Bool {
        note.title == remote.title && note.body == remote.body && note.completed == remote.completed &&
            (note.notionRemoteDate ?? dateKey) == remote.dateKey
    }

    private static func creationDefinitelyFailed(_ error: Error) -> Bool {
        guard let error = error as? NotionClientError else { return false }
        switch error {
        case .invalidDataSourceID, .textTooLong, .unsupportedDate:
            return true
        case .httpStatus(let status):
            return [400, 401, 403, 404, 405, 409, 413, 422, 429].contains(status)
        default:
            return false
        }
    }

    private func applyRemote(_ remote: NotionTask, to id: UUID, source: String) {
        for key in Array(notes.keys) {
            guard var day = notes[key], let index = day.firstIndex(where: { $0.id == id && $0.notionSourceID == source }) else { continue }
            var note = day.remove(at: index)
            note.title = remote.title
            note.body = remote.body
            note.completed = remote.completed
            note.notionPageID = remote.remoteID
            note.notionEditedTime = remote.lastEditedTime
            note.notionRemoteDate = remote.dateKey
            note.notionConflict = false
            notes[key] = day.isEmpty ? nil : day
            notes[displayDate(remote.dateKey), default: []].append(note)
            return
        }
    }

    private enum SyncError: LocalizedError {
        case duplicateIdentifier
        case storageFailure
        case uncertainCreation
        case duplicateLocalIdentifier
        case invalidPendingSource
        var errorDescription: String? {
            switch self {
            case .duplicateIdentifier: "Duplicate task identifiers in Notion."
            case .storageFailure: "Local notes could not be saved."
            case .uncertainCreation: "A task may have been created. Check Notion before retrying."
            case .duplicateLocalIdentifier: "Local notes have duplicate identifiers. Review them before syncing."
            case .invalidPendingSource: "A pending task has no valid Notion source. Review local notes before syncing."
            }
        }
    }
}
