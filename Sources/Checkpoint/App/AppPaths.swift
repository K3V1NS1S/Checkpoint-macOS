import Foundation

/// Percorsi usati dall'app in `~/Library/Application Support/Checkpoint/`.
enum AppPaths {
    static var supportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Checkpoint", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// File JSON con profili e impostazioni.
    static var configFile: URL {
        supportDirectory.appendingPathComponent("config.json")
    }

    /// Suoni personalizzati importati dall'utente.
    static var soundsDirectory: URL {
        let dir = supportDirectory.appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}
