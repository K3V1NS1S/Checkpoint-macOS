import Foundation

/// Quando il timer di un profilo deve contare.
enum MonitorMode: String, Codable, CaseIterable, Identifiable {
    /// Conta solo mentre l'app è l'app in primo piano.
    case whileFrontmost
    /// Conta finché l'app è in esecuzione (anche in background).
    case whileRunning

    var id: String { rawValue }

    var title: String {
        switch self {
        case .whileFrontmost: return "Solo quando è in primo piano"
        case .whileRunning: return "Finché è in esecuzione"
        }
    }
}

/// Metodi di rilevamento del salvataggio attivi per un profilo.
struct DetectionOptions: Codable, Equatable {
    /// Legge lo stato "documento modificato" (AXEdited) tramite Accessibility API.
    var useDirtyState: Bool = true
    /// Con il rilevamento Dirty attivo, non avvisa se tutte le finestre risultano già salvate.
    var skipAlertWhenClean: Bool = true
    /// Intercetta Cmd+S mentre l'app è in primo piano.
    var useCmdS: Bool = true
    /// Monitora un file o una cartella di progetto.
    var useFileMonitor: Bool = false
    var watchedPath: String? = nil
}

/// Profilo indipendente di un'app monitorata.
struct MonitoredAppProfile: Codable, Identifiable, Equatable {
    static let defaultMessage = "Lavori su {app_name} da {elapsed_time} senza salvare. Salva il progetto!"

    var id = UUID()
    var bundleID: String
    var name: String
    var appPath: String?
    var isEnabled: Bool = true

    /// Intervallo tra un avviso e il successivo, in secondi.
    var intervalSeconds: Double = 600
    /// Messaggio con variabili `{app_name}`, `{elapsed_time}`, `{interval}`.
    var message: String = MonitoredAppProfile.defaultMessage
    var monitorMode: MonitorMode = .whileFrontmost
    var detection = DetectionOptions()

    /// `nil` = usa le impostazioni di notifica globali.
    var customNotification: NotificationSettings? = nil
}
