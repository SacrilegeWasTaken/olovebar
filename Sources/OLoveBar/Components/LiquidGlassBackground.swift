// LiquidGlassBackground.swift
// A SwiftUI wrapper around NSGlassEffectView with optional private variants.


import SwiftUI
import AppKit
import ObjectiveC


/// The configured Liquid Glass variants, whose private visual meanings vary by system.
public enum GlassVariant: Int, CaseIterable, Identifiable, Sendable {
    case v0  = 0,  v1  = 1,  v2  = 2,  v3  = 3,  v4  = 4
    case v5  = 5,  v6  = 6,  v7  = 7,  v8  = 8,  v9  = 9
    case v10 = 10, v11 = 11, v12 = 12, v13 = 13, v14 = 14
    case v15 = 15, v16 = 16, v17 = 17, v18 = 18, v19 = 19

    public var id: Int { rawValue }

    /// Returns a valid variant for the given raw value, or the fallback if out of range (0...19).
    public static func safe(from rawValue: Int, default fallback: GlassVariant = .v11) -> GlassVariant {
        GlassVariant(rawValue: rawValue) ?? fallback
    }
}

/// Embeds SwiftUI content in the public Liquid Glass view, using a private variant when supported.
///
/// ```swift
/// GlassBackground(variant: .v11, cornerRadius: 12) {
///     VStack(spacing: 12) {
///         Image(systemName: "sparkles")
///             .font(.largeTitle)
///         Text("Hello, glass!")
///             .font(.title2)
///     }
///     .padding()
/// }
/// ```
public struct LiquidGlassBackground<Content: View>: NSViewRepresentable {
    private let content: Content
    private let cornerRadius: CGFloat
    private let variant: GlassVariant

    /// Creates a new liquid‑glass container.
    /// - Parameters:
    ///   - variant: Any ``GlassVariant`` (0–19), defaulting to `.v11`.
    ///   - cornerRadius: Corner radius in points. Defaults to `10`.
    ///   - content: Your SwiftUI hierarchy.
    public init(
        variant: GlassVariant = .v11,
        cornerRadius: CGFloat = 10,
        @ViewBuilder content: () -> Content
    ) {
        self.variant      = variant
        self.cornerRadius = cornerRadius
        self.content      = content()
    }


    private typealias VariantSetterIMP = @convention(c) (AnyObject, Selector, Int) -> Void

    private func applyVariant(to glass: NSGlassEffectView) {
        let selector = NSSelectorFromString("set_variant:")
        let value = variant.rawValue
        if GlassVariant(rawValue: value) != nil,
           glass.responds(to: selector),
           let method = class_getInstanceMethod(type(of: glass), selector),
           let encoding = method_getTypeEncoding(method),
           String(cString: encoding) == "v24@0:8q16" {
            let setter = unsafeBitCast(method_getImplementation(method), to: VariantSetterIMP.self)
            setter(glass, selector, value)
        } else {
            glass.style = .regular
        }
    }

    private func configure(_ glass: NSGlassEffectView) {
        glass.cornerRadius = max(0, cornerRadius)
        applyVariant(to: glass)
    }

    private func configure(_ fallback: NSVisualEffectView) {
        fallback.material = .underWindowBackground
        fallback.wantsLayer = true
        fallback.layer?.cornerRadius = max(0, cornerRadius)
        fallback.layer?.masksToBounds = true
    }

    public func makeNSView(context: Context) -> NSView {
        let hosting = NSHostingView(rootView: content)
        hosting.translatesAutoresizingMaskIntoConstraints = false

        if NSClassFromString("NSGlassEffectView") != nil {
            let glass = NSGlassEffectView(frame: .zero)
            configure(glass)
            glass.contentView = hosting
            return glass
        }

        let fallback = NSVisualEffectView()
        configure(fallback)
        fallback.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: fallback.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: fallback.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: fallback.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: fallback.bottomAnchor)
        ])
        return fallback
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        if let glass = nsView as? NSGlassEffectView {
            (glass.contentView as? NSHostingView<Content>)?.rootView = content
            configure(glass)
        } else if let fallback = nsView as? NSVisualEffectView {
            fallback.subviews.compactMap { $0 as? NSHostingView<Content> }.first?.rootView = content
            configure(fallback)
        }
    }
}
