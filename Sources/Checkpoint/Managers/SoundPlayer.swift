import AppKit

/// Riproduzione dei suoni di avviso (sistema, file personalizzati o silenzio).
@MainActor
final class SoundPlayer {
    static let shared = SoundPlayer()
    private var current: NSSound?

    func play(_ choice: SoundChoice) {
        let sound: NSSound?
        switch choice {
        case .silent:
            return
        case .system(let name):
            sound = NSSound(named: NSSound.Name(name))
        case .custom(let fileName):
            let url = AppPaths.soundsDirectory.appendingPathComponent(fileName)
            sound = NSSound(contentsOf: url, byReference: false)
        }
        current?.stop()
        current = sound
        sound?.play()
    }

    // MARK: Catalogo suoni

    /// Nomi dei suoni di sistema (`/System/Library/Sounds`), es. "Basso", "Glass", "Ping".
    static func systemSoundNames() -> [String] {
        let dir = "/System/Library/Sounds"
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []
        return files
            .filter { $0.lowercased().hasSuffix(".aiff") }
            .map { ($0 as NSString).deletingPathExtension }
            .sorted()
    }

    /// File personalizzati già importati.
    static func customSoundFiles() -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: AppPaths.soundsDirectory.path)) ?? []
        return files.filter { Self.isSupportedAudio($0) }.sorted()
    }

    /// Copia un file audio (.wav / .mp3 / .aiff / ...) nella cartella dei suoni dell'app.
    /// Restituisce il nome file con cui è stato salvato.
    static func importSound(from source: URL) throws -> String {
        let fm = FileManager.default
        let dir = AppPaths.soundsDirectory
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var name = "\(base).\(ext)"
        var counter = 2
        while fm.fileExists(atPath: dir.appendingPathComponent(name).path) {
            name = "\(base) \(counter).\(ext)"
            counter += 1
        }
        try fm.copyItem(at: source, to: dir.appendingPathComponent(name))
        return name
    }

    private static func isSupportedAudio(_ fileName: String) -> Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["wav", "mp3", "aiff", "aif", "m4a", "caf"].contains(ext)
    }
}
