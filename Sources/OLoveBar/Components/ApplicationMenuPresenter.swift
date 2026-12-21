import AppKit
import Combine
import SwiftUI

final class ApplicationMenuAnchor {
    weak var view: NSView?
}

struct ApplicationMenuAnchorAccessor: NSViewRepresentable {
    let anchor: ApplicationMenuAnchor

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        anchor.view = view
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        anchor.view = nsView
    }
}

/// The native popup's content origin and optional screen-fit region, measured
/// from the expanded notch's actual lower edge rather than a flipped button.
struct NotchMenuPopupPlacement: Equatable {
    let point: CGPoint
    let confinement: CGRect?

    init(buttonScreenRect: CGRect, notchFrame: CGRect, visibleScreenFrame: CGRect?) {
        point = CGPoint(x: buttonScreenRect.minX, y: notchFrame.minY - 5)
        if let visibleScreenFrame, !visibleScreenFrame.isEmpty {
            let height = min(point.y, visibleScreenFrame.maxY) - visibleScreenFrame.minY
            // Let AppKit choose standard screen bounds if there is not even
            // enough room below the notch for one ordinary menu row.
            if height >= 32 {
                confinement = CGRect(x: visibleScreenFrame.minX, y: visibleScreenFrame.minY,
                                     width: visibleScreenFrame.width, height: height)
                return
            }
        }
        confinement = nil
    }
}

/// A visible native root button rectangle in screen coordinates.
struct ApplicationMenuRootRegion: Equatable {
    let id: String
    let rect: CGRect
    let canOpen: Bool
}

/// A deliberate root switch requires a unique hit, actual pointer movement
/// since the last opened root, and a short dwell. A stationary pointer cannot
/// trigger a switch even if menu layout or window geometry changes.
struct ApplicationMenuRootSwitch {
    private(set) var committedID: String?
    private var committedPoint: CGPoint?
    private var previousSample: CGPoint?
    private var candidate: (id: String, since: ContinuousClock.Instant)?

    mutating func commit(_ id: String, at point: CGPoint) {
        committedID = id
        committedPoint = point
        previousSample = point
        candidate = nil
    }

    mutating func resetCandidate() {
        candidate = nil
    }

    mutating func consider(at point: CGPoint, regions: [ApplicationMenuRootRegion],
                           now: ContinuousClock.Instant) -> String? {
        let moved = previousSample.map { hypot(point.x - $0.x, point.y - $0.y) >= 0.5 } ?? false
        previousSample = point
        guard let id = destination(at: point, regions: regions) else {
            candidate = nil
            return nil
        }
        guard let candidate, candidate.id == id else {
            candidate = moved ? (id, now) : nil
            return nil
        }
        return candidate.since.duration(to: now) >= .milliseconds(75) ? id : nil
    }

    func confirms(_ id: String, at point: CGPoint, regions: [ApplicationMenuRootRegion]) -> Bool {
        candidate?.id == id && destination(at: point, regions: regions) == id
    }

    static func highlightedRoot(tracking: Bool, selected: String?, hovered: String?) -> String? {
        tracking ? selected : hovered
    }

    static func uniqueOpenRoot(at point: CGPoint, regions: [ApplicationMenuRootRegion]) -> String? {
        let hits = regions.filter { $0.rect.contains(point) }
        guard hits.count == 1, let hit = hits.first, hit.canOpen else { return nil }
        return hit.id
    }

    private func destination(at point: CGPoint, regions: [ApplicationMenuRootRegion]) -> String? {
        guard let committedPoint, hypot(point.x - committedPoint.x, point.y - committedPoint.y) >= 3,
              let id = Self.uniqueOpenRoot(at: point, regions: regions), id != committedID else { return nil }
        return id
    }
}

/// One presenter per notch strip. Native buttons provide exact, nonoverlapping
/// anchor rectangles and receive synchronous highlight updates from this owner.
@MainActor
final class ApplicationMenuPresenter: ObservableObject {
    private(set) var selectedID: String?
    private var hoveredID: String?
    private var host: NSMenuHosting?
    private var targetObservation: AnyCancellable?

    private enum RootReason { case click, hover }
    private struct Root {
        let item: MenuItemData
        weak var button: ApplicationMenuRootButton?
        let reason: RootReason
    }

    private struct Registration {
        weak var button: ApplicationMenuRootButton?
    }

    private var registrations: [String: Registration] = [:]
    private var pendingRoot: Root?
    private var hoverTimer: Timer?
    private var clickMonitor: Any?
    private var switchState = ApplicationMenuRootSwitch()
    private var sessionPID: pid_t?
    private weak var sessionWindow: NSWindow?
    private var sessionActive = false
    private var cancelled = false
    private var prefetchTask: Task<Void, Never>?
    private weak var prefetchModel: ActiveAppModel?
    private var prefetchItem: MenuItemData?
    private var prefetchConsumer: UUID?

    var isShowing: Bool { sessionActive }

    fileprivate func register(_ button: ApplicationMenuRootButton) {
        registrations[button.item.id] = Registration(button: button)
        button.setMenuHighlighted(highlightedID == button.item.id)
        if selectedID == button.item.id, !button.item.isEnabled { cancel() }
    }

    fileprivate func unregister(_ button: ApplicationMenuRootButton) {
        let id = button.item.id
        guard registrations[id]?.button === button else { return }
        registrations.removeValue(forKey: id)
        if selectedID == id { cancel() }
        if hoveredID == id { hoveredID = nil; refreshHighlights() }
        if prefetchItem?.id == id { cancelPrefetch() }
    }

    private var highlightedID: String? {
        ApplicationMenuRootSwitch.highlightedRoot(tracking: sessionActive, selected: selectedID, hovered: hoveredID)
    }

    private func refreshHighlights() {
        let active = highlightedID
        for registration in registrations.values {
            guard let button = registration.button else { continue }
            button.setMenuHighlighted(active == button.item.id)
        }
    }

    fileprivate func hover(_ hovering: Bool, item: MenuItemData, model: ActiveAppModel) {
        guard !sessionActive else { return }
        if !hovering {
            if hoveredID == item.id {
                hoveredID = nil
                refreshHighlights()
            }
            if prefetchItem?.id == item.id { cancelPrefetch() }
            return
        }
        guard item.isEnabled, !item.isHidden else { return }
        hoveredID = item.id
        refreshHighlights()
        if prefetchItem?.id != item.id { cancelPrefetch() }
        guard item.hasSubmenu, model.targetPID == item.pid,
              model.cachedMenu(for: item) == nil,
              prefetchItem?.id != item.id else { return }
        prefetchModel = model
        prefetchItem = item
        prefetchTask = Task { @MainActor [weak self, weak model] in
            do { try await Task.sleep(for: .milliseconds(120)) }
            catch { return }
            guard let self, self.prefetchItem?.id == item.id else { return }
            self.prefetchTask = nil
            guard let model, !self.sessionActive, model.targetPID == item.pid else {
                self.cancelPrefetch()
                return
            }
            self.prefetchConsumer = model.loadMenu(for: item) { [weak self] _ in
                guard let self, self.prefetchItem?.id == item.id else { return }
                self.prefetchItem = nil
                self.prefetchModel = nil
                self.prefetchConsumer = nil
            }
        }
    }

    private func cancelPrefetch(keeping itemID: String? = nil) {
        prefetchTask?.cancel()
        prefetchTask = nil
        let item = prefetchItem
        let model = prefetchModel
        let consumer = prefetchConsumer
        if let item, item.id == itemID, consumer != nil { return }
        prefetchItem = nil
        prefetchModel = nil
        prefetchConsumer = nil
        if let item, let consumer {
            model?.cancelMenuLoad(for: item, consumer: consumer)
        }
    }

    fileprivate func show(_ button: ApplicationMenuRootButton, model: ActiveAppModel) {
        model.update()
        let item = button.item
        guard item.isEnabled, !item.isHidden, model.targetPID == item.pid, let window = button.window else { return }
        if let notch = window as? NotchWindow, !notch.state.isFullyExpanded { return }
        if sessionActive {
            if item.id == selectedID {
                cancel()
            } else if item.pid == sessionPID {
                pendingRoot = Root(item: item, button: button, reason: .click)
                host?.menu.cancelTrackingWithoutAnimation()
            }
            return
        }
        cancelPrefetch(keeping: item.id)
        model.beginMenuPresentation()
        sessionActive = true
        sessionPID = item.pid
        sessionWindow = window
        hoveredID = nil
        cancelled = false
        refreshHighlights()

        let notch = window as? NotchWindow
        let priorHover = notch?.state.isHoveringPopover ?? false
        notch?.state.isHoveringPopover = true
        defer {
            hoverTimer?.invalidate()
            hoverTimer = nil
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            clickMonitor = nil
            switchState.resetCandidate()
            pendingRoot = nil
            targetObservation?.cancel()
            targetObservation = nil
            selectedID = nil
            hoveredID = nil
            sessionPID = nil
            sessionWindow = nil
            sessionActive = false
            refreshHighlights()
            cancelPrefetch()
            notch?.state.isHoveringPopover = priorHover
            notch?.menuPresentationEnded()
            model.endMenuPresentation()
        }
        targetObservation = model.$targetPID.sink { [weak self] pid in
            if pid != item.pid { self?.cancel() }
        }
        startHoverTracking()
        installClickMonitor()

        var next: Root? = Root(item: item, button: button, reason: .click)
        while let root = next, !cancelled, model.targetPID == root.item.pid {
            guard let button = root.button, button.window === sessionWindow, let window = button.window,
                  window.isVisible, !button.isHiddenOrHasHiddenAncestor,
                  button.item.id == root.item.id, button.item.isEnabled, !button.item.isHidden else { break }
            let visible = button.visibleRect.intersection(button.bounds)
            guard !visible.isEmpty else { break }
            let point = NSEvent.mouseLocation
            if root.reason == .hover, !confirmHoverSwitch(root.item.id, point: point) { break }
            let item = button.item
            cancelPrefetch(keeping: item.id)
            pendingRoot = nil
            switchState.commit(item.id, at: point)
            selectedID = item.id
            refreshHighlights()
            if !item.hasSubmenu {
                model.performAction(for: item)
                break
            }

            let buttonScreenRect = window.convertToScreen(button.convert(visible, to: nil))
            let placement = NotchMenuPopupPlacement(
                buttonScreenRect: buttonScreenRect, notchFrame: window.frame,
                visibleScreenFrame: window.screen?.visibleFrame
            )
            var pendingAction: MenuItemData?
            let menuHost = NSMenuHosting(
                model: model, branch: item, roots: model.menuItems, path: [item.title],
                isHelp: NSMenuHosting.isHelpTitle(item.title), primeCache: true,
                screenConfinement: placement.confinement
            ) { action in
                pendingAction = action
            }
            host = menuHost
            let openedAt = ProcessInfo.processInfo.systemUptime
            menuHost.menu.popUp(positioning: nil, at: placement.point, in: nil)
            menuHost.invalidate()
            host = nil
            model.update()

            if let pendingAction, !cancelled, model.targetPID == pendingAction.pid {
                model.performAction(for: pendingAction)
                break
            }
            if pendingRoot == nil, !cancelled, pendingAction == nil,
               let event = NSApp.currentEvent, event.timestamp >= openedAt,
               event.type == .leftMouseDown || event.type == .leftMouseUp {
                if let clicked = clickedRoot(event), clicked.item.id != selectedID {
                    pendingRoot = clicked
                }
            }
            next = pendingRoot
        }
    }

    func cancel() {
        cancelled = true
        pendingRoot = nil
        switchState.resetCandidate()
        cancelPrefetch()
        host?.menu.cancelTrackingWithoutAnimation()
    }

    private func startHoverTracking() {
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            MainActor.assumeIsolated { self.pollHover() }
        }
        timer.tolerance = 0.015
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func installClickMonitor() {
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            guard let self, !self.cancelled, self.host != nil, let root = self.clickedRoot(event) else { return event }
            if root.item.id == self.selectedID {
                self.cancel()
            } else {
                self.pendingRoot = root
                self.host?.menu.cancelTrackingWithoutAnimation()
            }
            return nil
        }
    }

    private func clickedRoot(_ event: NSEvent) -> Root? {
        guard let sessionWindow, event.window === sessionWindow else { return nil }
        let point = sessionWindow.convertPoint(toScreen: event.locationInWindow)
        guard NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == sessionWindow.windowNumber,
              let id = ApplicationMenuRootSwitch.uniqueOpenRoot(at: point, regions: rootRegions()),
              let button = registrations[id]?.button else { return nil }
        return Root(item: button.item, button: button, reason: .click)
    }

    private func rootRegions() -> [ApplicationMenuRootRegion] {
        guard let sessionPID, let sessionWindow, sessionWindow.isVisible else { return [] }
        if let notch = sessionWindow as? NotchWindow, !notch.state.isFullyExpanded { return [] }
        return registrations.values.compactMap { registration in
            guard let button = registration.button, button.window === sessionWindow,
                  button.item.pid == sessionPID, !button.isHiddenOrHasHiddenAncestor else { return nil }
            let visible = button.visibleRect.intersection(button.bounds)
            guard !visible.isEmpty else { return nil }
            let rect = sessionWindow.convertToScreen(button.convert(visible, to: nil))
            return ApplicationMenuRootRegion(id: button.item.id, rect: rect,
                                             canOpen: button.item.isEnabled && button.item.hasSubmenu && !button.item.isHidden)
        }
    }

    private func confirmHoverSwitch(_ id: String, point: CGPoint) -> Bool {
        guard let sessionWindow, switchState.confirms(id, at: point, regions: rootRegions()) else { return false }
        // Do not switch when a native submenu or another window covers the strip.
        return NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == sessionWindow.windowNumber
    }

    private func pollHover() {
        guard !cancelled, pendingRoot == nil, host != nil else { return }
        let point = NSEvent.mouseLocation
        let regions = rootRegions()
        guard let id = switchState.consider(at: point, regions: regions, now: .now) else { return }
        guard let sessionWindow,
              NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == sessionWindow.windowNumber,
              let button = registrations[id]?.button else {
            switchState.resetCandidate()
            return
        }
        pendingRoot = Root(item: button.item, button: button, reason: .hover)
        host?.menu.cancelTrackingWithoutAnimation()
    }
}

/// Native horizontal root buttons for the notch; each has its own real AppKit
/// view and exact frame, independent of SwiftUI background-view geometry.
struct ApplicationMenuStrip: NSViewRepresentable {
    @ObservedObject var model: ActiveAppModel
    let presenter: ApplicationMenuPresenter
    let config: Config
    let isInteractive: Bool
    let textColor: Color

    private var items: [MenuItemData] {
        Self.visibleRoots(in: model.menuItems)
    }

    static func visibleRoots(in items: [MenuItemData]) -> [MenuItemData] {
        items.filter { !$0.isHidden && !$0.isSeparator }
    }

    static func estimatedWidth(items: [MenuItemData], config: Config) -> CGFloat {
        let titlesWidth = visibleRoots(in: items)
            .reduce(CGFloat(0)) { $0 + ApplicationMenuStripNativeView.buttonWidth($1) }
        return max(120, titlesWidth + config.leftSpacing + config.rightSpacing)
    }

    func makeNSView(context: Context) -> ApplicationMenuStripNativeView {
        let view = ApplicationMenuStripNativeView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ nsView: ApplicationMenuStripNativeView, context: Context) {
        nsView.configure(items: items, model: model, presenter: presenter, config: config,
                         isInteractive: isInteractive, textColor: NSColor(textColor))
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ApplicationMenuStripNativeView, context: Context) -> CGSize? {
        nsView.intrinsicContentSize
    }

    static func dismantleNSView(_ nsView: ApplicationMenuStripNativeView, coordinator: ()) {
        nsView.invalidate()
    }
}

final class ApplicationMenuStripNativeView: NSView {
    private var buttons: [ApplicationMenuRootButton] = []
    private let emptyLabel = NSTextField(labelWithString: "")
    private var preferredSize = CGSize(width: 120, height: 33)
    private var leftInset: CGFloat = 0
    private var rightInset: CGFloat = 0
    private weak var model: ActiveAppModel?
    private weak var presenter: ApplicationMenuPresenter?
    private var isInteractive = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        emptyLabel.font = .systemFont(ofSize: 12)
        emptyLabel.lineBreakMode = .byTruncatingTail
        addSubview(emptyLabel)
    }

    required init?(coder: NSCoder) { nil }

    static func buttonWidth(_ item: MenuItemData) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 12, weight: item.isApplicationMenu ? .semibold : .regular)
        return ceil((item.title as NSString).size(withAttributes: [.font: font]).width) + 24
    }

    override var intrinsicContentSize: NSSize { preferredSize }

    func configure(items: [MenuItemData], model: ActiveAppModel, presenter: ApplicationMenuPresenter,
                   config: Config, isInteractive: Bool, textColor: NSColor) {
        self.model = model
        self.presenter = presenter
        if self.isInteractive && !isInteractive { presenter.cancel() }
        self.isInteractive = isInteractive
        leftInset = config.leftSpacing
        rightInset = config.rightSpacing
        let existing = Dictionary(uniqueKeysWithValues: buttons.map { ($0.item.id, $0) })
        let ids = Set(items.map(\.id))
        if presenter.isShowing, buttons.map({ $0.item.id }) != items.map(\.id) {
            presenter.cancel()
        }
        for button in buttons where !ids.contains(button.item.id) {
            presenter.unregister(button)
            button.removeFromSuperview()
        }
        buttons = items.map { item in
            let button = existing[item.id] ?? ApplicationMenuRootButton(item: item, owner: self)
            button.configure(item: item, interactive: isInteractive, textColor: textColor,
                             cornerRadius: config.widgetCornerRadius)
            if button.superview == nil { addSubview(button) }
            presenter.register(button)
            return button
        }

        emptyLabel.isHidden = !items.isEmpty
        emptyLabel.stringValue = model.menuError ?? (model.isLoadingMenus ? "Loading menus…" : "No menus")
        emptyLabel.textColor = textColor.withAlphaComponent(0.75)
        let contentWidth = items.isEmpty
            ? ceil((emptyLabel.stringValue as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 12)]).width) + 24
            : items.reduce(CGFloat(0)) { $0 + Self.buttonWidth($1) }
        let size = CGSize(width: max(120, contentWidth + leftInset + rightInset), height: config.widgetHeight)
        if preferredSize != size {
            preferredSize = size
            invalidateIntrinsicContentSize()
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let height = min(28, bounds.height)
        let y = bounds.midY - height / 2
        var x = bounds.minX + leftInset
        for button in buttons {
            let width = Self.buttonWidth(button.item)
            button.frame = NSRect(x: x, y: y, width: width, height: height)
            x += width
        }
        emptyLabel.frame = NSRect(x: bounds.minX + leftInset + 12, y: bounds.midY - 9,
                                  width: max(0, bounds.width - leftInset - rightInset - 24), height: 18)
    }

    fileprivate func buttonPressed(_ button: ApplicationMenuRootButton) {
        guard isInteractive, let model else { return }
        presenter?.show(button, model: model)
    }

    fileprivate func buttonHovered(_ button: ApplicationMenuRootButton, hovering: Bool) {
        guard let model else { return }
        let point = NSEvent.mouseLocation
        let actualHover = button.window.map { window in
            let visible = button.visibleRect.intersection(button.bounds)
            return !visible.isEmpty && window.convertToScreen(button.convert(visible, to: nil)).contains(point)
                && NSWindow.windowNumber(at: point, belowWindowWithWindowNumber: 0) == window.windowNumber
        } ?? false
        presenter?.hover(hovering && isInteractive && actualHover, item: button.item, model: model)
    }

    func invalidate() {
        presenter?.cancel()
        for button in buttons { presenter?.unregister(button) }
        buttons.removeAll()
    }
}

fileprivate final class ApplicationMenuRootButton: NSButton {
    private(set) var item: MenuItemData
    private weak var owner: ApplicationMenuStripNativeView?
    private var tracking: NSTrackingArea?
    private var menuHighlighted = false

    init(item: MenuItemData, owner: ApplicationMenuStripNativeView) {
        self.item = item
        self.owner = owner
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .noImage
        alignment = .center
        setButtonType(.momentaryPushIn)
        wantsLayer = true
        target = self
        action = #selector(pressed)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func configure(item: MenuItemData, interactive: Bool, textColor: NSColor, cornerRadius: CGFloat) {
        self.item = item
        title = item.title
        let font = NSFont.systemFont(ofSize: 12, weight: item.isApplicationMenu ? .semibold : .regular)
        attributedTitle = NSAttributedString(string: item.title, attributes: [
            .font: font, .foregroundColor: textColor.withAlphaComponent(item.isEnabled ? 1 : 0.45)
        ])
        isEnabled = item.isEnabled && interactive
        layer?.cornerRadius = cornerRadius
        setAccessibilityLabel(item.title)
        setAccessibilityHelp(item.hasSubmenu ? "Opens menu" : "")
    }

    func setMenuHighlighted(_ highlighted: Bool) {
        guard highlighted != menuHighlighted else { return }
        menuHighlighted = highlighted
        layer?.backgroundColor = highlighted ? NSColor.controlAccentColor.cgColor : NSColor.clear.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                  owner: self, userInfo: nil)
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { owner?.buttonHovered(self, hovering: true) }
    override func mouseExited(with event: NSEvent) { owner?.buttonHovered(self, hovering: false) }

    @objc private func pressed() { owner?.buttonPressed(self) }
}

/// Current App uses a standard vertical native menu with cascading branches.
@MainActor
final class CurrentAppMenuPresenter {
    static let shared = CurrentAppMenuPresenter()

    private var host: NSMenuHosting?
    private weak var anchor: ApplicationMenuAnchor?
    private var targetObservation: AnyCancellable?
    private var lifecycleObservations: Set<AnyCancellable> = []
    private var cancelled = false

    func toggle(below anchor: ApplicationMenuAnchor, model: ActiveAppModel) {
        if host != nil {
            cancel()
            return
        }
        model.update()
        guard let view = anchor.view, let window = view.window, window.isVisible,
              !view.isHiddenOrHasHiddenAncestor, let target = model.targetPID else { return }
        let visible = view.visibleRect.intersection(view.bounds)
        guard !visible.isEmpty else { return }
        model.beginMenuPresentation()
        cancelled = false
        self.anchor = anchor
        var pendingAction: MenuItemData?
        let menuHost = NSMenuHosting(model: model, branch: nil, roots: model.menuItems, path: []) { action in
            pendingAction = action
        }
        host = menuHost
        targetObservation = model.$targetPID.sink { [weak self] pid in
            if pid != target { self?.cancel() }
        }
        observeAnchor(window)
        defer {
            lifecycleObservations.removeAll()
            targetObservation?.cancel()
            targetObservation = nil
            menuHost.invalidate()
            host = nil
            self.anchor = nil
            model.endMenuPresentation()
        }
        let point = NSPoint(x: visible.minX, y: visible.minY - 8)
        menuHost.menu.popUp(positioning: nil, at: point, in: view)
        model.update()
        if let pendingAction, !cancelled, model.targetPID == pendingAction.pid {
            model.performAction(for: pendingAction)
        }
    }

    private func observeAnchor(_ window: NSWindow) {
        let center = NotificationCenter.default
        for notification in [NSWindow.willCloseNotification, NSWindow.didChangeScreenNotification] {
            center.publisher(for: notification, object: window)
                .sink { [weak self] _ in self?.cancel() }
                .store(in: &lifecycleObservations)
        }
        center.publisher(for: NSWindow.didChangeOcclusionStateNotification, object: window)
            .sink { [weak self, weak window] _ in
                guard let window, window.isVisible, window.occlusionState.contains(.visible) else {
                    self?.cancel()
                    return
                }
            }
            .store(in: &lifecycleObservations)
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in
                RunLoop.main.perform(inModes: [.common]) { [weak self] in
                    MainActor.assumeIsolated { self?.cancel() }
                }
            }
            .store(in: &lifecycleObservations)
    }

    func closeIfAnchored(to anchor: ApplicationMenuAnchor) {
        if self.anchor === anchor { cancel() }
    }

    private func cancel() {
        cancelled = true
        host?.menu.cancelTrackingWithoutAnimation()
    }
}
