import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import ServiceManagement

// MARK: - Stato del documento (pallino nel tasto rosso)

enum DirtyState: Equatable {
    /// Almeno una finestra ha modifiche non salvate.
    case dirty
    /// Tutte le finestre risultano salvate.
    case clean
    /// L'app non espone l'informazione (o manca il permesso).
    case unknown
}

// MARK: - Accessibilità

enum AccessibilityService {
    /// Nomi con cui le finestre macOS possono esporre il flag «documento modificato».
    /// Il primo è quello previsto dalle specifiche, gli altri sono varianti usate da alcune app.
    static let editedAttributeNames: [String] = ["AXDocumentEdited", "AXEdited", "AXIsDocumentEdited"]

    static func isTrusted() -> Bool {
        AXIsProcessTrusted()
    }

    /// Mostra la richiesta di sistema per il permesso di Accessibilità.
    static func promptForTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    @MainActor
    static func openAccessibilitySettings() {
        openPrivacyPane("Privacy_Accessibility")
    }

    @MainActor
    static func openInputMonitoringSettings() {
        openPrivacyPane("Privacy_ListenEvent")
    }

    @MainActor
    private static func openPrivacyPane(_ anchor: String) {
        let address = "x-apple.systempreferences:com.apple.preference.security?" + anchor
        if let url = URL(string: address) {
            NSWorkspace.shared.open(url)
        }
    }

    /// Legge lo stato «documento modificato» di tutte le finestre di un processo.
    /// Funzione sincrona e senza stato: può essere chiamata anche da un thread in background.
    static func documentState(pid: pid_t) -> DirtyState {
        guard AXIsProcessTrusted() else {
            return .unknown
        }
        let appElement = AXUIElementCreateApplication(pid)
        _ = AXUIElementSetMessagingTimeout(appElement, 0.3)

        var windowsValue: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &windowsValue)
        guard result == .success, let windows = windowsValue as? [AXUIElement], !windows.isEmpty else {
            return .unknown
        }

        var sawValue = false
        var anyDirty = false

        for window in windows {
            for name in editedAttributeNames {
                var attributeValue: CFTypeRef?
                let status = AXUIElementCopyAttributeValue(window, name as CFString, &attributeValue)
                if status == .success, let value = attributeValue, let flag = value as? Bool {
                    sawValue = true
                    if flag {
                        anyDirty = true
                    }
                    break
                }
            }
        }

        if !sawValue {
            return .unknown
        }
        return anyDirty ? .dirty : .clean
    }
}

// MARK: - Gestione del permesso

@MainActor
final class PermissionManager: ObservableObject {
    static let shared = PermissionManager()

    @Published private(set) var accessibilityGranted: Bool
    var onAccessibilityChanged: (@MainActor (Bool) -> Void)?

    private init() {
        self.accessibilityGranted = AXIsProcessTrusted()
    }

    /// Rilegge lo stato del permesso e avvisa se è cambiato.
    func refresh() {
        let current = AXIsProcessTrusted()
        if current != accessibilityGranted {
            accessibilityGranted = current
            onAccessibilityChanged?(current)
        }
    }

    func requestAccess() {
        AccessibilityService.promptForTrust()
        refresh()
    }

    func openAccessibilitySettings() {
        AccessibilityService.openAccessibilitySettings()
    }

    func openInputMonitoringSettings() {
        AccessibilityService.openInputMonitoringSettings()
    }
}

// MARK: - Inattività

enum IdleDetector {
    /// Secondi trascorsi dall'ultimo input (mouse o tastiera) dell'utente.
    static func secondsSinceLastInput() -> TimeInterval {
        let eventTypes: [CGEventType] = [
            .mouseMoved,
            .leftMouseDown,
            .rightMouseDown,
            .otherMouseDown,
            .leftMouseDragged,
            .rightMouseDragged,
            .otherMouseDragged,
            .keyDown,
            .flagsChanged,
            .scrollWheel
        ]
        var smallest = TimeInterval.greatestFiniteMagnitude
        for eventType in eventTypes {
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: eventType)
            if seconds < smallest {
                smallest = seconds
            }
        }
        // «Qualsiasi evento di input» (tavolette, gesti, mouse 3D…): kCGAnyInputEventType.
        if let anyInput = CGEventType(rawValue: ~0) {
            let seconds = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
            if seconds < smallest {
                smallest = seconds
            }
        }
        return smallest
    }
}

// MARK: - Data di modifica di file e cartelle

enum FileWatcher {
    /// Data di modifica più recente di un file; per una cartella, la più recente tra i file contenuti.
    /// Funzione sincrona e senza stato: pensata per essere eseguita in background.
    static func latestModificationDate(atPath path: String) -> Date? {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory) else {
            return nil
        }

        let rootDate = (try? fileManager.attributesOfItem(atPath: path))?[.modificationDate] as? Date
        if !isDirectory.boolValue {
            return rootDate
        }

        var latest: Date? = rootDate
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let url = URL(fileURLWithPath: path)
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return latest
        }

        var visited = 0
        for case let fileURL as URL in enumerator {
            visited += 1
            if visited > 5000 {
                break
            }
            if let values = try? fileURL.resourceValues(forKeys: Set(keys)),
               let date = values.contentModificationDate {
                if let current = latest {
                    if date > current {
                        latest = date
                    }
                } else {
                    latest = date
                }
            }
        }
        return latest
    }
}

// MARK: - Scorciatoia Cmd + S

/// Ascolta globalmente la pressione di Cmd + S (richiede il permesso di Accessibilità).
@MainActor
final class KeyMonitor {
    private var monitor: Any?
    var onSaveShortcut: (@MainActor () -> Void)?

    func start() {
        guard monitor == nil else {
            return
        }
        guard AXIsProcessTrusted() else {
            return
        }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let relevant = event.modifierFlags.intersection([.command, .shift, .option, .control])
            guard relevant == .command else {
                return
            }
            let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""
            let isLetterS = characters == "s"
            let hasAsciiLetter = characters.unicodeScalars.contains { $0.value >= 97 && $0.value <= 122 }
            let isPhysicalS = event.keyCode == 1 && !hasAsciiLetter
            guard isLetterS || isPhysicalS else {
                return
            }
            Task { @MainActor in
                self?.onSaveShortcut?()
            }
        }
    }

    func stop() {
        if let existing = monitor {
            NSEvent.removeMonitor(existing)
            monitor = nil
        }
    }
}

// MARK: - «Salva ora»: porta l'app in primo piano e invia Cmd + S

@MainActor
enum SaveSender {
    /// Restituisce `true` se il comando di salvataggio è stato inviato.
    static func activateAndSave(_ app: NSRunningApplication) async -> Bool {
        bringToFront(app)

        guard AXIsProcessTrusted() else {
            return false
        }

        // Attende (al massimo ~2 secondi) che l'app sia davvero in primo piano.
        var attempts = 0
        while NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier && attempts < 20 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            attempts += 1
        }
        try? await Task.sleep(nanoseconds: 250_000_000)

        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            return false
        }
        postCommandS()
        return true
    }

    private static func bringToFront(_ app: NSRunningApplication) {
        _ = app.activate(options: [.activateAllWindows])
        if let url = app.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration, completionHandler: nil)
        }
    }

    private static func postCommandS() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyS: CGKeyCode = 0x01
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyS, keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyS, keyDown: false)
        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}

// MARK: - Avvio automatico

enum LaunchAtLogin {
    static var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static var requiresApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func set(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }
}
