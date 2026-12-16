import AppKit
import SwiftUI
import Combine

/// Icona nella menu bar con popover rapido (`NSStatusItem` + `NSPopover`).
/// L'icona cambia in base a `MonitorStatus`: in attesa, monitoraggio attivo, inattività, pausa, allerta.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let popover = NSPopover()
    private let env: AppEnvironment
    private var cancellables = Set<AnyCancellable>()

    init(env: AppEnvironment) {
        self.env = env
        super.init()

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.imagePosition = .imageOnly
        }

        let content = MenuBarView(
            monitor: env.monitor,
            store: env.store,
            permissions: env.permissions,
            openSettings: { [weak self] in
                self?.popover.performClose(nil)
                env.settingsWindow.show()
            },
            quit: { NSApp.terminate(nil) }
        )
        let hosting = NSHostingController(rootView: content)
        hosting.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hosting
        popover.behavior = .transient          // si chiude cliccando altrove
        popover.animates = true
        popover.delegate = self

        env.monitor.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in self?.updateIcon(for: status) }
            .store(in: &cancellables)
        updateIcon(for: env.monitor.status)
    }

    // MARK: Icona dinamica

    private func updateIcon(for status: MonitorStatus) {
        guard let button = statusItem.button else { return }
        let image = NSImage(systemSymbolName: status.symbolName, accessibilityDescription: status.title)
        image?.isTemplate = true
        button.image = image
        button.toolTip = "Checkpoint — \(status.title)"
        // In allerta l'icona diventa arancione per attirare l'attenzione.
        button.contentTintColor = (status == .alert) ? .systemOrange : nil
    }

    // MARK: Popover

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem.button {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func popoverDidShow(_ notification: Notification) {
        env.monitor.setUIVisible(true)
    }

    func popoverDidClose(_ notification: Notification) {
        env.monitor.setUIVisible(false)
    }
}
