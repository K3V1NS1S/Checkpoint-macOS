import AppKit
import SwiftUI

// MARK: - Colore serializzabile

/// Colore salvabile in UserDefaults (SwiftUI `Color` non è Codable).
struct CodableColor: Codable, Equatable {
    var red: Double
    var green: Double
    var blue: Double
    var alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    init(_ color: Color) {
        let converted = NSColor(color).usingColorSpace(.sRGB) ?? NSColor.black
        self.red = Double(converted.redComponent)
        self.green = Double(converted.greenComponent)
        self.blue = Double(converted.blueComponent)
        self.alpha = Double(converted.alphaComponent)
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    /// Luminanza percepita 0...1 (serve a scegliere testo chiaro/scuro e aspetto del vetro).
    var luminance: Double {
        0.299 * red + 0.587 * green + 0.114 * blue
    }
}

extension Binding where Value == CodableColor {
    /// Adatta un `CodableColor` a un `ColorPicker`.
    var swiftUIColor: Binding<Color> {
        Binding<Color>(
            get: { self.wrappedValue.color },
            set: { self.wrappedValue = CodableColor($0) }
        )
    }
}

// MARK: - Enumerazioni di configurazione

enum MonitorScope: String, Codable, CaseIterable, Identifiable {
    case background
    case foregroundOnly

    var id: String { rawValue }

    var label: String {
        switch self {
        case .background: return "Anche in background (app aperta)"
        case .foregroundOnly: return "Solo quando l'app è in primo piano"
        }
    }
}

enum NotificationStyle: String, Codable, CaseIterable, Identifiable {
    case standard
    case banner

    var id: String { rawValue }

    var label: String {
        switch self {
        case .standard: return "Notifica standard macOS"
        case .banner: return "Banner personalizzato"
        }
    }
}

enum DismissMode: String, Codable, CaseIterable, Identifiable {
    case automatic
    case persistent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .automatic: return "Scompare dopo un tempo impostato"
        case .persistent: return "Persistente: resta finché non salvi"
        }
    }
}

enum BannerAnimation: String, Codable, CaseIterable, Identifiable {
    case fade
    case scale
    case slideTop
    case slideBottom

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fade: return "Dissolvenza (Fade)"
        case .scale: return "Scala / Pop"
        case .slideTop: return "Scorrimento dall'alto"
        case .slideBottom: return "Scorrimento dal basso"
        }
    }
}

enum BannerPosition: String, Codable, CaseIterable, Identifiable {
    case topLeft, topCenter, topRight
    case middleLeft, center, middleRight
    case bottomLeft, bottomCenter, bottomRight

    var id: String { rawValue }

    /// 0 = alto, 1 = centro, 2 = basso
    var row: Int {
        switch self {
        case .topLeft, .topCenter, .topRight: return 0
        case .middleLeft, .center, .middleRight: return 1
        case .bottomLeft, .bottomCenter, .bottomRight: return 2
        }
    }

    /// 0 = sinistra, 1 = centro, 2 = destra
    var column: Int {
        switch self {
        case .topLeft, .middleLeft, .bottomLeft: return 0
        case .topCenter, .center, .bottomCenter: return 1
        case .topRight, .middleRight, .bottomRight: return 2
        }
    }

    static func at(row: Int, column: Int) -> BannerPosition {
        switch (row, column) {
        case (0, 0): return .topLeft
        case (0, 1): return .topCenter
        case (0, 2): return .topRight
        case (1, 0): return .middleLeft
        case (1, 1): return .center
        case (1, 2): return .middleRight
        case (2, 0): return .bottomLeft
        case (2, 1): return .bottomCenter
        default: return .bottomRight
        }
    }

    var label: String {
        switch self {
        case .topLeft: return "Angolo in alto a sinistra"
        case .topCenter: return "Alto al centro"
        case .topRight: return "Angolo in alto a destra"
        case .middleLeft: return "Sinistra al centro"
        case .center: return "Centro dello schermo"
        case .middleRight: return "Destra al centro"
        case .bottomLeft: return "Angolo in basso a sinistra"
        case .bottomCenter: return "Basso al centro"
        case .bottomRight: return "Angolo in basso a destra"
        }
    }
}

enum SoundKind: String, Codable, CaseIterable, Identifiable {
    case system
    case custom
    case silent

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Suono di sistema"
        case .custom: return "File personalizzato"
        case .silent: return "Silenzioso"
        }
    }
}

// MARK: - Profilo di un'app monitorata

struct AppProfile: Codable, Identifiable, Equatable {
    var id: UUID
    var bundleID: String
    var appName: String
    var appPath: String
    var isEnabled: Bool
    /// Intervallo tra un avviso e il successivo, in secondi.
    var intervalSeconds: Int
    var message: String
    var scope: MonitorScope
    /// Usa il pallino «documento modificato» (AXDocumentEdited) della finestra.
    var useDocumentEdited: Bool
    /// Monitoraggio opzionale di un file o di una cartella di progetto.
    var watchEnabled: Bool
    var watchedPath: String?

    static let defaultMessage = "Hai salvato {app_name}? Lavori da {elapsed_time} senza salvare."
    static let defaultIntervalSeconds = 600

    init(bundleID: String, appName: String, appPath: String) {
        self.id = UUID()
        self.bundleID = bundleID
        self.appName = appName
        self.appPath = appPath
        self.isEnabled = true
        self.intervalSeconds = AppProfile.defaultIntervalSeconds
        self.message = AppProfile.defaultMessage
        self.scope = .background
        self.useDocumentEdited = true
        self.watchEnabled = false
        self.watchedPath = nil
    }
}

// MARK: - Impostazioni globali

struct BannerAppearance: Codable, Equatable {
    var background = CodableColor(red: 0.09, green: 0.10, blue: 0.13, alpha: 0.80)
    var text = CodableColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    var border = CodableColor(red: 1.0, green: 0.62, blue: 0.10, alpha: 1.0)
    var cornerRadius: Double = 16
    var borderWidth: Double = 2
    var opacity: Double = 1.0
    var useBlur: Bool = true
    var animation: BannerAnimation = .scale
    var pulsingBorder: Bool = true
    var showProgressBar: Bool = true
}

struct SoundSetting: Codable, Equatable {
    var kind: SoundKind = .system
    var systemName: String = "Glass"
    var customFileName: String = ""
    var volume: Double = 1.0
}

struct GlobalSettings: Codable, Equatable {
    var idleDetectionEnabled: Bool = true
    var idleThresholdSeconds: Int = 120
    var snoozeMinutes: Int = 5

    var style: NotificationStyle = .banner
    var dismissMode: DismissMode = .automatic
    var autoDismissSeconds: Int = 10
    var clickThrough: Bool = false
    var position: BannerPosition = .topRight
    var offsetX: Double = 0
    var offsetY: Double = 0

    var appearance = BannerAppearance()
    var sound = SoundSetting()
}

// MARK: - Testi

enum TextFormat {
    /// «45 sec», «12 min», «1 h 05 min».
    static func duration(_ seconds: Int) -> String {
        let total = max(0, seconds)
        if total < 60 {
            return "\(total) sec"
        }
        let minutes = total / 60
        if minutes < 5 && total % 60 != 0 {
            return "\(minutes) min \(total % 60) sec"
        }
        if minutes < 60 {
            return "\(minutes) min"
        }
        let hours = minutes / 60
        let restMinutes = minutes % 60
        if restMinutes == 0 {
            return "\(hours) h"
        }
        return "\(hours) h \(String(format: "%02ld", restMinutes)) min"
    }

    /// «08:32» oppure «1:02:15».
    static func countdown(_ seconds: Int) -> String {
        let total = max(0, seconds)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%ld:%02ld:%02ld", hours, minutes, secs)
        }
        return String(format: "%02ld:%02ld", minutes, secs)
    }

    /// Sostituisce le variabili dinamiche del messaggio.
    static func render(message: String, appName: String, elapsed: Int) -> String {
        message
            .replacingOccurrences(of: "{app_name}", with: appName)
            .replacingOccurrences(of: "{elapsed_time}", with: duration(elapsed))
    }
}

// MARK: - Icone delle app

@MainActor
enum AppIconProvider {
    private static var cache: [String: NSImage] = [:]

    static func icon(forPath path: String) -> NSImage {
        if path.isEmpty || !FileManager.default.fileExists(atPath: path) {
            return NSApp.applicationIconImage ?? NSImage()
        }
        if let cached = cache[path] {
            return cached
        }
        let image = NSWorkspace.shared.icon(forFile: path)
        cache[path] = image
        return image
    }
}
