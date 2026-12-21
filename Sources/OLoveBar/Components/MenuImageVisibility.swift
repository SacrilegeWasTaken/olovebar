import AppKit
import ObjectiveC

/// Native AppKit menu image visibility values introduced in macOS 27.
enum MenuImageVisibility: Int {
    case visible = 1
    case hidden = 2
}

@MainActor
extension NSMenuItem {
    /// Applies the public macOS 27 preference without requiring a macOS 27 SDK.
    /// Earlier systems retain their standard menu-image behavior.
    func setCompatibleImageVisibility(_ visibility: MenuImageVisibility) {
        guard #available(macOS 27.0, *) else { return }
        let selector = NSSelectorFromString("setPreferredImageVisibility:")
        guard responds(to: selector),
              let method = class_getInstanceMethod(type(of: self), selector),
              let encoding = method_getTypeEncoding(method),
              String(cString: encoding) == "v24@0:8q16" else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Int) -> Void
        unsafeBitCast(method_getImplementation(method), to: Setter.self)(self, selector, visibility.rawValue)
    }
}
