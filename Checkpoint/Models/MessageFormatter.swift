import Foundation

/// Variabile dinamica utilizzabile nei messaggi.
struct MessageVariable: Identifiable {
    let token: String
    let help: String
    var id: String { token }
}

/// Sostituzione delle variabili dinamiche nei messaggi e formattazione dei tempi.
enum MessageFormatter {
    /// Variabili supportate (mostrate come suggerimenti nelle impostazioni).
    static let variables: [MessageVariable] = [
        MessageVariable(token: "{app_name}", help: "Nome dell'app"),
        MessageVariable(token: "{elapsed_time}", help: "Tempo di lavoro dall'ultimo salvataggio"),
        MessageVariable(token: "{interval}", help: "Intervallo configurato")
    ]

    static func render(template: String, appName: String, elapsed: TimeInterval, interval: TimeInterval) -> String {
        template
            .replacingOccurrences(of: "{app_name}", with: appName)
            .replacingOccurrences(of: "{elapsed_time}", with: duration(elapsed))
            .replacingOccurrences(of: "{interval}", with: duration(interval))
    }

    /// "45 s", "12 min", "1 h 05 min".
    static func duration(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        if total < 60 { return "\(total) s" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "\(hours) h" : "\(hours) h \(String(format: "%02d", rest)) min"
    }

    /// "04:32" per il conto alla rovescia nel popover.
    static func countdown(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }
}
