import Foundation
import SwiftUI
import MacroAPI
import KeyboardWrapper

@MainActor
public final class KeyboardBrightnessModel: ObservableObject {
    public static let shared = KeyboardBrightnessModel()
    
    @Published var level: Float = 0.0
    public init() {
        update()
    }
    
    func update() {
        let brightness = min(1.0, max(0.0, KeyboardWrapper.getBrightness()))
        if level != brightness {
            level = brightness
        }
    }
    
    func setBrightness(_ value: Float) {
        self.level = max(0.0, min(1.0, value))
        KeyboardWrapper.setBrightness(self.level)
    }
}
