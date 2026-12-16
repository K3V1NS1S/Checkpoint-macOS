import AppKit
import SwiftUI
import QuartzCore

// MARK: - Modello del banner

@MainActor
final class BannerModel: ObservableObject {
    let alertID: UUID
    let title: String
    let message: String
    let appIcon: NSImage
    let appearance: BannerAppearance
    let clickThrough: Bool
    /// Durata prima della scomparsa automatica; `nil` se il banner è persistente.
    let autoDismissSeconds: Double?
    let snoozeMinutes: Int
    /// In anteprima (impostazioni) il vetro sfocato lavora sul contenuto della finestra.
    let isPreview: Bool

    @Published var shown: Bool
    @Published var progress: Double

    var onSave: (@MainActor () -> Void)?
    var onSnooze: (@MainActor () -> Void)?
    var onClose: (@MainActor () -> Void)?

    init(
        alertID: UUID,
        title: String,
        message: String,
        appIcon: NSImage,
        appearance: BannerAppearance,
        clickThrough: Bool,
        autoDismissSeconds: Double?,
        snoozeMinutes: Int,
        isPreview: Bool = false
    ) {
        self.alertID = alertID
        self.title = title
        self.message = message
        self.appIcon = appIcon
        self.appearance = appearance
        self.clickThrough = clickThrough
        self.autoDismissSeconds = autoDismissSeconds
        self.snoozeMinutes = snoozeMinutes
        self.isPreview = isPreview
        self.shown = isPreview
        self.progress = isPreview ? 0.65 : 1.0
    }

    /// Fa scorrere la barra del tempo residuo fino a zero.
    func startProgress() {
        guard let seconds = autoDismissSeconds else {
            return
        }
        progress = 1.0
        withAnimation(.linear(duration: seconds)) {
            progress = 0.0
        }
    }
}

// MARK: - Vetro sfocato nativo

struct VisualEffectBlur: NSViewRepresentable {
    var cornerRadius: CGFloat
    var dark: Bool
    var blending: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = blending
        view.state = .active
        view.maskImage = VisualEffectBlur.maskImage(cornerRadius: cornerRadius)
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.blendingMode = blending
        view.maskImage = VisualEffectBlur.maskImage(cornerRadius: cornerRadius)
        view.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
    }

    /// L'effetto «behind window» ignora i ritagli SwiftUI: gli angoli arrotondati vanno dati con una maschera.
    static func maskImage(cornerRadius: CGFloat) -> NSImage {
        let radius = max(cornerRadius, 0.5)
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }
}

// MARK: - Vista SwiftUI del banner

@MainActor
struct BannerView: View {
    static let cardWidth: CGFloat = 372
    /// Margine trasparente attorno alla scheda: serve a ombra e alone luminoso.
    static let shadowPadding: CGFloat = 18

    @ObservedObject var model: BannerModel
    @State private var pulse = false

    private var look: BannerAppearance { model.appearance }

    private var cardShape: RoundedRectangle {
        RoundedRectangle(cornerRadius: look.cornerRadius, style: .continuous)
    }

    private var accent: Color { look.border.color }

    private var accentTextColor: Color {
        look.border.luminance > 0.6 ? Color.black : Color.white
    }

    private var cardScale: CGFloat {
        if look.animation == .scale {
            return model.shown ? 1.0 : 0.82
        }
        return 1.0
    }

    private var showAnimation: Animation {
        if look.animation == .scale {
            return .spring(response: 0.38, dampingFraction: 0.68)
        }
        return .easeOut(duration: 0.25)
    }

    private var glowColor: Color {
        if look.pulsingBorder {
            return look.border.color.opacity(pulse ? 0.95 : 0.15)
        }
        return Color.clear
    }

    private var glowAnimation: Animation? {
        if look.pulsingBorder {
            return Animation.easeInOut(duration: 0.9).repeatForever(autoreverses: true)
        }
        return nil
    }

    private var glowRadius: CGFloat {
        if look.pulsingBorder {
            return pulse ? 14 : 3
        }
        return 0
    }

    var body: some View {
        card
            .frame(width: BannerView.cardWidth)
            .padding(BannerView.shadowPadding)
            .onAppear {
                if look.pulsingBorder {
                    pulse = true
                }
            }
    }

    private var card: some View {
        content
            .background(cardBackground)
            .overlay(borderOverlay)
            .opacity(look.opacity)
            .shadow(color: Color.black.opacity(0.30), radius: 10, x: 0, y: 3)
            .scaleEffect(cardScale)
            .animation(showAnimation, value: model.shown)
    }

    private var cardBackground: some View {
        ZStack {
            if look.useBlur {
                VisualEffectBlur(
                    cornerRadius: CGFloat(look.cornerRadius),
                    dark: look.background.luminance < 0.5,
                    blending: model.isPreview ? .withinWindow : .behindWindow
                )
            }
            look.background.color
        }
        .clipShape(cardShape)
    }

    private var borderOverlay: some View {
        cardShape
            .strokeBorder(accent, lineWidth: CGFloat(max(look.borderWidth, look.pulsingBorder ? 1.5 : 0)))
            .shadow(color: glowColor, radius: glowRadius)
            .animation(glowAnimation, value: pulse)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(nsImage: model.appIcon)
                    .resizable()
                    .frame(width: 42, height: 42)

                VStack(alignment: .leading, spacing: 4) {
                    Text(model.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(look.text.color.opacity(0.70))
                        .lineLimit(1)
                    Text(model.message)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(look.text.color)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)

                if !model.clickThrough {
                    Button {
                        model.onClose?()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(look.text.color.opacity(0.65))
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.plain)
                    .help("Chiudi senza salvare")
                }
            }

            if !model.clickThrough {
                HStack(spacing: 8) {
                    actionButton(title: "Salva Ora", filled: true) {
                        model.onSave?()
                    }
                    actionButton(title: "Posticipa \(model.snoozeMinutes) min", filled: false) {
                        model.onSnooze?()
                    }
                    Spacer(minLength: 0)
                }
            }

            if model.autoDismissSeconds != nil && look.showProgressBar {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(look.text.color.opacity(0.15))
                        Capsule()
                            .fill(accent)
                            .frame(width: max(0, geometry.size.width * CGFloat(model.progress)))
                    }
                }
                .frame(height: 4)
            }
        }
        .padding(14)
    }

    private func actionButton(title: String, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .foregroundColor(filled ? accentTextColor : look.text.color)
                .background(
                    Capsule().fill(filled ? accent : look.text.color.opacity(0.14))
                )
        }
        .buttonStyle(.plain)
    }
}

/// Anteprima statica del banner, usata nelle impostazioni.
@MainActor
struct BannerPreview: View {
    let settings: GlobalSettings
    let profile: AppProfile?

    var body: some View {
        let appName = profile?.appName ?? "Rhino"
        let template = profile?.message ?? AppProfile.defaultMessage
        let seconds = profile?.intervalSeconds ?? AppProfile.defaultIntervalSeconds
        let model = BannerModel(
            alertID: UUID(),
            title: appName,
            message: TextFormat.render(message: template, appName: appName, elapsed: seconds),
            appIcon: AppIconProvider.icon(forPath: profile?.appPath ?? ""),
            appearance: settings.appearance,
            clickThrough: settings.clickThrough,
            autoDismissSeconds: settings.dismissMode == .automatic ? Double(settings.autoDismissSeconds) : nil,
            snoozeMinutes: settings.snoozeMinutes,
            isPreview: true
        )
        BannerView(model: model)
    }
}

// MARK: - Pannello flottante non attivante

final class BannerPanel: NSPanel {
    init(size: NSSize) {
        super.init(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        isMovableByWindowBackground = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Vista di hosting che accetta il primo clic anche se la finestra non è attiva.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }
}

// MARK: - Controller dei banner

@MainActor
final class BannerController {
    private struct Entry {
        let panel: BannerPanel
        let model: BannerModel
        let size: NSSize
        let area: NSRect
        let settings: GlobalSettings
    }

    private var entries: [UUID: Entry] = [:]
    private var order: [UUID] = []

    func isShowing(_ id: UUID) -> Bool {
        entries[id] != nil
    }

    // MARK: Mostrare

    func show(id: UUID, model: BannerModel, settings: GlobalSettings) {
        hide(id: id, animated: false)

        let hosting = FirstMouseHostingView(rootView: BannerView(model: model))
        hosting.layoutSubtreeIfNeeded()
        var size = hosting.fittingSize
        if size.width < 100 || size.height < 40 {
            size = NSSize(width: BannerView.cardWidth + BannerView.shadowPadding * 2, height: 150)
        }

        let panel = BannerPanel(size: size)
        panel.contentView = hosting
        panel.ignoresMouseEvents = settings.clickThrough

        entries[id] = Entry(
            panel: panel,
            model: model,
            size: size,
            area: BannerController.currentVisibleArea(),
            settings: settings
        )
        order.append(id)

        let frames = computeFrames()
        guard let finalFrame = frames[id] else {
            return
        }

        var startFrame = finalFrame
        switch settings.appearance.animation {
        case .slideTop:
            startFrame.origin.y += 70
        case .slideBottom:
            startFrame.origin.y -= 70
        case .fade, .scale:
            break
        }

        panel.setFrame(startFrame, display: false)
        panel.alphaValue = 0
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.30
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
            panel.animator().setFrame(finalFrame, display: true)
            for (otherID, frame) in frames where otherID != id {
                entries[otherID]?.panel.animator().setFrame(frame, display: true)
            }
        }

        Task { @MainActor in
            model.shown = true
            model.startProgress()
        }
    }

    // MARK: Nascondere

    func hide(id: UUID, animated: Bool = true) {
        guard let entry = entries[id] else {
            return
        }
        entries[id] = nil
        order.removeAll { $0 == id }

        let panel = entry.panel
        if animated {
            var endFrame = panel.frame
            switch entry.settings.appearance.animation {
            case .slideTop:
                endFrame.origin.y += 70
            case .slideBottom:
                endFrame.origin.y -= 70
            case .fade, .scale:
                break
            }
            let remaining = computeFrames()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.25
                context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                panel.animator().alphaValue = 0
                panel.animator().setFrame(endFrame, display: true)
                for (otherID, frame) in remaining {
                    entries[otherID]?.panel.animator().setFrame(frame, display: true)
                }
            }
            entry.model.shown = false
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                panel.orderOut(nil)
                panel.contentView = nil
            }
        } else {
            panel.orderOut(nil)
            panel.contentView = nil
        }
    }

    func hideAll() {
        for id in order {
            hide(id: id, animated: false)
        }
    }

    // MARK: Posizionamento

    private func computeFrames() -> [UUID: NSRect] {
        var result: [UUID: NSRect] = [:]
        var stackOffsets: [String: CGFloat] = [:]

        for id in order {
            guard let entry = entries[id] else {
                continue
            }
            let key = "\(Int(entry.area.origin.x)),\(Int(entry.area.origin.y))-\(entry.settings.position.rawValue)"
            let offset = stackOffsets[key] ?? 0
            result[id] = BannerController.frame(for: entry, stackOffset: offset)
            stackOffsets[key] = offset + entry.size.height - BannerView.shadowPadding * 2 + 10
        }
        return result
    }

    private static func frame(for entry: Entry, stackOffset: CGFloat) -> NSRect {
        let padding = BannerView.shadowPadding
        let margin: CGFloat = 24
        let area = entry.area
        let size = entry.size
        let position = entry.settings.position

        let x: CGFloat
        switch position.column {
        case 0:
            x = area.minX + margin - padding
        case 1:
            x = area.midX - size.width / 2
        default:
            x = area.maxX - size.width - margin + padding
        }

        var y: CGFloat
        var direction: CGFloat = -1
        switch position.row {
        case 0:
            y = area.maxY - size.height - margin + padding
        case 1:
            y = area.midY - size.height / 2
        default:
            y = area.minY + margin - padding
            direction = 1
        }

        y += direction * stackOffset
        let finalX = x + CGFloat(entry.settings.offsetX)
        y -= CGFloat(entry.settings.offsetY)
        return NSRect(x: finalX, y: y, width: size.width, height: size.height)
    }

    private static func currentVisibleArea() -> NSRect {
        let mouse = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            return screen.visibleFrame
        }
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            return screen.visibleFrame
        }
        return NSRect(x: 0, y: 0, width: 1440, height: 900)
    }
}
