import AppKit
import SwiftUI

// MARK: - Icona nella barra dei menu + popover

@MainActor
final class MenuBarController: NSObject {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private var pulseTask: Task<Void, Never>?
    private var currentState: IconState = .standby
    private var pulseOn = false

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
        }

        let rootView = PopoverView(
            engine: MonitorEngine.shared,
            store: SettingsStore.shared,
            permissions: PermissionManager.shared,
            onOpenSettings: { [weak self] in
                self?.popover.performClose(nil)
                SettingsWindowController.shared.show()
            },
            onQuit: {
                NSApp.terminate(nil)
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        popover.contentViewController = hosting
        popover.contentSize = NSSize(width: PopoverView.width, height: PopoverView.height)
        popover.behavior = .transient
        popover.animates = true

        MonitorEngine.shared.onIconStateChanged = { [weak self] state in
            self?.updateIcon(state)
        }
        updateIcon(MonitorEngine.shared.snapshot.iconState)
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        guard let button = statusItem.button else {
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    // MARK: Icona dinamica

    private func updateIcon(_ state: IconState) {
        currentState = state
        pulseTask?.cancel()
        pulseTask = nil
        pulseOn = false
        applyImage(for: state, highlighted: false)

        if state == .alert {
            pulseTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 700_000_000)
                    guard let self = self, !Task.isCancelled else {
                        return
                    }
                    self.pulseOn.toggle()
                    self.applyImage(for: self.currentState, highlighted: self.pulseOn)
                }
            }
        }
    }

    private func applyImage(for state: IconState, highlighted: Bool) {
        guard let button = statusItem.button else {
            return
        }

        let symbolName: String
        var tint: NSColor?
        let tooltip: String

        switch state {
        case .active:
            symbolName = "checkmark.circle"
            tooltip = "Checkpoint: monitoraggio attivo"
        case .standby:
            symbolName = "circle.dashed"
            tooltip = "Checkpoint: nessuna app monitorata aperta"
        case .paused:
            symbolName = "pause.circle"
            tooltip = "Checkpoint: in pausa"
        case .alert:
            symbolName = "exclamationmark.circle.fill"
            tint = highlighted ? NSColor.systemOrange : NSColor.systemRed
            tooltip = "Checkpoint: salva il progetto!"
        }

        var image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Checkpoint")
        if let color = tint, let base = image {
            let configuration = NSImage.SymbolConfiguration(paletteColors: [color])
            image = base.withSymbolConfiguration(configuration)
            image?.isTemplate = false
        } else {
            image?.isTemplate = true
        }

        if let finalImage = image {
            button.image = finalImage
            button.title = ""
        } else {
            button.image = nil
            button.title = "CP"
        }
        button.toolTip = tooltip
    }
}

// MARK: - Contenuto del popover

@MainActor
struct PopoverView: View {
    static let width: CGFloat = 330
    static let height: CGFloat = 360

    @ObservedObject var engine: MonitorEngine
    @ObservedObject var store: SettingsStore
    @ObservedObject var permissions: PermissionManager
    var onOpenSettings: () -> Void
    var onQuit: () -> Void

    private var snapshot: EngineSnapshot { engine.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            monitoredApp
            countdown
            alertArea
            if !permissions.accessibilityGranted {
                permissionWarning
            }
            Spacer(minLength: 0)
            Divider()
            footer
        }
        .padding(16)
        .frame(width: PopoverView.width, height: PopoverView.height)
    }

    // MARK: Sezioni

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 20))
                .foregroundColor(.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("Checkpoint")
                    .font(.headline)
                Text(store.isPaused ? "In pausa" : "Attivo")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
            Toggle("", isOn: $store.isActive)
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var monitoredApp: some View {
        HStack(spacing: 10) {
            if let name = snapshot.monitoredAppName {
                Image(nsImage: AppIconProvider.icon(forPath: snapshot.monitoredAppPath ?? ""))
                    .resizable()
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    Text(snapshot.statusText)
                        .font(.caption)
                        .foregroundColor(snapshot.iconState == .alert ? .red : .secondary)
                        .lineLimit(2)
                }
            } else {
                Image(systemName: "moon.zzz")
                    .font(.system(size: 22))
                    .foregroundColor(.secondary)
                    .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Nessuna app monitorata")
                        .font(.system(size: 13, weight: .semibold))
                    Text(snapshot.statusText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var countdown: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Prossimo avviso tra")
                .font(.caption)
                .foregroundColor(.secondary)
            if let seconds = snapshot.remainingSeconds {
                Text(TextFormat.countdown(seconds))
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            } else {
                Text("—")
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    .foregroundColor(.secondary)
            }
        }
    }

    private var alertArea: some View {
        Group {
            if let alertID = snapshot.alertProfileIDs.first {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Il progetto non è stato salvato", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.red)
                    HStack(spacing: 8) {
                        Button("Salva ora") {
                            engine.saveNow(profileID: alertID)
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Posticipa") {
                            engine.snooze(profileID: alertID)
                        }
                        Button("Ignora") {
                            engine.ignore(profileID: alertID)
                        }
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.red.opacity(0.12)))
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                        .foregroundColor(.green)
                    Text("Nessun avviso attivo")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.10)))
            }
        }
    }

    private var permissionWarning: some View {
        HStack(spacing: 6) {
            Image(systemName: "lock.trianglebadge.exclamationmark")
                .foregroundColor(.orange)
            Text("Permesso Accessibilità mancante")
                .font(.caption)
            Spacer(minLength: 0)
            Button("Concedi") {
                permissions.requestAccess()
                permissions.openAccessibilitySettings()
            }
            .controlSize(.small)
        }
    }

    private var footer: some View {
        HStack {
            Button {
                onOpenSettings()
            } label: {
                Label("Apri Impostazioni", systemImage: "gearshape")
            }
            Spacer()
            Button {
                onQuit()
            } label: {
                Label("Esci", systemImage: "power")
            }
        }
        .controlSize(.regular)
    }
}
