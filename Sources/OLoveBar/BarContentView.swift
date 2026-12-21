import SwiftUI
import MacroAPI


@LogFunctions(.OLoveBar)
struct BarContentView: View {
    @StateObject private var config: Config
    @State private var themeToggle: Bool = true
    private let settingsController: ConfigWindowController

    init(config: Config) {
        _config = StateObject(wrappedValue: config)
        self.settingsController = ConfigWindowController(config: config)
    }


    var body: some View {
        ZStack {
            if self.themeToggle {
                LiquidGlassBackground(
                    variant: GlassVariant.safe(from: config.windowGlassVariant, default: .v12),
                    cornerRadius: config.widgetCornerRadius
                ) {
                    Color.clear
                }
            }

            HStack(spacing: 0) {
                HStack(spacing: config.rightSpacing) {
                    ForEach(config.leftWidgetOrder, id: \.self) { widget in
                        widgetView(widget)
                    }
                }
                
                Spacer()
                
                HStack(spacing: config.leftSpacing) {
                    ForEach(config.rightWidgetOrder, id: \.self) { widget in
                        widgetView(widget)
                    }
                }
            }
        }
        .coordinateSpace(name: "BarRoot")
        .contentShape(Rectangle())
        .contextMenu {
            Button("Settings…") { settingsController.show() }
            Button("Quit OLoveBar") { NSApplication.shared.terminate(nil) }
        }
    }
    @ViewBuilder
    private func widgetView(_ widget: String) -> some View {
        switch widget {
        case "apple": if config.showAppleLogoWidget { AppleLogoWidgetView(config: config, controller: settingsController, themeToggle: $themeToggle) }
        case "aerospace": if config.showAerospaceWidget { AerospaceWidgetView(config: config) }
        case "active_app": if config.showActiveAppWidget { ActiveAppWidgetView(config: config) }
        case "notes": if config.showNotesWidget { NotesWidgetView(config: config) }
        case "system_metrics": if config.showSystemMetricsWidget { SystemMetricsWidgetView(config: config) }
        case "wifi": if config.showWiFiWidget { WiFiWidgetView(config: config) }
        case "battery": if config.showBatteryWidget { BatteryWidgetView(config: config) }
        case "language": if config.showLanguageWidget { LanguageWidgetView(config: config) }
        case "volume": if config.showVolumeWidget { VolumeWidgetView(config: config) }
        case "date_time": if config.showDateTimeWidget { DateTimeWidgetView(config: config) }
        default: EmptyView()
        }
    }

}
