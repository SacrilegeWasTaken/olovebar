import AppKit
import Combine
import SwiftUI

@MainActor
final class NotionCommentsWindowController: NSObject, NSWindowDelegate {
    static let shared = NotionCommentsWindowController()
    private var sessions: [UUID: NotionCommentsSession] = [:]
    private var windows: [UUID: NSWindow] = [:]
    private var queueObservers: [UUID: AnyCancellable] = [:]
    private var notesObserver: AnyCancellable?
    private var queueTimer: Timer?
    private weak var backgroundNotes: NotesModel?

    private override init() {}

    func session(noteID: UUID, notesModel: NotesModel) -> NotionCommentsSession {
        if let existing = sessions[noteID] { return existing }
        let session = NotionCommentsSession(noteID: noteID, notesModel: notesModel)
        sessions[noteID] = session
        queueObservers[noteID] = session.$queuedText
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.updateQueueTimer() }
        return session
    }

    func startBackgroundSync(notesModel: NotesModel) {
        guard notesObserver == nil else { return }
        backgroundNotes = notesModel
        notesObserver = notesModel.$notes
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.restoreQueuedSessions() }
    }

    private func restoreQueuedSessions() {
        guard let model = backgroundNotes else { return }
        for note in model.notes.values.joined() where sessions[note.id] == nil {
            if NotionCommentStore(noteID: note.id).load()?.queuedText != nil {
                _ = session(noteID: note.id, notesModel: model)
            }
        }
        updateQueueTimer()
    }

    private func updateQueueTimer() {
        guard sessions.values.contains(where: { $0.queuedText != nil }) else {
            queueTimer?.invalidate()
            queueTimer = nil
            return
        }
        guard queueTimer == nil else { return }
        syncQueued()
        queueTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.syncQueued() }
        }
    }

    private func syncQueued() {
        guard let model = backgroundNotes else { return }
        let existing = Set(model.notes.values.joined().map(\.id))
        for (id, session) in sessions where existing.contains(id) && session.queuedText != nil && session.isConnected {
            session.refresh()
        }
    }

    func show(noteID: UUID, notesModel: NotesModel) {
        if let window = windows[noteID] {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let session = session(noteID: noteID, notesModel: notesModel)
        sessions[noteID] = session
        AccessoryActivation.shared.acquire()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 480),
            styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false
        )
        window.title = "Notion Comments"
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 360, height: 360)
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: NotionCommentsView(session: session))
        windows[noteID] = window
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        session.refresh()
    }

    func windowWillClose(_ notification: Notification) {
        guard let closed = notification.object as? NSWindow,
              let id = windows.first(where: { $0.value === closed })?.key else { return }
        windows[id] = nil
        AccessoryActivation.shared.release()
    }
}

@MainActor
final class NotionCommentsSession: ObservableObject {
    @Published var draft = "" { didSet { persist() } }
    @Published private(set) var comments: [NotionComment] = []
    @Published private(set) var loading = false
    @Published private(set) var sending = false
    @Published private(set) var message: String?
    @Published private(set) var deliveryUncertain = false
    @Published private(set) var verifiedForReview = false
    @Published private(set) var isConnected = false
    @Published private(set) var didLoad = false
    @Published private(set) var queuedText: String?
    private var queuedTarget: CommentTarget?
    @Published private(set) var avatars: [String: NSImage] = [:]
    @Published private(set) var authorNames: [String: String] = [:]
    private var authorAttempts: [String: Date] = [:]

    private let noteID: UUID
    private let store: NotionCommentStore
    private let networkSession: URLSession
    private var cachedTarget: CommentTarget?
    private var restoredState = false
    private let notesModel: NotesModel
    private var generation = 0
    private var displayedContext: Context?
    private var uncertainTarget: Target?
    private var observation: AnyCancellable?

    init(noteID: UUID, notesModel: NotesModel, storageDirectory: URL? = nil, networkSession: URLSession = .shared) {
        self.noteID = noteID
        self.notesModel = notesModel
        self.store = NotionCommentStore(noteID: noteID, directory: storageDirectory)
        self.networkSession = networkSession
        if let saved = store.load() {
            draft = saved.draft
            cachedTarget = saved.cachedTarget
            comments = saved.comments
            uncertainTarget = saved.uncertainTarget
            queuedTarget = saved.queuedTarget
            queuedText = saved.queuedText
            deliveryUncertain = saved.uncertainTarget != nil
            didLoad = saved.cachedTarget != nil
        }
        restoredState = true
        self.observation = notesModel.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcileConnection() }
        reconcileConnection()
    }

    var noteTitle: String {
        notesModel.notes.values.joined().first { $0.id == noteID }?.title ?? "Note"
    }

    private struct Context: Equatable {
        let token: String
        let sourceID: String
        let pageID: String

        var target: Target {
            Target(sourceID: sourceID.lowercased(), pageID: pageID.lowercased())
        }
    }

    private typealias Target = CommentTarget

    private func context() -> Context? {
        guard let token = notesModel.notionToken, let source = notesModel.notionSourceID,
              let note = notesModel.notes.values.joined().first(where: { $0.id == noteID }),
              let page = note.notionPageID, note.notionSourceID == source else { return nil }
        return Context(token: token, sourceID: source, pageID: page)
    }

    private func reconcileConnection() {
        let current = context()
        isConnected = current != nil
        if displayedContext == nil, let current, cachedTarget != current.target {
            comments = []
            didLoad = false
            cachedTarget = nil
        }
        guard let displayedContext, displayedContext != current else { return }
        self.displayedContext = nil
        comments = []
        didLoad = false
        if sending || deliveryUncertain {
            message = "The previous send may have succeeded on the original page. Switch back to that note and source and refresh before retrying."
        } else {
            message = "The Notion connection or note changed. Refresh to see comments."
        }
    }

    func refresh() {
        guard !loading, !sending else { return }
        guard let context = context() else {
            generation += 1
            displayedContext = nil
            comments = []
            didLoad = false
            message = deliveryUncertain
                ? "The previous send may have succeeded. Reconnect the original note and source and refresh before retrying."
                : "Connect Notion and sync this note before viewing comments."
            return
        }
        generation += 1
        displayedContext = context
        let currentGeneration = generation
        loading = true
        verifiedForReview = false
        message = nil
        Task {
            do {
                let client = NotionClient(token: context.token, dataSourceID: context.sourceID, session: networkSession)
                let fetched = try await client.listComments(pageID: context.pageID)
                guard generation == currentGeneration else { return }
                loading = false
                guard self.context() == context else {
                    comments = []
                    message = "The Notion connection or note changed. Reopen this window to refresh."
                    return
                }
                comments = fetched
                cachedTarget = context.target
                didLoad = true
                verifiedForReview = true
                persist()
                if deliveryUncertain {
                    message = uncertainTarget == context.target
                        ? "Check this conversation in Notion before allowing another send; the previous comment may have been delivered."
                        : "The previous send may have succeeded on the original page. Switch back to that note and source before retrying."
                }
                if queuedTarget == context.target && !deliveryUncertain {
                    await sendQueued(context: context)
                }
                await loadAuthors(for: fetched, context: context)
            } catch {
                guard generation == currentGeneration else { return }
                loading = false
                guard self.context() == context else {
                    comments = []
                    message = "The Notion connection or note changed."
                    return
                }
                message = queuedText != nil
                    ? "Comment queued. It will be sent when Notion is reachable."
                    : Self.errorMessage(error, sending: false)
                if deliveryUncertain && uncertainTarget != context.target {
                    message = (message ?? "Could not load comments.") + " The previous send may have succeeded on the original page; return to it before retrying."
                }
            }
        }
    }

    func send() {
        guard !loading, !sending, !deliveryUncertain, queuedText == nil else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let context = context() else {
            message = "Connect Notion and sync this note before sending a comment."
            return
        }
        queuedTarget = context.target
        queuedText = text
        guard persist() else { queuedTarget = nil; queuedText = nil; return }
        message = "Comment queued. Waiting for Notion…"
        refresh()
    }

    private func sendQueued(context: Context) async {
        guard !sending, !deliveryUncertain, queuedTarget == context.target,
              let text = queuedText, self.context() == context else { return }
        queuedTarget = nil
        queuedText = nil
        uncertainTarget = context.target
        deliveryUncertain = true
        guard persist() else {
            queuedTarget = context.target
            queuedText = text
            uncertainTarget = nil
            deliveryUncertain = false
            return
        }
        sending = true
        let currentGeneration = generation
        do {
            let client = NotionClient(token: context.token, dataSourceID: context.sourceID, session: networkSession)
            let comment = try await client.createComment(pageID: context.pageID, text: text)
            guard generation == currentGeneration else { return }
            sending = false
            guard self.context() == context else {
                message = "The connection changed during sending. Check the original Notion page before retrying."
                return
            }
            if didLoad && !comments.contains(where: { $0.id == comment.id }) { comments.append(comment) }
            uncertainTarget = nil
            deliveryUncertain = false
            if draft.trimmingCharacters(in: .whitespacesAndNewlines) == text { draft = "" }
            persist()
            message = nil
        } catch {
            guard generation == currentGeneration else { return }
            sending = false
            guard self.context() == context else {
                message = "The connection changed during sending. Check the original Notion page before retrying."
                return
            }
            if case NotionClientError.commentDeliveryUncertain = error {
                deliveryUncertain = true
                uncertainTarget = context.target
            } else {
                deliveryUncertain = false
                uncertainTarget = nil
            }
            persist()
            message = Self.errorMessage(error, sending: true)
        }
    }

    private func loadAuthors(for comments: [NotionComment], context: Context) async {
        let ids = Set(comments.compactMap(\.authorID))
        let client = NotionClient(token: context.token, dataSourceID: context.sourceID, session: networkSession)
        for id in ids {
            guard self.context() == context else { return }
            if let cached = NotionAvatarCache.shared.cached(id: id) { avatars[id] = cached }
            if let last = authorAttempts[id], Date().timeIntervalSince(last) < 300 { continue }
            authorAttempts[id] = Date()
            guard let author = try? await client.fetchCommentAuthor(id: id), self.context() == context else { continue }
            if let name = author.name, !name.isEmpty { authorNames[id] = name }
            if let url = author.avatarURL, let image = await NotionAvatarCache.shared.update(id: id, url: url),
               self.context() == context { avatars[id] = image }
        }
    }

    func loadCachedAvatars() {
        for id in Set(comments.compactMap(\.authorID)) {
            if let image = NotionAvatarCache.shared.cached(id: id) { avatars[id] = image }
        }
    }

    @discardableResult
    private func persist() -> Bool {
        guard restoredState else { return true }
        do {
            try store.save(SavedCommentState(
                draft: draft, cachedTarget: cachedTarget, comments: comments, uncertainTarget: uncertainTarget,
                queuedTarget: queuedTarget, queuedText: queuedText
            ))
            return true
        } catch {
            message = "Could not save comments locally. Check storage permissions."
            return false
        }
    }

    func confirmPreviousSendReviewed() {
        guard !sending, !loading, verifiedForReview, let current = context(), uncertainTarget == current.target else { return }
        uncertainTarget = nil
        deliveryUncertain = false
        guard persist() else { uncertainTarget = current.target; deliveryUncertain = true; return }
        message = "Previous send reviewed. You can now send the draft if needed."
    }

    private static func errorMessage(_ error: Error, sending: Bool) -> String {
        if case NotionClientError.commentAccessDenied = error {
            return "Enable Read comments and Insert comments for this integration in Notion."
        }
        if case NotionClientError.commentDeliveryUncertain = error {
            return "The comment may have been sent. Refresh and check Notion before retrying; your draft is kept."
        }
        if let clientError = error as? NotionClientError {
            return clientError.localizedDescription
        }
        return sending ? "Could not send the comment. Your draft is kept." : "Could not load comments. Check the connection and retry."
    }
}

private struct NotionCommentsView: View {
    @ObservedObject var session: NotionCommentsSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "text.bubble.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .frame(width: 36, height: 36)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.noteTitle).font(.headline).lineLimit(2)
                    Text("Notion comments").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: session.refresh) {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Refresh comments")
                .disabled(session.loading || session.sending)
            }
            .padding(18)
            Divider()

            if session.loading {
                ProgressView("Loading comments…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !session.didLoad || session.comments.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 30, weight: .light))
                    Text(session.didLoad ? "No comments yet" : "Comments not loaded")
                        .font(.headline)
                    Text(session.didLoad ? "Start the conversation below." : "Refresh to load comments from Notion.")
                        .font(.caption)
                }
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        ForEach(session.comments) { comment in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: "person.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 28, height: 28)
                                    .background(.quaternary, in: Circle())
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack(alignment: .firstTextBaseline) {
                                        Text(comment.authorName.flatMap { $0.isEmpty ? nil : $0 } ?? "Unknown author")
                                            .font(.subheadline.weight(.semibold))
                                        Spacer()
                                        Text(displayDate(comment.createdTime))
                                            .font(.caption2).foregroundStyle(.secondary)
                                    }
                                    if !comment.text.isEmpty {
                                        Text(comment.text).font(.body).textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    if comment.attachmentCount > 0 {
                                        Label(comment.attachmentCount == 1 ? "Attachment" : "Attachments (\(comment.attachmentCount))", systemImage: "paperclip")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                    .padding(18)
                }
            }
            if let message = session.message {
                Label(message, systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.bottom, 10)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("New comment").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                TextEditor(text: $session.draft)
                    .font(.body)
                    .frame(minHeight: 60, idealHeight: 80, maxHeight: 100)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    .disabled(session.sending)
                HStack {
                    Spacer()
                    Button(session.sending ? "Sending…" : "Send") { session.send() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!session.isConnected || session.loading || session.sending || session.deliveryUncertain || session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
        }
        .frame(minWidth: 360, minHeight: 360)
    }

    private func displayDate(_ value: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fractionalDate = formatter.date(from: value)
        formatter.formatOptions = [.withInternetDateTime]
        guard let date = fractionalDate ?? formatter.date(from: value) else { return value }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
