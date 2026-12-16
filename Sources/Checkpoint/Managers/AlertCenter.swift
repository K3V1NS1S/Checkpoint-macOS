import AppKit

/// Descrizione di un avviso da mostrare (reale o di prova).
struct AlertRequest {
    /// Id del profilo (per gli avvisi reali) oppure un UUID casuale (anteprima).
    let id: UUID
    let appName: String
    let bundleID: String
    let appPath: String?
    let pid: pid_t?
    let message: String
    let settings: NotificationSettings
    let isPreview: Bool
}

/// Punto unico per mostrare avvisi: suono + (notifica standard | banner overlay).
@MainActor
final class AlertCenter {
    let overlay = OverlayWindowManager()
    let notifications = NotificationManager()

    /// L'utente ha chiesto "Salva ora" (banner o notifica).
    var onSaveNow: ((UUID) -> Void)?
    /// L'utente ha chiesto "Posticipa" (con i minuti configurati).
    var onSnooze: ((UUID, TimeInterval) -> Void)?
    /// L'avviso è sparito senza salvataggio/snooze (scadenza automatica).
    var onExpired: ((UUID) -> Void)?

    private var standardExpiry: [UUID: Task<Void, Never>] = [:]
    private var standardSnoozeMinutes: [UUID: Double] = [:]

    func start() {
        notifications.configure()

        overlay.onSaveNow = { [weak self] id in self?.onSaveNow?(id) }
        overlay.onSnooze = { [weak self] id, minutes in self?.onSnooze?(id, minutes * 60) }
        overlay.onExpired = { [weak self] id in self?.onExpired?(id) }

        notifications.onSaveNow = { [weak self] id in self?.onSaveNow?(id) }
        notifications.onSnooze = { [weak self] id in
            guard let self else { return }
            let minutes = self.standardSnoozeMinutes[id] ?? 5
            self.onSnooze?(id, minutes * 60)
        }
    }

    // MARK: Mostra / chiudi

    func present(_ request: AlertRequest) {
        SoundPlayer.shared.play(request.settings.sound)

        switch request.settings.mode {
        case .overlay:
            overlay.show(request)

        case .standard:
            standardSnoozeMinutes[request.id] = request.settings.snoozeMinutes
            notifications.post(
                id: request.id,
                title: "Checkpoint · \(request.appName)",
                body: request.message,
                threadID: request.bundleID
            )
            // La notifica di sistema non può "restare" da sola: se è a scomparsa la rimuoviamo noi.
            standardExpiry[request.id]?.cancel()
            standardExpiry[request.id] = nil
            if request.settings.dismissMode == .autoDismiss || request.isPreview {
                let seconds = max(2, request.settings.autoDismissSeconds)
                let id = request.id
                standardExpiry[id] = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    guard !Task.isCancelled else { return }
                    self?.notifications.remove(id: id)
                    self?.standardExpiry[id] = nil
                    self?.onExpired?(id)
                }
            }
        }
    }

    /// Chiude overlay e notifica di sistema di un avviso.
    func dismiss(id: UUID) {
        overlay.hide(id: id)
        notifications.remove(id: id)
        standardExpiry[id]?.cancel()
        standardExpiry[id] = nil
    }

    /// Chiude tutto (pausa del monitoraggio, uscita dall'app).
    func dismissAll(ids: [UUID]) {
        ids.forEach { dismiss(id: $0) }
    }

    // MARK: Anteprima ("Prova notifica")

    /// Mostra subito un avviso con le impostazioni correnti (anche non ancora salvate).
    func preview(appName: String,
                 bundleID: String,
                 appPath: String?,
                 messageTemplate: String,
                 intervalSeconds: TimeInterval,
                 settings: NotificationSettings) {
        let message = MessageFormatter.render(
            template: messageTemplate,
            appName: appName,
            elapsed: 25 * 60,
            interval: intervalSeconds
        )
        let request = AlertRequest(
            id: UUID(),
            appName: appName,
            bundleID: bundleID,
            appPath: appPath,
            pid: nil,
            message: message,
            settings: settings,
            isPreview: true
        )
        present(request)
    }
}
