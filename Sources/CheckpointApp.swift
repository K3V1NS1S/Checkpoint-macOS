import SwiftUI
import AppKit

/// Punto di ingresso: l'app non ha finestre proprie, vive nella barra dei menu.
/// Le finestre (Impostazioni) e il popover sono gestiti da AppDelegate e dai controller dedicati.
@main
struct CheckpointApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Nessuna icona nel Dock (in aggiunta a LSUIElement nel file Info.plist).
        NSApp.setActivationPolicy(.accessory)

        NotificationManager.shared.setUp()
        MonitorEngine.shared.start()
        menuBar = MenuBarController()

        // Al primo avvio non c'è nessuna app configurata: apre subito le Impostazioni.
        if SettingsStore.shared.profiles.isEmpty {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                SettingsWindowController.shared.show()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        NotificationManager.shared.dismissAll()
    }
}
