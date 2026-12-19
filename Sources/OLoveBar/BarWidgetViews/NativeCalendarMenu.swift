import AppKit
import EventKit

@MainActor
enum NativeCalendarMenu {
    static func make(model: CalendarModel) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let item = NSMenuItem()
        item.view = NativeCalendarMenuView(model: model, menu: menu)
        menu.addItem(item)
        return menu
    }
}

@MainActor
private final class NativeCalendarMenuView: NSView {
    private let model: CalendarModel
    private weak var hostingMenu: NSMenu?
    private let month = NSTextField(labelWithString: "")
    private var days: [NSButton] = []
    private let scroll = NSScrollView()
    private let connect = NSButton(title: "", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
    private var timer: Timer?
    private var displayedDay: Date?
    private var snapshot: Snapshot?
    override var isFlipped: Bool { true }

    private struct Snapshot: Equatable {
        let authorization: EKAuthorizationStatus?
        let unavailable: Bool
        let loading: Bool
        let requestInProgress: Bool
        let events: [CalendarAgendaEvent]
        let calendars: [CalendarChoice]
        let creating: Bool
        let creationError: String?
    }

    init(model: CalendarModel, menu: NSMenu) {
        self.model = model
        self.hostingMenu = menu
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 320))
        let title = label("Calendar", size: 14, weight: .semibold)
        title.frame = NSRect(x: 16, y: 10, width: 125, height: 20)
        addSubview(title)
        month.font = .systemFont(ofSize: 11)
        month.textColor = .secondaryLabelColor
        month.frame = NSRect(x: 16, y: 37, width: 180, height: 18)
        addSubview(month)
        addNav(title: "Today", tag: 0, x: 242, width: 46)
        addNav(title: "‹", tag: -1, x: 292, width: 22)
        addNav(title: "›", tag: 1, x: 319, width: 22)
        for index in 0..<7 {
            let button = NSButton(frame: NSRect(x: 12 + index * 48, y: 60, width: 46, height: 41))
            button.isBordered = false
            button.wantsLayer = true
            button.layer?.cornerRadius = 8
            button.tag = index - 3
            button.target = self
            button.action = #selector(selectDay(_:))
            addSubview(button)
            days.append(button)
        }
        let divider = NSBox(frame: NSRect(x: 16, y: 109, width: 328, height: 1))
        divider.boxType = .separator
        addSubview(divider)
        scroll.frame = NSRect(x: 16, y: 118, width: 328, height: 140)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        addSubview(scroll)
        connect.frame = NSRect(x: 16, y: 136, width: 220, height: 24)
        connect.isBordered = false
        connect.alignment = .left
        connect.target = self
        connect.action = #selector(connectCalendar)
        addSubview(connect)
        status.font = .systemFont(ofSize: 10)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.frame = NSRect(x: 16, y: 263, width: 328, height: 16)
        addSubview(status)
        let bottom = NSBox(frame: NSRect(x: 16, y: 283, width: 328, height: 1))
        bottom.boxType = .separator
        addSubview(bottom)
        let open = NSButton(title: "Open Calendar", target: self, action: #selector(openCalendar))
        open.isBordered = false
        open.frame = NSRect(x: 16, y: 289, width: 105, height: 24)
        addSubview(open)
        updateView()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateView() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    isolated deinit { timer?.invalidate() }

    private func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: size, weight: weight)
        label.lineBreakMode = .byTruncatingTail
        return label
    }

    private func addNav(title: String, tag: Int, x: CGFloat, width: CGFloat) {
        let button = NSButton(title: title, target: self, action: #selector(navigate(_:)))
        button.isBordered = false
        button.font = .systemFont(ofSize: title == "Today" ? 11 : 18)
        button.tag = tag
        button.frame = NSRect(x: x, y: 36, width: width, height: 20)
        button.setAccessibilityLabel(tag == 0 ? "Today" : tag < 0 ? "Previous day" : "Next day")
        addSubview(button)
    }

    private func updateView() {
        let selected = Calendar.current.startOfDay(for: model.selectedDay)
        if displayedDay != selected {
            displayedDay = selected
            month.stringValue = selected.formatted(.dateTime.month(.wide).year())
            for (index, button) in days.enumerated() {
                guard let date = Calendar.current.date(byAdding: .day, value: index - 3, to: selected) else { continue }
                let text = NSMutableAttributedString(string: date.formatted(.dateTime.weekday(.narrow)) + "\n", attributes: [.font: NSFont.systemFont(ofSize: 9), .foregroundColor: NSColor.labelColor])
                text.append(NSAttributedString(string: date.formatted(.dateTime.day()), attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.labelColor]))
                let paragraph = NSMutableParagraphStyle(); paragraph.alignment = .center
                text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
                button.attributedTitle = text
                button.layer?.backgroundColor = index == 3 ? NSColor.controlAccentColor.withAlphaComponent(0.7).cgColor : Calendar.current.isDateInToday(date) ? NSColor.controlAccentColor.withAlphaComponent(0.2).cgColor : NSColor.clear.cgColor
                button.setAccessibilityLabel(date.formatted(date: .complete, time: .omitted))
            }
        }
        let current = Snapshot(authorization: model.authorization, unavailable: model.serviceUnavailable,
                               loading: model.agendaLoading, requestInProgress: model.requestInProgress,
                               events: model.dayEvents, calendars: model.calendars,
                               creating: model.isCreating, creationError: model.creationError)
        guard snapshot != current else { return }
        snapshot = current
        connect.isHidden = model.authorization == nil || model.authorization == .fullAccess || model.serviceUnavailable
        connect.isEnabled = !model.requestInProgress
        connect.title = model.authorization == .notDetermined ? "Connect Calendar" : "Calendar Privacy Settings"
        status.stringValue = ""
        updateAgenda()
    }

    private func updateAgenda() {
        let document = NativeCalendarDocument(frame: NSRect(x: 0, y: 0, width: 310, height: 140))
        let message: String?
        if model.serviceUnavailable { message = "Calendar is unavailable." }
        else if model.authorization == nil || model.agendaLoading { message = "Loading calendar…" }
        else if model.authorization != .fullAccess { message = "Allow access to see your events." }
        else if model.dayEvents.isEmpty { message = "No events for this day." }
        else { message = nil }
        if let message {
            let text = label(message, size: 12)
            text.textColor = .secondaryLabelColor
            text.frame = NSRect(x: 0, y: 0, width: 305, height: 20)
            document.addSubview(text)
        } else {
            var y: CGFloat = 0
            for event in model.dayEvents {
                let time = label(event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened), size: 11)
                time.textColor = .secondaryLabelColor
                time.frame = NSRect(x: 0, y: y, width: 65, height: 18)
                document.addSubview(time)
                let title = NSTextField(wrappingLabelWithString: event.title)
                title.font = .systemFont(ofSize: 12, weight: .medium)
                title.maximumNumberOfLines = 0
                let height = max(18, ceil((event.title as NSString).boundingRect(
                    with: NSSize(width: 228, height: CGFloat.greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium)]
                ).height) + 2)
                title.frame = NSRect(x: 73, y: y, width: 228, height: height)
                document.addSubview(title)
                let source = label(event.calendarName, size: 10)
                source.textColor = .secondaryLabelColor
                source.frame = NSRect(x: 73, y: y + height + 1, width: 228, height: 16)
                document.addSubview(source)
                y += height + 24
            }
            document.frame.size.height = max(140, y)
        }
        scroll.documentView = document
    }

    @objc private func navigate(_ sender: NSButton) {
        let date = sender.tag == 0 ? Date() : Calendar.current.date(byAdding: .day, value: sender.tag, to: model.selectedDay) ?? model.selectedDay
        model.selectDay(date)
        updateView()
    }
    @objc private func selectDay(_ sender: NSButton) {
        if let date = Calendar.current.date(byAdding: .day, value: sender.tag, to: model.selectedDay) {
            model.selectDay(date)
            updateView()
        }
    }
    @objc private func connectCalendar() { model.activate() }
    @objc private func openCalendar() { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app")) }

}

private final class NativeCalendarDocument: NSView {
    override var isFlipped: Bool { true }
}
