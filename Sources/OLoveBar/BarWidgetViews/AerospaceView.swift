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
                            } else {
                                Image(systemName: "app")
                                    .frame(width: 16, height: 16)
                                    .opacity(0.5)
                            }
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(height: config.widgetHeight)
                    .background(
                        LinearGradient(
                            colors: isFocused
                                ? [.clear, .clear, AerospaceColor.decode(config.aerospaceHighlightColor).opacity(config.aerospaceGradientOpacity1), AerospaceColor.decode(config.aerospaceHighlightColor).opacity(config.aerospaceGradientOpacity2), AerospaceColor.decode(config.aerospaceHighlightEndColor).opacity(config.aerospaceGradientOpacity3)]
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

/// Converts persisted AeroSpace gradient colors between legacy names and sRGB hex values.
enum AerospaceColor {
    static func decode(_ value: String) -> Color {
        switch value {
        case "purple": return .purple
        case "blue": return .blue
        case "green": return .green
        case "orange": return .orange
        case "red": return .red
        case "pink": return .pink
        case "gray": return .gray
        default:
            let hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
            guard hex.count == 6, let rgb = UInt32(hex, radix: 16) else { return .purple }
            return Color(.sRGB, red: Double((rgb >> 16) & 255) / 255,
                         green: Double((rgb >> 8) & 255) / 255, blue: Double(rgb & 255) / 255)
        }
    }

    static func encode(_ color: Color) -> String? {
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()),
                      Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
    }
}
