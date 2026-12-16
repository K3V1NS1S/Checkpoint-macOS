import SwiftUI
import AppKit

/// Dettaglio di un profilo: intervallo, messaggio, metodi di rilevamento e notifica.
@MainActor
struct ProfileDetailView: View {
    @Binding var profile: MonitoredAppProfile
    @EnvironmentObject private var store: SettingsStore

    @State private var diagnosis: String?
    @State private var isDiagnosing = false

    var body: some View {
        Form {
            headerSection
            reminderSection
            detectionSection
            notificationSection
        }
        .formStyle(.grouped)
    }

    // MARK: Intestazione

    private var headerSection: some View {
        Section {
            HStack(spacing: 12) {
                AppIconView(path: profile.appPath, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name).font(.title2.weight(.bold))
                    Text(profile.bundleID)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer()
                Toggle("Attivo", isOn: $profile.isEnabled)
                    .toggleStyle(.switch)
            }
        }
    }

    // MARK: Promemoria

    private var reminderSection: some View {
        Section("Promemoria") {
            IntervalField(seconds: $profile.intervalSeconds)

            Picker("Monitora", selection: $profile.monitorMode) {
                ForEach(MonitorMode.allCases) { Text($0.title).tag($0) }
            }
            Text(profile.monitorMode == .whileFrontmost
                 ? "Il timer conta solo mentre l'app è in primo piano e resta fermo altrimenti."
                 : "Il timer conta finché l'app è aperta, anche in background.")
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Messaggio")
                TextEditor(text: $profile.message)
                    .font(.body)
                    .frame(height: 64)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))

                HStack(spacing: 6) {
                    Text("Variabili:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    ForEach(MessageFormatter.variables) { variable in
                        Button(variable.token) { profile.message += variable.token }
                            .controlSize(.small)
                            .help(variable.help)
                    }
                    Spacer()
                    Button("Ripristina") { profile.message = MonitoredAppProfile.defaultMessage }
                        .controlSize(.small)
                }

                Text("Anteprima: " + MessageFormatter.render(
                    template: profile.message,
                    appName: profile.name,
                    elapsed: profile.intervalSeconds,
                    interval: profile.intervalSeconds))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Rilevamento del salvataggio

    private var watchedPathBinding: Binding<String> {
        Binding(
            get: { profile.detection.watchedPath ?? "" },
            set: { profile.detection.watchedPath = $0.isEmpty ? nil : $0 }
        )
    }

    private var detectionSection: some View {
        Section("Rilevamento del salvataggio") {
            Toggle("Stato documento (pallino nel pulsante di chiusura)", isOn: $profile.detection.useDirtyState)
            if profile.detection.useDirtyState {
                Toggle("Non avvisare se non ci sono modifiche da salvare", isOn: $profile.detection.skipAlertWhenClean)
                HStack {
                    Button("Verifica rilevamento Dirty") { runDiagnosis() }
                        .controlSize(.small)
                    if isDiagnosing { ProgressView().controlSize(.small) }
                }
                if let diagnosis {
                    Text(diagnosis)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Legge l'attributo AXEdited della finestra tramite Accessibilità. Non tutte le app lo espongono: usa il pulsante per verificare con l'app aperta.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Toggle("Scorciatoia Cmd+S", isOn: $profile.detection.useCmdS)

            Toggle("Monitora un file o una cartella di progetto", isOn: $profile.detection.useFileMonitor)
            if profile.detection.useFileMonitor {
                HStack {
                    TextField("Percorso del file o della cartella", text: watchedPathBinding)
                        .textFieldStyle(.roundedBorder)
                    Button("Scegli…") { chooseWatchedPath() }
                }
                Text("Una scrittura su disco in questo file (o dentro la cartella) conta come salvataggio. File temporanei, di lock e nascosti sono ignorati.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !profile.detection.useDirtyState && !profile.detection.useCmdS && !profile.detection.useFileMonitor {
                Label("Nessun metodo attivo: l'avviso non potrà mai chiudersi da solo con il salvataggio.",
                      systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func runDiagnosis() {
        isDiagnosing = true
        diagnosis = nil
        let bundleID = profile.bundleID
        Task {
            let text = await AppEnvironment.shared.detector.diagnoseDirty(bundleID: bundleID)
            diagnosis = text
            isDiagnosing = false
        }
    }

    private func chooseWatchedPath() {
        let panel = NSOpenPanel()
        panel.title = "Scegli il file o la cartella del progetto"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        profile.detection.watchedPath = url.path
    }

    // MARK: Notifica

    private var usesGlobalNotification: Binding<Bool> {
        Binding(
            get: { profile.customNotification == nil },
            set: { useGlobal in
                // Passando a "personalizzato" si parte da una copia delle impostazioni globali.
                profile.customNotification = useGlobal ? nil : store.settings.notification
            }
        )
    }

    private var customNotification: Binding<NotificationSettings> {
        Binding(
            get: { profile.customNotification ?? store.settings.notification },
            set: { profile.customNotification = $0 }
        )
    }

    @ViewBuilder
    private var notificationSection: some View {
        Section("Notifica") {
            Toggle("Usa le impostazioni di notifica globali", isOn: usesGlobalNotification)
        }
        if profile.customNotification != nil {
            NotificationSettingsSections(
                settings: customNotification,
                preview: NotificationPreviewContext(
                    appName: profile.name,
                    bundleID: profile.bundleID,
                    appPath: profile.appPath,
                    messageTemplate: profile.message,
                    intervalSeconds: profile.intervalSeconds
                )
            )
        } else {
            Section {
                Button {
                    AppEnvironment.shared.alerts.preview(
                        appName: profile.name,
                        bundleID: profile.bundleID,
                        appPath: profile.appPath,
                        messageTemplate: profile.message,
                        intervalSeconds: profile.intervalSeconds,
                        settings: store.settings.notification
                    )
                } label: {
                    Label("Prova notifica (impostazioni globali)", systemImage: "play.circle")
                }
            }
        }
    }
}

// MARK: - Campo intervallo

/// Intervallo in secondi o minuti (memorizzato sempre in secondi, minimo 10 s).
@MainActor
struct IntervalField: View {
    @Binding var seconds: Double
    @State private var unit: Unit

    enum Unit: String, CaseIterable, Identifiable {
        case seconds, minutes
        var id: String { rawValue }
        var title: String { self == .seconds ? "secondi" : "minuti" }
        var multiplier: Double { self == .seconds ? 1 : 60 }
    }

    init(seconds: Binding<Double>) {
        _seconds = seconds
        let value = seconds.wrappedValue
        let isWholeMinutes = value >= 60 && value.truncatingRemainder(dividingBy: 60) == 0
        _unit = State(initialValue: isWholeMinutes ? .minutes : .seconds)
    }

    private var amount: Binding<Double> {
        Binding(
            get: { seconds / unit.multiplier },
            set: { seconds = max(10, $0 * unit.multiplier) }
        )
    }

    var body: some View {
        HStack(spacing: 8) {
            Text("Ricorda ogni")
            TextField("", value: amount, format: .number.precision(.fractionLength(0...1)))
                .multilineTextAlignment(.trailing)
                .frame(width: 70)
            Stepper("", value: amount, in: 1...3600, step: 1)
                .labelsHidden()
            Picker("", selection: $unit) {
                ForEach(Unit.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .frame(width: 100)
            Spacer()
            Text("minimo 10 s")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}
