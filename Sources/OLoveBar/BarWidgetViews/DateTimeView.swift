import SwiftUI
import MacroAPI

@LogFunctions(.Widgets([.dateTimeModel]))
struct DateTimeWidgetView: View {
    @ObservedObject var config: Config
    @ObservedObject private var calendarModel = GlobalModels.shared.calendarModel
    @State private var widgetFrame: CGRect = .zero

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { timeline in
            Button(action: showCalendarMenu) {
                HStack(spacing: 4) {
                    Image(systemName: "calendar")
                        .font(.system(size: 12))
                        .overlay(alignment: .leading) {
                            if calendarModel.todayHasEvents {
                                Circle()
                                    .fill(Color.yellow)
                                    .frame(width: 5, height: 5)
                                    .offset(x: -9)
                                    .accessibilityHidden(true)
                            }
                        }
                    Text(timeline.date.formatted(date: .abbreviated, time: .standard))
                        .font(.system(size: 12))
                }
                .foregroundColor(.white)
                .frame(width: config.dateTimeWidth, height: config.widgetHeight)
                .background(
                    LiquidGlassBackground(
                        variant: GlassVariant.safe(from: config.widgetGlassVariant),
                        cornerRadius: config.widgetCornerRadius
                    ) {}
                )
                .cornerRadius(config.widgetCornerRadius)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Date and time")
            .accessibilityValue(calendarModel.todayHasEvents ? "Events today" : "No known events today")
        }
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { widgetFrame = geometry.frame(in: .named("BarRoot")) }
                    .onChange(of: geometry.frame(in: .named("BarRoot"))) { _, frame in widgetFrame = frame }
            }
        )
    }

    private func showCalendarMenu() {
        guard let window = NSApp.windows.first(where: { $0 is OLoveBarWindow && $0.frame.contains(NSEvent.mouseLocation) }),
              let contentView = window.contentView else { return }
        calendarModel.selectDay(Date())
        let menu = NativeCalendarMenu.make(model: calendarModel)
        let point = NSPoint(x: widgetFrame.midX - menu.size.width / 2, y: -12)
        menu.popUp(positioning: nil, at: point, in: contentView)
    }
}
