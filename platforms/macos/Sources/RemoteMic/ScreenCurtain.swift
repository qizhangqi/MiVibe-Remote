import AppKit
import CoreGraphics
import IOKit.pwr_mgt

/// Local addition: the screen keys. 黑幕 covers every screen with black and
/// takes the keyboard, so nothing typed or clicked reaches an app; 关屏幕 puts
/// the displays to sleep for real. Every step logs as `SCREEN …`.
/// Runs on the main thread, where the remote's HID callbacks arrive.
struct ScreenControl {
    var screenUnavailable: () -> Bool
    var curtainShown: () -> Bool
    var perform: (ScreenKeyStep) -> Void

    static let live = ScreenControl(
        screenUnavailable: { DisplayPower.screenUnavailable },
        curtainShown: { ScreenCurtain.shared.isShown },
        perform: { step in
            switch step {
            case .showCurtain: ScreenCurtain.shared.show()
            case .liftCurtain: ScreenCurtain.shared.lift(reason: "remote")
            case .sleepDisplays: DisplayPower.sleep()
            case .wakeDisplays: DisplayPower.wake()
            }
        }
    )
}

final class ScreenCurtain {
    static let shared = ScreenCurtain()

    private var panels: [NSPanel] = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    var isShown: Bool { !panels.isEmpty }

    func show() {
        guard !isShown else { return }
        panels = NSScreen.screens.map(Self.makePanel)
        panels.first?.makeKey()
        // Display sleep and screen lock both end the curtain. The Mac's own
        // power key does both, so it is the way out when the remote is not
        // at hand: press it, unlock, and the desktop is back.
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.screensDidSleepNotification) { [weak self] in
            self?.lift(reason: "display_sleep")
        }
        observe(DistributedNotificationCenter.default(), Notification.Name("com.apple.screenIsLocked")) { [weak self] in
            self?.lift(reason: "screen_locked")
        }
        // An app that brings itself forward would get the keyboard back.
        observe(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification) { [weak self] in
            self?.panels.first?.makeKey()
        }
        AppLogger.shared.write("SCREEN CURTAIN on screens=\(panels.count)")
    }

    func lift(reason: String) {
        guard isShown else { return }
        observers.forEach { center, token in center.removeObserver(token) }
        observers = []
        panels.forEach { $0.orderOut(nil) }
        panels = []
        AppLogger.shared.write("SCREEN CURTAIN off reason=\(reason)")
    }

    private func observe(_ center: NotificationCenter, _ name: Notification.Name, _ handler: @escaping () -> Void) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { _ in handler() }))
    }

    /// A non-activating panel takes the keyboard without making MiVibe the
    /// active app, so when the curtain lifts the app underneath simply gets
    /// its keyboard back.
    private static func makePanel(for screen: NSScreen) -> NSPanel {
        let panel = CurtainPanel(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .black
        panel.level = .screenSaver
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.setFrame(screen.frame, display: false)
        panel.orderFrontRegardless()
        return panel
    }
}

/// Swallows the keyboard: no beep for unhandled keys, and Command shortcuts
/// (⌘Q, ⌘W…) do nothing either.
private final class CurtainPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override func keyDown(with event: NSEvent) {}
    override func performKeyEquivalent(with event: NSEvent) -> Bool { true }
}

enum DisplayPower {
    /// A press right after the displays woke is taken as the press that woke them.
    static let justWokeInterval: TimeInterval = 2

    private static var lastWake = Date.distantPast
    private static var wakeObserver: NSObjectProtocol?
    private static var wakeAssertion = IOPMAssertionID(0)

    /// Started with the remote, so a wake the remote's own key causes is seen.
    static func startTracking() {
        guard wakeObserver == nil else { return }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { _ in lastWake = Date() }
    }

    static var screenUnavailable: Bool {
        CGDisplayIsAsleep(CGMainDisplayID()) != 0
            || Date().timeIntervalSince(lastWake) < justWokeInterval
            || screenIsLocked
    }

    private static var screenIsLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    static func sleep() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["displaysleepnow"]
        do {
            try process.run()
            AppLogger.shared.write("SCREEN DISPLAY sleep")
        } catch {
            AppLogger.shared.write("SCREEN DISPLAY sleep failed error=\(error.localizedDescription)")
        }
    }

    static func wake() {
        let result = IOPMAssertionDeclareUserActivity(
            "MiVibe Remote wake" as CFString,
            kIOPMUserActiveLocal,
            &wakeAssertion
        )
        AppLogger.shared.write("SCREEN DISPLAY wake result=\(result)")
    }
}
