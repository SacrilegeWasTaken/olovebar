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

    var mainWindow: OLoveBarWindow?
    var notchWindow: NotchWindow?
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
            kAXTrustedCheckOptionPrompt.takeRetainedValue() as NSString: true
        ]

        AXIsProcessTrustedWithOptions(options)
    }


    @MainActor
    private func setupWindows() {
        let config = Config.shared
        self.config = config
        
        let barHeight: CGFloat = config.barHeight
        let barHorizontalCut: CGFloat = config.barHorizontalCut
        let barVerticalCut: CGFloat = config.barVerticalCut
        let level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        guard let mainScreen = NSScreen.main else { return }
        let screenFrame = mainScreen.frame
        let frame = NSRect(
            x: barHorizontalCut,
            y: screenFrame.height - barHeight - barVerticalCut,
            width: screenFrame.width - barHorizontalCut * 2,
            height: barHeight - barVerticalCut
        )

        mainWindow = OLoveBar.setupWindow(frame: frame, config: config, level: level) {
            BarContentView(config: config)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }

        let notchFrame = NSRect(
            x: Globals.screenWidth / 2 - Globals.notchWidth / 2 + 5,
            y: screenFrame.height - Globals.notchHeight + 5, 
            width: Globals.notchWidth - 10, 
            height: Globals.notchHeight - 5
        )

        notchWindow = OLoveBar.setupNotchWindow(frame: notchFrame, config: config, level: level + 4, .black) { state in
            NotchContentView(config: config, state: state)
                .frame(width: .infinity, height: .infinity)
        }
        
        let expandedNotchFrame = NSRect(
            x: notchFrame.minX - 250,
            y: notchFrame.minY - 100,
            width: notchFrame.width + 500,
            height: notchFrame.height + 100
        )
        
        notchWindow?.setupHoverTracking(collapsedFrame: notchFrame, expandedFrame: expandedNotchFrame)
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
        guard let config, config.hideWindowOnFullScreen else { return }

        // Space-change notifications carry no app info: fall back to the frontmost app.
        let app = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
            ?? NSWorkspace.shared.frontmostApplication
        guard let pid = app?.processIdentifier else { return }

        // The AX fullscreen check is synchronous IPC to the target app and can
        // block on an unresponsive process: keep it off the main thread.
        Task.detached { [weak self] in
            let fullscreen = Self.isAppFullscreen(pid: pid)
            Task { @MainActor in
                self?.applyBarVisibility(hidden: fullscreen)
            }
        }
    }

    @MainActor
    private func applyBarVisibility(hidden: Bool) {
        guard let mainWindow, let notchWindow else { return }
        if hidden {
            mainWindow.orderOut(nil)
            notchWindow.orderOut(nil)
        } else {
            mainWindow.orderFront(nil)
            notchWindow.orderFront(nil)
        }
    }

    private nonisolated static func isAppFullscreen(pid: pid_t) -> Bool {
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, 0.5)
        var frontWindow: AnyObject?
        let result = AXUIElementCopyAttributeValue(appElement, kAXFocusedWindowAttribute as CFString, &frontWindow)
        guard result == .success, let window = frontWindow else { return false }
        // AXUIElement is a CF type; bridge always succeeds when non-nil.
        let axWindow = window as! AXUIElement

        var fullscreenValue: AnyObject?
        let fullscreenResult = AXUIElementCopyAttributeValue(axWindow, "AXFullScreen" as CFString, &fullscreenValue)
        if fullscreenResult == .success, let fullscreen = fullscreenValue as? Bool {
            return fullscreen
        }
        return false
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
