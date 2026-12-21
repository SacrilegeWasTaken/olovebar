import SwiftUI
import MacroAPI

@LogFunctions(.Widgets([.batteryModel]))
struct BatteryWidgetView: View {
    @ObservedObject var config: Config


    @ObservedObject var model = GlobalModels.shared.batteryModel
    
    
    var batteryColor: Color {
        if model.isLowPowerMode { return .yellow.opacity(0.9) }
        if model.percentage <= 20 { return .red }
        return .white
    }
    
    var body: some View {
        Button(action: {
            let url = URL(fileURLWithPath: "/System/Applications/System Settings.app")
            NSWorkspace.shared.open(url)
        }) {
            HStack(spacing: 6) {
                ZStack {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(.white.opacity(0.3))
                            .frame(width: 22, height: 11)

                        Rectangle()
                            .fill(batteryColor)
                            .frame(width: 22 * min(1, max(0, CGFloat(model.percentage) / 100)), height: 11)
                            .frame(width: 22, alignment: .leading)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                            .animation(.easeInOut(duration: 0.3), value: model.percentage)
                    }
                    .mask(
                        ZStack {
                            Rectangle().frame(width: .infinity, height: .infinity).cornerRadius(3).blendMode(.overlay)
                            if model.isCharging {
                                let shadow_size: CGFloat = 0.2
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 11, weight: .regular))
                                    .shadow(color: .black, radius: 0, x: shadow_size, y: 0)
                                    .shadow(color: .black, radius: 0, x: -shadow_size, y: 0)
                                    .shadow(color: .black, radius: 0, x: 0, y: shadow_size)
                                    .shadow(color: .black, radius: 0, x: 0, y: -shadow_size)
                                    .shadow(color: .black, radius: 0, x: shadow_size, y: shadow_size)
                                    .shadow(color: .black, radius: 0, x: -shadow_size, y: -shadow_size)
                                    .shadow(color: .black, radius: 0, x: shadow_size, y: -shadow_size)
                                    .shadow(color: .black, radius: 0, x: -shadow_size, y: shadow_size)
                                    .blendMode(.destinationOut)
                            }
                        }
                    )
                    
                    RoundedRectangle(cornerRadius: 1)
                        .fill(.white.opacity(0.5))
                        .frame(width: 1.5, height: 4)
                        .offset(x: 12)
                    
                    if model.isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 11, weight: .regular))
                    }
                }
                
                if config.showBatteryPercentage {
                    Text("\(model.percentage)%")
                        .foregroundColor(.white)
                        .font(.system(size: 12))
                }
            }
            .frame(width: config.batteryWidth, height: config.widgetHeight)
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
    }
}
