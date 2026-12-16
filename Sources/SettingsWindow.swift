import AppKit
import SwiftUI

// MARK: - Finestra delle impostazioni

@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: NSWindow?

    private init() {}

    func show() {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView())
            let newWindow = NSWindow(contentViewController: hosting)
            newWindow.title = "Checkpoint — Impostazioni"
            newWindow.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            newWindow.isReleasedWhenClosed = false
            newWindow.setContentSize(NSSize(width: 800, height: 640))
            newWindow.center()
            window = newWindow
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum SettingsTab: Hashable {
    case general
    case apps
    case notification
    case appearance
    case sound
}

// MARK: - Vista principale

@MainActor
struct SettingsView: View {
    @State private var selectedTab: SettingsTab = .general

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $selectedTab) {
                GeneralTab()
                    .tabItem { Label("Generale", systemImage: "gearshape") }
                    .tag(SettingsTab.general)
                ProfilesTab()
                    .tabItem { Label("App", systemImage: "macwindow") }
                    .tag(SettingsTab.apps)
                NotificationTab()
                    .tabItem { Label("Notifica", systemImage: "bell.badge") }
                    .tag(SettingsTab.notification)
                AppearanceTab()
                    .tabItem { Label("Aspetto", systemImage: "paintpalette") }
                    .tag(SettingsTab.appearance)
                SoundTab()
                    .tabItem { Label("Suoni", systemImage: "speaker.wave.2") }
                    .tag(SettingsTab.sound)
            }

            Divider()

            HStack {
                Text("La prova usa grafica, posizione, animazione e suono correnti.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Button {
                    MonitorEngine.shared.sendTestNotification()
                } label: {
                    Label("Prova Notifica", systemImage: "play.circle.fill")
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(12)
        }
        .frame(minWidth: 780, minHeight: 600)
    }
}

// MARK: - Scheda «Generale»

@MainActor
struct GeneralTab: View {
    @ObservedObject private var store = SettingsStore.shared
    @ObservedObject private var permissions = PermissionManager.shared

    @State private var launchAtLogin: Bool = LaunchAtLogin.isEnabled
    @State private var launchMessage: String? = nil

    private let refreshTimer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    private let idleOptions: [Int] = [30, 60, 120, 180, 300, 600]

    private var launchBinding: Binding<Bool> {
        Binding<Bool>(
            get: { launchAtLogin },
            set: { newValue in
                do {
                    try LaunchAtLogin.set(newValue)
                    launchMessage = LaunchAtLogin.requiresApproval
                        ? "Conferma l'avvio automatico in Impostazioni di Sistema > Generale > Elementi login."
                        : nil
                } catch {
                    launchMessage = "Impossibile cambiare l'avvio automatico: \(error.localizedDescription)"
                }
                launchAtLogin = LaunchAtLogin.isEnabled
            }
        )
    }

    var body: some View {
        Form {
            Section("Monitoraggio") {
                Toggle("Monitoraggio attivo", isOn: $store.isActive)
                Toggle("Avvia Checkpoint all'accesso (Launch at Login)", isOn: launchBinding)
                if let message = launchMessage {
                    Text(message)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Section("Inattività") {
                Toggle("Metti in pausa il timer se non c'è attività", isOn: $store.settings.idleDetectionEnabled)
                Picker("Dopo", selection: $store.settings.idleThresholdSeconds) {
                    ForEach(idleOptions, id: \.self) { seconds in
                        Text(TextFormat.duration(seconds)).tag(seconds)
                    }
                }
                .disabled(!store.settings.idleDetectionEnabled)
                Text("Conta mouse e tastiera: se non li tocchi per questo tempo il conteggio si ferma e riparte appena torni.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Section("Posticipa") {
                Stepper(
                    "Posticipa di \(store.settings.snoozeMinutes) min",
                    value: $store.settings.snoozeMinutes,
                    in: 1...120
                )
            }

            Section("Permessi") {
                HStack(spacing: 8) {
                    Circle()
                        .fill(permissions.accessibilityGranted ? Color.green : Color.red)
                        .frame(width: 11, height: 11)
                    Text(permissions.accessibilityGranted ? "Accessibilità: concessa" : "Accessibilità: NON concessa")
                        .fontWeight(.medium)
                    Spacer()
                    if !permissions.accessibilityGranted {
                        Button("Richiedi accesso") {
                            permissions.requestAccess()
                        }
                    }
                    Button("Apri Accessibilità…") {
                        permissions.openAccessibilitySettings()
                    }
                }
                Text("Serve per leggere il pallino «documento modificato», rilevare Cmd + S e inviare «Salva Ora». Apre Impostazioni di Sistema > Privacy e Sicurezza > Accessibilità: attiva l'interruttore accanto a Checkpoint.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                HStack {
                    Text("Se Cmd + S non viene rilevato, abilita Checkpoint anche in «Monitoraggio input».")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Apri Monitoraggio input…") {
                        permissions.openInputMonitoringSettings()
                    }
                    .controlSize(.small)
                }
            }
        }
        .formStyle(.grouped)
        .onReceive(refreshTimer) { _ in
            permissions.refresh()
            launchAtLogin = LaunchAtLogin.isEnabled
        }
    }
}
