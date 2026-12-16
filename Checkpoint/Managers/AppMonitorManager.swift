import AppKit
import Combine
import ApplicationServices

// MARK: - Tipi pubblici (stato osservato dalla UI)

/// Stato complessivo, riflesso dall'icona nella menu bar.
enum MonitorStatus: Equatable {
    /// Nessuna app configurata è in esecuzione/attiva: nessun timer, nessun tap, nessun watcher.
    case standby
    /// Almeno un'app è monitorata e il timer sta contando.
    case monitoring
    /// L'utente è inattivo: i timer sono in pausa.
    case userIdle
    /// Monitoraggio disattivato dall'utente.
    case paused
    /// C'è almeno un promemoria di salvataggio in corso.
    case alert
}

/// Fotografia di un profilo per il popover della menu bar.
struct ProfileSnapshot: Identifiable, Equatable {
    enum Phase: Equatable {
        case counting          // il timer sta contando
        case waitingForFocus   // app in esecuzione ma non in primo piano (modalità "primo piano")
        case userIdle          // utente inattivo
        case paused            // monitoraggio disattivato
        case alerting          // avviso in corso
    }

    let id: UUID
    let name: String
    let appPath: String?
    let interval: TimeInterval
    var secondsUntilAlert: TimeInterval
    var sinceLastSave: TimeInterval
    var isFrontmost: Bool
    var phase: Phase
}

// MARK: - Manager

/// Cuore dell'app: decide quando le app configurate sono "attive", fa girare i timer e fa scattare gli avvisi.
///
/// Risparmio risorse: il timer da 1 s esiste **solo** se almeno un profilo è attivo.
/// Con nessuna app target aperta (o monitoraggio in pausa) l'app non ha timer, né event tap, né watcher:
/// reagisce solo alle notifiche di `NSWorkspace` (avvio/chiusura/attivazione app).
@MainActor
final class AppMonitorManager: ObservableObject {
    @Published private(set) var status: MonitorStatus = .standby
    @Published private(set) var snapshots: [ProfileSnapshot] = []

    private struct Runtime {
        var pid: pid_t
        /// L'app soddisfa ora la condizione del profilo (in esecuzione / in primo piano).
        var isActive = false
        /// Conto alla rovescia verso il prossimo avviso (conta solo tempo di lavoro attivo).
        var secondsUntilAlert: TimeInterval
        /// Tempo di lavoro attivo dall'ultimo salvataggio ({elapsed_time}).
        var sinceLastSave: TimeInterval = 0
        var isAlerting = false
        /// Verifica dello stato Dirty in corso prima di mostrare l'avviso.
        var isChecking = false
        var lastDirty: DirtyState = .unsupported
    }

    private let store: SettingsStore
    private let permissions: PermissionManager
    private let detector: SaveDetectorManager
    private let alerts: AlertCenter

    private var runtimes: [UUID: Runtime] = [:]
    private var tickTimer: Timer?
    private var lastTick = Date()
    private var isUserIdle = false
    private var isSystemSleeping = false
    private var uiObservers = 0
    private var cancellables = Set<AnyCancellable>()

    init(store: SettingsStore, permissions: PermissionManager, detector: SaveDetectorManager, alerts: AlertCenter) {
        self.store = store
        self.permissions = permissions
        self.detector = detector
        self.alerts = alerts
    }

    // MARK: Avvio / arresto

    func start() {
        detector.onSaveDetected = { [weak self] id, source in
            self?.handleSave(profileID: id, source: source)
        }
        detector.onDirtyState = { [weak self] id, state in
            self?.runtimes[id]?.lastDirty = state
        }
        alerts.onSaveNow = { [weak self] id in self?.performSaveNow(profileID: id) }
        alerts.onSnooze = { [weak self] id, seconds in self?.snooze(profileID: id, seconds: seconds) }
        alerts.onExpired = { [weak self] id in self?.alertEnded(profileID: id) }

        // Avvio / chiusura / cambio app in primo piano.
        let workspace = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [
            NSWorkspace.didLaunchApplicationNotification,
            NSWorkspace.didTerminateApplicationNotification,
            NSWorkspace.didActivateApplicationNotification
        ]
        Publishers.MergeMany(names.map { workspace.publisher(for: $0) })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }
            .store(in: &cancellables)

        // Sospensione / riattivazione del Mac: niente conteggio mentre dorme.
        workspace.publisher(for: NSWorkspace.willSleepNotification)
            .sink { [weak self] _ in
                self?.isSystemSleeping = true
                self?.reconcile()
            }
            .store(in: &cancellables)
        workspace.publisher(for: NSWorkspace.didWakeNotification)
            .sink { [weak self] _ in
                self?.isSystemSleeping = false
                self?.lastTick = Date()
                self?.reconcile()
            }
            .store(in: &cancellables)

        // Modifiche a profili / impostazioni.
        store.objectWillChange
            .debounce(for: .milliseconds(250), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in self?.reconcile() }
            .store(in: &cancellables)

        // Quando cambiano i permessi riprova a creare tap e sonde.
        Publishers.CombineLatest(permissions.$accessibility, permissions.$inputMonitoring)
            .dropFirst()
            .removeDuplicates { $0.0 == $1.0 && $0.1 == $1.1 }
            .sink { [weak self] _ in self?.reconcile() }
            .store(in: &cancellables)

        reconcile()
    }

    func stop() {
        tickTimer?.invalidate()
        tickTimer = nil
        detector.stopAll()
        alerts.dismissAll(ids: Array(runtimes.keys))
    }

    // MARK: Visibilità UI (il popover chiede aggiornamenti al secondo solo quando è aperto)

    func setUIVisible(_ visible: Bool) {
        uiObservers = max(0, uiObservers + (visible ? 1 : -1))
        if visible { publishSnapshots() }
    }

    // MARK: Riconciliazione dello stato

    /// Ricalcola quali profili sono attivi in base ad app in esecuzione, app in primo piano e impostazioni.
    func reconcile() {
        let enabled = store.settings.monitoringEnabled
        let running = NSWorkspace.shared.runningApplications
        let frontBundle = NSWorkspace.shared.frontmostApplication?.bundleIdentifier

        var keep = Set<UUID>()
        var targets: [SaveDetectorManager.Target] = []

        for profile in store.profiles where profile.isEnabled {
            guard let app = running.first(where: { $0.bundleIdentifier == profile.bundleID && !$0.isTerminated }) else {
                continue
            }
            keep.insert(profile.id)

            var runtime = runtimes[profile.id] ?? Runtime(pid: app.processIdentifier,
                                                           secondsUntilAlert: profile.intervalSeconds)
            if runtime.pid != app.processIdentifier {
                // L'app è stata riavviata: nuovo ciclo.
                alerts.dismiss(id: profile.id)
                runtime = Runtime(pid: app.processIdentifier, secondsUntilAlert: profile.intervalSeconds)
            }
            runtime.secondsUntilAlert = min(runtime.secondsUntilAlert, profile.intervalSeconds)
            runtime.isActive = enabled && !isSystemSleeping
                && (profile.monitorMode == .whileRunning || frontBundle == profile.bundleID)
            runtimes[profile.id] = runtime

            if runtime.isActive {
                targets.append(SaveDetectorManager.Target(
                    profileID: profile.id,
                    bundleID: profile.bundleID,
                    pid: runtime.pid,
                    options: profile.detection
                ))
            }
        }

        // App chiuse o profili disattivati: butta via il runtime e chiudi gli avvisi.
        for id in Array(runtimes.keys) where !keep.contains(id) {
            if runtimes[id]?.isAlerting == true { alerts.dismiss(id: id) }
            runtimes[id] = nil
        }
        // Monitoraggio in pausa: nessun avviso deve restare sullo schermo.
        if !enabled {
            for id in Array(runtimes.keys) where runtimes[id]?.isAlerting == true {
                alerts.dismiss(id: id)
                runtimes[id]?.isAlerting = false
            }
        }

        detector.update(targets: targets)
        manageTimer()
        updateStatus()
        publishSnapshots()
    }

    private func manageTimer() {
        let needsTimer = runtimes.values.contains { $0.isActive }
        if needsTimer {
            guard tickTimer == nil else { return }
            lastTick = Date()
            let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
            timer.tolerance = 0.25            // lascia al sistema l'accorpamento dei wakeup
            RunLoop.main.add(timer, forMode: .common)
            tickTimer = timer
        } else {
            tickTimer?.invalidate()
            tickTimer = nil
            isUserIdle = false
        }
    }

    // MARK: Tick (1 Hz, solo con app attive)

    private func tick() {
        let now = Date()
        var delta = now.timeIntervalSince(lastTick)
        lastTick = now
        if delta <= 0 { return }
        if delta > 5 { delta = 1 }            // salto anomalo (sospensione, blocco): non contarlo

        // Idle: nessun input di mouse/tastiera da più di N secondi.
        let settings = store.settings
        let idle = settings.idleDetectionEnabled
            && Self.secondsSinceLastInput() >= settings.idleThresholdSeconds
        isUserIdle = idle

        for id in Array(runtimes.keys) {
            guard var runtime = runtimes[id], runtime.isActive, !runtime.isChecking,
                  let profile = store.profile(id) else { continue }

            // Avviso persistente a schermo: il conto resta fermo finché non si salva.
            let frozen = runtime.isAlerting && freezesWhileAlerting(profile)
            if idle || frozen { continue }

            runtime.sinceLastSave += delta
            runtime.secondsUntilAlert -= delta
            runtimes[id] = runtime

            if runtime.secondsUntilAlert <= 0 {
                fire(profileID: id)
            }
        }

        updateStatus()
        publishSnapshots()
    }

    /// Secondi dall'ultimo evento di input (qualsiasi tipo) — non richiede permessi.
    private static func secondsSinceLastInput() -> TimeInterval {
        if let anyEvent = CGEventType(rawValue: ~0) {
            return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyEvent)
        }
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel, .leftMouseDragged]
        return types.map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0
    }

    private func freezesWhileAlerting(_ profile: MonitoredAppProfile) -> Bool {
        let notification = store.notificationSettings(for: profile)
        return notification.mode == .overlay && notification.dismissMode == .persistentUntilSaved
    }

    // MARK: Avviso

    /// Scatta quando il conto alla rovescia arriva a zero.
    private func fire(profileID: UUID) {
        guard var runtime = runtimes[profileID], let profile = store.profile(profileID) else { return }
        runtime.secondsUntilAlert = profile.intervalSeconds        // prossimo ciclo

        let shouldCheckClean = profile.detection.useDirtyState
            && profile.detection.skipAlertWhenClean
            && permissions.accessibility == .granted

        if shouldCheckClean {
            // Se tutte le finestre risultano già salvate non c'è nulla da ricordare.
            runtime.isChecking = true
            runtimes[profileID] = runtime
            detector.queryDirtyNow(pid: runtime.pid) { [weak self] state in
                self?.finishFire(profileID: profileID, dirtyState: state)
            }
        } else {
            runtimes[profileID] = runtime
            presentAlert(profileID: profileID)
        }
    }

    private func finishFire(profileID: UUID, dirtyState: DirtyState) {
        guard var runtime = runtimes[profileID] else { return }
        runtime.isChecking = false
        runtime.lastDirty = dirtyState
        if dirtyState == .clean {
            runtime.sinceLastSave = 0             // niente da salvare: riparti da zero
            runtimes[profileID] = runtime
            publishSnapshots()
            return
        }
        runtimes[profileID] = runtime
        presentAlert(profileID: profileID)
    }

    private func presentAlert(profileID: UUID) {
        guard var runtime = runtimes[profileID], let profile = store.profile(profileID) else { return }
        let message = MessageFormatter.render(
            template: profile.message,
            appName: profile.name,
            elapsed: runtime.sinceLastSave,
            interval: profile.intervalSeconds
        )
        let request = AlertRequest(
            id: profile.id,
            appName: profile.name,
            bundleID: profile.bundleID,
            appPath: profile.appPath,
            pid: runtime.pid,
            message: message,
            settings: store.notificationSettings(for: profile),
            isPreview: false
        )
        runtime.isAlerting = true
        runtimes[profileID] = runtime
        alerts.present(request)
        updateStatus()
        publishSnapshots()
    }

    /// Avviso scomparso da solo (scadenza): il conto continua normalmente.
    private func alertEnded(profileID: UUID) {
        runtimes[profileID]?.isAlerting = false
        updateStatus()
        publishSnapshots()
    }

    // MARK: Salvataggio rilevato

    private func handleSave(profileID: UUID, source: SaveDetectorManager.SaveSource) {
        guard var runtime = runtimes[profileID], let profile = store.profile(profileID) else { return }
        runtime.sinceLastSave = 0
        runtime.secondsUntilAlert = profile.intervalSeconds
        runtime.isAlerting = false
        runtime.isChecking = false
        runtimes[profileID] = runtime
        alerts.dismiss(id: profileID)         // chiude subito overlay / notifica attiva
        updateStatus()
        publishSnapshots()
    }

    /// Azione manuale dal popover ("Ho salvato").
    func markSaved(profileID: UUID) {
        handleSave(profileID: profileID, source: .manual)
    }

    // MARK: Azioni dal banner / notifica

    private func snooze(profileID: UUID, seconds: TimeInterval) {
        guard var runtime = runtimes[profileID] else { return }
        runtime.isAlerting = false
        runtime.secondsUntilAlert = max(10, seconds)
        runtimes[profileID] = runtime
        alerts.dismiss(id: profileID)
        updateStatus()
        publishSnapshots()
    }

    /// "Salva ora": porta in primo piano l'app target, invia Cmd+S e chiude il banner.
    private func performSaveNow(profileID: UUID) {
        guard let runtime = runtimes[profileID] else { return }
        alerts.dismiss(id: profileID)
        guard let app = NSRunningApplication(processIdentifier: runtime.pid) else { return }

        // Inviare eventi di tastiera richiede il permesso Accessibilità.
        let canPostEvents = AXIsProcessTrusted()
        if !canPostEvents { permissions.requestAccessibility() }

        Task { [weak self] in
            await Self.bringToFront(app)
            if canPostEvents {
                Self.postCommandS()
                self?.handleSave(profileID: profileID, source: .manual)
            } else {
                // Senza permesso non possiamo salvare per l'utente: l'app è in primo piano, riproviamo tra 1 minuto.
                self?.snooze(profileID: profileID, seconds: 60)
            }
        }
    }

    /// Porta l'app in primo piano. Su macOS 14 `activate()` è "cooperativo" e può essere ignorato
    /// da un'app in background, quindi c'è un ripiego tramite LaunchServices.
    private static func bringToFront(_ app: NSRunningApplication) async {
        func isFront() -> Bool {
            NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier
        }
        func waitUntilFront() async {
            for _ in 0..<20 {
                if isFront() { return }
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
        }

        if !isFront() {
            _ = app.activate()
            await waitUntilFront()
        }
        if !isFront(), let url = app.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            await waitUntilFront()
        }
        // Piccolo margine perché la finestra riceva il focus prima del tasto.
        try? await Task.sleep(nanoseconds: 150_000_000)
    }

    /// Invia Cmd+S all'app in primo piano (kVK_ANSI_S = 0x01).
    private static func postCommandS() {
        let source = CGEventSource(stateID: .hidSystemState)
        let down = CGEvent(keyboardEventSource: source, virtualKey: 0x01, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 0x01, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    // MARK: Stato e snapshot per la UI

    private func updateStatus() {
        let newStatus: MonitorStatus
        if !store.settings.monitoringEnabled {
            newStatus = .paused
        } else if runtimes.values.contains(where: { $0.isAlerting }) {
            newStatus = .alert
        } else if !runtimes.values.contains(where: { $0.isActive }) {
            newStatus = .standby
        } else if isUserIdle {
            newStatus = .userIdle
        } else {
            newStatus = .monitoring
        }
        if newStatus != status { status = newStatus }
    }

    /// Aggiorna lo stato mostrato nel popover. Salta tutto se il popover è chiuso.
    private func publishSnapshots() {
        guard uiObservers > 0 else { return }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        let monitoringEnabled = store.settings.monitoringEnabled

        var list: [ProfileSnapshot] = []
        for profile in store.profiles {
            guard let runtime = runtimes[profile.id] else { continue }
            let phase: ProfileSnapshot.Phase
            if runtime.isAlerting {
                phase = .alerting
            } else if !monitoringEnabled {
                phase = .paused
            } else if !runtime.isActive {
                phase = .waitingForFocus
            } else if isUserIdle {
                phase = .userIdle
            } else {
                phase = .counting
            }
            list.append(ProfileSnapshot(
                id: profile.id,
                name: profile.name,
                appPath: profile.appPath,
                interval: profile.intervalSeconds,
                secondsUntilAlert: runtime.secondsUntilAlert,
                sinceLastSave: runtime.sinceLastSave,
                isFrontmost: front == profile.bundleID,
                phase: phase
            ))
        }
        // L'app in primo piano per prima.
        let frontFirst = list.filter { $0.isFrontmost } + list.filter { !$0.isFrontmost }
        if frontFirst != snapshots { snapshots = frontFirst }
    }
}
