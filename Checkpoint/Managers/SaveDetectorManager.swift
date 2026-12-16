import AppKit
import ApplicationServices
import CoreServices

/// Rileva il salvataggio di un progetto combinando tre metodi:
///  1. stato "Dirty" della finestra (Accessibility API, polling leggero in background);
///  2. scorciatoia globale Cmd+S (CGEventTap passivo, richiede "Monitoraggio input");
///  3. modifica di un file o di una cartella di progetto (FSEvents).
///
/// Il rilevamento inattività (idle) è gestito da `AppMonitorManager`.
///
/// Risparmio risorse: `update(targets:)` crea tap, timer e watcher solo per le app attive e li
/// smonta tutti quando non c'è nulla da monitorare.
@MainActor
final class SaveDetectorManager {

    enum SaveSource {
        case dirtyState, cmdS, fileModified, manual

        var title: String {
            switch self {
            case .dirtyState: return "stato documento"
            case .cmdS: return "Cmd+S"
            case .fileModified: return "file modificato"
            case .manual: return "salvataggio dal banner"
            }
        }
    }

    /// App attiva che deve essere osservata.
    struct Target {
        let profileID: UUID
        let bundleID: String
        let pid: pid_t
        let options: DetectionOptions
    }

    // MARK: Callback verso il monitor

    /// Salvataggio rilevato per il profilo indicato.
    var onSaveDetected: ((UUID, SaveSource) -> Void)?
    /// Ultimo stato Dirty letto (per aggiornare la UI / il monitor).
    var onDirtyState: ((UUID, DirtyState) -> Void)?

    // MARK: Stato interno

    private let axQueue = DispatchQueue(label: "it.checkpoint.accessibility", qos: .utility)

    // Dirty polling
    private var dirtyTargets: [UUID: pid_t] = [:]
    private var lastDirtyState: [UUID: DirtyState] = [:]
    private var dirtyInFlight: Set<UUID> = []
    private var dirtyTimer: Timer?

    // Cmd+S
    private var cmdSTargets: [String: UUID] = [:]   // bundleID -> profileID
    private var keyTap: CFMachPort?
    private var keyTapSource: CFRunLoopSource?
    /// `true` se la creazione dell'event tap è fallita (permesso Monitoraggio input mancante).
    private(set) var keyTapFailed = false

    // File monitor
    private var fileWatchers: [UUID: (path: String, watcher: FileWatcher)] = [:]

    // MARK: Configurazione

    /// Allinea tap, timer e watcher all'insieme corrente di app attive.
    func update(targets: [Target]) {
        // --- Dirty polling ---
        var newDirty: [UUID: pid_t] = [:]
        for target in targets where target.options.useDirtyState {
            newDirty[target.profileID] = target.pid
        }
        dirtyTargets = newDirty
        lastDirtyState = lastDirtyState.filter { newDirty.keys.contains($0.key) }
        if newDirty.isEmpty { stopDirtyTimer() } else { startDirtyTimer() }

        // --- Cmd+S ---
        var newCmdS: [String: UUID] = [:]
        for target in targets where target.options.useCmdS {
            newCmdS[target.bundleID] = target.profileID
        }
        cmdSTargets = newCmdS
        if newCmdS.isEmpty { removeKeyTap() } else { ensureKeyTap() }

        // --- File / cartella ---
        var wanted: [UUID: String] = [:]
        for target in targets where target.options.useFileMonitor {
            if let path = target.options.watchedPath, !path.isEmpty {
                wanted[target.profileID] = path
            }
        }
        for (id, entry) in fileWatchers where wanted[id] != entry.path {
            entry.watcher.stop()
            fileWatchers[id] = nil
        }
        for (id, path) in wanted where fileWatchers[id] == nil {
            let watcher = FileWatcher(path: path) { [weak self] in
                self?.onSaveDetected?(id, .fileModified)
            }
            if let watcher { fileWatchers[id] = (path, watcher) }
        }
    }

    func stopAll() {
        update(targets: [])
    }

    // MARK: Dirty (Accessibility)

    private func startDirtyTimer() {
        guard dirtyTimer == nil else { return }
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.pollDirty() }
        }
        timer.tolerance = 0.5
        RunLoop.main.add(timer, forMode: .common)
        dirtyTimer = timer
        pollDirty()
    }

    private func stopDirtyTimer() {
        dirtyTimer?.invalidate()
        dirtyTimer = nil
    }

    private func pollDirty() {
        guard AXIsProcessTrusted() else { return }
        let queue = axQueue
        for (id, pid) in dirtyTargets where !dirtyInFlight.contains(id) {
            dirtyInFlight.insert(id)
            queue.async { [weak self] in
                let state = AccessibilityProbe.dirtyState(pid: pid)
                Task { @MainActor in self?.deliverDirty(id: id, state: state) }
            }
        }
    }

    private func deliverDirty(id: UUID, state: DirtyState) {
        dirtyInFlight.remove(id)
        guard dirtyTargets[id] != nil else { return }
        let previous = lastDirtyState[id]
        lastDirtyState[id] = state
        onDirtyState?(id, state)
        // Transizione "modificato" -> "salvato": il progetto è stato salvato.
        if previous == .dirty && state == .clean {
            onSaveDetected?(id, .dirtyState)
        }
    }

    /// Lettura immediata dello stato Dirty (usata quando scatta un avviso).
    func queryDirtyNow(pid: pid_t, completion: @escaping (DirtyState) -> Void) {
        let queue = axQueue
        queue.async {
            let state = AccessibilityProbe.dirtyState(pid: pid)
            Task { @MainActor in completion(state) }
        }
    }

    /// Diagnostica per il pulsante "Verifica rilevamento Dirty" nelle impostazioni.
    func diagnoseDirty(bundleID: String) async -> String {
        guard AXIsProcessTrusted() else {
            return "Permesso Accessibilità mancante: concedilo in Impostazioni di Sistema."
        }
        guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleID }) else {
            return "L'app non è in esecuzione: avviala, apri un documento e riprova."
        }
        let pid = app.processIdentifier
        let queue = axQueue
        let diagnosis = await withCheckedContinuation { (continuation: CheckedContinuation<AccessibilityProbe.Diagnosis, Never>) in
            queue.async {
                continuation.resume(returning: AccessibilityProbe.diagnose(pid: pid))
            }
        }
        return diagnosis.summary
    }

    // MARK: Cmd+S (CGEventTap passivo)

    private func ensureKeyTap() {
        if let tap = keyTap {
            if !CGEvent.tapIsEnabled(tap: tap) { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let mask: CGEventMask = 1 << CGEventMask(CGEventType.keyDown.rawValue)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,          // sola lettura: non modifica né blocca gli eventi
            eventsOfInterest: mask,
            callback: keyTapCallback,
            userInfo: refcon
        ) else {
            keyTapFailed = true            // permesso "Monitoraggio input" non concesso
            return
        }
        keyTapFailed = false
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        keyTap = tap
        keyTapSource = source
    }

    private func removeKeyTap() {
        if let source = keyTapSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap = keyTap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        keyTap = nil
        keyTapSource = nil
    }

    /// Chiamato dal callback C quando il sistema disabilita il tap (timeout o input utente).
    fileprivate func reenableKeyTap() {
        if let tap = keyTap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Chiamato dal callback C (sul main thread) per ogni keyDown.
    fileprivate func handleKeyDown(keyCode: Int64, flags: CGEventFlags, isRepeat: Bool) {
        // 0x01 = tasto "S" (kVK_ANSI_S), indipendente dal layout per le scorciatoie Cmd.
        guard keyCode == 0x01, !isRepeat else { return }
        let relevant: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]
        guard flags.intersection(relevant) == .maskCommand else { return }   // solo Cmd+S "puro"
        guard let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier,
              let profileID = cmdSTargets[front] else { return }
        onSaveDetected?(profileID, .cmdS)
    }
}

// MARK: - Callback C dell'event tap

/// Il tap è aggiunto al run loop principale: il callback gira sul main thread.
private let keyTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let detector = Unmanaged<SaveDetectorManager>.fromOpaque(userInfo).takeUnretainedValue()

    switch type {
    case .tapDisabledByTimeout, .tapDisabledByUserInput:
        MainActor.assumeIsolated { detector.reenableKeyTap() }
    case .keyDown:
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let flags = event.flags
        MainActor.assumeIsolated {
            detector.handleKeyDown(keyCode: keyCode, flags: flags, isRepeat: isRepeat)
        }
    default:
        break
    }
    return Unmanaged.passUnretained(event)
}

// MARK: - FileWatcher (FSEvents)

/// Osserva un file o una cartella e invoca `onChange` quando viene scritto qualcosa (= salvataggio su disco).
/// Per un singolo file osserva la cartella che lo contiene e filtra per percorso, così
/// funziona anche con i salvataggi "atomici" (file temporaneo + rinomina) usati da molte app.
@MainActor
final class FileWatcher {
    private var stream: FSEventStreamRef?
    private let watchedPath: String
    private let isDirectory: Bool
    private let onChange: () -> Void
    private var lastModification: Date?

    init?(path: String, onChange: @escaping () -> Void) {
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved, isDirectory: &isDir) else { return nil }

        self.watchedPath = resolved
        self.isDirectory = isDir.boolValue
        self.onChange = onChange
        self.lastModification = FileWatcher.modificationDate(of: resolved)

        let root = isDir.boolValue ? resolved : (resolved as NSString).deletingLastPathComponent
        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil, release: nil, copyDescription: nil
        )
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents
                           | kFSEventStreamCreateFlagUseCFTypes
                           | kFSEventStreamCreateFlagNoDefer)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            fsEventsCallback,
            &context,
            [root] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.5,                    // latenza di coalescenza (s)
            flags
        ) else { return nil }

        FSEventStreamSetDispatchQueue(stream, DispatchQueue.main)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return nil
        }
        self.stream = stream
    }

    func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    /// Chiamato dal callback C sul main thread.
    fileprivate func handle(paths: [String], flags: [UInt32]) {
        let writeMask = UInt32(kFSEventStreamEventFlagItemModified
                               | kFSEventStreamEventFlagItemCreated
                               | kFSEventStreamEventFlagItemRenamed)
        let fileMask = UInt32(kFSEventStreamEventFlagItemIsFile)

        for (path, flag) in zip(paths, flags) {
            guard flag & fileMask != 0, flag & writeMask != 0 else { continue }
            if FileWatcher.shouldIgnore(path: path) { continue }

            if !isDirectory {
                // Singolo file: ci interessa solo quel percorso, e solo se la data di modifica avanza.
                guard path == watchedPath else { continue }
                let modified = FileWatcher.modificationDate(of: path)
                if let modified, let last = lastModification, modified <= last { continue }
                lastModification = modified
            }
            onChange()
            return
        }
    }

    /// File temporanei, di lock e di sistema che non indicano un vero salvataggio.
    private static func shouldIgnore(path: String) -> Bool {
        let name = (path as NSString).lastPathComponent
        if name.hasPrefix(".") || name.hasPrefix("~") || name.hasPrefix("#") { return true }
        let ignoredSuffixes = [".tmp", ".temp", ".lock", ".rhl", ".swp", ".crdownload", ".part"]
        let lower = name.lowercased()
        return ignoredSuffixes.contains { lower.hasSuffix($0) }
    }

    private static func modificationDate(of path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }
}

/// Callback FSEvents: la coda è `DispatchQueue.main`, quindi siamo sul main thread.
private let fsEventsCallback: FSEventStreamCallback = { _, info, numEvents, eventPaths, eventFlags, _ in
    guard let info else { return }
    let watcher = Unmanaged<FileWatcher>.fromOpaque(info).takeUnretainedValue()
    let pathArray = unsafeBitCast(eventPaths, to: NSArray.self)
    let paths = (pathArray as? [String]) ?? []
    var flags: [UInt32] = []
    flags.reserveCapacity(numEvents)
    for index in 0..<numEvents { flags.append(eventFlags[index]) }
    MainActor.assumeIsolated {
        watcher.handle(paths: paths, flags: flags)
    }
}
