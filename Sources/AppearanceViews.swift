import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Griglia a 9 punti per la posizione del banner

@MainActor
struct PositionGrid: View {
    @Binding var selection: BannerPosition

    var body: some View {
        VStack(spacing: 5) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { column in
                        cell(BannerPosition.at(row: row, column: column))
                    }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.secondary.opacity(0.15))
        )
    }

    private func cell(_ position: BannerPosition) -> some View {
        Button {
            selection = position
        } label: {
            RoundedRectangle(cornerRadius: 4)
                .fill(selection == position ? Color.accentColor : Color.secondary.opacity(0.35))
                .frame(width: 46, height: 30)
        }
        .buttonStyle(.plain)
        .help(position.label)
    }
}

// MARK: - Scheda «Notifica»

@MainActor
struct NotificationTab: View {
    @ObservedObject private var store = SettingsStore.shared

    private var bannerSettingsDisabled: Bool {
        store.settings.style != .banner
    }

    var body: some View {
        Form {
            Section("Tipo di notifica") {
                Picker("Tipo", selection: $store.settings.style) {
                    ForEach(NotificationStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)
                Text(store.settings.style == .standard
                     ? "Usa il Centro Notifiche di macOS, con i pulsanti «Salva Ora» e «Posticipa». Alla prima notifica macOS chiede l'autorizzazione."
                     : "Mostra un banner flottante personalizzabile che non ruba il focus all'app in uso e compare su tutti gli Space.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("Scomparsa") {
                Picker("Modalità", selection: $store.settings.dismissMode) {
                    ForEach(DismissMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                Stepper(
                    "Scompare dopo \(store.settings.autoDismissSeconds) secondi",
                    value: $store.settings.autoDismissSeconds,
                    in: 2...120
                )
                .disabled(store.settings.dismissMode != .automatic)
                Text("In modalità persistente l'avviso resta finché Checkpoint non rileva il salvataggio (Cmd + S, pallino, file) oppure scegli «Salva Ora», «Posticipa» o «Ignora».")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("Banner personalizzato") {
                Toggle("Modalità Click-Through (il banner non intercetta il mouse)", isOn: $store.settings.clickThrough)
                Text("Con il Click-Through attivo puoi cliccare e disegnare attraverso il banner, ma i pulsanti «Salva Ora» e «Posticipa» non sono disponibili: usa il popover nella barra dei menu.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                HStack(alignment: .top, spacing: 24) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Posizione")
                            .font(.subheadline)
                        PositionGrid(selection: $store.settings.position)
                        Text(store.settings.position.label)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Offset fine")
                            .font(.subheadline)
                        HStack {
                            Text("X")
                                .frame(width: 14)
                            Slider(value: $store.settings.offsetX, in: -600...600, step: 1)
                            Text("\(Int(store.settings.offsetX)) pt")
                                .monospacedDigit()
                                .frame(width: 64, alignment: .trailing)
                        }
                        HStack {
                            Text("Y")
                                .frame(width: 14)
                            Slider(value: $store.settings.offsetY, in: -600...600, step: 1)
                            Text("\(Int(store.settings.offsetY)) pt")
                                .monospacedDigit()
                                .frame(width: 64, alignment: .trailing)
                        }
                        Button("Azzera offset") {
                            store.settings.offsetX = 0
                            store.settings.offsetY = 0
                        }
                        .controlSize(.small)
                        Text("X positivo = a destra, Y positivo = in basso.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .disabled(bannerSettingsDisabled)
        }
        .formStyle(.grouped)
    }
}

// MARK: - Scheda «Aspetto»

@MainActor
struct AppearanceTab: View {
    @ObservedObject private var store = SettingsStore.shared

    var body: some View {
        VStack(spacing: 0) {
            preview
            Form {
                Section("Colori") {
                    ColorPicker("Sfondo", selection: $store.settings.appearance.background.swiftUIColor)
                    ColorPicker("Testo", selection: $store.settings.appearance.text.swiftUIColor)
                    ColorPicker("Bordo e pulsanti", selection: $store.settings.appearance.border.swiftUIColor)
                }

                Section("Forma") {
                    LabeledContent("Raggio angoli") {
                        HStack {
                            Slider(value: $store.settings.appearance.cornerRadius, in: 0...40, step: 1)
                            Text("\(Int(store.settings.appearance.cornerRadius)) pt")
                                .monospacedDigit()
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                    LabeledContent("Spessore bordo") {
                        HStack {
                            Slider(value: $store.settings.appearance.borderWidth, in: 0...8, step: 0.5)
                            Text(String(format: "%.1f pt", store.settings.appearance.borderWidth))
                                .monospacedDigit()
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                    LabeledContent("Opacità") {
                        HStack {
                            Slider(value: $store.settings.appearance.opacity, in: 0.3...1.0)
                            Text("\(Int(store.settings.appearance.opacity * 100))%")
                                .monospacedDigit()
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                    Toggle("Effetto vetro sfocato (Blur)", isOn: $store.settings.appearance.useBlur)
                }

                Section("Animazione ed effetti") {
                    Picker("Animazione", selection: $store.settings.appearance.animation) {
                        ForEach(BannerAnimation.allCases) { animation in
                            Text(animation.label).tag(animation)
                        }
                    }
                    Toggle("Bordo pulsante luminoso durante l'attesa", isOn: $store.settings.appearance.pulsingBorder)
                    Toggle("Barra di avanzamento del tempo residuo", isOn: $store.settings.appearance.showProgressBar)
                    Text("La barra è visibile solo con la scomparsa automatica.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .formStyle(.grouped)
        }
    }

    private var preview: some View {
        ZStack {
            LinearGradient(
                colors: [Color.blue.opacity(0.55), Color.purple.opacity(0.45), Color.orange.opacity(0.50)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            BannerPreview(settings: store.settings, profile: store.profiles.first)
        }
        .frame(height: 190)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .padding([.horizontal, .top], 16)
    }
}

// MARK: - Scheda «Suoni»

@MainActor
struct SoundTab: View {
    @ObservedObject private var store = SettingsStore.shared
    @State private var customFiles: [String] = SoundLibrary.list()
    @State private var importError: String? = nil

    var body: some View {
        Form {
            Section("Suono dell'avviso") {
                Picker("Tipo", selection: $store.settings.sound.kind) {
                    ForEach(SoundKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .pickerStyle(.segmented)

                if store.settings.sound.kind == .system {
                    Picker("Suono", selection: $store.settings.sound.systemName) {
                        ForEach(SoundLibrary.systemSoundNames, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                }

                if store.settings.sound.kind == .custom {
                    customSection
                }

                if store.settings.sound.kind != .silent {
                    LabeledContent("Volume") {
                        Slider(value: $store.settings.sound.volume, in: 0...1)
                    }
                    HStack {
                        Spacer()
                        Button {
                            SoundPlayer.shared.play(store.settings.sound)
                        } label: {
                            Label("Ascolta", systemImage: "speaker.wave.2.fill")
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private var customSection: some View {
        if customFiles.isEmpty {
            Text("Nessun file importato. Formati supportati: .wav, .mp3, .aiff.")
                .font(.caption)
                .foregroundColor(.secondary)
        } else {
            Picker("File", selection: $store.settings.sound.customFileName) {
                Text("Nessuno").tag("")
                ForEach(customFiles, id: \.self) { name in
                    Text(name).tag(name)
                }
            }
        }
        HStack {
            Button("Importa file audio…") {
                importSound()
            }
            if !store.settings.sound.customFileName.isEmpty {
                Button("Elimina file importato") {
                    SoundLibrary.remove(name: store.settings.sound.customFileName)
                    store.settings.sound.customFileName = ""
                    customFiles = SoundLibrary.list()
                }
            }
        }
        if let message = importError {
            Text(message)
                .font(.caption)
                .foregroundColor(.red)
        }
    }

    private func importSound() {
        let panel = NSOpenPanel()
        panel.title = "Scegli un file audio"
        panel.prompt = "Importa"
        panel.allowedContentTypes = [UTType.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else {
            return
        }
        do {
            let name = try SoundLibrary.importSound(from: url)
            customFiles = SoundLibrary.list()
            store.settings.sound.customFileName = name
            importError = nil
        } catch {
            importError = "Importazione non riuscita: \(error.localizedDescription)"
        }
    }
}
