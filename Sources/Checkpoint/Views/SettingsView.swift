import SwiftUI

/// Finestra Impostazioni: Generale (avvio, inattività, permessi), App monitorate, Notifiche globali.
@MainActor
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("Generale", systemImage: "gearshape") }
            ProfilesSettingsView()
                .tabItem { Label("App monitorate", systemImage: "macwindow") }
            GlobalNotificationSettingsView()
                .tabItem { Label("Notifiche", systemImage: "bell") }
        }
        .frame(minWidth: 780, minHeight: 560)
    }
}

// MARK: - Generale

@MainActor
struct GeneralSettingsView: View {
    @EnvironmentObject private var store: SettingsStore
    @EnvironmentObject private var permissions: PermissionManager
    @EnvironmentObject private var launchAtLogin: LaunchAtLoginManager

    var body: some View {
        Form {
            Section("Avvio") {
                Toggle("Apri Checkpoint all'accesso (Launch at Login)", isOn: Binding(
                    get: { launchAtLogin.isEnabled },
                    set: { launchAtLogin.setEnabled($0) }
                ))
                if launchAtLogin.requiresApproval {
                    HStack {
                        Text("macOS richiede la tua approvazione in Impostazioni di Sistema > Generali > Elementi login.")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("Apri…") { launchAtLogin.openLoginItemsSettings() }
                            .controlSize(.small)
                    }
                }
                if let error = launchAtLogin.lastError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }

            Section("Monitoraggio") {
                Toggle("Monitoraggio attivo", isOn: $store.settings.monitoringEnabled)

                Toggle("Pausa automatica quando sei inattivo", isOn: $store.settings.idleDetectionEnabled)
                if store.settings.idleDetectionEnabled {
                    Stepper(value: $store.settings.idleThresholdSeconds, in: 30...1800, step: 30) {
                        Text("Considera inattivo dopo \(MessageFormatter.duration(store.settings.idleThresholdSeconds)) senza mouse o tastiera")
                    }
                    Text("Mentre sei inattivo i timer sono fermi, così non ricevi avvisi quando sei lontano dal Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("Permessi di sistema") {
                PermissionRow(
                    title: "Accessibilità",
                    detail: "Serve per leggere lo stato \"documento modificato\" (pallino nel pulsante rosso) e per inviare Cmd+S dal pulsante Salva ora.",
                    state: permissions.accessibility,
                    stateText: permissions.accessibility == .granted ? "Concesso" : "Non concesso",
                    requestTitle: "Concedi…",
                    onRequest: { permissions.requestAccessibility() },
                    onOpenSettings: { permissions.openAccessibilitySettings() }
                )
                Divider()
                PermissionRow(
                    title: "Monitoraggio input",
                    detail: "Serve per riconoscere Cmd+S mentre lavori nell'app target. Checkpoint controlla soltanto se viene premuto Cmd+S: non registra né memorizza ciò che scrivi.",
                    state: permissions.inputMonitoring,
                    stateText: permissions.inputMonitoring == .granted ? "Concesso" : "Non concesso",
                    requestTitle: "Concedi…",
                    onRequest: { permissions.requestInputMonitoring() },
                    onOpenSettings: { permissions.openInputMonitoringSettings() }
                )
                Divider()
                PermissionRow(
                    title: "Notifiche",
                    detail: "Necessario solo per la modalità \"Notifica standard macOS\". Il banner overlay personalizzato non richiede permessi.",
                    state: permissions.notifications,
                    stateText: notificationStateText,
                    requestTitle: "Richiedi…",
                    onRequest: { permissions.requestNotifications() },
                    onOpenSettings: { permissions.openNotificationSettings() }
                )

                HStack {
                    Text("Dopo aver concesso \"Monitoraggio input\" il rilevamento di Cmd+S può richiedere un riavvio di Checkpoint.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Riavvia Checkpoint") { permissions.relaunchApp() }
                        .controlSize(.small)
                }
            }

            Section("Informazioni") {
                LabeledContent("Versione", value: versionString)
                LabeledContent("Configurazione", value: "~/Library/Application Support/Checkpoint/")
            }
        }
        .formStyle(.grouped)
    }

    private var notificationStateText: String {
        switch permissions.notifications {
        case .granted: return "Concesso"
        case .denied: return "Non concesso"
        case .notDetermined: return "Non ancora richiesto"
        }
    }

    private var versionString: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "\(short) (\(build))"
    }
}

// MARK: - Notifiche globali

@MainActor
struct GlobalNotificationSettingsView: View {
    @EnvironmentObject private var store: SettingsStore

    var body: some View {
        Form {
            Section {
                Text("Valgono per tutte le app, tranne quelle con impostazioni di notifica personalizzate nel proprio profilo.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            NotificationSettingsSections(
                settings: $store.settings.notification,
                preview: previewContext
            )
        }
        .formStyle(.grouped)
    }

    /// Per la prova usa la prima app configurata (nome e icona reali) oppure un esempio.
    private var previewContext: NotificationPreviewContext {
        if let first = store.profiles.first {
            return NotificationPreviewContext(
                appName: first.name,
                bundleID: first.bundleID,
                appPath: first.appPath,
                messageTemplate: first.message,
                intervalSeconds: first.intervalSeconds
            )
        }
        return NotificationPreviewContext(
            appName: "Esempio",
            bundleID: "it.checkpoint.preview",
            appPath: nil,
            messageTemplate: MonitoredAppProfile.defaultMessage,
            intervalSeconds: 600
        )
    }
}
