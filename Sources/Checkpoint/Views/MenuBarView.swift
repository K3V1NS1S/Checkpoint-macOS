import SwiftUI

// MARK: - Aspetto dello stato

extension MonitorStatus {
    /// Simbolo SF mostrato nella menu bar.
    var symbolName: String {
        switch self {
        case .standby: return "flag"
        case .monitoring: return "flag.fill"
        case .userIdle: return "moon.zzz.fill"
        case .paused: return "pause.circle"
        case .alert: return "exclamationmark.triangle.fill"
        }
    }

    var title: String {
        switch self {
        case .standby: return "In attesa"
        case .monitoring: return "Monitoraggio attivo"
        case .userIdle: return "In pausa (inattività)"
        case .paused: return "Monitoraggio in pausa"
        case .alert: return "Salva il tuo lavoro!"
        }
    }

    var subtitle: String {
        switch self {
        case .standby: return "Nessuna app configurata è in esecuzione"
        case .monitoring: return "Il timer sta contando"
        case .userIdle: return "Nessuna attività di mouse o tastiera"
        case .paused: return "Nessun avviso verrà mostrato"
        case .alert: return "Promemoria di salvataggio in corso"
        }
    }

    var color: Color {
        switch self {
        case .standby: return .secondary
        case .monitoring: return .green
        case .userIdle: return .blue
        case .paused: return .gray
        case .alert: return .orange
        }
    }
}

// MARK: - Popover della menu bar

/// Popover rapido: stato, app monitorata, tempo al prossimo avviso, Impostazioni, Esci.
@MainActor
struct MenuBarView: View {
    @ObservedObject var monitor: AppMonitorManager
    @ObservedObject var store: SettingsStore
    @ObservedObject var permissions: PermissionManager
    let openSettings: () -> Void
    let quit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            monitoredApps
            Toggle(isOn: $store.settings.monitoringEnabled) {
                Text("Monitoraggio attivo")
            }
            .toggleStyle(.switch)

            if permissions.accessibility != .granted {
                accessibilityWarning
            }

            Divider()
            HStack {
                Button("Apri Impostazioni…", action: openSettings)
                    .keyboardShortcut(",", modifiers: .command)
                Spacer()
                Button("Esci", action: quit)
                    .keyboardShortcut("q", modifiers: .command)
            }
        }
        .padding(16)
        .frame(width: 330)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: monitor.status.symbolName)
                .font(.system(size: 22))
                .foregroundStyle(monitor.status.color)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(monitor.status.title).font(.headline)
                Text(monitor.status.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var monitoredApps: some View {
        if monitor.snapshots.isEmpty {
            Text(store.profiles.isEmpty
                 ? "Nessuna app configurata. Aprine le Impostazioni per aggiungere Rhino, Blender, AutoCAD…"
                 : "Nessuna delle app configurate è aperta: il timer è fermo e non consuma risorse.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(monitor.snapshots.count == 1 ? "APP MONITORATA" : "APP MONITORATE")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(monitor.snapshots) { snapshot in
                    SnapshotRow(snapshot: snapshot) {
                        monitor.markSaved(profileID: snapshot.id)
                    }
                }
            }
        }
    }

    private var accessibilityWarning: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.red)
            VStack(alignment: .leading, spacing: 4) {
                Text("Permesso Accessibilità mancante")
                    .font(.callout.weight(.semibold))
                Text("Serve per leggere lo stato del documento e inviare Cmd+S.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Concedi…") { permissions.requestAccessibility() }
                    .controlSize(.small)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.08)))
    }
}

// MARK: - Riga di un'app monitorata

@MainActor
private struct SnapshotRow: View {
    let snapshot: ProfileSnapshot
    let onMarkSaved: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            AppIconView(path: snapshot.appPath, size: 30)

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(snapshot.name).font(.callout.weight(.semibold))
                    if snapshot.isFrontmost {
                        Text("in primo piano")
                            .font(.caption2)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    }
                    Spacer(minLength: 0)
                }
                detail
                if snapshot.phase == .counting || snapshot.phase == .userIdle {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                }
            }

            if snapshot.phase == .counting || snapshot.phase == .alerting || snapshot.phase == .userIdle {
                Button(action: onMarkSaved) {
                    Image(systemName: "checkmark.circle")
                }
                .buttonStyle(.borderless)
                .help("Ho appena salvato: azzera il timer")
            }
        }
    }

    private var progress: Double {
        guard snapshot.interval > 0 else { return 0 }
        return min(1, max(0, 1 - snapshot.secondsUntilAlert / snapshot.interval))
    }

    @ViewBuilder
    private var detail: some View {
        switch snapshot.phase {
        case .counting:
            Text("Prossimo avviso tra \(MessageFormatter.countdown(snapshot.secondsUntilAlert))")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        case .userIdle:
            Text("In pausa per inattività · avviso tra \(MessageFormatter.countdown(snapshot.secondsUntilAlert))")
                .font(.caption).monospacedDigit().foregroundStyle(.secondary)
        case .waitingForFocus:
            Text("In attesa: l'app non è in primo piano")
                .font(.caption).foregroundStyle(.secondary)
        case .paused:
            Text("Monitoraggio in pausa")
                .font(.caption).foregroundStyle(.secondary)
        case .alerting:
            Text("Promemoria in corso: salva il progetto")
                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
        }
    }
}
