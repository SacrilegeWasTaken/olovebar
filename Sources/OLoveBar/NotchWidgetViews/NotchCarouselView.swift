import AppKit
import SwiftUI

private enum NotchPage: Hashable {
    case summary, calendar(String), note(UUID), calendarEmpty, notesEmpty
}

struct NotchCarouselView: View {
    let showCalendar: Bool
    let showNotes: Bool
    let isExpanded: Bool

    @ObservedObject private var calendar = GlobalModels.shared.calendarModel
    @ObservedObject private var notes = GlobalModels.shared.notesModel
    @State private var selected: NotchPage = .summary
    @State private var direction = 1
    @State private var timerGeneration = 0
    @State private var delay: UInt64 = 5_000_000_000
    @State private var today = Date()

    private var pages: [NotchPage] {
        var result: [NotchPage] = showCalendar || showNotes ? [.summary] : []
        if showCalendar {
            let events = calendar.upcomingEvents.map { NotchPage.calendar($0.id) }
            result += events.isEmpty ? [.calendarEmpty] : events
        }
        if showNotes {
            let todayKey = notes.dateKey(for: today)
            let items = notes.notes.keys.filter { $0 >= todayKey }.sorted()
                .flatMap { (notes.notes[$0] ?? []).filter(notes.isVisible) }
            let pages = items.map { NotchPage.note($0.id) }
            result += pages.isEmpty ? [.notesEmpty] : pages
        }
        return result
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                if pages.contains(selected) {
                    Group {
                        switch selected {
                        case .summary: NowAndNextView(showCalendar: showCalendar, showNotes: showNotes)
                        case .calendar(let id):
                            CalendarWidgetView(displayedEvent: calendar.upcomingEvents.first { $0.id == id })
                        case .calendarEmpty: CalendarWidgetView()
                        case .note(let id): NotchNotesPage(noteID: id)
                        case .notesEmpty: NotchNotesPage(noteID: nil)
                        }
                    }
                    .id(selected)
                    .transition(.asymmetric(
                        insertion: .move(edge: direction > 0 ? .trailing : .leading).combined(with: .opacity),
                        removal: .move(edge: direction > 0 ? .leading : .trailing).combined(with: .opacity)
                    ))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            .clipped()

            if pages.count > 1 {
                HStack(spacing: 1) {
                    ForEach(indicatorPages, id: \.self) { page in
                        Button {
                            navigate(to: page, manual: true)
                        } label: {
                            Circle()
                                .fill(.white.opacity(page == selected ? 0.9 : 0.3))
                                .frame(width: 5, height: 5)
                                .frame(width: 9, height: 12)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(pageLabel(page))
                        .accessibilityAddTraits(page == selected ? .isSelected : [])
                    }
                    if pages.count > 9, let index = pages.firstIndex(of: selected) {
                        Text("\(index + 1)/\(pages.count)")
                            .font(.system(size: 8))
                            .foregroundStyle(.white.opacity(0.6))
                            .padding(.leading, 3)
                    }
                }
            }
        }
        .background(TrackpadSwipeCapture(enabled: isExpanded && pages.count > 1) { advance(manual: true, direction: $0) })
        .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height), pages.count > 1 else { return }
            advance(manual: true, direction: value.translation.width < 0 ? 1 : -1)
        })
        .onChange(of: pages, initial: true) { _, newPages in
            if !newPages.contains(selected), let first = newPages.first { selected = first }
            resetTimer(manual: false)
        }
        .onChange(of: isExpanded) { _, _ in resetTimer(manual: false) }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in today = Date() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in today = Date() }
        .task(id: timerGeneration) {
            guard isExpanded, pages.count > 1 else { return }
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard !Task.isCancelled, isExpanded else { return }
            advance(manual: false, direction: 1)
        }
    }

    private var indicatorPages: [NotchPage] {
        guard pages.count > 9, let index = pages.firstIndex(of: selected) else { return pages }
        let start = min(max(index - 4, 0), pages.count - 9)
        return Array(pages[start..<(start + 9)])
    }

    private func pageLabel(_ page: NotchPage) -> String {
        switch page {
        case .summary: return "Now and Next"
        case .calendar, .calendarEmpty: return "Calendar"
        case .note, .notesEmpty: return "Notes"
        }
    }

    private func resetTimer(manual: Bool) {
        delay = manual ? 15_000_000_000 : 5_000_000_000
        timerGeneration += 1
    }

    private func advance(manual: Bool, direction: Int) {
        guard pages.count > 1, let index = pages.firstIndex(of: selected) else { return }
        let next = (index + direction + pages.count) % pages.count
        navigate(to: pages[next], manual: manual, direction: direction)
    }

    private func navigate(to page: NotchPage, manual: Bool, direction explicitDirection: Int? = nil) {
        if page != selected {
            if let explicitDirection {
                direction = explicitDirection
            } else if let old = pages.firstIndex(of: selected), let new = pages.firstIndex(of: page) {
                direction = new > old ? 1 : -1
            }
            withAnimation(.easeInOut(duration: 0.4)) { selected = page }
        }
        resetTimer(manual: manual)
    }
}

private struct NowAndNextView: View {
    let showCalendar: Bool
    let showNotes: Bool
    @ObservedObject private var calendar = GlobalModels.shared.calendarModel
    @ObservedObject private var notes = GlobalModels.shared.notesModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let now = context.date
            let event = calendar.upcomingEvents.first { !$0.isAllDay && $0.end > now }
            let today = notes.dateKey(for: now)
            let nextNote = notes.notes.keys.filter { $0 >= today }.sorted()
                .lazy.flatMap { notes.notes[$0] ?? [] }
                .first { notes.isVisible($0) && !$0.completed }
            VStack(alignment: .leading, spacing: 5) {
                Text("Now and Next").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                if showCalendar, let event {
                    Text(event.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(event.start <= now ? "In progress" : "Starts \(event.start.formatted(.relative(presentation: .named)))")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.7))
                    if let url = event.url, ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                       event.start.timeIntervalSince(now) <= 600, event.end > now {
                        Button("Join") { NSWorkspace.shared.open(url) }.buttonStyle(.plain)
                    }
                } else if showCalendar {
                    if calendar.serviceUnavailable {
                        Text("Calendar unavailable").font(.system(size: 11))
                    } else if calendar.authorization == nil {
                        Text("Loading calendar…").font(.system(size: 11))
                    } else if calendar.authorization != .fullAccess {
                        Button(calendar.authorization == .notDetermined ? "Connect Calendar" : "Calendar Access") {
                            calendar.activate()
                        }.buttonStyle(.plain)
                    } else {
                        Text("No upcoming events").font(.system(size: 11))
                    }
                }
                if showNotes, let nextNote {
                    Text("Next: \(nextNote.title)").font(.system(size: 11)).lineLimit(1)
                } else if showNotes {
                    Text("No upcoming tasks").font(.system(size: 11))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct NotchNotesPage: View {
    @ObservedObject private var model = GlobalModels.shared.notesModel
    let noteID: UUID?

    var body: some View {
        let item = model.notes.keys.sorted().compactMap { key in
            model.notes[key]?.first(where: { $0.id == noteID }).map { (key, $0) }
        }.first
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checklist")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(0.8))
            VStack(alignment: .leading, spacing: 4) {
                Text("Notes")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                if let (date, note) = item {
                    Text(note.title)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                    Text(date + (note.completed ? " · Done" : ""))
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    Text("No Notes")
                        .font(.system(size: 12))
                }
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct TrackpadSwipeCapture: NSViewRepresentable {
    let enabled: Bool
    let onSwipe: (Int) -> Void

    func makeNSView(context: Context) -> SwipeView { SwipeView() }
    func updateNSView(_ view: SwipeView, context: Context) {
        view.enabled = enabled
        view.onSwipe = onSwipe
    }
    static func dismantleNSView(_ view: SwipeView, coordinator: ()) { view.stopMonitoring() }

    final class SwipeView: NSView {
        var enabled = false
        var onSwipe: ((Int) -> Void)?
        private var monitor: Any?
        private var accumulated: CGFloat = 0
        private var handled = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stopMonitoring()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.enabled, event.window === self.window,
                      self.bounds.contains(self.convert(event.locationInWindow, from: nil)) else { return event }
                if event.phase == .began { self.accumulated = 0; self.handled = false }
                guard event.momentumPhase.isEmpty, !self.handled else { return event }
                if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) {
                    self.accumulated += event.scrollingDeltaX
                    if abs(self.accumulated) > 35 {
                        self.handled = true
                        self.onSwipe?(self.accumulated < 0 ? 1 : -1)
                    }
                }
                if event.phase == .ended || event.phase == .cancelled { self.accumulated = 0; self.handled = false }
                return event
            }
        }

        func stopMonitoring() {
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        }
    }
}
