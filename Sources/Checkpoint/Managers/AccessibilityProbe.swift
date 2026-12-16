import AppKit
import ApplicationServices

/// Stato "documento modificato" aggregato su tutte le finestre di un'app.
enum DirtyState: Equatable {
    /// Almeno una finestra ha modifiche non salvate (pallino nero nel pulsante rosso).
    case dirty
    /// Tutte le finestre che espongono lo stato risultano salvate.
    case clean
    /// L'app non espone l'attributo (o manca il permesso Accessibilità): non è possibile saperlo.
    case unsupported
}

/// Lettura dello stato "dirty" tramite Accessibility API (`AXUIElement`).
///
/// NOTA: nell'SDK non esiste una costante `kAXDocumentEditedAttribute`. L'attributo reale è
/// `kAXEditedAttribute` (stringa `"AXEdited"`). Le app Cocoa che usano `NSWindow.isDocumentEdited`
/// lo espongono sul pulsante di chiusura della finestra (e alcune sulla finestra stessa), quindi
/// proviamo entrambe le posizioni. Le app che disegnano la propria UI (es. alcune app 3D/OpenGL)
/// possono non esporlo affatto: in quel caso il risultato è `.unsupported` e restano disponibili
/// gli altri metodi (Cmd+S, monitoraggio file).
///
/// Tutte le funzioni sono sincrone e possono bloccarsi se l'app target è bloccata: chiamarle
/// da una coda in background (vedi `SaveDetectorManager`).
enum AccessibilityProbe {

    struct Diagnosis {
        var state: DirtyState
        var trusted: Bool
        var windowCount: Int
        var supportedCount: Int
        var dirtyCount: Int
        /// Dove è stato trovato l'attributo ("pulsante di chiusura", "finestra", ...).
        var sources: Set<String>

        /// Riepilogo leggibile mostrato dal pulsante "Verifica rilevamento Dirty".
        var summary: String {
            if !trusted {
                return "Permesso Accessibilità mancante: concedilo in Impostazioni di Sistema."
            }
            if windowCount == 0 {
                return "Nessuna finestra trovata: apri un documento nell'app e riprova."
            }
            if supportedCount == 0 {
                return "L'app non espone lo stato \"modificato\" (\(windowCount) finestre analizzate). "
                    + "Usa Cmd+S o il monitoraggio file per rilevare il salvataggio."
            }
            let where_ = sources.sorted().joined(separator: ", ")
            return "Supportato (\(where_)): \(supportedCount) di \(windowCount) finestre, "
                + "\(dirtyCount) con modifiche non salvate."
        }
    }

    // MARK: API pubblica

    static func dirtyState(pid: pid_t) -> DirtyState {
        diagnose(pid: pid).state
    }

    static func diagnose(pid: pid_t) -> Diagnosis {
        guard AXIsProcessTrusted() else {
            return Diagnosis(state: .unsupported, trusted: false, windowCount: 0,
                             supportedCount: 0, dirtyCount: 0, sources: [])
        }

        let app = AXUIElementCreateApplication(pid)
        // Evita di restare bloccati per secondi se l'app target non risponde.
        AXUIElementSetMessagingTimeout(app, 0.6)

        let windows = windowElements(of: app)
        var supported = 0
        var dirty = 0
        var sources = Set<String>()

        for window in windows {
            if let (edited, source) = editedValue(of: window) {
                supported += 1
                sources.insert(source)
                if edited { dirty += 1 }
            }
        }

        let state: DirtyState
        if supported == 0 {
            state = .unsupported
        } else {
            state = dirty > 0 ? .dirty : .clean
        }
        return Diagnosis(state: state, trusted: true, windowCount: windows.count,
                         supportedCount: supported, dirtyCount: dirty, sources: sources)
    }

    // MARK: Helper AX

    private static func windowElements(of app: AXUIElement) -> [AXUIElement] {
        var ref: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &ref)
        if result == .success, let windows = ref as? [AXUIElement], !windows.isEmpty {
            return windows
        }
        // Fallback: finestra principale o con focus.
        var fallback: [AXUIElement] = []
        for attribute in [kAXMainWindowAttribute, kAXFocusedWindowAttribute] {
            if let element = elementAttribute(of: app, name: attribute) {
                fallback.append(element)
            }
        }
        return fallback
    }

    /// Cerca "AXEdited" sulla finestra e sul suo pulsante di chiusura.
    private static func editedValue(of window: AXUIElement) -> (Bool, String)? {
        AXUIElementSetMessagingTimeout(window, 0.6)

        // 1) Pulsante di chiusura (dove AppKit disegna il pallino nero).
        if let close = elementAttribute(of: window, name: kAXCloseButtonAttribute),
           let value = boolAttribute(of: close, name: kAXEditedAttribute) {
            return (value, "pulsante di chiusura")
        }
        // 2) Finestra stessa.
        if let value = boolAttribute(of: window, name: kAXEditedAttribute) {
            return (value, "finestra")
        }
        // 3) Nome alternativo non standard usato da alcune app.
        if let value = boolAttribute(of: window, name: "AXDocumentEdited") {
            return (value, "finestra (AXDocumentEdited)")
        }
        return nil
    }

    private static func boolAttribute(of element: AXUIElement, name: String) -> Bool? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &ref) == .success,
              let value = ref,
              CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
        return CFBooleanGetValue((value as! CFBoolean))
    }

    private static func elementAttribute(of element: AXUIElement, name: String) -> AXUIElement? {
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &ref) == .success,
              let value = ref,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
}
