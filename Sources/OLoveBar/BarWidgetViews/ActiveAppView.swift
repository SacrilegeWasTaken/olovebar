import SwiftUI
import MacroAPI


@LogFunctions(.Widgets([.activeAppModel]))
struct ActiveAppWidgetView: View {
    @ObservedObject var config: Config


    @ObservedObject var activeAppModel = GlobalModels.shared.activeAppModel


    @State private var anchor = ApplicationMenuAnchor()


    var body: some View {
        Button(action: {
            CurrentAppMenuPresenter.shared.toggle(below: anchor, model: activeAppModel)
        }) {
            HStack(spacing: 8) {
                Text(activeAppModel.appName)
                    .foregroundColor(.white)
                    .font(.system(size: 12))
                    .lineLimit(1)
                    .fixedSize()
                    .id(activeAppModel.appName)
                    .transition(.opacity)
            }
            .animation(.easeInOut(duration: 0.15), value: activeAppModel.appName)
            .padding(.horizontal, 20)
            .frame(height: config.widgetHeight)
            .frame(minWidth: config.activeAppWidth)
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
        .background(ApplicationMenuAnchorAccessor(anchor: anchor))
        .accessibilityHint("Show application menus")
        .onDisappear { CurrentAppMenuPresenter.shared.closeIfAnchored(to: anchor) }
    }
}
