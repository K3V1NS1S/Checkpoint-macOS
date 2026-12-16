import AppKit
import SwiftUI

/// Contenitore dei servizi condivisi (un'unica istanza per tutta la vita dell'app).
@MainActor
final class AppEnvironment {
    static let shared = AppEnvironment()

    let store = SettingsStore()
    let permissions = PermissionManager()
    let launchAtLogin = LaunchAtLoginManager()
    let detector = SaveDetectorManager()
    let alerts = AlertCenter()

    lazy var monitor = AppMonitorManager(store: store, permissions: permissions, detector: detector, alerts: alerts)
    lazy var settingsWindow = SettingsWindowController(env: self)

    private init() {}

    func start() {
        alerts.start()
        monitor.start()
    }

    func shutdown() {
        monitor.stop()
        store.saveNow()
    }
}

// MARK: - Finestra Impostazioni

/// Finestra dedicata (`NSWindow`) per le impostazioni complete.
/// Usiamo una finestra nostra invece della scena `Settings` perché in un'app `LSUIElement`
/// quest'ultima non viene portata in primo piano in modo affidabile.
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let env: AppEnvironment
    private var window: NSWindow?

    init(env: AppEnvironment) {
        self.env = env
        super.init()
    }

    func show() {
        if window == nil {
            let root = SettingsView()
                .environmentObject(env.store)
                .environmentObject(env.permissions)
                .environmentObject(env.launchAtLogin)
            let controller = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: controller)
            window.title = "Checkpoint — Impostazioni"
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            window.setContentSize(NSSize(width: 880, height: 680))
            window.minSize = NSSize(width: 780, height: 560)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        env.permissions.refresh()
        env.permissions.startPolling()
        env.launchAtLogin.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        env.permissions.stopPolling()
    }
}
