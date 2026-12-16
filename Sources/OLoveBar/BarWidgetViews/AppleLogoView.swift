import AppKit
import SwiftUI
import MacroAPI

// MARK: - AppleLogoWidgetView

@LogFunctions(.Widgets([.appleLogoModel]))
struct AppleLogoWidgetView: View {
    @ObservedObject var config:         Config
    var controller:                     ConfigWindowController?
    @Binding        var themeToggle:    Bool


    @ObservedObject var model = GlobalModels.shared.appleLogoModel


    var body: some View {
        Button(action: {
            themeToggle.toggle()
        }) {
            Image(systemName: "apple.logo")
                .foregroundColor(.white)
                .font(.system(size: 15, weight: .semibold))
                .frame(width: config.appleLogoWidth, height: config.widgetHeight)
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
        .contextMenu {
            Button("Settings…") {
                controller?.show()
            }
            Button("Quit OLoveBar") {
                DispatchQueue.main.async {
                    NSApplication.shared.terminate(nil)
                }
            }
        }
    }
}
