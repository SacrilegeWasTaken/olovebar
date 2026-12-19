import EventKit
import SwiftUI

struct CalendarWidgetView: View {
    @ObservedObject private var model = GlobalModels.shared.calendarModel
    var displayedEvent: CalendarEvent? = nil

    var body: some View {
        Button(action: model.activate) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "calendar.badge.clock")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8))

                VStack(alignment: .leading, spacing: 4) {
                    Text("Calendar")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))

                    if model.serviceUnavailable {
                        Text("Calendar Unavailable")
                    } else if let event = displayedEvent ?? model.event {
                        Text(event.title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(2)
                        HStack(spacing: 4) {
                            if !Calendar.current.isDateInToday(event.start) {
                                Text(event.start, format: .dateTime.month().day())
                            }
                            if event.isAllDay {
                                Text("All day")
                            } else {
                                Text(event.start, format: .dateTime.hour().minute())
                            }
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.7))
                    } else if model.authorization == nil {
                        Text("Loading Calendar…")
                    } else if model.authorization == .notDetermined {
                        Text("Connect Calendar")
                    } else if model.authorization != .fullAccess {
                        Text("Calendar Access")
                    } else {
                        Text("No Upcoming Events")
                    }
                }
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.authorization == nil || model.requestInProgress)
        .help("Open Calendar or allow calendar access")
    }
}
