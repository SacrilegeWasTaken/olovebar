import AppKit
import EventKit
import SwiftUI

struct CalendarAgendaView: View {
    @ObservedObject var model: CalendarModel
    let createEvent: () -> Void

    private var days: [Date] {
        let calendar = Calendar.current
        let selected = calendar.startOfDay(for: model.selectedDay)
        return (-3...3).compactMap { calendar.date(byAdding: .day, value: $0, to: selected) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Calendar").font(.system(size: 14, weight: .semibold))
                Spacer()
                Button("Today") { model.selectDay(Date()) }
                    .buttonStyle(.borderless)
                Button { shiftDay(-1) } label: { Image(systemName: "chevron.left") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Previous day")
                Button { shiftDay(1) } label: { Image(systemName: "chevron.right") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Next day")
            }
            Text(model.selectedDay, format: .dateTime.month(.wide).year())
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 2) {
                ForEach(days, id: \.self) { date in
                    Button { model.selectDay(date) } label: {
                        VStack(spacing: 2) {
                            Text(date, format: .dateTime.weekday(.narrow))
                                .font(.system(size: 9))
                            Text(date, format: .dateTime.day())
                                .font(.system(size: 12, weight: .medium))
                        }
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background {
                            if Calendar.current.isDate(date, inSameDayAs: model.selectedDay) {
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
            agenda
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if model.isCreating {
                Text("Saving event…")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let error = model.creationError {
                Text(error)
                    .font(.caption).foregroundStyle(.red)
                    .lineLimit(2)
            }
            Divider()
            if model.authorization == .fullAccess && model.calendars.isEmpty && !model.agendaLoading {
                Text("No writable calendars available.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Button("Open Calendar") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Calendar.app"))
                }
                .buttonStyle(.borderless)
                Spacer()
                Button("New Event…", action: createEvent)
                    .disabled(model.authorization != .fullAccess || model.serviceUnavailable || model.calendars.isEmpty)
            }
        }
        .padding(12)
        .frame(width: 340, height: 320)
    }

    @ViewBuilder private var agenda: some View {
        if model.serviceUnavailable {
            Text("Calendar is unavailable.").foregroundStyle(.secondary)
        } else if model.authorization == nil || model.agendaLoading {
            Text("Loading calendar…").foregroundStyle(.secondary)
        } else if model.authorization != .fullAccess {
            VStack(alignment: .leading, spacing: 8) {
                Text("Allow access to see your events.").foregroundStyle(.secondary)
                Button(model.authorization == .notDetermined ? "Connect Calendar" : "Calendar Privacy Settings") {
                    model.activate()
                }
                .disabled(model.requestInProgress)
            }
        } else if model.dayEvents.isEmpty {
            Text("No events for this day.").foregroundStyle(.secondary)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(model.dayEvents) { event in
                        HStack(alignment: .top, spacing: 10) {
                            Text(event.isAllDay ? "All day" : event.start.formatted(date: .omitted, time: .shortened))
                                .foregroundStyle(.secondary)
                                .frame(width: 60, alignment: .leading)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.title).lineLimit(2)
                                Text(event.calendarName).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                        .font(.system(size: 12))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func shiftDay(_ days: Int) {
        guard let date = Calendar.current.date(byAdding: .day, value: days, to: model.selectedDay) else { return }
        model.selectDay(date)
    }
}

@MainActor
final class CalendarEventWindowController: NSObject, NSWindowDelegate {
    static let shared = CalendarEventWindowController()
    private var window: NSWindow?

    func show(model: CalendarModel) {
        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        AccessoryActivation.shared.acquire()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 310),
            styleMask: [.titled, .closable], backing: .buffered, defer: false
        )
        window.title = "New Calendar Event"
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.delegate = self
        window.contentViewController = NSHostingController(rootView: CalendarEventForm(model: model) { [weak self] in
            self?.window?.close()
        })
        self.window = window
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window = nil
        AccessoryActivation.shared.release()
    }
}

private struct CalendarEventForm: View {
    @ObservedObject var model: CalendarModel
    let close: () -> Void
    @State private var title = ""
    @State private var start: Date
    @State private var end: Date
    @State private var calendarID: String
    @State private var submitted = false

    init(model: CalendarModel, close: @escaping () -> Void) {
        self.model = model
        self.close = close
        let start = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: model.selectedDay) ?? model.selectedDay
        _start = State(initialValue: start)
        _end = State(initialValue: start.addingTimeInterval(3600))
        _calendarID = State(initialValue: model.calendars.first?.id ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Group {
                TextField("Title", text: $title)
                DatePicker("Starts", selection: $start)
                DatePicker("Ends", selection: $end)
                Picker("Calendar", selection: $calendarID) {
                    ForEach(model.calendars) { calendar in
                        Text(calendar.title).tag(calendar.id)
                    }
                }
            }
            .disabled(model.isCreating)
            if model.isCreating {
                Text("Saving continues after this window closes.")
                    .font(.caption).foregroundStyle(.secondary)
            } else if let error = model.creationError {
                Text(error).font(.caption).foregroundStyle(.red)
            } else if end <= start {
                Text("End must be later than start.").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            HStack {
                Spacer()
                Button(model.isCreating ? "Close" : "Cancel", action: close)
                    .keyboardShortcut(.cancelAction)
                Button(model.isCreating ? "Creating…" : "Create Event") {
                    submitted = true
                    model.createEvent(title: title, start: start, end: end, calendarID: calendarID)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.isCreating || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || end <= start || calendarID.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 420, height: 310)
        .onChange(of: model.isCreating) { _, creating in
            if submitted && !creating {
                if model.creationError == nil { close() }
                submitted = false
            }
        }
    }
}
