import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Scheda «App»: elenco dei profili + editor

@MainActor
struct ProfilesTab: View {
    @ObservedObject private var store = SettingsStore.shared
    @State private var selection: UUID? = nil
    @State private var showingRunningApps = false

    private var homeApplicationsURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 250)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if selection == nil {
                selection = store.profiles.first?.id
            }
        }
        .sheet(isPresented: $showingRunningApps) {
            RunningAppsPicker(
                onPick: { app in
                    if let id = store.addProfile(runningApp: app) {
                        selection = id
                    }
                },
                onClose: {
                    showingRunningApps = false
                }
            )
        }
    }

    // MARK: Elenco a sinistra

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(store.profiles) { profile in
                    HStack(spacing: 8) {
                        Image(nsImage: AppIconProvider.icon(forPath: profile.appPath))
                            .resizable()
                            .frame(width: 26, height: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(profile.appName)
                                .lineLimit(1)
                            Text("ogni " + TextFormat.duration(profile.intervalSeconds))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                        Circle()
                            .fill(profile.isEnabled ? Color.green : Color.gray.opacity(0.5))
                            .frame(width: 8, height: 8)
                    }
                    .tag(profile.id)
                }
            }

            Divider()

            HStack(spacing: 8) {
                Menu {
                    Button("Scegli da /Applications…") {
                        pickApps(startingIn: URL(fileURLWithPath: "/Applications", isDirectory: true))
                    }
                    Button("Scegli da ~/Applications…") {
                        pickApps(startingIn: homeApplicationsURL)
                    }
                    Divider()
                    Button("Scegli tra le app in esecuzione…") {
                        showingRunningApps = true
                    }
                } label: {
                    Label("Aggiungi app", systemImage: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()

                Spacer()

                Button {
                    removeSelected()
                } label: {
                    Image(systemName: "minus")
                }
                .help("Rimuovi l'app selezionata")
                .disabled(selection == nil)
            }
            .padding(8)
        }
    }

    // MARK: Editor a destra

    @ViewBuilder
    private var detail: some View {
        if store.profiles.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "plus.app")
                    .font(.system(size: 40))
                    .foregroundColor(.secondary)
                Text("Nessuna app configurata")
                    .font(.headline)
                Text("Aggiungi Rhino, Blender, AutoCAD, Photoshop… con il pulsante «Aggiungi app».")
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
        } else if !store.profiles.contains(where: { $0.id == selection }) {
            Text("Seleziona un'app dall'elenco")
                .foregroundColor(.secondary)
        } else {
            ForEach($store.profiles) { $profile in
                if profile.id == selection {
                    ProfileEditor(profile: $profile) {
                        removeSelected()
                    }
                }
            }
        }
    }

    // MARK: Azioni

    private func pickApps(startingIn directory: URL) {
        let panel = NSOpenPanel()
        panel.title = "Scegli le app da monitorare"
        panel.prompt = "Aggiungi"
        panel.directoryURL = directory
        panel.allowedContentTypes = [UTType.application]
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false

        if panel.runModal() == .OK {
            var lastID: UUID? = nil
            for url in panel.urls {
                if let id = store.addProfile(appURL: url) {
                    lastID = id
                }
            }
            if let id = lastID {
                selection = id
            }
        }
    }

    private func removeSelected() {
        guard let id = selection else {
            return
        }
        let ids = store.profiles.map { $0.id }
        let index = ids.firstIndex(of: id) ?? 0
        store.removeProfile(id: id)
        if store.profiles.isEmpty {
            selection = nil
        } else {
            selection = store.profiles[min(index, store.profiles.count - 1)].id
        }
    }
}

// MARK: - Elenco delle app in esecuzione

@MainActor
struct RunningAppsPicker: View {
    var onPick: (NSRunningApplication) -> Void
    var onClose: () -> Void

    @State private var apps: [NSRunningApplication] = RunningAppsPicker.loadApps()

    static func loadApps() -> [NSRunningApplication] {
        let ownID = Bundle.main.bundleIdentifier
        let configured = Set(SettingsStore.shared.profiles.map { $0.bundleID })
        let candidates = NSWorkspace.shared.runningApplications.filter { app in
            guard app.activationPolicy == .regular, let identifier = app.bundleIdentifier else {
                return false
            }
            return identifier != ownID && !configured.contains(identifier)
        }
        return candidates.sorted { first, second in
            (first.localizedName ?? "").localizedCaseInsensitiveCompare(second.localizedName ?? "") == .orderedAscending
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("App in esecuzione")
                .font(.headline)
            if apps.isEmpty {
                Text("Nessuna altra app aperta da aggiungere.")
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                List(apps, id: \.processIdentifier) { app in
                    HStack(spacing: 10) {
                        Image(nsImage: app.icon ?? NSImage())
                            .resizable()
                            .frame(width: 24, height: 24)
                        Text(app.localizedName ?? app.bundleIdentifier ?? "App")
                        Spacer()
                        Button("Aggiungi") {
                            onPick(app)
                            apps = RunningAppsPicker.loadApps()
                        }
                    }
                }
                .frame(minHeight: 260)
            }
            HStack {
                Button("Aggiorna elenco") {
                    apps = RunningAppsPicker.loadApps()
                }
                Spacer()
                Button("Chiudi") {
                    onClose()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 420)
    }
}

// MARK: - Editor del profilo

@MainActor
struct ProfileEditor: View {
    @Binding var profile: AppProfile
    var onRemove: () -> Void

    @ObservedObject private var permissions = PermissionManager.shared

    private var minutesBinding: Binding<Int> {
        Binding<Int>(
            get: { profile.intervalSeconds / 60 },
            set: { newValue in
                let seconds = profile.intervalSeconds % 60
                profile.intervalSeconds = max(5, max(0, newValue) * 60 + seconds)
            }
        )
    }

    private var secondsBinding: Binding<Int> {
        Binding<Int>(
            get: { profile.intervalSeconds % 60 },
            set: { newValue in
                let minutes = profile.intervalSeconds / 60
                profile.intervalSeconds = max(5, minutes * 60 + min(max(0, newValue), 59))
            }
        )
    }

    private var watchedPathText: String {
        if let path = profile.watchedPath, !path.isEmpty {
            return path
        }
        return "Nessun file o cartella selezionato"
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    Image(nsImage: AppIconProvider.icon(forPath: profile.appPath))
                        .resizable()
                        .frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.appName)
                            .font(.title3.bold())
                        Text(profile.bundleID)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Toggle("Attiva", isOn: $profile.isEnabled)
                        .toggleStyle(.switch)
                }
            }

            Section("Intervallo di notifica") {
                HStack(spacing: 8) {
                    TextField("", value: minutesBinding, format: .number)
                        .frame(width: 64)
                        .multilineTextAlignment(.trailing)
                    Stepper("", value: minutesBinding, in: 0...1440)
                        .labelsHidden()
                    Text("min")
                    TextField("", value: secondsBinding, format: .number)
                        .frame(width: 52)
                        .multilineTextAlignment(.trailing)
                    Stepper("", value: secondsBinding, in: 0...59)
                        .labelsHidden()
                    Text("sec")
                    Spacer()
                    Text("= " + TextFormat.duration(profile.intervalSeconds))
                        .foregroundColor(.secondary)
                }
                Text("È il tempo di lavoro attivo senza salvare (le pause per inattività non contano). Minimo 5 secondi.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("Messaggio") {
                TextField("Messaggio", text: $profile.message, axis: .vertical)
                    .lineLimit(2...4)
                HStack {
                    Button("{app_name}") {
                        profile.message += "{app_name}"
                    }
                    Button("{elapsed_time}") {
                        profile.message += "{elapsed_time}"
                    }
                    Spacer()
                    Button("Ripristina") {
                        profile.message = AppProfile.defaultMessage
                    }
                }
                .controlSize(.small)
                Text("Anteprima: " + TextFormat.render(
                    message: profile.message,
                    appName: profile.appName,
                    elapsed: profile.intervalSeconds
                ))
                .font(.callout)
                .foregroundColor(.secondary)
            }

            Section("Quando monitorare") {
                Picker("Monitora", selection: $profile.scope) {
                    ForEach(MonitorScope.allCases) { scope in
                        Text(scope.label).tag(scope)
                    }
                }
                .pickerStyle(.radioGroup)
            }

            Section("Rilevamento del salvataggio") {
                Toggle(
                    "Usa il pallino «documento modificato» nel tasto rosso della finestra",
                    isOn: $profile.useDocumentEdited
                )
                if profile.useDocumentEdited {
                    liveDirtyStatus
                }

                Toggle("Controlla anche un file o una cartella di progetto", isOn: $profile.watchEnabled)
                if profile.watchEnabled {
                    HStack {
                        Text(watchedPathText)
                            .font(.callout)
                            .foregroundColor(profile.watchedPath == nil ? .secondary : .primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Scegli…") {
                            chooseWatchedPath()
                        }
                        if profile.watchedPath != nil {
                            Button("Rimuovi") {
                                profile.watchedPath = nil
                            }
                        }
                    }
                }
                Text("Cmd + S in questa app viene sempre rilevato e azzera il conteggio.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section {
                Button("Rimuovi questa app", role: .destructive) {
                    onRemove()
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: Stato in tempo reale del pallino

    private var liveDirtyStatus: some View {
        TimelineView(.periodic(from: Date(), by: 2)) { _ in
            let running = MonitorEngine.shared.isAppRunning(profile)
            let state = MonitorEngine.shared.dirtyState(for: profile.id)
            HStack(spacing: 6) {
                Circle()
                    .fill(dirtyColor(running: running, state: state))
                    .frame(width: 9, height: 9)
                Text(dirtyDescription(running: running, state: state))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
            }
        }
    }

    private func dirtyColor(running: Bool, state: DirtyState) -> Color {
        if !running || !permissions.accessibilityGranted {
            return Color.gray
        }
        switch state {
        case .dirty: return Color.orange
        case .clean: return Color.green
        case .unknown: return Color.gray
        }
    }

    private func dirtyDescription(running: Bool, state: DirtyState) -> String {
        if !running {
            return "App non in esecuzione: apri l'app per verificare il rilevamento."
        }
        if !permissions.accessibilityGranted {
            return "Serve il permesso di Accessibilità per leggere il pallino."
        }
        switch state {
        case .dirty: return "Rilevato: modifiche non salvate."
        case .clean: return "Rilevato: nessuna modifica da salvare."
        case .unknown: return "Questa app non espone il pallino: si usano Cmd + S e il controllo file."
        }
    }

    // MARK: Scelta file/cartella

    private func chooseWatchedPath() {
        let panel = NSOpenPanel()
        panel.title = "Scegli il file o la cartella di progetto"
        panel.prompt = "Scegli"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            profile.watchedPath = url.path
        }
    }
}
