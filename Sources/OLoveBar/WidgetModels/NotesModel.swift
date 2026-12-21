import Foundation
import SwiftUI
import TOMLKit
import MacroAPI

struct Note: Identifiable, Equatable {
    let id: UUID
    var title: String
    var body: String
    var completed: Bool
    var notionPageID: String? = nil
    var notionSourceID: String? = nil
    var notionEditedTime: String? = nil
    var notionRemoteDate: String? = nil
    var notionDirty: Bool = false
    var notionConflict: Bool = false
    var notionCreatePending: Bool = false
    var notionLocalOnly: Bool = false
    var localSourceID: String? = nil
    var notionPossibleDuplicate: Bool = false
    
    init(id: UUID = UUID(), title: String, body: String = "", completed: Bool = false) {
        self.id = id
        self.title = title
        self.body = body
        self.completed = completed
    }
}

@MainActor
@LogFunctions(.Widgets([.notesModel]))
final class NotesModel: ObservableObject {
    @Published var selectedDate: Date = Date()
    @Published var notes: [String: [Note]] = [:]
    
    let path: String
    var notionToken: String?
    var notionSourceID: String?
    @Published var displayedSourceID: String?
    @Published var notionStatus = "Not connected"
    var notionTask: Task<Void, Never>?
    var notionTimer: Timer?
    var notionGeneration = 0
    var notionNeedsSync = false
    @Published var notionCreateInFlight = Set<UUID>()
    var notesMenuOpen = false
    var notionDebounce: Timer?
    var loadFinished = false
    var loadFailed = false
    @Published private(set) var storageWriteFailed = false
    var notesWritable: Bool { !loadFailed && !storageWriteFailed }
    var pendingSave = false
    var removedWhileLoading = Set<UUID>()
    var deletedNotes: [String: Note] = [:]

    private let dateFormatter: DateFormatter
    private let localSourceOverride: String?
    var localSourceID: String { localSourceOverride ?? Config.shared.notionLocalSourceID }
    private let saveQueue = DispatchQueue(label: "OLoveBar.NotesModel.save", qos: .utility)
    
    init(storageURL: URL? = nil, localSourceID: String? = nil) {
        self.path = (storageURL ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/olovebar/notes.toml")).path
        self.localSourceOverride = localSourceID
        
        self.dateFormatter = DateFormatter()
        self.dateFormatter.dateFormat = "yyyy-MM-dd"
        self.dateFormatter.timeZone = .autoupdatingCurrent
        
        loadAsync()
    }
    
    private func loadAsync() {
        let path = self.path
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            var loadedNotes: [String: [Note]] = [:]
            var loadedDeleted: [String: Note] = [:]
            if FileManager.default.fileExists(atPath: path) {
                do {
                    let content = try String(contentsOfFile: path, encoding: .utf8)
                    let table = try TOMLTable(string: content)
                    if let notesTable = table["notes"]?.table {
                        for (dateKey, value) in notesTable {
                            guard let notesArray = value.array else { continue }
                            var dateNotes: [Note] = []
                            for noteValue in notesArray {
                                guard let noteTable = noteValue.table,
                                      let idString = noteTable["id"]?.string,
                                      let id = UUID(uuidString: idString),
                                      let completed = noteTable["completed"]?.bool else { continue }
                                let title = noteTable["title"]?.string ?? noteTable["text"]?.string ?? ""
                                let body = noteTable["body"]?.string ?? ""
                                var note = Note(id: id, title: title, body: body, completed: completed)
                                note.notionPageID = noteTable["notion_page_id"]?.string
                                note.notionSourceID = noteTable["notion_source_id"]?.string
                                note.notionEditedTime = noteTable["notion_edited_time"]?.string
                                note.notionRemoteDate = noteTable["notion_remote_date"]?.string
                                note.notionDirty = noteTable["notion_dirty"]?.bool ?? false
                                note.notionConflict = noteTable["notion_conflict"]?.bool ?? false
                                note.notionCreatePending = noteTable["notion_create_pending"]?.bool ?? false
                                note.notionLocalOnly = noteTable["notion_local_only"]?.bool ?? false
                                note.localSourceID = noteTable["local_source_id"]?.string
                                note.notionPossibleDuplicate = noteTable["notion_possible_duplicate"]?.bool ?? false
                                dateNotes.append(note)
                            }
                            if !dateNotes.isEmpty {
                                loadedNotes[dateKey] = dateNotes
                            }
                        }
                    }
                    if let deletedTable = table["notion_deleted"]?.table {
                        for (id, value) in deletedTable {
                            guard let data = value.table, let uuid = UUID(uuidString: id),
                                  let sourceID = data["source_id"]?.string else { continue }
                            var note = Note(id: uuid, title: "")
                            note.notionPageID = data["page_id"]?.string
                            note.notionSourceID = sourceID
                            note.notionEditedTime = data["edited_time"]?.string
                            loadedDeleted[id] = note
                        }
                    }
                } catch {
                    // Do not overwrite a file that could not be read.
                    DispatchQueue.main.async { [weak self] in
                        self?.loadFailed = true
                        self?.loadFinished = true
                        self?.notionStatus = "Notes could not be loaded; sync is disabled"
                        self?.warn("Failed to load notes: \(error)")
                    }
                    return
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                for (key, values) in self.notes {
                    var existing = loadedNotes[key] ?? []
                    let ids = Set(values.map(\.id))
                    existing.removeAll { ids.contains($0.id) || self.removedWhileLoading.contains($0.id) }
                    loadedNotes[key] = existing + values
                }
                for key in loadedNotes.keys {
                    loadedNotes[key]?.removeAll { self.removedWhileLoading.contains($0.id) }
                }
                self.notes = loadedNotes
                self.deletedNotes.merge(loadedDeleted) { current, _ in current }
                self.loadFinished = true
                if self.pendingSave { self.pendingSave = false; self.save() }
                self.syncNotion()
                self.info("Loaded \(loadedNotes.count) date entries from \(path)")
            }
        }
    }
    
    var dateString: String {
        dateFormatter.string(from: selectedDate)
    }
    
    func selectDate(_ date: Date) {
        selectedDate = date
    }
    
    func availableDates() -> [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let regular = (-30...10).compactMap { calendar.date(byAdding: .day, value: $0, to: today) }
        let noteDates = notes.keys.compactMap { dateFormatter.date(from: $0) }
        return Array(Set(regular + noteDates)).sorted()
    }

    func todayIndex() -> Int {
        let today = Calendar.current.startOfDay(for: Date())
        return availableDates().firstIndex(of: today) ?? 0
    }

    func notesForSelectedDate() -> [Note] {
        (notes[dateString] ?? []).filter(isVisible)
    }

    func notes(for date: Date) -> [Note] {
        (notes[dateFormatter.string(from: date)] ?? []).filter(isVisible)
    }

    func isVisible(_ note: Note) -> Bool {
        guard let source = displayedSourceID else { return true }
        if let noteSource = note.notionSourceID {
            return Self.sameSource(source, noteSource)
        }
        return Self.sameSource(source, note.localSourceID ?? localSourceID)
    }

    static func sameSource(_ first: String, _ second: String) -> Bool {
        first.replacingOccurrences(of: "-", with: "").lowercased() ==
            second.replacingOccurrences(of: "-", with: "").lowercased()
    }

    func dateKey(for date: Date) -> String {
        dateFormatter.string(from: date)
    }
    
    func notesStatus(for date: Date) -> (hasNotes: Bool, allCompleted: Bool) {
        let key = dateFormatter.string(from: date)
        let dayNotes = (notes[key] ?? []).filter(isVisible)
        guard !dayNotes.isEmpty else {
            return (false, false)
        }
        let allCompleted = dayNotes.allSatisfy { $0.completed }
        return (true, allCompleted)
    }
    
    func addNote(_ title: String) {
        guard notesWritable else { return }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        
        var note = Note(title: trimmed)
        if let source = notionSourceID, notionToken != nil {
            note.notionSourceID = source
            note.notionDirty = true
        }
        var dateNotes = notes[dateString] ?? []
        dateNotes.append(note)
        notes[dateString] = dateNotes
        flushSave()
    }
    
    func toggleNote(id: UUID) {
        guard notesWritable else { return }
        guard var dateNotes = notes[dateString],
              let index = dateNotes.firstIndex(where: { $0.id == id }) else { return }
        
        dateNotes[index].completed.toggle()
        markDirty(&dateNotes[index])
        notes[dateString] = dateNotes
        flushSave()
    }
    
    private var saveTimer: Timer?
    
    func updateNoteTitle(id: UUID, dateKey: String, title: String) -> String? {
        guard notesWritable else { return nil }
        guard var dateNotes = notes[dateKey],
              let index = dateNotes.firstIndex(where: { $0.id == id }) else { return nil }

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentTitle = dateNotes[index].title
        guard !trimmed.isEmpty, trimmed != currentTitle else { return currentTitle }

        dateNotes[index].title = trimmed
        markDirty(&dateNotes[index])
        notes[dateKey] = dateNotes
        flushSave()
        return trimmed
    }

    func updateNoteBody(id: UUID, dateKey: String, body: String, debounceSave: Bool = false) {
        guard notesWritable else { return }
        guard var dateNotes = notes[dateKey],
              let index = dateNotes.firstIndex(where: { $0.id == id }) else { return }
        
        if dateNotes[index].body == body {
            return
        }
        
        dateNotes[index].body = body
        markDirty(&dateNotes[index])
        notes[dateKey] = dateNotes
        
        if debounceSave {
            scheduleSave()
        } else {
            flushSave()
        }
    }
    
    private func scheduleSave() {
        saveTimer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.flushSave() }
        }
        RunLoop.main.add(t, forMode: .common)
        saveTimer = t
    }
    
    func flushSave() {
        saveTimer?.invalidate()
        saveTimer = nil
        save()
        scheduleNotionSync()
    }
    
    func deleteNote(id: UUID) {
        guard notesWritable else { return }
        guard var dateNotes = notes[dateString],
              let index = dateNotes.firstIndex(where: { $0.id == id }) else { return }
        
        let removed = dateNotes.remove(at: index)
        removedWhileLoading.insert(id)
        if removed.notionSourceID != nil && (removed.notionPageID != nil || removed.notionDirty) {
            deletedNotes[id.uuidString] = removed
        }
        if dateNotes.isEmpty {
            notes.removeValue(forKey: dateString)
        } else {
            notes[dateString] = dateNotes
        }
        flushSave()
    }
    
    func save(completion: (@Sendable (Bool) -> Void)? = nil) {
        guard loadFinished else { pendingSave = true; completion?(false); return }
        guard !loadFailed else { completion?(false); return }
        let snapshot = (
            path: path,
            notes: notes,
            deletedNotes: deletedNotes
        )
        
        saveQueue.async { [weak self] in
            let root = TOMLTable()
            let notesTable = TOMLTable()
            
            for (dateKey, dateNotes) in snapshot.notes {
                let noteTables: [TOMLTable] = dateNotes.map { note in
                    let table: TOMLTable = [
                        "id": note.id.uuidString,
                        "title": note.title,
                        "body": note.body,
                        "completed": note.completed,
                        "notion_dirty": note.notionDirty,
                        "notion_conflict": note.notionConflict,
                        "notion_create_pending": note.notionCreatePending,
                        "notion_local_only": note.notionLocalOnly,
                        "notion_possible_duplicate": note.notionPossibleDuplicate
                    ]
                    if let value = note.notionPageID { table["notion_page_id"] = value }
                    if let value = note.localSourceID { table["local_source_id"] = value }
                    if let value = note.notionSourceID { table["notion_source_id"] = value }
                    if let value = note.notionEditedTime { table["notion_edited_time"] = value }
                    if let value = note.notionRemoteDate { table["notion_remote_date"] = value }
                    return table
                }

                let notesArray = TOMLArray(noteTables)
                notesTable[dateKey] = notesArray
            }
            
            root["notes"] = notesTable
            let deletedTable = TOMLTable()
            for (id, note) in snapshot.deletedNotes {
                guard let sourceID = note.notionSourceID else { continue }
                let entry: TOMLTable = ["source_id": sourceID]
                if let pageID = note.notionPageID { entry["page_id"] = pageID }
                if let editedTime = note.notionEditedTime { entry["edited_time"] = editedTime }
                deletedTable[id] = entry
            }
            root["notion_deleted"] = deletedTable
            
            let tomlString = root.convert()
            
            do {
                let dir = (snapshot.path as NSString).deletingLastPathComponent
                if !FileManager.default.fileExists(atPath: dir) {
                    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                }
                
                try tomlString.write(toFile: snapshot.path, atomically: true, encoding: .utf8)
                
                Utilities.info("Notes saved to \(snapshot.path)", module: .Widgets([.notesModel]), file: #file, function: #function, line: #line)
                DispatchQueue.main.async {
                    if self?.storageWriteFailed == true {
                        self?.storageWriteFailed = false
                        self?.notionStatus = "Notes saved"
                    }
                    completion?(true)
                }
            } catch {
                Utilities.warn("Failed to save notes: \(error)", module: .Widgets([.notesModel]), file: #file, function: #function, line: #line)
                DispatchQueue.main.async {
                    self?.storageWriteFailed = true
                    self?.notionStatus = "Notes could not be saved. Retry saving before editing."
                    completion?(false)
                }
            }
        }
    }
}
