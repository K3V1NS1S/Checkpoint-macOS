import SwiftUI
import AppKit

// MARK: - View model

/// Stato osservabile di un singolo banner (fase di animazione e azioni).
@MainActor
final class OverlayViewModel: ObservableObject {
    enum Phase { case hidden, visible, leaving }

    @Published var phase: Phase = .hidden

    let request: AlertRequest
    let appIcon: NSImage
    /// Durata della scomparsa automatica (per la barra di avanzamento); `nil` se persistente.
    let autoDismissDuration: TimeInterval?
    private(set) var startDate = Date()

    var onSaveNow: () -> Void = {}
    var onSnooze: () -> Void = {}

    init(request: AlertRequest) {
        self.request = request
        self.appIcon = AppIconCache.icon(forPath: request.appPath)
        if request.settings.dismissMode == .autoDismiss {
            autoDismissDuration = max(2, request.settings.autoDismissSeconds)
        } else {
            autoDismissDuration = nil
        }
    }

    /// Avvia l'animazione di entrata e riparte il conteggio della barra.
    func present() {
        startDate = Date()
        phase = .visible
    }
}

// MARK: - Banner

/// Contenuto del banner overlay (modalità B).
@MainActor
struct OverlayBannerView: View {
    @ObservedObject var model: OverlayViewModel
    @State private var pulse = false

    private var settings: NotificationSettings { model.request.settings }
    private var look: OverlayAppearance { settings.appearance }
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: look.cornerRadius, style: .continuous)
    }

    var body: some View {
        card
            .frame(width: look.width)
            .padding(OverlayLayout.padding)
            .fixedSize(horizontal: false, vertical: true)
            // Animazioni di entrata / uscita
            .opacity(isShown ? 1 : 0)
            .scaleEffect(isShown ? 1 : hiddenScale)
            .offset(y: isShown ? 0 : hiddenOffset)
            .animation(transitionAnimation, value: model.phase)
            .onAppear(perform: startPulse)
    }

    // MARK: Card

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: model.appIcon)
                    .resizable()
                    .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 4) {
                    Text(model.request.appName.uppercased())
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(0.8)
                        .opacity(0.65)
                    Text(model.request.message)
                        .font(.system(size: 14, weight: .medium))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }

            // Con "Click-Through" attivo la finestra ignora il mouse: i pulsanti non avrebbero senso.
            if !settings.clickThrough {
                actionButtons
            }

            if look.showProgressBar, let duration = model.autoDismissDuration {
                progressBar(duration: duration)
            }
        }
        .foregroundStyle(look.textColor.color)
        .padding(16)
        .background(backgroundLayer)
        .overlay(borderLayer)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
    }

    private var backgroundLayer: some View {
        ZStack {
            if let material = look.material.swiftUIMaterial {
                Rectangle().fill(material)
                // Con il materiale il colore fa solo da velo.
                Rectangle().fill(look.backgroundColor.color.opacity(0.55))
            } else {
                Rectangle().fill(look.backgroundColor.color)
            }
        }
        .opacity(look.opacity)
        .clipShape(shape)
    }

    /// Bordo con bagliore pulsante durante l'attesa.
    private var borderLayer: some View {
        let pulsing = look.pulsingBorder
        return shape
            .strokeBorder(look.borderColor.color.opacity(pulsing ? (pulse ? 1 : 0.35) : 1),
                          lineWidth: look.borderWidth)
            .shadow(color: look.borderColor.color.opacity(pulsing ? (pulse ? 0.9 : 0.1) : 0),
                    radius: pulsing ? (pulse ? 12 : 3) : 0)
    }

    private var actionButtons: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            // Le closure vengono lette al momento del click (sono assegnate dopo la creazione della vista).
            Button {
                model.onSnooze()
            } label: {
                Label("Posticipa \(Int(settings.snoozeMinutes)) min", systemImage: "clock")
            }
            .buttonStyle(BannerButtonStyle(fill: look.textColor.color.opacity(0.16),
                                           foreground: look.textColor.color))

            Button {
                model.onSaveNow()
            } label: {
                Label("Salva ora", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(BannerButtonStyle(
                fill: look.borderColor.color,
                foreground: look.borderColor.prefersDarkForeground ? .black : .white))
        }
    }

    /// Barra del tempo residuo prima della scomparsa automatica.
    private func progressBar(duration: TimeInterval) -> some View {
        TimelineView(.animation) { context in
            let elapsed = context.date.timeIntervalSince(model.startDate)
            let fraction = max(0, min(1, 1 - elapsed / duration))
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(look.textColor.color.opacity(0.15))
                    Capsule()
                        .fill(look.borderColor.color)
                        .frame(width: geometry.size.width * fraction)
                }
            }
            .frame(height: 4)
        }
    }

    // MARK: Animazioni

    private var isShown: Bool { model.phase == .visible }

    /// Durante l'uscita vale lo stile di uscita, altrimenti quello di entrata.
    private var activeTransition: OverlayTransition {
        model.phase == .leaving ? look.exitTransition : look.entryTransition
    }

    private var hiddenScale: CGFloat {
        activeTransition == .scale ? 0.8 : 1
    }

    private var hiddenOffset: CGFloat {
        switch activeTransition {
        case .slideFromTop: return -24
        case .slideFromBottom: return 24
        default: return 0
        }
    }

    private var transitionAnimation: Animation {
        if activeTransition == .scale && model.phase == .visible {
            return .spring(response: 0.4, dampingFraction: 0.62)
        }
        return .easeInOut(duration: 0.28)
    }

    private func startPulse() {
        guard look.pulsingBorder else { return }
        withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
            pulse = true
        }
    }
}

// MARK: - Stile pulsanti

struct BannerButtonStyle: ButtonStyle {
    let fill: Color
    let foreground: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .foregroundStyle(foreground)
            .background(Capsule().fill(fill))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension CodableColor {
    /// `true` se il colore è chiaro e sopra va usato testo scuro.
    var prefersDarkForeground: Bool {
        (0.299 * red + 0.587 * green + 0.114 * blue) > 0.6
    }
}

// MARK: - Cache icone

/// Icone delle app (da percorso), con cache per non rileggerle a ogni refresh della UI.
@MainActor
enum AppIconCache {
    private static var cache: [String: NSImage] = [:]

    static func icon(forPath path: String?) -> NSImage {
        guard let path, !path.isEmpty else {
            return NSImage(systemSymbolName: "app.dashed", accessibilityDescription: nil) ?? NSImage()
        }
        if let cached = cache[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        image.size = NSSize(width: 64, height: 64)
        cache[path] = image
        return image
    }
}
