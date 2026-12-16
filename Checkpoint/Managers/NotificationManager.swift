import AppKit
import UserNotifications

/// Modalità A: notifica standard macOS (`UNUserNotificationCenter`) con azioni rapide "Salva ora" / "Posticipa".
/// Il suono è gestito da `AlertCenter` (così vale per entrambe le modalità e supporta file personalizzati).
@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let categoryID = "CHECKPOINT_ALERT"
    static let actionSave = "CHECKPOINT_SAVE_NOW"
    static let actionSnooze = "CHECKPOINT_SNOOZE"

    /// Azione "Salva ora" scelta dall'utente sulla notifica (id = id profilo).
    var onSaveNow: ((UUID) -> Void)?
    /// Azione "Posticipa" scelta dall'utente sulla notifica.
    var onSnooze: ((UUID) -> Void)?

    /// Le notifiche funzionano solo dentro un vero bundle `.app`.
    private var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    func configure() {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let save = UNNotificationAction(identifier: Self.actionSave, title: "Salva ora", options: [])
        let snooze = UNNotificationAction(identifier: Self.actionSnooze, title: "Posticipa", options: [])
        let category = UNNotificationCategory(
            identifier: Self.categoryID,
            actions: [save, snooze],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])
    }

    /// Invia (o sostituisce) la notifica con identificatore `id`.
    func post(id: UUID, title: String, body: String, threadID: String) {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        Task {
            let current = await center.notificationSettings()
            if current.authorizationStatus == .notDetermined {
                _ = try? await center.requestAuthorization(options: [.alert, .sound])
            }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = nil                      // suono riprodotto da AlertCenter
            content.categoryIdentifier = Self.categoryID
            content.threadIdentifier = threadID
            content.userInfo = ["alertID": id.uuidString]
            let request = UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil)
            try? await center.add(request)
        }
    }

    /// Rimuove la notifica dal Centro Notifiche (salvataggio rilevato, snooze, scadenza).
    func remove(id: UUID) {
        guard isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [id.uuidString])
        center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
    }

    // MARK: UNUserNotificationCenterDelegate

    /// Mostra la notifica anche se (per caso) l'app risulta in primo piano.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let action = response.actionIdentifier
        let idString = response.notification.request.content.userInfo["alertID"] as? String
        await handle(action: action, alertID: idString)
    }

    private func handle(action: String, alertID: String?) {
        guard let alertID, let id = UUID(uuidString: alertID) else { return }
        switch action {
        case Self.actionSave: onSaveNow?(id)
        case Self.actionSnooze: onSnooze?(id)
        default: break
        }
    }
}
