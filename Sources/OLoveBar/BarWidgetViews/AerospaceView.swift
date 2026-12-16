import SwiftUI
import AppKit

struct AerospaceWidgetView: View {
    @ObservedObject var config: Config
    @ObservedObject var model = GlobalModels.shared.aerospaceModel

    var body: some View {
        LiquidGlassBackground(
            variant: GlassVariant.safe(from: config.widgetGlassVariant),
            cornerRadius: config.widgetCornerRadius
        ) {
            ViewThatFits(in: .horizontal) {
                workspaceButtons.fixedSize(horizontal: true, vertical: false)
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        workspaceButtons
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: visibleFocus, initial: true) { _, focused in
                        if let focused {
                            proxy.scrollTo(focused)
                        }
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: config.widgetCornerRadius, style: .continuous))
            .frame(height: config.widgetHeight)
        }
    }

    private var visibleFocus: String? {
        guard let focused = model.focused,
              model.workspaces.contains(where: { $0.id == focused }) else { return nil }
        return focused
    }

    private var workspaceButtons: some View {
        HStack(spacing: 2) {
            ForEach(model.workspaces) { workspace in
                let isFocused = workspace.id == model.focused
                Button {
                    model.focus(workspace.id)
                } label: {
                    HStack(spacing: 4) {
                        Text(workspace.id)
                            .font(.system(size: 12, weight: isFocused ? .semibold : .medium))
                            .foregroundStyle(.white)
                            .frame(minWidth: 12)
                            .fixedSize()

                        ForEach(workspace.apps) { app in
                            if let icon = app.icon {
                                Image(nsImage: icon)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: 16, height: 16)
                                    .clipped()
                                    .opacity(isFocused ? 1.0 : 0.75)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(height: config.widgetHeight)
                    .background(
                        LinearGradient(
                            colors: isFocused
                                ? [.clear, .clear, .purple.opacity(0.1), .purple.opacity(0.3), .blue.opacity(0.3)]
                                : [.clear, .clear, .gray.opacity(0.05), .gray.opacity(0.2)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: config.widgetCornerRadius, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isFocused ? .isSelected : [])
                .id(workspace.id)
            }
        }
    }
}
