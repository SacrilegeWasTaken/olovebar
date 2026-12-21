import AppKit
import SwiftUI
import Combine
import os

protocol WindowMarker: NSWindow {}


@MainActor
final class NotchWindowState: ObservableObject {
    var notchWidth: CGFloat = 0
    var notchHeight: CGFloat = 0

    @Published var isExpanded = false
    @Published var isAnimating = false
    @Published var isHoveringPopover = false
    @Published var preferredContentWidth: CGFloat = 0
    @Published var minimumContentWidth: CGFloat = 350
    /// Final size of the fully expanded notch window. Content is laid out at
    /// this size even while the window is still animating towards it.
    @Published var expandedContentSize: CGSize = .zero

    private var widthAnimationTask: Task<Void, Never>?

    var isFullyExpanded: Bool {
        isExpanded && !isAnimating
    }

    func updatePreferredWidth(_ width: CGFloat) {
        let sanitizedWidth = max(0, width)
        guard abs(preferredContentWidth - sanitizedWidth) > 1 else { return }

        // Cancel any running interpolation
        widthAnimationTask?.cancel()

        let target = sanitizedWidth
        widthAnimationTask = Task { @MainActor [weak self] in
            guard let self else { return }
            withAnimation(.easeInOut(duration: 0.12)) {
                self.preferredContentWidth = target
            }
            widthAnimationTask = nil
        }
    }

    func updateMinimumWidth(_ width: CGFloat) {
        let sanitizedWidth = max(0, width)
        minimumContentWidth = sanitizedWidth
    }
}


final class NotchWindow: NSWindow, WindowMarker {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
    
    let state = NotchWindowState()
    var targetScreenFrame: NSRect = .zero
    private var collapsedFrame: NSRect?
    private var expandedFrame: NSRect?
    private var expandedTemplateFrame: NSRect?
    private var collapsedTemplateFrame: NSRect?
    private let _isAnimating = OSAllocatedUnfairLock(initialState: false)
    private var collapseTimer: Timer?
    private var globalHoverMonitor: Any?
    private var localHoverMonitor: Any?
    private var cancellables = Set<AnyCancellable>()

    override init(
        contentRect: NSRect,
        styleMask style: NSWindow.StyleMask,
        backing backingStoreType: NSWindow.BackingStoreType,
        defer flag: Bool
    ) {
        super.init(contentRect: contentRect, styleMask: style, backing: backingStoreType, defer: flag)
        observePreferredWidth()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func setupHoverTracking(collapsedFrame: NSRect, expandedFrame: NSRect) {
        self.collapsedFrame = collapsedFrame
        self.expandedFrame = expandedFrame
        self.expandedTemplateFrame = expandedFrame
        self.collapsedTemplateFrame = collapsedFrame
        
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        contentView?.addTrackingArea(trackingArea)

        // Fully transparent window pixels can pass mouse events through to other apps.
        globalHoverMonitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkCollapsedHover() }
        }
        localHoverMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
            self?.checkCollapsedHover()
            return event
        }

        applyPreferredWidth(state.preferredContentWidth)
    }

    override func close() {
        if let globalHoverMonitor {
            NSEvent.removeMonitor(globalHoverMonitor)
            self.globalHoverMonitor = nil
        }
        if let localHoverMonitor {
            NSEvent.removeMonitor(localHoverMonitor)
            self.localHoverMonitor = nil
        }
        collapseTimer?.invalidate()
        super.close()
    }

    private func checkCollapsedHover() {
        guard isVisible, !state.isExpanded, frame.contains(NSEvent.mouseLocation) else { return }
        expandIfNeeded()
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        collapseTimer?.invalidate()
        expandIfNeeded()
    }

    private func expandIfNeeded() {
        guard isVisible, !state.isExpanded, !_isAnimating.withLock({ $0 }), let expanded = expandedFrame else { return }
        state.isExpanded = true
        animateFrame(to: expanded)
    }
    
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        guard state.isExpanded, !_isAnimating.withLock({ $0 }) else { return }
        
        collapseTimer?.invalidate()
        collapseTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            Task { @MainActor in
                if !self.state.isHoveringPopover, let collapsed = self.collapsedFrame {
                    self.state.isExpanded = false
                    self.animateFrame(to: collapsed)
                }
            }
        }
    }
    
    private func animateFrame(to newFrame: NSRect) {
        state.isAnimating = true 
        _isAnimating.withLock { $0 = true }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.3
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.animator().setFrame(newFrame, display: false)
        }, completionHandler: {
            self._isAnimating.withLock { $0 = false }
            Task { @MainActor in
                self.state.isAnimating = false
                self.checkMousePosition()
            }
        })
    }
    
    func menuPresentationEnded() {
        guard !state.isAnimating else { return }
        checkMousePosition()
    }

    private func checkMousePosition() {
        guard let window = NSApp.windows.first(where: { $0 == self }) else { return }
        let mouseLocation = NSEvent.mouseLocation
        let isInside = window.frame.contains(mouseLocation)
        
        if isInside && !state.isExpanded {
            expandIfNeeded()
        } else if !isInside && state.isExpanded && !state.isHoveringPopover, let collapsed = collapsedFrame {
            state.isExpanded = false
            animateFrame(to: collapsed)
        }
    }

    private func observePreferredWidth() {
        state.$preferredContentWidth
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] width in
                self?.applyPreferredWidth(width)
            }
            .store(in: &cancellables)

        state.$minimumContentWidth
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.applyPreferredWidth(self.state.preferredContentWidth)
            }
            .store(in: &cancellables)
    }

    private func applyPreferredWidth(_ width: CGFloat) {
        guard let collapsed = collapsedFrame,
              let template = expandedTemplateFrame else { return }

        let configuredMinimum = max(state.minimumContentWidth, collapsed.width)
        let contentWidth = max(width, 0)
        let desiredWidth = max(contentWidth, configuredMinimum)
        let screenFrame = targetScreenFrame == .zero ? (screen?.frame ?? frame) : targetScreenFrame
        let screenWidthLimit = max(screenFrame.width - 20, collapsed.width)
        let clampedWidth = min(desiredWidth, screenWidthLimit)
        let centerX = collapsed.midX
        let desiredOriginX = centerX - (clampedWidth / 2)
        let safeMargin: CGFloat = 10
        let minX = screenFrame.minX + safeMargin
        let maxX = screenFrame.maxX - clampedWidth - safeMargin
        let constrainedOriginX = min(max(desiredOriginX, minX), maxX)
        let newFrame = NSRect(
            x: constrainedOriginX,
            y: template.origin.y,
            width: clampedWidth,
            height: template.height
        )

        expandedFrame = newFrame
        state.expandedContentSize = newFrame.size

        if state.isExpanded {
            animateFrame(to: newFrame)
        }
    }
}

class OLoveBarWindow: NSWindow, WindowMarker {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}


@MainActor
func setupWindow<Content: View>(
    frame: NSRect, 
    config: Config, 
    level: NSWindow.Level,
    _ color: CGColor = .clear, 
    @ViewBuilder view: @escaping () -> Content
    ) -> OLoveBarWindow 
    {
        let window = OLoveBarWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.level = level
        window.ignoresMouseEvents = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.hasShadow = false
        window.orderBack(nil)

        let container = NSView(frame: frame)
        container.wantsLayer = true
        container.layer?.backgroundColor = color
        container.layer?.isOpaque = false
        container.layer?.cornerRadius = config.windowCornerRadius
        container.layer?.masksToBounds = true

        let hostingView = NSHostingView(rootView: view()
                                            .frame(maxWidth: .infinity, maxHeight: .infinity))
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hostingView)

        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: container.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        window.contentView = container
        window.orderFront(nil)
        return window
}

@MainActor
func setupNotchWindow<Content: View>(
    frame: NSRect, 
    config: Config, 
    level: NSWindow.Level,
    screenFrame: NSRect,
    notchWidth: CGFloat,
    notchHeight: CGFloat,
    @ViewBuilder view: @escaping (NotchWindowState) -> Content
    ) -> NotchWindow 
    {
        let window = NotchWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.targetScreenFrame = screenFrame
        window.state.notchWidth = notchWidth
        window.state.notchHeight = notchHeight
        window.isOpaque = false
        window.isReleasedWhenClosed = false
        window.backgroundColor = .clear
        window.level = level
        window.ignoresMouseEvents = false
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        window.hasShadow = false
        window.orderBack(nil)

        let container = NSView(frame: frame)
        container.wantsLayer = true
        container.layer?.backgroundColor = .clear
        container.layer?.isOpaque = false
        container.layer?.cornerRadius = config.windowCornerRadius
        // The notch hangs from the top edge of the screen: round only the two
        // bottom corners so the shape never visually detaches from the top.
        // (Non-flipped layer coordinates: minY corners are the bottom ones.)
        container.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        container.layer?.masksToBounds = true

        let hostingView = NSHostingView(rootView: view(window.state)
                                            .frame(maxWidth: .infinity, maxHeight: .infinity))
        // The SwiftUI content is laid out at the final expanded size even while
        // collapsed; it must never drive the window frame through Auto Layout.
        hostingView.sizingOptions = []
        hostingView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(hostingView)

        NSLayoutConstraint.activate([
            hostingView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            hostingView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            hostingView.topAnchor.constraint(equalTo: container.topAnchor),
            hostingView.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        window.contentView = container
        window.state.updateMinimumWidth(config.notchMinimumWidth)
        window.orderFront(nil)
        return window
}
