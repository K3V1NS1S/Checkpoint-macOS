import AppKit
import Combine

/// Archivio delle impostazioni: profili, impostazioni globali e stato di pausa.
/// Tutto viene salvato in UserDefaults come JSON.
@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()

    @Published var profiles: [AppProfile] {
        didSet {
            persistProfiles()
            onProfilesChanged?()
        }
    }

    @Published var settings: GlobalSettings {
        didSet {
            persistSettings()
        }
    }

    @Published var isPaused: Bool {
        didSet {
            UserDefaults.standard.set(isPaused, forKey: Keys.paused)
            onPauseChanged?()
        }
    }

    var onProfilesChanged: (@MainActor () -> Void)?
    var onPauseChanged: (@MainActor () -> Void)?

    /// Comodo per i Toggle: «monitoraggio attivo» è l'opposto di «in pausa».
    var isActive: Bool {
        get { !isPaused }
        set { isPaused = !newValue }
    }

    private enum Keys {
        static let profiles = "checkpoint.profiles.v1"
        static let settings = "checkpoint.settings.v1"
        static let paused = "checkpoint.paused.v1"
    }

    private init() {
        let defaults = UserDefaults.standard

        if let data = defaults.data(forKey: Keys.profiles),
           let decoded = try? JSONDecoder().decode([AppProfile].self, from: data) {
            self.profiles = decoded
        } else {
            self.profiles = []
        }

        if let data = defaults.data(forKey: Keys.settings),
           let decoded = try? JSONDecoder().decode(GlobalSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = GlobalSettings()
        }

        self.isPaused = defaults.bool(forKey: Keys.paused)
    }

    // MARK: Persistenza

    private func persistProfiles() {
        if let data = try? JSONEncoder().encode(profiles) {
            UserDefaults.standard.set(data, forKey: Keys.profiles)
        }
    }

    private func persistSettings() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Keys.settings)
        }
    }

    // MARK: Gestione profili

    func profile(withID id: UUID) -> AppProfile? {
        profiles.first { $0.id == id }
    }

    /// Aggiunge un profilo partendo da un `.app` scelto nel Finder. Restituisce l'id (anche se già presente).
    @discardableResult
    func addProfile(appURL: URL) -> UUID? {
        guard let bundle = Bundle(url: appURL), let bundleID = bundle.bundleIdentifier else {
            return nil
        }
        if let existing = profiles.first(where: { $0.bundleID == bundleID }) {
            return existing.id
        }
        let displayName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
        let bundleName = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
        let fileName = appURL.deletingPathExtension().lastPathComponent
        let name = displayName ?? bundleName ?? fileName
        let profile = AppProfile(bundleID: bundleID, appName: name, appPath: appURL.path)
        profiles.append(profile)
        return profile.id
    }

    /// Aggiunge un profilo partendo da un'app in esecuzione.
    @discardableResult
    func addProfile(runningApp app: NSRunningApplication) -> UUID? {
        guard let bundleID = app.bundleIdentifier else {
            return nil
        }
        if let existing = profiles.first(where: { $0.bundleID == bundleID }) {
            return existing.id
        }
        let name = app.localizedName ?? bundleID
        let path = app.bundleURL?.path ?? ""
        let profile = AppProfile(bundleID: bundleID, appName: name, appPath: path)
        profiles.append(profile)
        return profile.id
    }

    func removeProfile(id: UUID) {
        profiles.removeAll { $0.id == id }
    }
}
