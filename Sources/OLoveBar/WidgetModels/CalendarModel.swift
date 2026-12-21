import AppKit
import Combine
import EventKit

struct CalendarEvent: Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let url: URL?
}

struct CalendarAgendaEvent: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let calendarName: String
}

struct CalendarChoice: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
}

private final class CalendarStore: @unchecked Sendable {
    let queue = DispatchQueue(label: "OLoveBar.Calendar", qos: .utility)
    lazy var store = EKEventStore()
}

private func eventLink(_ event: EKEvent) -> URL? {
    func isWebURL(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
    }
    if let url = event.url, isWebURL(url) { return url }
    guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
    for text in [event.location, event.notes].compactMap({ $0 }) {
        let matches = detector.matches(in: text, range: NSRange(text.startIndex..., in: text))
        if let url = matches.compactMap(\.url).first(where: isWebURL) { return url }
    }
    return nil
}

@MainActor
final class CalendarModel: ObservableObject {
    @Published private(set) var event: CalendarEvent?
    @Published private(set) var upcomingEvents: [CalendarEvent] = []
    @Published private(set) var authorization: EKAuthorizationStatus?
    @Published private(set) var requestInProgress = false
    @Published private(set) var serviceUnavailable = false
    @Published private(set) var todayHasEvents = false
    @Published private(set) var selectedDay = Calendar.current.startOfDay(for: Date())
    @Published private(set) var dayEvents: [CalendarAgendaEvent] = []
    @Published private(set) var calendars: [CalendarChoice] = []
    @Published private(set) var agendaLoading = true
    @Published private(set) var isCreating = false
    @Published private(set) var creationError: String?

    private let calendar = CalendarStore()
    private var observers = Set<AnyCancellable>()
    private var refreshTask: Task<Void, Never>?
    private var refreshInProgress = false
    private var refreshPending = false
    private var refreshGeneration = 0
    private var selectedDayGeneration = 0
    private var todayGeneration = 0
    private var observedToday = Calendar.current.startOfDay(for: Date())

    init() {
        NotificationCenter.default.publisher(for: .EKEventStoreChanged)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observers)
        NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
            .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                let wasToday = self.selectedDay == self.observedToday
                self.observedToday = Calendar.current.startOfDay(for: Date())
                self.todayHasEvents = false
                self.todayGeneration += 1
                self.selectedDay = wasToday ? self.observedToday : Calendar.current.startOfDay(for: self.selectedDay)
                self.selectedDayGeneration += 1
                self.dayEvents = []
                self.agendaLoading = true
                self.refresh()
            }
            .store(in: &observers)
        refresh()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    deinit { refreshTask?.cancel() }

    func activate() {
        guard let authorization else { return }
        switch authorization {
        case .notDetermined:
            guard !requestInProgress else { return }
            requestInProgress = true
            let calendar = self.calendar
            calendar.queue.async { [weak self] in
                calendar.store.requestFullAccessToEvents { [weak self] _, _ in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.requestInProgress = false
                        self.refresh()
                    }
                }
            }
        case .fullAccess:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
        default:
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") {
                NSWorkspace.shared.open(url)
            }
        }
    }

    func selectDay(_ date: Date) {
        let day = Calendar.current.startOfDay(for: date)
        guard selectedDay != day else { return }
        selectedDay = day
        selectedDayGeneration += 1
        dayEvents = []
        agendaLoading = true
        refresh()
    }

    func clearCreationError() {
        creationError = nil
    }

    func createEvent(title: String, start: Date, end: Date, calendarID: String) {
        guard !isCreating else { return }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            creationError = "Enter an event title."
            return
        }
        guard end > start else {
            creationError = "The event must end after it starts."
            return
        }
        guard authorization == .fullAccess else {
            creationError = "Calendar access is required to create an event."
            return
        }
        guard !calendarID.isEmpty else {
            creationError = "Choose a calendar."
            return
        }
        creationError = nil
        isCreating = true
        let calendar = self.calendar
        calendar.queue.async { [weak self] in
            let errorMessage: String?
            if EKEventStore.authorizationStatus(for: .event) != .fullAccess {
                errorMessage = "Calendar access is required to create an event."
            } else if let target = calendar.store.calendar(withIdentifier: calendarID), target.allowsContentModifications {
                let event = EKEvent(eventStore: calendar.store)
                event.calendar = target
                event.title = title
                event.startDate = start
                event.endDate = end
                do {
                    try calendar.store.save(event, span: .thisEvent, commit: true)
                    errorMessage = nil
                } catch {
                    errorMessage = "Could not save the event: \(error.localizedDescription)"
                }
            } else {
                errorMessage = "The selected calendar is no longer available for editing."
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.creationError = errorMessage
                self.isCreating = false
                if errorMessage == nil { self.refresh() }
            }
        }
    }

    func refresh() {
        guard !refreshInProgress else {
            refreshPending = true
            return
        }
        refreshInProgress = true
        refreshGeneration += 1
        let generation = refreshGeneration
        let dayGeneration = selectedDayGeneration
        let currentTodayGeneration = todayGeneration
        let day = selectedDay
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            guard let self, self.refreshInProgress, self.refreshGeneration == generation else { return }
            self.serviceUnavailable = true
            self.agendaLoading = false
        }
        let calendar = self.calendar
        calendar.queue.async { [weak self] in
            let status = EKEventStore.authorizationStatus(for: .event)
            var next: CalendarEvent?
            var upcoming: [CalendarEvent] = []
            var hasToday = false
            var agenda: [CalendarAgendaEvent] = []
            var writableCalendars: [CalendarChoice] = []
            if status == .fullAccess {
                let now = Date()
                let systemCalendar = Calendar.current
                let today = systemCalendar.startOfDay(for: now)
                let tomorrow = systemCalendar.date(byAdding: .day, value: 1, to: today) ?? today
                let selectedEnd = systemCalendar.date(byAdding: .day, value: 1, to: day) ?? day
                let horizon = systemCalendar.date(byAdding: .day, value: 7, to: now) ?? now
                let store = calendar.store
                let todayPredicate = store.predicateForEvents(withStart: today, end: tomorrow, calendars: nil)
                hasToday = store.events(matching: todayPredicate).contains { $0.status != .canceled }
                let dayPredicate = store.predicateForEvents(withStart: day, end: selectedEnd, calendars: nil)
                agenda = store.events(matching: dayPredicate)
                    .filter { $0.status != .canceled }
                    .compactMap { item in
                        guard let start = item.startDate, let end = item.endDate else { return nil }
                        return CalendarAgendaEvent(
                            id: "\(item.eventIdentifier ?? UUID().uuidString):\(start.timeIntervalSinceReferenceDate)",
                            title: item.title ?? "Untitled Event",
                            start: start,
                            end: end,
                            isAllDay: item.isAllDay,
                            calendarName: item.calendar?.title ?? "Calendar"
                        )
                    }
                    .sorted { lhs, rhs in
                        if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                        return lhs.start < rhs.start
                    }
                let predicate = store.predicateForEvents(withStart: now, end: horizon, calendars: nil)
                upcoming = store.events(matching: predicate)
                    .filter { $0.endDate > now && $0.status != .canceled }
                    .sorted { $0.startDate < $1.startDate }
                    .map { CalendarEvent(id: "\($0.eventIdentifier ?? UUID().uuidString):\($0.startDate.timeIntervalSinceReferenceDate)", title: $0.title ?? "Untitled Event", start: $0.startDate, end: $0.endDate, isAllDay: $0.isAllDay, url: eventLink($0)) }
                next = upcoming.first(where: { !$0.isAllDay })
                writableCalendars = store.calendars(for: .event)
                    .filter(\.allowsContentModifications)
                    .map { item in
                        let source = item.source?.title ?? ""
                        let title = source.isEmpty || source == item.title ? item.title : "\(item.title) — \(source)"
                        return CalendarChoice(id: item.calendarIdentifier, title: title)
                    }
                    .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            }
            let result = (next, hasToday, agenda, writableCalendars, upcoming)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.authorization = status
                self.event = result.0
                self.upcomingEvents = result.4
                if currentTodayGeneration == self.todayGeneration {
                    self.todayHasEvents = result.1
                }
                self.calendars = result.3
                self.serviceUnavailable = false
                self.refreshInProgress = false
                if dayGeneration == self.selectedDayGeneration {
                    self.dayEvents = result.2
                    self.agendaLoading = false
                }
                if self.refreshPending {
                    self.refreshPending = false
                    self.refresh()
                }
            }
        }
    }
}
