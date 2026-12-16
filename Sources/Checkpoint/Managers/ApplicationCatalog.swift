import AppKit

/// App selezionabile come target di un profilo.
struct InstalledApp: Identifiable, Hashable {
    var id: String { bundleID }
    let bundleID: String
    let name: String
    let path: String
}

/// Elenco delle app installate (`/Applications`, `~/Applications`) e in esecuzione.
enum ApplicationCatalog {

    /// Scansione bloccante: chiamarla fuori dal main thread (vedi `AppPickerSheet`).
    /// Scende fino a 2 livelli di sottocartelle (es. `/Applications/Adobe Photoshop 2025/Adobe Photoshop 2025.app`).
    static func installedApps() -> [InstalledApp] {
        let fm = FileManager.default
        let roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
        ]
        let ownBundleID = Bundle.main.bundleIdentifier
        var found: [String: InstalledApp] = [:]

        for root in roots where fm.fileExists(atPath: root.path) {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.isApplicationKey],
                options: [.skipsPackageDescendants, .skipsHiddenFiles]
            ) else { continue }

            while let url = enumerator.nextObject() as? URL {
                if enumerator.level > 3 {
                    enumerator.skipDescendants()
                    continue
                }
                guard url.pathExtension.lowercased() == "app" else { continue }
                if let app = app(at: url), app.bundleID != ownBundleID {
                    found[app.bundleID] = found[app.bundleID] ?? app
                }
            }
        }
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// App "normali" attualmente in esecuzione (con icona nel Dock).
    @MainActor
    static func runningApps() -> [InstalledApp] {
        let ownBundleID = Bundle.main.bundleIdentifier
        let apps = NSWorkspace.shared.runningApplications.compactMap { running -> InstalledApp? in
            guard running.activationPolicy == .regular,
                  let bundleID = running.bundleIdentifier,
                  bundleID != ownBundleID,
                  let url = running.bundleURL else { return nil }
            let name = running.localizedName ?? url.deletingPathExtension().lastPathComponent
            return InstalledApp(bundleID: bundleID, name: name, path: url.path)
        }
        return apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Legge nome e bundle identifier da un `.app`.
    static func app(at url: URL) -> InstalledApp? {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return nil }
        let info = bundle.infoDictionary ?? [:]
        let name = (info["CFBundleDisplayName"] as? String)
            ?? (info["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        return InstalledApp(bundleID: bundleID, name: name, path: url.path)
    }
}
