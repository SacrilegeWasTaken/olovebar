import AppKit
import ObjectiveC.runtime

/// Uses available system listening-mode glyphs with monochrome public-symbol fallbacks.
@MainActor
enum SoundListeningModeGlyphs {
    static func image(for mode: BluetoothListeningMode) -> NSImage? {
        let nativeName: String?
        let cueName: String
        switch mode {
        case .transparency:
            nativeName = "person.open.fill"
            cueName = "waveform"
        case .adaptive:
            nativeName = "person.and.sparkles.fill"
            cueName = "sparkles"
        case .cancellation:
            nativeName = "person.closed.fill"
            cueName = "shield.lefthalf.filled"
        case .off:
            nativeName = nil
            cueName = "waveform.slash"
        }

        if let nativeName, let image = nativeSymbol(nativeName) {
            return image
        }

        guard let person = symbol("person.fill", size: 15, weight: .medium),
              let cue = symbol(cueName, size: 8, weight: .semibold) else {
            return nil
        }

        let canvas = NSSize(width: 18, height: 18)
        let personFrame = fitted(person.size, in: NSRect(x: 0, y: 0.5, width: 15.5, height: 17))
        let cueFrame = fitted(cue.size, in: NSRect(x: 11.5, y: 10, width: 6.5, height: 8))
        let image = NSImage(size: canvas, flipped: false) { rect in
            person.draw(in: personFrame)
            cue.draw(in: cueFrame)
            NSColor.black.setFill()
            rect.fill(using: .sourceIn)
            return true
        }
        image.isTemplate = true
        return image
    }

    private static func nativeSymbol(_ name: String) -> NSImage? {
        let selector = NSSelectorFromString("imageWithPrivateSystemSymbolName:accessibilityDescription:")
        guard let method = class_getClassMethod(NSImage.self, selector),
              let encoding = method_getTypeEncoding(method),
              String(cString: encoding) == "@32@0:8@16@24" else { return nil }
        typealias Getter = @convention(c) (AnyObject, Selector, NSString, NSString?) -> Unmanaged<AnyObject>?
        let getter = unsafeBitCast(method_getImplementation(method), to: Getter.self)
        guard let image = getter(NSImage.self as AnyObject, selector, name as NSString, nil)?
            .takeUnretainedValue() as? NSImage, image.isTemplate else { return nil }
        return image
    }

    private static func symbol(_ name: String, size: CGFloat, weight: NSFont.Weight) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: size, weight: weight)
                    .applying(.preferringMonochrome())
            )
    }

    private static func fitted(_ size: NSSize, in bounds: NSRect) -> NSRect {
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return NSRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                      width: width, height: height)
    }
}
