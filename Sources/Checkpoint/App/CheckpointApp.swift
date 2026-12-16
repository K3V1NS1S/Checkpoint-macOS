import SwiftUI
import AppKit

/// Entry point. L'app vive solo nella menu bar (`LSUIElement = true`): nessuna finestra all'avvio.
@main
struct CheckpointApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        // Scena vuota: SwiftUI richiede almeno una scena, ma le impostazioni usano una NSWindow dedicata
        // (vedi `SettingsWindowController`) e l'icona è un NSStatusItem (vedi `StatusItemController`).
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusController: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Doppia sicurezza oltre a LSUIElement nell'Info.plist: nessuna icona nel Dock.
        NSApp.setActivationPolicy(.accessory)

        let env = AppEnvironment.shared
        env.start()
        statusController = StatusItemController(env: env)

        // Primo avvio: nessun profilo, apri subito le impostazioni per guidare l'utente.
        if env.store.profiles.isEmpty {
            env.settingsWindow.show()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppEnvironment.shared.shutdown()
    }

    /// L'app resta viva anche senza finestre: è un'app da menu bar.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}
