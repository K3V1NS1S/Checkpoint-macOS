import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Dati usati dal pulsante "Prova notifica".
struct NotificationPreviewContext {
    var appName: String
    var bundleID: String
    var appPath: String?
    var messageTemplate: String
    var intervalSeconds: Double
}

/// Editor completo delle impostazioni di notifica, riusato per le impostazioni globali e per l'override di un profilo.
/// Restituisce delle `Section`: va inserito dentro un `Form`.
@MainActor
struct NotificationSettingsSections: View {
    @Binding var settings: NotificationSettings
    let preview: NotificationPreviewContext

    @State private var customFiles: [String] = SoundPlayer.customSoundFiles()

    var body: some View {
        Group {
            modeSection
            soundSection
            dismissSection
            if settings.mode == .overlay {
                positionSection
                appearanceSection
                animationSection
                interactionSection
            }
            previewSection
        }
    }

    // MARK: Modalità

    private var modeSection: some View {
        Section("Modalità di notifica") {
            Picker("Tipo", selection: $settings.mode) {
                ForEach(NotificationMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.radioGroup)

            Text(settings.mode == .standard
                 ? "Notifica nel Centro Notifiche con i pulsanti rapidi \"Salva ora\" e \"Posticipa\"."
                 : "Banner flottante che non ruba il focus, visibile su tutti gli Space e personalizzabile.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Suono

    private enum SoundKind: String, CaseIterable, Identifiable {
        case silent, system, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .silent: return "Silenzioso"
            case .system: return "Suono di sistema"
            case .custom: return "File personalizzato"
            }
        }
    }

    private var soundKind: Binding<SoundKind> {
        Binding(
            get: {
                switch settings.sound {
                case .silent: return .silent
                case .system: return .system
                case .custom: return .custom
                }
            },
            set: { kind in
                switch kind {
                case .silent: settings.sound = .silent
                case .system: settings.sound = .system("Glass")
                case .custom: settings.sound = .custom(customFiles.first ?? "")
                }
            }
        )
    }

    private var systemSoundName: Binding<String> {
        Binding(
            get: {
                if case .system(let name) = settings.sound { return name }
                return "Glass"
            },
            set: { settings.sound = .system($0) }
        )
    }

    private var customSoundName: Binding<String> {
        Binding(
            get: {
                if case .custom(let name) = settings.sound { return name }
                return ""
            },
            set: { settings.sound = .custom($0) }
        )
    }

    private var soundSection: some View {
        Section("Suono") {
            Picker("Suono", selection: soundKind) {
                ForEach(SoundKind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)

            if case .system = settings.sound {
                Picker("Suono di sistema", selection: systemSoundName) {
                    ForEach(SoundPlayer.systemSoundNames(), id: \.self) { Text($0).tag($0) }
                }
            }

            if case .custom = settings.sound {
                if customFiles.isEmpty {
                    Text("Nessun file importato. Importa un file .wav, .mp3 o .aiff.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Picker("File audio", selection: customSoundName) {
                        ForEach(customFiles, id: \.self) { Text($0).tag($0) }
                    }
                }
                Button("Importa file audio…") { importSound() }
            }

            if settings.sound != .silent {
                Button {
                    SoundPlayer.shared.play(settings.sound)
                } label: {
                    Label("Ascolta", systemImage: "speaker.wave.2")
                }
            }
        }
    }

    private func importSound() {
        let panel = NSOpenPanel()
        panel.title = "Scegli un file audio"
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let name = try SoundPlayer.importSound(from: url)
            customFiles = SoundPlayer.customSoundFiles()
            settings.sound = .custom(name)
        } catch {
            NSLog("Checkpoint: importazione suono fallita: \(error.localizedDescription)")
        }
    }

    // MARK: Chiusura

    private var dismissSection: some View {
        Section("Chiusura e rinvio") {
            Picker("Chiusura", selection: $settings.dismissMode) {
                ForEach(DismissMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)

            if settings.dismissMode == .autoDismiss {
                Stepper(value: $settings.autoDismissSeconds, in: 2...120, step: 1) {
                    Text("Scompare dopo \(Int(settings.autoDismissSeconds)) secondi")
                }
            } else {
                Text("Resta visibile finché non viene rilevato il salvataggio (stato documento, Cmd+S o file modificato). Il timer resta fermo nel frattempo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Stepper(value: $settings.snoozeMinutes, in: 1...120, step: 1) {
                Text("\"Posticipa\" rimanda l'avviso di \(Int(settings.snoozeMinutes)) minuti")
            }
        }
    }

    // MARK: Posizione

    private var positionSection: some View {
        Section("Posizione") {
            HStack(alignment: .top, spacing: 24) {
                PositionGrid(selection: $settings.appearance.position)

                VStack(alignment: .leading, spacing: 8) {
                    Text(settings.appearance.position.title)
                        .font(.callout.weight(.semibold))
                    LabeledSlider(title: "Offset X →", value: $settings.appearance.offsetX,
                                  range: -600...600, step: 1, unit: " pt")
                    LabeledSlider(title: "Offset Y ↓", value: $settings.appearance.offsetY,
                                  range: -600...600, step: 1, unit: " pt")
                    Button("Azzera offset") {
                        settings.appearance.offsetX = 0
                        settings.appearance.offsetY = 0
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    // MARK: Aspetto

    private func colorBinding(_ keyPath: WritableKeyPath<OverlayAppearance, CodableColor>) -> Binding<Color> {
        Binding(
            get: { settings.appearance[keyPath: keyPath].color },
            set: { settings.appearance[keyPath: keyPath] = CodableColor($0) }
        )
    }

    private var appearanceSection: some View {
        Section("Aspetto") {
            ColorPicker("Colore di sfondo", selection: colorBinding(\.backgroundColor), supportsOpacity: false)
            ColorPicker("Colore del testo", selection: colorBinding(\.textColor), supportsOpacity: false)
            ColorPicker("Colore del bordo", selection: colorBinding(\.borderColor), supportsOpacity: false)

            LabeledSlider(title: "Raggio angoli", value: $settings.appearance.cornerRadius,
                          range: 0...40, step: 1, unit: " pt")
            LabeledSlider(title: "Spessore bordo", value: $settings.appearance.borderWidth,
                          range: 0...8, step: 1, unit: " pt")
            LabeledSlider(title: "Opacità sfondo", value: $settings.appearance.opacity,
                          range: 0.2...1, step: 0.05, unit: " %", scale: 100)
            LabeledSlider(title: "Larghezza", value: $settings.appearance.width,
                          range: 280...640, step: 10, unit: " pt")

            Picker("Materiale sfocato", selection: $settings.appearance.material) {
                ForEach(OverlayMaterial.allCases) { Text($0.title).tag($0) }
            }
        }
    }

    // MARK: Animazioni

    private var animationSection: some View {
        Section("Animazioni ed effetti") {
            Picker("Entrata", selection: $settings.appearance.entryTransition) {
                ForEach(OverlayTransition.allCases) { Text($0.title).tag($0) }
            }
            Picker("Uscita", selection: $settings.appearance.exitTransition) {
                ForEach(OverlayTransition.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Bordo luminoso pulsante durante l'attesa", isOn: $settings.appearance.pulsingBorder)
            Toggle("Barra di avanzamento del tempo residuo", isOn: $settings.appearance.showProgressBar)
            if settings.appearance.showProgressBar && settings.dismissMode == .persistentUntilSaved {
                Text("La barra compare solo con la scomparsa automatica: un banner persistente non ha un tempo residuo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Interazione

    private var interactionSection: some View {
        Section("Interazione") {
            Toggle("Modalità Click-Through (non intrusiva)", isOn: $settings.clickThrough)
            Text(settings.clickThrough
                 ? "Il banner ignora il mouse: puoi cliccare e disegnare attraverso di esso. I pulsanti \"Salva ora\" e \"Posticipa\" non sono disponibili."
                 : "Il banner mostra i pulsanti \"Salva ora\" (porta l'app in primo piano e invia Cmd+S) e \"Posticipa\".")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: Anteprima

    private var previewSection: some View {
        Section {
            HStack {
                Button {
                    AppEnvironment.shared.alerts.preview(
                        appName: preview.appName,
                        bundleID: preview.bundleID,
                        appPath: preview.appPath,
                        messageTemplate: preview.messageTemplate,
                        intervalSeconds: preview.intervalSeconds,
                        settings: settings
                    )
                } label: {
                    Label("Prova notifica", systemImage: "play.circle.fill")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Text("Mostra subito l'avviso con le impostazioni grafiche, sonore e di posizione correnti.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Selettore posizione 3x3

struct PositionGrid: View {
    @Binding var selection: OverlayPosition

    var body: some View {
        VStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 4) {
                    ForEach(OverlayPosition.grid[row]) { position in
                        Button {
                            selection = position
                        } label: {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(selection == position ? Color.accentColor : Color.secondary.opacity(0.25))
                                .frame(width: 34, height: 24)
                        }
                        .buttonStyle(.plain)
                        .help(position.title)
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.4))
        )
    }
}
