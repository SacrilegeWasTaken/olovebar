import Foundation
import SwiftUI
import KeyboardWrapper

@MainActor
public final class KeyboardBrightnessModel: ObservableObject {
    public static let shared = KeyboardBrightnessModel()

    @Published private(set) var level: Float = 0
    @Published private(set) var isAvailable = false

    public init() {
        update()
    }

    func update() {
        var brightness: Float = 0
        let available = KeyboardWrapper.getBrightness(&brightness)
        if isAvailable != available { isAvailable = available }
        if available, level != brightness { level = brightness }
    }

    func setBrightness(_ value: Float) {
        guard isAvailable, value.isFinite else { return }
        guard KeyboardWrapper.setBrightness(max(0, min(1, value))) else {
            isAvailable = false
            return
        }
        update()
    }
}
