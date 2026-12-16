import AppKit
import Combine

// MARK: - Stato esposto all'interfaccia

enum IconState: Equatable {
    /// Almeno un'app configurata è aperta e il conteggio è in corso.
    case active
    /// Nessuna app configurata è aperta: timer completamente fermo.
    case standby
    /// Monitoraggio messo in pausa dall'utente.
    case paused
    /// Un avviso è visibile: bisogna salvare.
    case alert
}

struct EngineSnapshot: Equatable {
    var iconState: IconState = .standby
    var statusText: String = "Nessuna app configurata è aperta: timer fermo"
    var monitoredProfileID: UUID? = nil
    var monitoredAppName: String? = nil
    var monitoredAppPath: String? = nil
    var remainingSeconds: Int? = nil
    var alertProfileIDs: [UUID] = []
    var isIdle: Bool = false
}

/// Stato interno di conteggio per ogni app monitorata.
private struct ProfileRuntime {
    /// Secondi di lavoro «attivo» trascorsi dall'ultimo salvataggio.
    var accumulated: TimeInterval = 0
    var alertActive: Bool = false
    var snoozedUntil: Date? = nil
    var dirty: DirtyState = .unknown
    var fileBaseline: Date? = nil
    var watchedPathKey: String? = nil
    var lastDirtyPoll: Date = Date.distantPast
    var lastFilePoll: Date = Date.distantPast
    var dirtyReadInFlight: Bool = false
    var fileReadInFlight: Bool = false
}

// MARK: - Motore di monitoraggio

/// Cuore dell'app: conta il tempo di lavoro, rileva i salvataggi e decide quando avvisare.
/// Il timer esiste solo mentre almeno una app configurata è aperta e il monitoraggio non è in pausa.
@MainActor
final class MonitorEngine: NSObject, ObservableObject {
    static let shared = MonitorEngine()

    @Published private(set) var snapshot = EngineSnapshot()
    var onIconStateChanged: (@MainActor (IconState) -> Void)?

    private let store = SettingsStore.shared
    private let permissions = PermissionManager.shared
    private let keyMonitor = KeyMonitor()

    private var runtimes: [UUID: ProfileRuntime] = [:]
    private var tickTask: Task<Void, Never>?
    private var lastTick = Date()
    private var started = false
    private var lastIconState: IconState?
    private var savingIDs = Set<UUID>()

    private override init() {
        super.init()
    }

    // MARK: Avvio

    func start() {
        guard !started else {
            return
        }
        started = true

        store.onProfilesChanged = { [weak self] in
            self?.profilesDidChange()
        }
        store.onPauseChanged = { [weak self] in
            self?.pauseDidChange()
        }
        permissions.onAccessibilityChanged = { [weak self] granted in
            self?.accessibilityDidChange(granted)
        }
        keyMonitor.onSaveShortcut = { [weak self] in
            self?.handleSaveShortcut()
        }

        let notifications = NotificationManager.shared
        notifications.onSaveNow = { [weak self] id in
            self?.saveNow(profileID: id)
        }
        notifications.onSnooze = { [weak self] id in
            self?.snooze(profileID: id)
        }
        notifications.onIgnore = { [weak self] id in
            self?.ignore(profileID: id)
        }

        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(workspaceChanged(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        refreshActivation()
    }

    @objc private func workspaceChanged(_ notification: Notification) {
        refreshActivation()
    }

    // MARK: Attivazione contestuale

    /// Avvia o ferma il timer: resta acceso solo se serve davvero.
    func refreshActivation() {
        let running = runningApplicationsByBundleID()
        let hasTarget = store.profiles.contains { $0.isEnabled && running[$0.bundleID] != nil }
        let shouldRun = hasTarget && !store.isPaused

        if shouldRun {
            if tickTask == nil {
                startTicking()
            }
            keyMonitor.start()
        } else {
            stopTicking()
            keyMonitor.stop()
            removeRuntimes(notRunning: running)
        }
        rebuildSnapshot()
    }

    private func startTicking() {
        lastTick = Date()
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self = self, !Task.isCancelled else {
                    return
                }
                self.tick()
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func profilesDidChange() {
        let enabledIDs = Set(store.profiles.filter { $0.isEnabled }.map { $0.id })
        for id in Array(runtimes.keys) where !enabledIDs.contains(id) {
            removeRuntime(id)
        }
        refreshActivation()
    }

    private func pauseDidChange() {
        if store.isPaused {
            for (id, runtime) in runtimes where runtime.alertActive {
                runtimes[id]?.alertActive = false
                NotificationManager.shared.dismiss(alertID: id)
            }
        }
        refreshActivation()
    }

    private func accessibilityDidChange(_ granted: Bool) {
        keyMonitor.stop()
        if granted && tickTask != nil {
            keyMonitor.start()
        }
        rebuildSnapshot()
    }

    // MARK: Ciclo di conteggio (1 Hz)

    private func tick() {
        let now = Date()
        let delta = min(max(now.timeIntervalSince(lastTick), 0), 3.0)
        lastTick = now
        permissions.refresh()

        guard !store.isPaused else {
            refreshActivation()
            return
        }

        let running = runningApplicationsByBundleID()
        let frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let settings = store.settings
        let idle = settings.idleDetectionEnabled
            && IdleDetector.secondsSinceLastInput() >= Double(settings.idleThresholdSeconds)

        var present = Set<UUID>()

        for profile in store.profiles where profile.isEnabled {
            guard let app = running[profile.bundleID] else {
                continue
            }
            present.insert(profile.id)

            var runtime = runtimes[profile.id] ?? ProfileRuntime()
            let interval = TimeInterval(max(profile.intervalSeconds, 5))
            let isFrontmost = frontmostID == profile.bundleID
            let eligible = profile.scope == .background || isFrontmost

            // Lettura del pallino «documento modificato» (ogni 2 secondi, fuori dal thread principale).
            if profile.useDocumentEdited {
                if permissions.accessibilityGranted
                    && !runtime.dirtyReadInFlight
                    && now.timeIntervalSince(runtime.lastDirtyPoll) >= 2 {
                    runtime.dirtyReadInFlight = true
                    runtime.lastDirtyPoll = now
                    requestDirtyState(profileID: profile.id, pid: app.processIdentifier)
                }
            } else {
                runtime.dirty = .unknown
            }

            // Controllo della data di modifica di file/cartella (ogni 5 secondi).
            let watchedPath: String? = profile.watchEnabled ? profile.watchedPath : nil
            if runtime.watchedPathKey != watchedPath {
                runtime.watchedPathKey = watchedPath
                runtime.fileBaseline = nil
            }
            if let path = watchedPath, !path.isEmpty {
                if !runtime.fileReadInFlight && now.timeIntervalSince(runtime.lastFilePoll) >= 5 {
                    runtime.fileReadInFlight = true
                    runtime.lastFilePoll = now
                    requestFileDate(profileID: profile.id, path: path)
                }
            }

            // Se il pallino dice che non c'è nulla da salvare, il conteggio resta a zero.
            let nothingToSave = profile.useDocumentEdited && runtime.dirty == .clean
            if nothingToSave && !runtime.alertActive {
                runtime.accumulated = 0
            } else if eligible && !idle && !runtime.alertActive {
                runtime.accumulated += delta
            }

            var shouldAlert = false
            if !runtime.alertActive && runtime.accumulated >= interval && eligible && !idle && !nothingToSave {
                if let until = runtime.snoozedUntil, now < until {
                    shouldAlert = false
                } else {
                    runtime.snoozedUntil = nil
                    runtime.alertActive = true
                    shouldAlert = true
                }
            }

            runtimes[profile.id] = runtime

            if shouldAlert {
                NotificationManager.shared.present(
                    profile: profile,
                    elapsedSeconds: Int(runtime.accumulated),
                    settings: settings,
                    isTest: false
                )
            }
        }

        let stale = runtimes.keys.filter { !present.contains($0) }
        for id in stale {
            removeRuntime(id)
        }

        rebuildSnapshot(running: running, frontmostID: frontmostID, idle: idle)

        if present.isEmpty {
            refreshActivation()
        }
    }

    // MARK: Letture asincrone

    private func requestDirtyState(profileID: UUID, pid: pid_t) {
        Task { @MainActor [weak self] in
            let state = await Task.detached(priority: .utility) {
                AccessibilityService.documentState(pid: pid)
            }.value
            self?.applyDirtyState(state, profileID: profileID)
        }
    }

    private func applyDirtyState(_ state: DirtyState, profileID: UUID) {
        guard var runtime = runtimes[profileID] else {
            return
        }
        let previous = runtime.dirty
        let alertWasActive = runtime.alertActive
        runtime.dirty = state
        runtime.dirtyReadInFlight = false
        runtimes[profileID] = runtime

        guard let profile = store.profile(withID: profileID), profile.useDocumentEdited else {
            return
        }
        if state == .clean && (previous == .dirty || alertWasActive) {
            handleSaved(profileID: profileID)
        }
    }

    private func requestFileDate(profileID: UUID, path: String) {
        Task { @MainActor [weak self] in
            let date = await Task.detached(priority: .utility) {
                FileWatcher.latestModificationDate(atPath: path)
            }.value
            self?.applyFileDate(date, profileID: profileID)
        }
    }

    private func applyFileDate(_ date: Date?, profileID: UUID) {
        guard var runtime = runtimes[profileID] else {
            return
        }
        runtime.fileReadInFlight = false
        var saved = false
        if let newDate = date {
            if let baseline = runtime.fileBaseline, newDate > baseline {
                saved = true
            }
            runtime.fileBaseline = newDate
        }
        runtimes[profileID] = runtime
        if saved {
            handleSaved(profileID: profileID)
        }
    }

    // MARK: Salvataggio rilevato

    private func handleSaveShortcut() {
        guard let frontID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier else {
            return
        }
        for profile in store.profiles where profile.isEnabled && profile.bundleID == frontID {
            handleSaved(profileID: profile.id)
        }
    }

    /// Il progetto risulta salvato: azzera il conteggio e chiude l'avviso attivo.
    private func handleSaved(profileID: UUID) {
        guard var runtime = runtimes[profileID] else {
            return
        }
        runtime.accumulated = 0
        runtime.alertActive = false
        runtime.snoozedUntil = nil
        runtimes[profileID] = runtime
        NotificationManager.shared.dismiss(alertID: profileID)
        rebuildSnapshot()
    }

    // MARK: Azioni dell'utente sugli avvisi

    /// «Salva Ora»: porta l'app in primo piano e invia Cmd + S.
    func saveNow(profileID: UUID) {
        guard !savingIDs.contains(profileID),
              let profile = store.profile(withID: profileID),
              let app = runningApplicationsByBundleID()[profile.bundleID] else {
            return
        }
        savingIDs.insert(profileID)
        Task { @MainActor [weak self] in
            let sent = await SaveSender.activateAndSave(app)
            guard let self = self else {
                return
            }
            self.savingIDs.remove(profileID)
            if sent {
                self.handleSaved(profileID: profileID)
            } else {
                // Senza il permesso di Accessibilità non si può inviare Cmd + S: l'avviso resta visibile.
                NSSound.beep()
            }
        }
    }

    /// «Posticipa»: nasconde l'avviso e lo ripropone dopo i minuti configurati.
    func snooze(profileID: UUID) {
        guard var runtime = runtimes[profileID] else {
            return
        }
        let minutes = max(1, store.settings.snoozeMinutes)
        runtime.alertActive = false
        runtime.snoozedUntil = Date().addingTimeInterval(Double(minutes) * 60)
        runtimes[profileID] = runtime
        NotificationManager.shared.dismiss(alertID: profileID)
        rebuildSnapshot()
    }

    /// Avviso chiuso senza salvare (o scaduto): il conteggio riparte da zero.
    func ignore(profileID: UUID) {
        guard var runtime = runtimes[profileID] else {
            return
        }
        runtime.alertActive = false
        runtime.accumulated = 0
        runtime.snoozedUntil = nil
        runtimes[profileID] = runtime
        NotificationManager.shared.dismiss(alertID: profileID)
        rebuildSnapshot()
    }

    /// Mostra l'avviso con le impostazioni correnti, senza toccare i timer reali.
    func sendTestNotification() {
        let profile = store.profiles.first
            ?? AppProfile(bundleID: "com.checkpoint.sample", appName: "Rhino", appPath: "")
        NotificationManager.shared.present(
            profile: profile,
            elapsedSeconds: profile.intervalSeconds,
            settings: store.settings,
            isTest: true
        )
    }

    // MARK: Interrogazioni per l'interfaccia

    func dirtyState(for profileID: UUID) -> DirtyState {
        runtimes[profileID]?.dirty ?? .unknown
    }

    func isAppRunning(_ profile: AppProfile) -> Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == profile.bundleID }
    }

    // MARK: Utilità

    private func runningApplicationsByBundleID() -> [String: NSRunningApplication] {
        var map: [String: NSRunningApplication] = [:]
        for app in NSWorkspace.shared.runningApplications {
            if let identifier = app.bundleIdentifier, !app.isTerminated {
                map[identifier] = app
            }
        }
        return map
    }

    private func removeRuntime(_ id: UUID) {
        if runtimes[id]?.alertActive == true {
            NotificationManager.shared.dismiss(alertID: id)
        }
        runtimes[id] = nil
        savingIDs.remove(id)
    }

    private func removeRuntimes(notRunning running: [String: NSRunningApplication]) {
        for id in Array(runtimes.keys) {
            let bundleID = store.profile(withID: id)?.bundleID
            let stillRunning = bundleID.map { running[$0] != nil } ?? false
            if !stillRunning {
                removeRuntime(id)
            }
        }
    }

    private func remainingSeconds(for profile: AppProfile, runtime: ProfileRuntime, now: Date) -> Int {
        let interval = TimeInterval(max(profile.intervalSeconds, 5))
        var remaining = max(0, interval - runtime.accumulated)
        if let until = runtime.snoozedUntil, until > now {
            remaining = max(remaining, until.timeIntervalSince(now))
        }
        return Int(remaining.rounded(.up))
    }

    // MARK: Snapshot per popover e icona

    private func rebuildSnapshot() {
        let running = runningApplicationsByBundleID()
        let frontmostID = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let idle = store.settings.idleDetectionEnabled
            && IdleDetector.secondsSinceLastInput() >= Double(store.settings.idleThresholdSeconds)
        rebuildSnapshot(running: running, frontmostID: frontmostID, idle: idle)
    }

    private func rebuildSnapshot(running: [String: NSRunningApplication], frontmostID: String?, idle: Bool) {
        let now = Date()
        var next = EngineSnapshot()
        next.isIdle = idle

        let active = store.profiles.filter { $0.isEnabled && running[$0.bundleID] != nil }
        next.alertProfileIDs = active.filter { runtimes[$0.id]?.alertActive == true }.map { $0.id }

        if store.isPaused {
            next.iconState = .paused
            next.statusText = "Monitoraggio in pausa"
        } else if active.isEmpty {
            next.iconState = .standby
            next.statusText = "Nessuna app configurata è aperta: timer fermo"
        } else {
            var primary: AppProfile? = active.first(where: { runtimes[$0.id]?.alertActive == true })
            if primary == nil {
                primary = active.first(where: { $0.bundleID == frontmostID })
            }
            if primary == nil {
                var bestRemaining = Int.max
                for candidate in active {
                    let candidateRuntime = runtimes[candidate.id] ?? ProfileRuntime()
                    let value = remainingSeconds(for: candidate, runtime: candidateRuntime, now: now)
                    if value < bestRemaining {
                        bestRemaining = value
                        primary = candidate
                    }
                }
            }

            next.iconState = next.alertProfileIDs.isEmpty ? .active : .alert

            if let profile = primary {
                let runtime = runtimes[profile.id] ?? ProfileRuntime()
                next.monitoredProfileID = profile.id
                next.monitoredAppName = profile.appName
                next.monitoredAppPath = profile.appPath

                let nothingToSave = profile.useDocumentEdited && runtime.dirty == .clean
                if runtime.alertActive {
                    next.statusText = "Salva il progetto!"
                } else if nothingToSave {
                    next.statusText = "Nessuna modifica da salvare"
                } else if idle {
                    next.statusText = "Inattività rilevata: timer in pausa"
                    next.remainingSeconds = remainingSeconds(for: profile, runtime: runtime, now: now)
                } else if profile.scope == .foregroundOnly && frontmostID != profile.bundleID {
                    next.statusText = "In attesa: l'app non è in primo piano"
                    next.remainingSeconds = remainingSeconds(for: profile, runtime: runtime, now: now)
                } else {
                    next.statusText = "Monitoraggio in corso"
                    next.remainingSeconds = remainingSeconds(for: profile, runtime: runtime, now: now)
                }
            }
        }

        if next != snapshot {
            snapshot = next
        }
        if lastIconState != next.iconState {
            lastIconState = next.iconState
            onIconStateChanged?(next.iconState)
        }
    }
}
