import SwiftUI

// MARK: - Modalità di notifica

enum NotificationMode: String, Codable, CaseIterable, Identifiable {
    /// Notifica di sistema (`UNUserNotificationCenter`).
    case standard
    /// Banner overlay personalizzato (`NSPanel` flottante).
    case overlay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .standard: return "Notifica standard macOS"
        case .overlay: return "Banner overlay personalizzato"
        }
    }
}

// MARK: - Posizione sulla griglia 9 punti

enum OverlayPosition: String, Codable, CaseIterable, Identifiable {
    case topLeft, topCenter, topRight
    case centerLeft, center, centerRight
    case bottomLeft, bottomCenter, bottomRight

    var id: String { rawValue }

    /// Disposizione 3x3 usata dal selettore nelle impostazioni.
    static let grid: [[OverlayPosition]] = [
        [.topLeft, .topCenter, .topRight],
        [.centerLeft, .center, .centerRight],
        [.bottomLeft, .bottomCenter, .bottomRight]
    ]

    /// 0 = sinistra, 1 = centro, 2 = destra
    var column: Int {
        switch self {
        case .topLeft, .centerLeft, .bottomLeft: return 0
        case .topCenter, .center, .bottomCenter: return 1
        case .topRight, .centerRight, .bottomRight: return 2
        }
    }

    /// 0 = alto, 1 = centro, 2 = basso
    var row: Int {
        switch self {
        case .topLeft, .topCenter, .topRight: return 0
        case .centerLeft, .center, .centerRight: return 1
        case .bottomLeft, .bottomCenter, .bottomRight: return 2
        }
    }

    var title: String {
        switch self {
        case .topLeft: return "In alto a sinistra"
        case .topCenter: return "In alto al centro"
        case .topRight: return "In alto a destra"
        case .centerLeft: return "Centro sinistra"
        case .center: return "Centro schermo"
        case .centerRight: return "Centro destra"
        case .bottomLeft: return "In basso a sinistra"
        case .bottomCenter: return "In basso al centro"
        case .bottomRight: return "In basso a destra"
        }
    }
}

// MARK: - Animazioni di entrata / uscita

enum OverlayTransition: String, Codable, CaseIterable, Identifiable {
    case fade
    case scale
    case slideFromTop
    case slideFromBottom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fade: return "Dissolvenza (Fade)"
        case .scale: return "Scala (Pop)"
        case .slideFromTop: return "Scorrimento dall'alto"
        case .slideFromBottom: return "Scorrimento dal basso"
        }
    }
}

// MARK: - Materiale sfocato

enum OverlayMaterial: String, Codable, CaseIterable, Identifiable {
    case none, ultraThin, thin, regular, thick, ultraThick

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "Nessuno (colore pieno)"
        case .ultraThin: return "Sfocatura ultra leggera"
        case .thin: return "Sfocatura leggera"
        case .regular: return "Sfocatura media"
        case .thick: return "Sfocatura forte"
        case .ultraThick: return "Sfocatura massima"
        }
    }

    /// Materiale SwiftUI corrispondente (`nil` = solo colore di sfondo).
    var swiftUIMaterial: Material? {
        switch self {
        case .none: return nil
        case .ultraThin: return Material.ultraThinMaterial
        case .thin: return Material.thinMaterial
        case .regular: return Material.regularMaterial
        case .thick: return Material.thickMaterial
        case .ultraThick: return Material.ultraThickMaterial
        }
    }
}

// MARK: - Chiusura del banner

enum DismissMode: String, Codable, CaseIterable, Identifiable {
    /// Scompare da solo dopo N secondi.
    case autoDismiss
    /// Resta visibile finché non viene rilevato il salvataggio.
    case persistentUntilSaved

    var id: String { rawValue }

    var title: String {
        switch self {
        case .autoDismiss: return "Scompare dopo N secondi"
        case .persistentUntilSaved: return "Resta fino al salvataggio"
        }
    }
}

// MARK: - Suono

enum SoundChoice: Codable, Equatable, Hashable {
    case silent
    /// Nome di un suono di sistema (es. "Glass", "Ping").
    case system(String)
    /// Nome file di un suono importato in `Application Support/Checkpoint/Sounds/`.
    case custom(String)
}

// MARK: - Aspetto del banner overlay

struct OverlayAppearance: Codable, Equatable {
    var position: OverlayPosition = .topCenter
    /// Spostamento fine rispetto alla posizione scelta, in punti. X positivo = verso destra.
    var offsetX: Double = 0
    /// Spostamento fine rispetto alla posizione scelta, in punti. Y positivo = verso il basso.
    var offsetY: Double = 0

    var backgroundColor = CodableColor(red: 0.09, green: 0.09, blue: 0.11, alpha: 1)
    var textColor = CodableColor(red: 1, green: 1, blue: 1, alpha: 1)
    var borderColor = CodableColor(red: 1.0, green: 0.62, blue: 0.04, alpha: 1)

    var cornerRadius: Double = 16
    var borderWidth: Double = 2
    /// Opacità dello sfondo (testo e pulsanti restano sempre pieni).
    var opacity: Double = 0.92
    var material: OverlayMaterial = .ultraThin
    var width: Double = 420

    var entryTransition: OverlayTransition = .slideFromTop
    var exitTransition: OverlayTransition = .fade
    /// Bordo luminoso pulsante durante l'attesa.
    var pulsingBorder: Bool = true
    /// Barra di avanzamento del tempo residuo (solo con scomparsa automatica).
    var showProgressBar: Bool = true
}

// MARK: - Impostazioni di notifica complete

struct NotificationSettings: Codable, Equatable {
    var mode: NotificationMode = .overlay
    var appearance = OverlayAppearance()
    var sound: SoundChoice = .system("Glass")
    var dismissMode: DismissMode = .persistentUntilSaved
    var autoDismissSeconds: Double = 10
    /// Se attivo l'overlay ignora il mouse (`ignoresMouseEvents`) e non mostra i pulsanti.
    var clickThrough: Bool = false
    /// Minuti di rinvio del pulsante "Posticipa".
    var snoozeMinutes: Double = 5
}
