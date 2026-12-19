import AppKit
import SwiftUI

@MainActor
final class WidgetPopover: NSObject, NSPopoverDelegate {
    static let shared = WidgetPopover()
    private var popover: NSPopover?
    private var onClose: (() -> Void)?
    private weak var anchorView: NSView?
    private var anchorRect = NSRect.zero

    func show<Content: View>(at rect: NSRect, in view: NSView, size: NSSize,
                             menuMaterial: Bool = false, onClose: (() -> Void)? = nil,
                             @ViewBuilder content: () -> Content) {
        if let popover, popover.isShown {
            let sameAnchor = anchorView === view && anchorRect == rect
            popover.performClose(nil)
            if sameAnchor { return }
        }
        AccessoryActivation.shared.acquire()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentSize = size
        if menuMaterial {
            let hosting = NSHostingView(rootView: content())
            let controller = NSViewController()
            let material = NSVisualEffectView()
            material.material = .menu
            material.blendingMode = .behindWindow
            material.state = .active
            hosting.translatesAutoresizingMaskIntoConstraints = false
            material.addSubview(hosting)
            NSLayoutConstraint.activate([
                hosting.leadingAnchor.constraint(equalTo: material.leadingAnchor),
                hosting.trailingAnchor.constraint(equalTo: material.trailingAnchor),
                hosting.topAnchor.constraint(equalTo: material.topAnchor),
                hosting.bottomAnchor.constraint(equalTo: material.bottomAnchor)
            ])
            controller.view = material
            popover.contentViewController = controller
        } else {
            popover.contentViewController = NSHostingController(rootView: content())
        }
        popover.delegate = self
        self.onClose = onClose
        self.popover = popover
        self.anchorView = view
        self.anchorRect = rect
        popover.show(relativeTo: rect, of: view, preferredEdge: .minY)
        NSApp.activate()
        popover.contentViewController?.view.window?.makeKey()
    }

    func close() { popover?.performClose(nil) }

    func popoverDidClose(_ notification: Notification) {
        let callback = onClose
        onClose = nil
        popover = nil
        callback?()
        AccessoryActivation.shared.release()
    }
}
