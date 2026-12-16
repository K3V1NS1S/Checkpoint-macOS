import Foundation

/// Impostazioni globali dell'app.
struct AppSettings: Codable, Equatable {
    /// Interruttore generale (Attivo / Pausa) mostrato anche nel popover della menu bar.
    var monitoringEnabled: Bool = true

    /// Mette in pausa i timer quando l'utente non tocca mouse/tastiera.
    var idleDetectionEnabled: Bool = true
    var idleThresholdSeconds: Double = 120

    /// Impostazioni di notifica globali (usate dai profili senza override).
    var notification = NotificationSettings()
}

/// Struttura scritta su disco in `Application Support/Checkpoint/config.json`.
struct PersistedConfig: Codable {
    var version: Int = 1
    var profiles: [MonitoredAppProfile]
    var settings: AppSettings
}
