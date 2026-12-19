import AppKit
import SwiftUI

struct NotesPanelView: View {
    @ObservedObject var model: NotesModel
    @State private var newTitle = ""
    @State private var expanded: UUID?

    private var days: [Date] {
        (-3...3).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: model.selectedDate) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Notes").font(.system(size: 14, weight: .semibold))
                Spacer()
                if model.notionToken != nil {
                    HStack(spacing: 5) {
                        if model.notionStatus == "Synced" {
                            Image(systemName: "checkmark.circle").foregroundStyle(.green)
                        }
                        Text(model.notionStatus).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .font(.caption)
                }
            }
            HStack {
                Text(model.selectedDate, format: .dateTime.month(.wide).year())
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Today") { model.selectDate(Date()) }.buttonStyle(.borderless)
                Button { shiftDay(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless).accessibilityLabel("Previous day")
                Button { shiftDay(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless).accessibilityLabel("Next day")
            }
            HStack(spacing: 2) {
                ForEach(days, id: \.self) { date in
                    Button { model.selectDate(date); expanded = nil } label: {
                        VStack(spacing: 2) {
                            Text(date, format: .dateTime.weekday(.narrow)).font(.system(size: 9))
                            Text(date, format: .dateTime.day()).font(.system(size: 12, weight: .medium))
                        }
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if Calendar.current.isDate(date, inSameDayAs: model.selectedDate) {
                                RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.7))
                            } else if Calendar.current.isDateInToday(date) {
                                RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.2))
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                }
            }
            Divider()
            if !model.loadFinished {
                Text("Loading notes…").foregroundStyle(.secondary).frame(maxHeight: .infinity)
            } else if !model.notesWritable {
                VStack(alignment: .leading) {
                    Text("Notes could not be loaded or saved.").foregroundStyle(.secondary)
                    if !model.loadFailed { Button("Retry Saving") { model.save() } }
                }.frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if model.notesForSelectedDate().isEmpty {
                            Text("No notes for this day").font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 70)
                        }
                        ForEach(model.notesForSelectedDate()) { note in
                            NotePanelRow(note: note, dateKey: model.dateString, model: model,
                                         expanded: expanded == note.id) {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    expanded = expanded == note.id ? nil : note.id
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack(spacing: 8) {
                Image(systemName: "plus").foregroundStyle(.secondary)
                TextField("Add a note…", text: $newTitle)
                    .textFieldStyle(.plain)
                    .onSubmit(addNote)
                Button(action: addNote) { Image(systemName: "arrow.up.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.notesWritable)
            }
            .padding(.horizontal, 12).padding(.vertical, 11)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
            .disabled(!model.loadFinished || !model.notesWritable)
        }
        .padding(16)
        .frame(width: 360, height: 430)
        .onAppear { model.selectDate(Date()); model.beginNotesEditing() }
        .onDisappear { model.flushSave(); model.endNotesEditing() }
    }

    private func shiftDay(_ offset: Int) {
        if let date = Calendar.current.date(byAdding: .day, value: offset, to: model.selectedDate) {
            model.selectDate(date)
            expanded = nil
        }
    }
    private func addNote() {
        guard !newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        model.addNote(newTitle)
        newTitle = ""
    }
}

private struct NotePanelRow: View {
    let note: Note
    let dateKey: String
    @ObservedObject var model: NotesModel
    let expanded: Bool
    let toggle: () -> Void
    @State private var title = ""
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { model.toggleNote(id: note.id) } label: {
                    Image(systemName: note.completed ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14))
                }.buttonStyle(.plain).foregroundStyle(note.completed ? Color.accentColor : .secondary)
                if expanded {
                    TextField("Note title", text: $title)
                        .textFieldStyle(.plain).font(.system(size: 14, weight: .semibold))
                        .focused($titleFocused).onSubmit(saveTitle)
                        .onChange(of: titleFocused) { _, focused in if !focused { saveTitle() } }
                } else {
                    Button(action: toggle) {
                        Text(note.title).strikethrough(note.completed).lineLimit(2)
                            .font(.system(size: 14))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }.buttonStyle(.plain)
                    CommentCountView(session: NotionCommentsWindowController.shared.session(noteID: note.id, notesModel: model))
                }
                Button(action: toggle) { Image(systemName: expanded ? "chevron.up" : "chevron.down") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel(expanded ? "Collapse note" : "Expand note")
                if expanded {
                    Menu {
                        Button("Delete Note", role: .destructive) { model.deleteNote(id: note.id) }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).fixedSize()
                        .help("Note actions")
                }
            }
            .padding(.vertical, 13)
            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Notes", text: Binding(get: { note.body }, set: {
                        model.updateNoteBody(id: note.id, dateKey: dateKey, body: $0, debounceSave: true)
                    }), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .lineLimit(1...8)
                    .accessibilityLabel("Notes")
                    Divider()
                    InlineCommentsView(session: NotionCommentsWindowController.shared.session(noteID: note.id, notesModel: model))
                }
                .padding(.leading, 24)
                .padding(.bottom, 16)
            }
            Divider()
        }
        .onAppear { title = note.title }
        .onChange(of: note.title) { _, value in if !titleFocused { title = value } }
        .onChange(of: expanded) { _, value in if !value { saveTitle() } }
        .onDisappear { saveTitle() }
    }

    private func saveTitle() {
        if let saved = model.updateNoteTitle(id: note.id, dateKey: dateKey, title: title) { title = saved }
    }
}

private struct CommentCountView: View {
    @ObservedObject var session: NotionCommentsSession

    var body: some View {
        if session.didLoad && !session.comments.isEmpty {
            Label("\(session.comments.count)", systemImage: "bubble.left")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

private struct InlineCommentsView: View {
    @ObservedObject var session: NotionCommentsSession
    @State private var isExpanded = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "bubble.left")
                        Text("Comments")
                        if session.didLoad {
                            Text("\(session.comments.count)").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .font(.system(size: 12, weight: .medium))
                .accessibilityLabel(isExpanded ? "Collapse comments" : "Expand comments")
                if session.loading || session.sending { ProgressView().controlSize(.small) }
                Button { session.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
                    .disabled(session.loading || session.sending || !session.isConnected)
                    .help("Refresh comments")
            }
            if isExpanded {
                thread
            }
        }
        .onAppear {
            session.loadCachedAvatars()
            if session.isConnected { session.refresh() }
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard !Task.isCancelled else { return }
                if session.isConnected { session.refresh() }
            }
        }
    }

    private var thread: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !session.isConnected {
                Text("Sync this note with Notion to use comments.").font(.caption).foregroundStyle(.secondary)
            } else if session.didLoad && session.comments.isEmpty {
                Text("No comments yet.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(session.comments) { comment in
                HStack(alignment: .top, spacing: 9) {
                    avatar(for: comment)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 7) {
                            Text(authorName(for: comment))
                                .font(.system(size: 11, weight: .medium))
                            Text(commentDate(comment.createdTime)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        if !comment.text.isEmpty {
                            Text(comment.text).font(.system(size: 13)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if comment.attachmentCount > 0 {
                            Label("Attachments in Notion", systemImage: "paperclip").font(.caption2).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let message = session.message {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if session.queuedText != nil {
                Label("Waiting to send when Notion is reachable", systemImage: "clock")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if session.deliveryUncertain {
                Button("I checked the previous send") { session.confirmPreviousSendReviewed() }
                    .disabled(session.loading || session.sending || !session.verifiedForReview || !session.isConnected)
                    .help("Check the original Notion conversation before allowing another send")
            }
            HStack(spacing: 8) {
                TextField("Write a comment…", text: $session.draft, axis: .vertical)
                    .textFieldStyle(.plain).font(.system(size: 13))
                    .lineLimit(1...3).onSubmit { session.send() }
                Spacer()
                Button { session.send() } label: { Image(systemName: "arrow.up.circle") }
                    .buttonStyle(.plain).font(.system(size: 17, weight: .medium)).foregroundStyle(Color.accentColor)
                    .disabled(!session.isConnected || session.loading || session.sending || session.deliveryUncertain || session.queuedText != nil || session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    @ViewBuilder
    private func avatar(for comment: NotionComment) -> some View {
        if let id = comment.authorID, let image = session.avatars[id] {
            Image(nsImage: image).resizable().scaledToFill()
                .frame(width: 28, height: 28).clipShape(Circle())
        } else {
            Text(avatarInitial(authorName(for: comment)))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 28, height: 28)
                .background(avatarColor(comment.authorID ?? comment.authorName ?? ""), in: Circle())
        }
    }

    private func authorName(for comment: NotionComment) -> String {
        if let name = comment.authorName, !name.isEmpty { return name }
        if let id = comment.authorID, let name = session.authorNames[id] { return name }
        return "Unknown author"
    }

    private func avatarInitial(_ name: String?) -> String {
        let cleaned = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return cleaned.first.map { String($0).uppercased() } ?? "?"
    }

    private func avatarColor(_ identifier: String) -> Color {
        let colors: [Color] = [.init(red: 0.29, green: 0.36, blue: 0.48),
                               .init(red: 0.34, green: 0.28, blue: 0.40),
                               .init(red: 0.27, green: 0.39, blue: 0.37),
                               .init(red: 0.43, green: 0.32, blue: 0.32)]
        let index = identifier.utf8.reduce(0) { ($0 &+ Int($1)) % colors.count }
        return colors[index]
    }

    private func commentDate(_ raw: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: raw)
        formatter.formatOptions = [.withInternetDateTime]
        guard let value = date ?? formatter.date(from: raw) else { return raw }
        return value.formatted(date: Calendar.current.isDateInToday(value) ? .omitted : .abbreviated, time: .shortened)
    }
}
