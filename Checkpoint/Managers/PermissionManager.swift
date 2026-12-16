import SwiftUI
import ApplicationServices
import UserNotifications
import CoreGraphics

enum PermissionState: Equatable {
    case granted
    case denied
    /// Mai richiesto (solo per le notifiche).
    case notDetermined
}

/// Stato e richiesta dei permessi di sistema: Accessibilità, Monitoraggio input, Notifiche.
@MainActor
final class PermissionManager: ObservableObject {
    @Published private(set) var accessibility: PermissionState = .denied
    @Published private(set) var inputMonitoring: PermissionState = .denied
    @Published private(set) var notifications: PermissionState = .notDetermined

    private var pollTimer: Timer?

    init() {
        refresh()
        // Quando l'utente torna dall'app Impostazioni di Sistema aggiorniamo subito gli indicatori.
        // L'oggetto vive per tutta la durata dell'app: non serve rimuovere l'observer.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    // MARK: Stato

    func refresh() {
        let ax: PermissionState = AXIsProcessTrusted() ? .granted : .denied
        let input: PermissionState = CGPreflightListenEventAccess() ? .granted : .denied
        if ax != accessibility { accessibility = ax }
        if input != inputMonitoring { inputMonitoring = input }
        Task { await refreshNotifications() }
    }

    private func refreshNotifications() async {
        // `UNUserNotificationCenter` richiede un bundle vero (non funziona con un eseguibile "nudo").
        guard Bundle.main.bundleIdentifier != nil else { return }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let state: PermissionState
        switch settings.authorizationStatus {
        case .authorized, .provisional: state = .granted
        case .denied: state = .denied
        default: state = .notDetermined
        }
        if state != notifications { notifications = state }
    }

    /// Aggiorna lo stato ogni 1,5 s mentre la finestra Impostazioni è aperta.
    func startPolling() {
        guard pollTimer == nil else { return }
        let timer = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    // MARK: Richieste

    func requestAccessibility() {
        // Equivale a kAXTrustedCheckOptionPrompt: mostra il dialogo di sistema.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        refresh()
    }

    func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
        refresh()
    }

    func requestNotifications() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            await refreshNotifications()
        }
    }

    // MARK: Apertura Impostazioni di Sistema > Privacy e Sicurezza

    func openAccessibilitySettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
    }

    func openInputMonitoringSettings() {
        open("x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
    }

    func openNotificationSettings() {
        open("x-apple.systempreferences:com.apple.Notifications-Settings.extension")
    }

    private func open(_ urlString: String) {
        if let url = URL(string: urlString) {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: Riavvio dell'app

    /// Alcuni permessi (Monitoraggio input) vengono recepiti correttamente solo dopo un riavvio.
    func relaunchApp() {
        let path = Bundle.main.bundleURL.path
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 0.8; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}
