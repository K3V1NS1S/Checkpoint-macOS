import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Scheda "App monitorate": elenco profili a sinistra, dettaglio a destra.
@MainActor
struct ProfilesSettingsView: View {
    @EnvironmentObject private var store: SettingsStore
    @State private var selection: UUID?
    @State private var showingPicker = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .frame(width: 250)
            Divider()
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $showingPicker) {
            AppPickerSheet { apps in select(store.add(apps: apps)) }
                .environmentObject(store)
        }
        .onAppear {
            if selection == nil { selection = store.profiles.first?.id }
        }
    }

    // MARK: Elenco

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(store.profiles) { profile in
                    HStack(spacing: 8) {
                        AppIconView(path: profile.appPath, size: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(profile.name).lineLimit(1)
                            Text(MessageFormatter.duration(profile.intervalSeconds))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if !profile.isEnabled {
                            Image(systemName: "pause.circle")
                                .foregroundStyle(.secondary)
                                .help("Profilo disattivato")
                        }
                    }
                    .tag(profile.id)
                }
            }

            Divider()
            HStack(spacing: 6) {
                Menu {
                    Button("Da applicazioni installate…") { showingPicker = true }
                    Menu("Da app in esecuzione") {
                        ForEach(ApplicationCatalog.runningApps()) { app in
                            Button(app.name) { select(store.add(apps: [app])) }
                        }
                    }
                    Button("Scegli un'altra app…") { chooseAppManually() }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 28)
                .help("Aggiungi un'app da monitorare")

                Button {
                    removeSelected()
                } label: {
                    Image(systemName: "minus")
                }
                .buttonStyle(.borderless)
                .disabled(selection == nil)
                .help("Rimuovi il profilo selezionato")

                Spacer()
            }
            .padding(8)
        }
    }

    // MARK: Dettaglio

    @ViewBuilder
    private var detail: some View {
        if let id = selection, let binding = store.binding(for: id) {
            ProfileDetailView(profile: binding)
                .id(id)
        } else {
            ContentUnavailableView(
                "Nessuna app selezionata",
                systemImage: "app.dashed",
                description: Text("Aggiungi un'app con il pulsante + per ricevere promemoria di salvataggio.")
            )
        }
    }

    // MARK: Azioni

    private func select(_ ids: [UUID]) {
        if let first = ids.first { selection = first }
    }

    private func removeSelected() {
        guard let id = selection else { return }
        let index = store.profiles.firstIndex { $0.id == id }
        store.remove(ids: [id])
        if let index, !store.profiles.isEmpty {
            selection = store.profiles[min(index, store.profiles.count - 1)].id
        } else {
            selection = nil
        }
    }

    /// Per app installate fuori da /Applications e ~/Applications.
    private func chooseAppManually() {
        let panel = NSOpenPanel()
        panel.title = "Scegli un'app da monitorare"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK, let url = panel.url, let app = ApplicationCatalog.app(at: url) else { return }
        select(store.add(apps: [app]))
    }
}

// MARK: - Selezione app installate

/// Foglio per scegliere una o più app tra quelle in `/Applications` e `~/Applications`.
@MainActor
struct AppPickerSheet: View {
    @EnvironmentObject private var store: SettingsStore
    @Environment(\.dismiss) private var dismiss

    let onAdd: ([InstalledApp]) -> Void

    @State private var apps: [InstalledApp] = []
    @State private var isLoading = true
    @State private var search = ""
    @State private var selected = Set<String>()

    private var available: [InstalledApp] {
        let existing = Set(store.profiles.map(\.bundleID))
        return apps.filter { app in
            !existing.contains(app.bundleID)
                && (search.isEmpty || app.name.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            Text("Aggiungi app da monitorare")
                .font(.headline)

            TextField("Cerca…", text: $search)
                .textFieldStyle(.roundedBorder)

            if isLoading {
                ProgressView("Scansione delle applicazioni…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(available, selection: $selected) { app in
                    HStack(spacing: 10) {
                        AppIconView(path: app.path, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(app.name)
                            Text(app.path)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    .tag(app.id)
                }
                .frame(minHeight: 280)
            }

            HStack {
                Text("\(selected.count) selezionate")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Annulla") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Aggiungi") {
                    onAdd(available.filter { selected.contains($0.id) })
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(selected.isEmpty)
            }
        }
        .padding(16)
        .frame(width: 520, height: 460)
        .task {
            // La scansione del disco avviene fuori dal main thread.
            let found = await Task.detached(priority: .userInitiated) {
                ApplicationCatalog.installedApps()
            }.value
            apps = found
            isLoading = false
        }
    }
}
