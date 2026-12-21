import Cocoa
@preconcurrency import ApplicationServices
import SwiftUI

class SilentApp: NSApplication {
    override func finishLaunching() {
        self.setActivationPolicy(.prohibited)
        super.finishLaunching()
    }
}

@main
@MainActor
class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        setbuf(stdout, nil)
        setbuf(stderr, nil)
        let app = SilentApp.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }

    private var displayWindows: [String: (bar: OLoveBarWindow, notch: NotchWindow)] = [:]
    private let displayConfigs: DisplayConfigStore = {
        let base = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/olovebar")
        return DisplayConfigStore(directory: base.appendingPathComponent("displays", isDirectory: true),
                                  original: base.appendingPathComponent("olovebar.toml"))
    }()
    private var primaryDisplayID: String?
    private var barsHidden = false
    private var fullscreenDisplayID: String?
    private var fullscreenCheckGeneration = 0
    var config: Config?
    var notificationPlacementController: NotificationPlacementController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        print("[info]:[AppDelegate] Application did finish launching")
        _ = GlobalModels.shared.playerModel // Trigger initialization
        setupSignalHandlers()
        requestAccessibilityIfNeeded()
        setupWindows()
        subscribeNotifications()

        if config?.notionEnabled == true {
            _ = GlobalModels.shared.notesModel
        }

        if let config = config {
            notificationPlacementController = NotificationPlacementController(config: config)
        }
    }


    func requestAccessibilityIfNeeded() {
        if AXIsProcessTrusted() {
            return
        }

        let options: NSDictionary = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as NSString: true
        ]

        AXIsProcessTrustedWithOptions(options)
    }


    private func displayID(_ screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    private func configuration(for id: String) -> Config {
        if id == primaryDisplayID { return Config.shared }
        return displayConfigs.config(for: id)
    }

    @MainActor
    private func setupWindows() {
        config = Config.shared
        if primaryDisplayID == nil {
            let saved = UserDefaults.standard.string(forKey: "primaryDisplayID")
            let initial = NSScreen.screens.first.flatMap(displayID)
            primaryDisplayID = saved ?? initial
            if saved == nil, let initial { UserDefaults.standard.set(initial, forKey: "primaryDisplayID") }
        }
        rebuildDisplayWindows()
        NotificationCenter.default.addObserver(self, selector: #selector(displaysChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func displaysChanged(_ notification: Notification) {
        rebuildDisplayWindows()
    }

    private func rebuildDisplayWindows() {
        if primaryDisplayID == nil, let first = NSScreen.screens.first.flatMap(displayID) {
            primaryDisplayID = first
            UserDefaults.standard.set(first, forKey: "primaryDisplayID")
        }
        for windows in displayWindows.values {
            windows.bar.orderOut(nil)
            windows.notch.orderOut(nil)
            windows.bar.close()
            windows.notch.close()
        }
        displayWindows.removeAll()
        let level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        for screen in NSScreen.screens {
            guard let id = displayID(screen), displayWindows[id] == nil else { continue }
            let config = configuration(for: id)
            let screenFrame = screen.frame
            let left = screen.auxiliaryTopLeftArea
            let right = screen.auxiliaryTopRightArea
            let geometry = DisplayGeometry(
                screen: screenFrame, barHeight: config.barHeight,
                horizontalCut: config.barHorizontalCut, verticalCut: config.barVerticalCut,
                physicalNotchWidth: left.flatMap { l in right.map { screenFrame.width - l.width - $0.width } },
                physicalNotchHeight: left?.height
            )
            let bar = OLoveBar.setupWindow(frame: geometry.bar, config: config, level: level) {
                BarContentView(config: config).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            let notchFrame = geometry.notch
            let notch = OLoveBar.setupNotchWindow(frame: notchFrame, config: config, level: level + 4,
                                                    screenFrame: screenFrame, notchWidth: geometry.notchWidth,
                                                    notchHeight: geometry.notchHeight, .black) { state in
                NotchContentView(config: config, state: state)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            let expanded = NSRect(x: notchFrame.minX - 250, y: notchFrame.minY - 100,
                                  width: notchFrame.width + 500, height: notchFrame.height + 100)
            notch.setupHoverTracking(collapsedFrame: notchFrame, expandedFrame: expanded)
            displayWindows[id] = (bar, notch)
            if barsHidden && (fullscreenDisplayID == nil || fullscreenDisplayID == id) && config.hideWindowOnFullScreen {
                bar.orderOut(nil)
                notch.orderOut(nil)
            }
        }
    }

    private func subscribeNotifications() {
        let ncs = NSWorkspace.shared.notificationCenter
        ncs.addObserver(self, selector: #selector(updateState(_:)),
                        name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        ncs.addObserver(self, selector: #selector(updateState(_:)),
                        name: NSWorkspace.didActivateApplicationNotification, object: nil)
    }

    @MainActor
    @objc private func updateState(_ notification: Notification) {
        guard displayWindows.keys.contains(where: { configuration(for: $0).hideWindowOnFullScreen }) else {
            fullscreenCheckGeneration += 1
            applyBarVisibility(hidden: false, position: nil)
            return
        }

        // Space-change notifications carry no app info: fall back to the frontmost app.
        let app = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
            ?? NSWorkspace.shared.frontmostApplication
        fullscreenCheckGeneration += 1
        let generation = fullscreenCheckGeneration
        guard let app else {
            applyBarVisibility(hidden: false, position: nil)
            return
        }
        let pid = app.processIdentifier
        let bundleID = app.bundleIdentifier

        // The AX fullscreen check is synchronous IPC to the target app and can
        // block on an unresponsive process: keep it off the main thread.
        Task.detached { [weak self] in
            let fullscreen = Self.fullscreenState(pid: pid, bundleID: bundleID)
            Task { @MainActor in
                guard let self, self.fullscreenCheckGeneration == generation else { return }
                self.applyBarVisibility(hidden: fullscreen.hidden, position: fullscreen.position)
            }
        }
    }

    @MainActor
    private func applyBarVisibility(hidden: Bool, position: CGPoint?) {
        barsHidden = hidden
        fullscreenDisplayID = position.flatMap { point in
            NSScreen.screens.first { screen in
                guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
                return CGDisplayBounds(CGDirectDisplayID(number.uint32Value)).contains(point)
            }.flatMap(displayID)
        }
        for (id, windows) in displayWindows {
            let shouldHide = hidden && (fullscreenDisplayID == nil || fullscreenDisplayID == id) && configuration(for: id).hideWindowOnFullScreen
            if shouldHide {
                windows.bar.orderOut(nil)
                windows.notch.orderOut(nil)
            } else {
                windows.bar.orderFront(nil)
                windows.notch.orderFront(nil)
            }
        }
    }

    private nonisolated static func fullscreenState(pid: pid_t, bundleID: String?) -> (hidden: Bool, position: CGPoint?) {
        if MenuAccessPermission.current == .systemAppProtectionOverride,
           bundleID?.isEmpty != false { return (false, nil) }
        guard MenuAccessPermission.isTrusted(targetBundleID: bundleID) else { return (false, nil) }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var frontWindow: AnyObject?
        guard AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &frontWindow) == .success,
              let frontWindow, CFGetTypeID(frontWindow) == AXUIElementGetTypeID() else { return (false, nil) }
        let window = frontWindow as! AXUIElement
        var fullscreenValue: AnyObject?
        guard AXUIElementCopyAttributeValue(window, "AXFullScreen" as CFString, &fullscreenValue) == .success,
              fullscreenValue as? Bool == true else { return (false, nil) }
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue,
              CFGetTypeID(positionValue) == AXValueGetTypeID(), CFGetTypeID(sizeValue) == AXValueGetTypeID()
        else { return (true, nil) }
        var position = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(positionValue as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeValue as! AXValue, .cgSize, &size) else { return (true, nil) }
        return (true, CGPoint(x: position.x + size.width / 2, y: position.y + size.height / 2))
    }

    @MainActor
    private func setupSignalHandlers() {
        signal(SIGINT) { _ in
            print("\nReceived SIGINT, exiting...")
            DispatchQueue.main.async {
                NSApplication.shared.terminate(nil)
            }
        }
        
        signal(SIGTERM) { _ in
            print("\nReceived SIGTERM, exiting...")
            DispatchQueue.main.async {
                NSApplication.shared.terminate(nil)
            }
        }
    }
}
