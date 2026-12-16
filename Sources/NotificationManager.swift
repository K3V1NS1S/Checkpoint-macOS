import AppKit
import UserNotifications

// MARK: - Libreria dei suoni

enum SoundLibrary {
    static let systemSoundNames: [String] = [
        "Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero",
        "Morse", "Ping", "Pop", "Purr", "Sosumi", "Submarine", "Tink"
    ]

    /// Cartella in cui vengono copiati i suoni importati dall'utente.
    static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return base.appendingPathComponent("Checkpoint", isDirectory: true)
            .appendingPathComponent("Sounds", isDirectory: true)
    }

    static func list() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    static func url(for name: String) -> URL? {
        if name.isEmpty {
            return nil
        }
        let candidate = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    /// Copia un file audio (.wav, .mp3, .aiff…) nella cartella dell'app e ne restituisce il nome.
    static func importSound(from source: URL) throws -> String {
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent(source.lastPathComponent)
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: source, to: destination)
        return source.lastPathComponent
    }

    static func remove(name: String) {
        if let target = url(for: name) {
            try? FileManager.default.removeItem(at: target)
        }
    }
}

// MARK: - Riproduzione suoni

@MainActor
final class SoundPlayer {
    static let shared = SoundPlayer()

    private var current: NSSound?

    private init() {}

    func play(_ setting: SoundSetting) {
        current?.stop()
        current = nil

        var sound: NSSound?
        switch setting.kind {
        case .silent:
            return
        case .system:
            sound = NSSound(named: NSSound.Name(setting.systemName))
        case .custom:
            if let url = SoundLibrary.url(for: setting.customFileName) {
                sound = NSSound(contentsOf: url, byReference: false)
            }
        }

        guard let player = sound else {
            return
        }
        player.volume = Float(min(max(setting.volume, 0), 1))
        player.play()
        current = player
    }
}

// MARK: - Delegato per le notifiche standard di macOS

final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        return [.banner, .list]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let action = response.actionIdentifier
        let idString = response.notification.request.content.userInfo["profileID"] as? String
        guard let idString = idString, let id = UUID(uuidString: idString) else {
            return
        }
        await MainActor.run {
            NotificationManager.shared.handleSystemAction(action, alertID: id)
        }
    }
}

// MARK: - Gestione centralizzata degli avvisi

@MainActor
final class NotificationManager {
    static let shared = NotificationManager()

    var onSaveNow: (@MainActor (UUID) -> Void)?
    var onSnooze: (@MainActor (UUID) -> Void)?
    var onIgnore: (@MainActor (UUID) -> Void)?

    private let banners = BannerController()
    private let systemDelegate = NotificationDelegate()
    private var autoDismissTasks: [UUID: Task<Void, Never>] = [:]
    private let testAlertID = UUID()

    private let categoryIdentifier = "checkpoint.reminder"
    private let saveActionIdentifier = "checkpoint.save"
    private let snoozeActionIdentifier = "checkpoint.snooze"

    private init() {}

    /// Registra il delegato e le azioni delle notifiche standard.
    func setUp() {
        let center = UNUserNotificationCenter.current()
        center.delegate = systemDelegate

        let save = UNNotificationAction(identifier: saveActionIdentifier, title: "Salva Ora", options: [])
        let snooze = UNNotificationAction(identifier: snoozeActionIdentifier, title: "Posticipa", options: [])
        let category = UNNotificationCategory(
            identifier: categoryIdentifier,
            actions: [save, snooze],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])

        if SettingsStore.shared.settings.style == .standard {
            Task { @MainActor in
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
        }
    }

    // MARK: Mostrare un avviso

    func present(profile: AppProfile, elapsedSeconds: Int, settings: GlobalSettings, isTest: Bool) {
        let alertID = isTest ? testAlertID : profile.id
        dismiss(alertID: alertID)

        let message = TextFormat.render(message: profile.message, appName: profile.appName, elapsed: elapsedSeconds)
        SoundPlayer.shared.play(settings.sound)

        let autoSeconds: Double? = settings.dismissMode == .automatic
            ? Double(max(2, settings.autoDismissSeconds))
            : nil

        switch settings.style {
        case .banner:
            showBanner(
                alertID: alertID,
                profile: profile,
                message: message,
                settings: settings,
                autoSeconds: autoSeconds
            )
        case .standard:
            showSystemNotification(
                alertID: alertID,
                profile: profile,
                message: message,
                settings: settings,
                autoSeconds: autoSeconds
            )
        }

        if let seconds = autoSeconds {
            scheduleAutoDismiss(alertID: alertID, after: seconds)
        }
    }

    private func showBanner(
        alertID: UUID,
        profile: AppProfile,
        message: String,
        settings: GlobalSettings,
        autoSeconds: Double?
    ) {
        let model = BannerModel(
            alertID: alertID,
            title: profile.appName,
            message: message,
            appIcon: AppIconProvider.icon(forPath: profile.appPath),
            appearance: settings.appearance,
            clickThrough: settings.clickThrough,
            autoDismissSeconds: autoSeconds,
            snoozeMinutes: settings.snoozeMinutes
        )
        model.onSave = { [weak self] in self?.userChoseSave(alertID) }
        model.onSnooze = { [weak self] in self?.userChoseSnooze(alertID) }
        model.onClose = { [weak self] in self?.userChoseIgnore(alertID) }
        banners.show(id: alertID, model: model, settings: settings)
    }

    private func showSystemNotification(
        alertID: UUID,
        profile: AppProfile,
        message: String,
        settings: GlobalSettings,
        autoSeconds: Double?
    ) {
        let content = UNMutableNotificationContent()
        content.title = profile.appName
        content.body = message
        content.categoryIdentifier = categoryIdentifier
        content.userInfo = ["profileID": alertID.uuidString]
        content.sound = nil

        let request = UNNotificationRequest(identifier: requestIdentifier(for: alertID), content: content, trigger: nil)
        let fallbackSettings = settings

        Task { @MainActor [weak self] in
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            if granted {
                do {
                    try await center.add(request)
                    return
                } catch {
                    // Se l'invio fallisce si ripiega sul banner personalizzato.
                }
            }
            // Permesso negato: mostra comunque un banner così l'avviso non va perso.
            guard let self = self else {
                return
            }
            self.showBanner(
                alertID: alertID,
                profile: profile,
                message: message,
                settings: fallbackSettings,
                autoSeconds: autoSeconds
            )
        }
    }

    // MARK: Chiudere un avviso

    /// Rimuove l'avviso dallo schermo (banner o notifica di sistema) e ferma il timer di scomparsa.
    func dismiss(alertID: UUID) {
        autoDismissTasks[alertID]?.cancel()
        autoDismissTasks[alertID] = nil
        banners.hide(id: alertID)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [requestIdentifier(for: alertID)])
    }

    func dismissAll() {
        for id in Array(autoDismissTasks.keys) {
            dismiss(alertID: id)
        }
        banners.hideAll()
    }

    private func requestIdentifier(for alertID: UUID) -> String {
        "checkpoint-\(alertID.uuidString)"
    }

    private func scheduleAutoDismiss(alertID: UUID, after seconds: Double) {
        autoDismissTasks[alertID]?.cancel()
        autoDismissTasks[alertID] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self = self else {
                return
            }
            self.dismiss(alertID: alertID)
            if alertID != self.testAlertID {
                self.onIgnore?(alertID)
            }
        }
    }

    // MARK: Azioni dell'utente

    private func userChoseSave(_ alertID: UUID) {
        if alertID == testAlertID {
            dismiss(alertID: alertID)
        } else {
            onSaveNow?(alertID)
        }
    }

    private func userChoseSnooze(_ alertID: UUID) {
        if alertID == testAlertID {
            dismiss(alertID: alertID)
        } else {
            onSnooze?(alertID)
        }
    }

    private func userChoseIgnore(_ alertID: UUID) {
        dismiss(alertID: alertID)
        if alertID != testAlertID {
            onIgnore?(alertID)
        }
    }

    /// Azioni scelte dai pulsanti delle notifiche standard di macOS.
    func handleSystemAction(_ action: String, alertID: UUID) {
        if action == saveActionIdentifier {
            userChoseSave(alertID)
        } else if action == snoozeActionIdentifier {
            userChoseSnooze(alertID)
        }
    }
}
