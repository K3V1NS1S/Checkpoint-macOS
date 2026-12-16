import AppKit
import SwiftUI

/// Costanti di layout condivise tra pannello e vista del banner.
enum OverlayLayout {
    /// Margine trasparente attorno al banner: serve per ombra, bagliore pulsante e scorrimento.
    static let padding: CGFloat = 32
    /// Distanza dal bordo dello schermo (area visibile).
    static let screenMargin: CGFloat = 20
    /// Spazio tra banner impilati nella stessa posizione.
    static let stackGap: CGFloat = 10
}

// MARK: - Pannello

/// Finestra flottante non attivante: non ruba il focus all'app in cui l'utente sta lavorando.
final class OverlayPanel: NSPanel {
    init(contentSize: NSSize, clickThrough: Bool) {
        super.init(
            contentRect: NSRect(origin: .zero, size: contentSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        // Visibile su tutti gli Space e sopra le app a schermo intero.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false               // l'ombra è disegnata da SwiftUI
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = true
        animationBehavior = .none
        isMovableByWindowBackground = false
        // Modalità "Click-Through": il mouse attraversa il banner.
        ignoresMouseEvents = clickThrough
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Permette di cliccare i pulsanti del banner al primo click anche se l'app non è attiva.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Manager

/// Mostra, posiziona e chiude i banner overlay (modalità B).
@MainActor
final class OverlayWindowManager {

    private final class Entry {
        let request: AlertRequest
        let panel: OverlayPanel
        let model: OverlayViewModel
        let screen: NSScreen
        let createdAt = Date()
        var expiryTask: Task<Void, Never>?
        var isLeaving = false

        init(request: AlertRequest, panel: OverlayPanel, model: OverlayViewModel, screen: NSScreen) {
            self.request = request
            self.panel = panel
            self.model = model
            self.screen = screen
        }
    }

    private var entries: [UUID: Entry] = [:]

    var onSaveNow: ((UUID) -> Void)?
    /// (id, minuti di rinvio)
    var onSnooze: ((UUID, Double) -> Void)?
    var onExpired: ((UUID) -> Void)?

    // MARK: Mostra

    func show(_ request: AlertRequest) {
        // Un solo banner per profilo: sostituisce quello eventualmente già visibile.
        if let existing = entries[request.id] { finalize(existing) }
        guard let screen = ScreenLocator.screen(forPID: request.pid) else { return }

        let settings = request.settings
        let model = OverlayViewModel(request: request)
        let hosting = FirstMouseHostingView(rootView: OverlayBannerView(model: model))

        var size = hosting.fittingSize
        if size.width < 50 || size.height < 50 {
            size = NSSize(width: settings.appearance.width + OverlayLayout.padding * 2, height: 170)
        }

        let panel = OverlayPanel(contentSize: size, clickThrough: settings.clickThrough)
        panel.contentView = hosting

        let entry = Entry(request: request, panel: panel, model: model, screen: screen)
        entries[request.id] = entry
        let id = request.id

        model.onSaveNow = { [weak self] in self?.userChoseSave(id: id) }
        model.onSnooze = { [weak self] in self?.userChoseSnooze(id: id) }

        layout()
        panel.orderFrontRegardless()

        // L'animazione di entrata parte un attimo dopo la comparsa della finestra.
        Task { [weak model] in
            try? await Task.sleep(nanoseconds: 40_000_000)
            model?.present()
        }

        scheduleExpiry(for: entry)
    }

    // MARK: Chiudi

    /// Chiude il banner con l'animazione di uscita (se presente).
    func hide(id: UUID) {
        guard let entry = entries[id], !entry.isLeaving else { return }
        entry.isLeaving = true
        entry.expiryTask?.cancel()
        entry.model.phase = .leaving
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 380_000_000)
            self?.finalize(entry)
        }
    }

    private func finalize(_ entry: Entry) {
        entry.expiryTask?.cancel()
        entry.panel.orderOut(nil)
        entry.panel.contentView = nil
        entry.panel.close()
        if entries[entry.request.id] === entry {
            entries[entry.request.id] = nil
        }
        layout()
    }

    private func scheduleExpiry(for entry: Entry) {
        let settings = entry.request.settings
        let seconds: Double?
        if settings.dismissMode == .autoDismiss {
            seconds = max(2, settings.autoDismissSeconds)
        } else if entry.request.isPreview {
            seconds = 8          // l'anteprima non deve restare per sempre
        } else {
            seconds = nil        // persistente fino al salvataggio
        }
        guard let seconds else { return }

        let id = entry.request.id
        let isPreview = entry.request.isPreview
        entry.expiryTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.hide(id: id)
            if !isPreview { self?.onExpired?(id) }
        }
    }

    // MARK: Azioni dell'utente sul banner

    private func userChoseSave(id: UUID) {
        guard let entry = entries[id] else { return }
        let isPreview = entry.request.isPreview
        hide(id: id)
        if !isPreview { onSaveNow?(id) }
    }

    private func userChoseSnooze(id: UUID) {
        guard let entry = entries[id] else { return }
        let isPreview = entry.request.isPreview
        let minutes = entry.request.settings.snoozeMinutes
        hide(id: id)
        if !isPreview { onSnooze?(id, minutes) }
    }

    // MARK: Posizionamento

    /// Calcola la posizione di ogni banner sulla griglia a 9 punti, con offset fine e impilamento.
    private func layout() {
        var stackUsed: [String: CGFloat] = [:]
        let visible = entries.values
            .filter { !$0.isLeaving }
            .sorted { $0.createdAt < $1.createdAt }

        for entry in visible {
            let appearance = entry.request.settings.appearance
            let area = entry.screen.visibleFrame
            let pad = OverlayLayout.padding
            let margin = OverlayLayout.screenMargin
            let content = CGSize(width: entry.panel.frame.width - pad * 2,
                                 height: entry.panel.frame.height - pad * 2)

            let key = "\(ObjectIdentifier(entry.screen).hashValue)-\(appearance.position.rawValue)"
            let used = stackUsed[key] ?? 0

            var x: CGFloat
            switch appearance.position.column {
            case 0: x = area.minX + margin
            case 1: x = area.midX - content.width / 2
            default: x = area.maxX - margin - content.width
            }

            var y: CGFloat   // coordinate Cocoa: origine in basso, Y verso l'alto
            switch appearance.position.row {
            case 0: y = area.maxY - margin - content.height - used
            case 1: y = area.midY - content.height / 2 - used
            default: y = area.minY + margin + used
            }

            x += CGFloat(appearance.offsetX)
            y -= CGFloat(appearance.offsetY)      // offset Y positivo = verso il basso

            stackUsed[key] = used + content.height + OverlayLayout.stackGap
            entry.panel.setFrameOrigin(NSPoint(x: x - pad, y: y - pad))
        }
    }
}

// MARK: - Scelta dello schermo

@MainActor
enum ScreenLocator {
    /// Schermo che contiene la finestra più grande dell'app target; altrimenti quello col mouse.
    static func screen(forPID pid: pid_t?) -> NSScreen? {
        let screens = NSScreen.screens
        guard !screens.isEmpty else { return nil }

        if let pid, let bounds = largestWindowBounds(pid: pid), let primary = screens.first {
            // CGWindow usa coordinate con origine in alto a sinistra dello schermo primario.
            let center = CGPoint(x: bounds.midX, y: primary.frame.height - bounds.midY)
            if let match = screens.first(where: { $0.frame.contains(center) }) { return match }
        }
        let mouse = NSEvent.mouseLocation
        return screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main ?? screens[0]
    }

    private static func largestWindowBounds(pid: pid_t) -> CGRect? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }

        var best: CGRect?
        for info in list {
            guard (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary) else { continue }
            if rect.width * rect.height > (best.map { $0.width * $0.height } ?? 0) {
                best = rect
            }
        }
        return best
    }
}
