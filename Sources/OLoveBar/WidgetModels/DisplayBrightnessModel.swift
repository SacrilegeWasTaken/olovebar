import Foundation
import CoreGraphics
import SwiftUI
import MacroAPI
import Darwin

typealias DisplayServicesGetBrightnessFunc = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
typealias DisplayServicesSetBrightnessFunc = @convention(c) (CGDirectDisplayID, Float) -> Int32

@MainActor
@LogFunctions(.Widgets([.volumeModel]))
public final class DisplayBrightnessModel: ObservableObject {
    public static let shared = DisplayBrightnessModel()

    @Published private(set) var level: Float = 0
    @Published private(set) var isAvailable = false

    private var getBrightnessFunc: DisplayServicesGetBrightnessFunc?
    private var setBrightnessFunc: DisplayServicesSetBrightnessFunc?

    public init() {
        let paths = [
            "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices",
            "/System/Library/PrivateFrameworks/CoreDisplay.framework/CoreDisplay"
        ]
        for path in paths {
            guard let handle = dlopen(path, RTLD_LAZY | RTLD_LOCAL) else { continue }
            guard let get = dlsym(handle, "DisplayServicesGetBrightness"),
                  let set = dlsym(handle, "DisplayServicesSetBrightness") else {
                dlclose(handle)
                continue
            }
            getBrightnessFunc = unsafeBitCast(get, to: DisplayServicesGetBrightnessFunc.self)
            setBrightnessFunc = unsafeBitCast(set, to: DisplayServicesSetBrightnessFunc.self)
            break
        }
        update()
    }

    func update() {
        var brightness: Float = 0
        let available = getBrightnessFunc?(CGMainDisplayID(), &brightness) == 0 &&
            brightness.isFinite && (0...1).contains(brightness)
        if isAvailable != available { isAvailable = available }
        if available, level != brightness { level = brightness }
    }

    func setBrightness(_ value: Float) {
        guard isAvailable, value.isFinite, let setBrightnessFunc else { return }
        guard setBrightnessFunc(CGMainDisplayID(), max(0, min(1, value))) == 0 else {
            isAvailable = false
            return
        }
        update()
    }
}
