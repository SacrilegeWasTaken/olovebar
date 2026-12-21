import SwiftUI

struct MenuWidthPreferenceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct MenuWidgetView: View {
    let config: Config
    @ObservedObject var notchState: NotchWindowState
    @ObservedObject var activeAppModel = GlobalModels.shared.activeAppModel
    @StateObject private var presenter = ApplicationMenuPresenter()
    @State private var measuredWidth: CGFloat = 0

    var body: some View {
        let available = notchState.expandedContentSize.width > 0
            ? notchState.expandedContentSize.width : config.notchMinimumWidth
        let estimated = ApplicationMenuStrip.estimatedWidth(
            items: activeAppModel.menuItems.filter { !$0.isApplicationMenu }, config: config)
        let width = min(max(1, measuredWidth > 0 ? measuredWidth : estimated), available)

        ScrollView(.horizontal) {
            ApplicationMenuStrip(model: activeAppModel, presenter: presenter, config: config,
                                 includeApplicationMenu: false, isInteractive: notchState.isExpanded,
                                 textColor: .white)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: MenuWidthPreferenceKey.self, value: proxy.size.width)
                    }
                )
        }
        .scrollIndicators(.automatic)
        .frame(width: width, height: config.widgetHeight)
        .onPreferenceChange(MenuWidthPreferenceKey.self) { measuredWidth = $0 }
    }
}
