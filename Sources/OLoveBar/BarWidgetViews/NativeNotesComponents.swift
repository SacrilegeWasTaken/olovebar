import AppKit
import Combine

@MainActor
final class NativeNotesHeader: NSView {
    private let model: NotesModel
    private let status = NSTextField(labelWithString: "")
    private let statusIcon = NSImageView()
    private var timer: Timer?

    init(model: NotesModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 32))
        let title = NSTextField(labelWithString: "Notes")
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        title.frame = NSRect(x: 16, y: 6, width: 100, height: 19)
        addSubview(title)
        status.alignment = .right
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.frame = NSRect(x: 115, y: 7, width: 229, height: 17)
        addSubview(status)
        statusIcon.image = NSImage(systemSymbolName: "checkmark.circle", accessibilityDescription: nil)
        statusIcon.contentTintColor = .systemGreen
        statusIcon.frame = NSRect(x: 274, y: 8, width: 14, height: 14)
        addSubview(statusIcon)
        updateStatus()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateStatus() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    isolated deinit { timer?.invalidate() }
    private func updateStatus() {
        status.stringValue = model.notionToken == nil ? "" : model.notionStatus
        statusIcon.isHidden = model.notionToken == nil || model.notionStatus != "Synced"
    }
}

@MainActor
final class NativeNotesWeekView: NSView {
    private let model: NotesModel
    private var timer: Timer?
    private var displayedDay: Date?
    private var targets: [NativeNotesDayTarget] = []
    override var isFlipped: Bool { true }

    init(model: NotesModel) {
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 70))
        redraw()
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.displayedDay != Calendar.current.startOfDay(for: self.model.selectedDate) else { return }
                self.redraw()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    isolated deinit { timer?.invalidate() }

    private func redraw() {
        subviews.forEach { $0.removeFromSuperview() }
        targets.removeAll()
        let month = NSTextField(labelWithString: model.selectedDate.formatted(.dateTime.month(.wide).year()))
        month.font = .systemFont(ofSize: 11)
        month.textColor = .secondaryLabelColor
        month.frame = NSRect(x: 16, y: 0, width: 180, height: 18)
        addSubview(month)
        addNavigation(title: "Today", offset: 0, x: 242, width: 46)
        addNavigation(title: "‹", offset: -1, x: 292, width: 22)
        addNavigation(title: "›", offset: 1, x: 319, width: 22)
        let calendar = Calendar.current
        let selected = calendar.startOfDay(for: model.selectedDate)
        displayedDay = selected
        for offset in -3...3 {
            guard let date = calendar.date(byAdding: .day, value: offset, to: selected) else { continue }
            let index = offset + 3
            let button = NSButton(frame: NSRect(x: 12 + index * 48, y: 23, width: 46, height: 41))
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 8
            let weekday = date.formatted(.dateTime.weekday(.narrow))
            let day = date.formatted(.dateTime.day())
            let text = NSMutableAttributedString(string: weekday + "\n", attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.labelColor])
            text.append(NSAttributedString(string: day, attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor]))
            let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
            text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
            button.attributedTitle = text
            if offset == 0 { button.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor }
            else if calendar.isDateInToday(date) { button.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.2).cgColor }
            let target = NativeNotesDayTarget(model: model, date: date)
            targets.append(target); button.target = target; button.action = #selector(NativeNotesDayTarget.select)
            button.setAccessibilityLabel(date.formatted(date: .complete, time: .omitted))
            addSubview(button)
        }
    }
    private func addNavigation(title: String, offset: Int, x: CGFloat, width: CGFloat) {
        let button = NSButton(title: title, target: nil, action: nil)
        button.isBordered = false
        button.font = .systemFont(ofSize: title == "Today" ? 11 : 18)
        button.frame = NSRect(x: x, y: 0, width: width, height: 20)
        let date = offset == 0 ? Date() : Calendar.current.date(byAdding: .day, value: offset, to: model.selectedDate) ?? model.selectedDate
        let target = NativeNotesDayTarget(model: model, date: date)
        targets.append(target); button.target = target; button.action = #selector(NativeNotesDayTarget.select)
        addSubview(button)
    }
}

@MainActor
private final class NativeNotesDayTarget: NSObject {
    let model: NotesModel
    let date: Date
    init(model: NotesModel, date: Date) { self.model = model; self.date = date }
    @objc func select() { model.selectDate(date) }
}

@MainActor
final class NativeInlineCommentsView: NSView, NSTextFieldDelegate {
    private let session: NotionCommentsSession
    private let stack = NSStackView()
    private let thread = NSStackView()
    private let header = NSButton(title: "Comments", target: nil, action: nil)
    private let refreshButton = NSButton(title: "↻", target: nil, action: nil)
    private let draft = NSTextField()
    private let sendButton = NSButton(title: "↑", target: nil, action: nil)
    private let info = NSTextField(wrappingLabelWithString: "")
    private let review = NSButton(title: "I checked the previous send", target: nil, action: nil)
    private var timer: Timer?
    private var signature = ""
    private var expanded = true
    private var lastRefresh = Date()

    init(session: NotionCommentsSession) {
        self.session = session
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        let bar = NSStackView(); bar.orientation = .horizontal; bar.alignment = .centerY; bar.distribution = .fill
        header.isBordered = false; header.font = .systemFont(ofSize: 12, weight: .semibold)
        header.image = NSImage(systemSymbolName: "bubble.left", accessibilityDescription: nil)
        header.imagePosition = .imageLeading; header.target = self; header.action = #selector(toggleThread)
        refreshButton.isBordered = false; refreshButton.target = self; refreshButton.action = #selector(refresh)
        refreshButton.toolTip = "Refresh comments"
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bar.addArrangedSubview(header); bar.addArrangedSubview(spacer); bar.addArrangedSubview(refreshButton)
        stack.addArrangedSubview(bar); bar.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        thread.orientation = .vertical; thread.alignment = .leading; thread.spacing = 10
        stack.addArrangedSubview(thread); thread.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        info.font = .systemFont(ofSize: 11); info.textColor = .secondaryLabelColor
        stack.addArrangedSubview(info); info.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        review.target = self; review.action = #selector(reviewPrevious); review.font = .systemFont(ofSize: 11)
        stack.addArrangedSubview(review)
        let composer = NSStackView(); composer.orientation = .horizontal; composer.alignment = .centerY; composer.spacing = 6
        draft.placeholderString = "Write a comment…"; draft.font = .systemFont(ofSize: 12)
        draft.bezelStyle = .roundedBezel; draft.delegate = self; draft.target = self; draft.action = #selector(send)
        draft.stringValue = session.draft
        sendButton.isBordered = false; sendButton.image = NSImage(systemSymbolName: "arrow.up.circle", accessibilityDescription: "Send")
        sendButton.imagePosition = .imageOnly; sendButton.contentTintColor = .controlAccentColor
        sendButton.target = self; sendButton.action = #selector(send)
        composer.addArrangedSubview(draft); composer.addArrangedSubview(sendButton)
        stack.addArrangedSubview(composer); composer.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        session.loadCachedAvatars()
        if session.isConnected { session.refresh() }
        updateView()
        let timer = Timer(timeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    isolated deinit { timer?.invalidate() }

    private func tick() {
        if Date().timeIntervalSince(lastRefresh) >= 60 {
            lastRefresh = Date()
            if session.isConnected { session.refresh() }
        }
        updateView()
    }
    private func updateView() {
        header.title = "Comments" + (session.didLoad ? "  \(session.comments.count)" : "") + (expanded ? "  ⌃" : "  ⌄")
        refreshButton.isEnabled = session.isConnected && !session.loading && !session.sending
        sendButton.isEnabled = session.isConnected && !session.loading && !session.sending && !session.deliveryUncertain && session.queuedText == nil && !session.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        review.isHidden = !expanded || !session.deliveryUncertain
        review.isEnabled = session.verifiedForReview && !session.loading && !session.sending
        info.stringValue = session.message ?? (session.queuedText != nil ? "Waiting to send when Notion is reachable" : (!session.isConnected ? "Sync this note with Notion to use comments." : ""))
        info.isHidden = !expanded || info.stringValue.isEmpty
        thread.isHidden = !expanded
        if let composer = draft.superview { composer.isHidden = !expanded }
        if let editor = draft.currentEditor() {
            if editor.string != session.draft { editor.string = session.draft }
        } else if draft.stringValue != session.draft {
            draft.stringValue = session.draft
        }
        let newSignature = session.comments.map { "\($0.id):\($0.text):\($0.authorName ?? ""):\($0.attachmentCount)" }.joined(separator: "|") + "|\(session.avatars.count)|\(session.authorNames.count)|\(session.didLoad)"
        guard signature != newSignature else { return }
        signature = newSignature
        thread.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if session.didLoad && session.comments.isEmpty {
            let empty = NSTextField(labelWithString: "No comments yet.")
            empty.font = .systemFont(ofSize: 11)
            empty.textColor = .secondaryLabelColor
            thread.addArrangedSubview(empty)
        }
        for comment in session.comments {
            let row = NSStackView(); row.orientation = .horizontal; row.alignment = .top; row.spacing = 9
            let avatar = NSImageView(); avatar.translatesAutoresizingMaskIntoConstraints = false
            avatar.widthAnchor.constraint(equalToConstant: 28).isActive = true
            avatar.heightAnchor.constraint(equalToConstant: 28).isActive = true
            avatar.wantsLayer = true; avatar.layer?.cornerRadius = 14; avatar.layer?.masksToBounds = true
            if let id = comment.authorID, let image = session.avatars[id] { avatar.image = image; avatar.imageScaling = .scaleAxesIndependently }
            else {
                avatar.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor
                let letter = NSTextField(labelWithString: String((comment.authorName ?? "?").prefix(1)).uppercased())
                letter.alignment = .center; letter.textColor = .white; letter.frame = NSRect(x: 0, y: 5, width: 28, height: 18); avatar.addSubview(letter)
            }
            let content = NSStackView(); content.orientation = .vertical; content.alignment = .leading; content.spacing = 3
            let resolved = comment.authorName.flatMap { $0.isEmpty ? nil : $0 } ?? comment.authorID.flatMap { session.authorNames[$0] } ?? "Unknown author"
            let author = NSTextField(labelWithString: resolved + "  " + dateString(comment.createdTime))
            author.font = .systemFont(ofSize: 11, weight: .medium); author.textColor = .secondaryLabelColor
            let message = NSTextField(wrappingLabelWithString: comment.text)
            message.font = .systemFont(ofSize: 12); message.isSelectable = true
            content.addArrangedSubview(author); content.addArrangedSubview(message)
            if comment.attachmentCount > 0 {
                let attachment = NSTextField(labelWithString: "Attachments in Notion")
                attachment.font = .systemFont(ofSize: 10); attachment.textColor = .secondaryLabelColor
                content.addArrangedSubview(attachment)
            }
            row.addArrangedSubview(avatar); row.addArrangedSubview(content)
            thread.addArrangedSubview(row); row.widthAnchor.constraint(equalTo: thread.widthAnchor).isActive = true
            message.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
    }
    private func dateString(_ raw: String) -> String {
        let formatter = ISO8601DateFormatter(); formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: raw); formatter.formatOptions = [.withInternetDateTime]
        guard let value = date ?? formatter.date(from: raw) else { return raw }
        return value.formatted(date: Calendar.current.isDateInToday(value) ? .omitted : .abbreviated, time: .shortened)
    }
    func controlTextDidChange(_ notification: Notification) {
        if let editor = draft.currentEditor() { session.draft = editor.string } else { session.draft = draft.stringValue }
        updateView()
    }
    @objc private func send() { session.draft = draft.currentEditor()?.string ?? draft.stringValue; session.send(); updateView() }
    @objc private func refresh() { session.refresh(); updateView() }
    @objc private func reviewPrevious() { session.confirmPreviousSendReviewed(); updateView() }
    @objc private func toggleThread() { expanded.toggle(); updateView() }
}

@MainActor
final class NativeNoteBodyTextView: NSTextView {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        ("Notes" as NSString).draw(at: NSPoint(x: 5, y: 3), withAttributes: [
            .font: font ?? NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.placeholderTextColor
        ])
    }
}

@MainActor
final class NativeCommentCountBadge: NSTextField {
    private let session: NotionCommentsSession
    private var timer: Timer?

    init(session: NotionCommentsSession) {
        self.session = session
        super.init(frame: .zero)
        isBezeled = false; drawsBackground = false; isEditable = false; isSelectable = false
        alignment = .right; font = .systemFont(ofSize: 10); textColor = .secondaryLabelColor
        updateCount()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateCount() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    isolated deinit { timer?.invalidate() }
    private func updateCount() {
        stringValue = session.didLoad && !session.comments.isEmpty ? "◌ \(session.comments.count)" : ""
    }
}
