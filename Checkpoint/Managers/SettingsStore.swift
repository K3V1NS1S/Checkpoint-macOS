import SwiftUI
import Combine

/// Fonte unica di verità per profili e impostazioni.
/// Persistenza: JSON in `~/Library/Application Support/Checkpoint/config.json` (salvataggio automatico con debounce).
@MainActor
final class SettingsStore: ObservableObject {
    @Published var profiles: [MonitoredAppProfile] = []
    @Published var settings = AppSettings()

    private let fileURL: URL
    private var cancellables = Set<AnyCancellable>()

    init(fileURL: URL = AppPaths.configFile) {
        self.fileURL = fileURL
        load()

        // Salvataggio automatico: 0,5 s dopo l'ultima modifica.
        Publishers.CombineLatest($profiles, $settings)
            .dropFirst()
            .debounce(for: .milliseconds(500), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.saveNow() }
            .store(in: &cancellables)
    }

    // MARK: Persistenza

    func saveNow() {
        let config = PersistedConfig(version: 1, profiles: profiles, settings: settings)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(config).write(to: fileURL, options: .atomic)
        } catch {
            NSLog("Checkpoint: salvataggio configurazione fallito: \(error.localizedDescription)")
        }
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let data = try Data(contentsOf: fileURL)
            let config = try JSONDecoder().decode(PersistedConfig.self, from: data)
            profiles = config.profiles
            settings = config.settings
        } catch {
            // File corrotto o di una versione incompatibile: lo conserviamo come backup e ripartiamo puliti.
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("config.broken-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
            NSLog("Checkpoint: configurazione non leggibile (\(error.localizedDescription)); backup in \(backup.lastPathComponent)")
        }
    }

    // MARK: Accesso ai profili

    func profile(_ id: UUID) -> MonitoredAppProfile? {
        profiles.first { $0.id == id }
    }

    /// Binding sicuro a un profilo (si "spegne" se il profilo viene eliminato).
    func binding(for id: UUID) -> Binding<MonitoredAppProfile>? {
        guard profile(id) != nil else { return nil }
        return Binding(
            get: { [weak self] in
                self?.profile(id) ?? MonitoredAppProfile(bundleID: "", name: "")
            },
            set: { [weak self] newValue in
                guard let self, let index = self.profiles.firstIndex(where: { $0.id == id }) else { return }
                self.profiles[index] = newValue
            }
        )
    }

    /// Aggiunge profili per le app indicate (salta quelle già presenti). Restituisce gli id creati.
    @discardableResult
    func add(apps: [InstalledApp]) -> [UUID] {
        var created: [UUID] = []
        for app in apps where !profiles.contains(where: { $0.bundleID == app.bundleID }) {
            let profile = MonitoredAppProfile(bundleID: app.bundleID, name: app.name, appPath: app.path)
            profiles.append(profile)
            created.append(profile.id)
        }
        return created
    }

    func remove(ids: Set<UUID>) {
        profiles.removeAll { ids.contains($0.id) }
    }

    /// Impostazioni di notifica effettive per un profilo (override oppure globali).
    func notificationSettings(for profile: MonitoredAppProfile) -> NotificationSettings {
        profile.customNotification ?? settings.notification
    }
}
