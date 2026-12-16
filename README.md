# Checkpoint 1.0

App nativa per macOS (menu bar) che ricorda di salvare il lavoro mentre usi software come Rhino, Blender, AutoCAD, Adobe Suite…
La repository è pronta per GitHub: a ogni `push` (o avvio manuale) **GitHub Actions compila l'app nel cloud** e ti restituisce un `.dmg` da scaricare. Non devi creare nessun progetto Xcode a mano.

- **Target:** macOS 14.0+ · Swift 5 · SwiftUI + AppKit · nessuna dipendenza esterna
- **Build:** XcodeGen → `xcodebuild` Release, firma ad-hoc (nessun certificato Apple Developer)

> **Nota onesta:** il codice è stato scritto in un ambiente senza macOS/Xcode, quindi **non è mai stato compilato prima della prima run di GitHub Actions**. L'ho riletto con cura, ma la prima build potrebbe segnalare qualche piccolo errore di compilazione. Se succede, scarica l'artifact `build-log` (vedi sotto) o copia gli errori dal riepilogo della run e fammeli avere: sono facili da correggere.

---

## 1. Struttura della repository

```
Checkpoint/                              ← radice della repository
├── .github/workflows/build.yml          ← build automatica (macos-latest)
├── project.yml                          ← configurazione XcodeGen → Checkpoint.xcodeproj
├── Package.swift                        ← alternativa locale (SwiftPM)
├── scripts/
│   ├── check_repo.sh                    ← verifica file (nascosti inclusi) e coerenza della configurazione
│   ├── publish_to_github.sh             ← git init + commit + push, file nascosti inclusi
│   └── build_app.sh                     ← alternativa locale: crea build/Checkpoint.app
├── README.md
├── .gitignore
└── Sources/Checkpoint/
    ├── App/
    │   ├── CheckpointApp.swift          @main + AppDelegate (policy .accessory)
    │   ├── AppEnvironment.swift         servizi condivisi + finestra Impostazioni
    │   ├── StatusItemController.swift   icona dinamica nella menu bar + popover
    │   └── AppPaths.swift               percorsi in Application Support
    ├── Models/
    │   ├── AppSettings.swift            impostazioni globali + struttura del file JSON
    │   ├── MonitoredAppProfile.swift    profilo per app (intervallo, messaggio, rilevamento…)
    │   ├── NotificationSettings.swift   modalità, posizione, aspetto, animazioni, suoni
    │   ├── CodableColor.swift           colori serializzabili
    │   └── MessageFormatter.swift       variabili {app_name} {elapsed_time} {interval}
    ├── Managers/
    │   ├── AppMonitorManager.swift      timer, attivazione contestuale, idle, avvisi
    │   ├── SaveDetectorManager.swift    Dirty (AX) · Cmd+S (CGEventTap) · file (FSEvents)
    │   ├── OverlayWindowManager.swift   NSPanel non attivante, posizione a 9 punti, impilamento
    │   ├── AlertCenter.swift            suono + (notifica standard | overlay) + anteprima
    │   ├── NotificationManager.swift    UNUserNotificationCenter con azioni rapide
    │   ├── PermissionManager.swift      Accessibilità · Monitoraggio input · Notifiche
    │   ├── LaunchAtLoginManager.swift   SMAppService.mainApp
    │   ├── SettingsStore.swift          persistenza JSON in Application Support
    │   ├── AccessibilityProbe.swift     lettura dello stato "modificato" via AXUIElement
    │   ├── ApplicationCatalog.swift     app installate / in esecuzione
    │   └── SoundPlayer.swift            suoni di sistema / importati
    ├── Views/
    │   ├── MenuBarView.swift            popover rapido
    │   ├── SettingsView.swift           Generale · permessi · notifiche globali
    │   ├── ProfilesSettingsView.swift   elenco app + selettore app installate
    │   ├── ProfileDetailView.swift      dettaglio profilo
    │   ├── NotificationSettingsEditor.swift  editor notifica (globale o per profilo)
    │   ├── OverlayBannerView.swift      banner overlay SwiftUI
    │   └── Components.swift
    └── Resources/
        ├── Info.plist                   LSUIElement = YES + chiavi privacy
        └── Checkpoint.entitlements      com.apple.security.app-sandbox = false
```

I dati dell'utente restano in `~/Library/Application Support/Checkpoint/` (`config.json`, cartella `Sounds/`).

---

## 2. Mettere il progetto su GitHub

**La radice della repository è la cartella `Checkpoint/` estratta dallo zip**: `.github/`, `project.yml` e `Sources/` devono stare direttamente nella radice, non dentro un'ulteriore sottocartella. Se `.github/workflows/build.yml` finisce in un'altra posizione, GitHub non vede il workflow e la tab Actions resta vuota.

### File nascosti (`.github/`, `.gitignore`)
I nomi che iniziano con il punto sono nascosti dal Finder: per vederli premi **⌘ + Maiusc + .** (punto). Trascinarli nella pagina web di GitHub (*Add file → Upload files*) può farli saltare. Usa quindi uno di questi modi:

**A) Script (consigliato).** Crea su github.com una repository **vuota**, poi da Terminale nella radice:

```bash
cd Checkpoint
bash scripts/publish_to_github.sh https://github.com/<tuo-utente>/<tuo-repo>.git
```
Lo script controlla che non manchi nulla (`scripts/check_repo.sh`), fa `git init`, `git add -A` (include i file nascosti), il commit e il push. Servono git con nome ed email configurati e l'accesso a GitHub per il push.

**B) Comandi git a mano:**

```bash
cd Checkpoint
git init -b main
git add -A
git commit -m "Checkpoint 1.0"
git remote add origin https://github.com/<tuo-utente>/<tuo-repo>.git
git push -u origin main
```

**C) Solo il sito di GitHub.** Carica tutto tranne il workflow, poi aggiungi quello a parte: *Add file → Create new file*, nel campo del nome scrivi `.github/workflows/build.yml` (le barre creano le cartelle) e incolla il contenuto del file.

Per controllare la cartella in qualsiasi momento: `bash scripts/check_repo.sh`. Il workflow esegue lo stesso controllo come primo passo.

Il `push` avvia subito il workflow **Build Checkpoint**. Se la tab **Actions** chiede di abilitare i workflow, conferma. Per l'avvio manuale (**Run workflow**) il file del workflow deve essere sul ramo predefinito della repository.

---

## 3. Scaricare l'app da GitHub Actions

1. Sulla repository apri la tab **Actions** → workflow **Build Checkpoint**.
2. Apri l'ultima run con la spunta verde. Per rilanciarla a mano: **Run workflow** (pulsante in alto a destra dell'elenco).
3. In fondo alla pagina della run, sezione **Artifacts**, scarica **`Checkpoint-1.0-macOS`**.
   GitHub lo consegna come file `.zip` esterno: decomprimilo e dentro trovi
   - `Checkpoint-1.0-macOS.dmg` (consigliato: apri il DMG e trascina Checkpoint in *Applicazioni*)
   - `Checkpoint-1.0-macOS.zip` (la stessa app, già compressa)
4. Gli artifact restano disponibili 30 giorni; per scaricarli serve essere collegati a GitHub.

**Se la build è rossa:** nella pagina della run, il riepilogo (*Summary*) elenca le righe `error:` del compilatore; l'artifact **`build-log`** contiene il log completo di `xcodebuild`.

Il workflow stampa all'inizio la versione di macOS, Xcode e Swift del runner. Prova prima a creare un binario universale (Apple Silicon + Intel); se l'SDK del runner non supporta più Intel ripiega da solo su solo-arm64.

---

## 4. Primo avvio su macOS

L'app è firmata **ad-hoc**, non notarizzata da Apple: Gatekeeper la considera "di uno sviluppatore non identificato" e va autorizzata una volta.

1. Apri il DMG e trascina **Checkpoint** in *Applicazioni* (oppure decomprimi lo ZIP).
2. **Tasto destro (o Ctrl+clic) su Checkpoint → Apri → Apri.**
3. Se macOS non mostra il pulsante *Apri* (succede da macOS 15 Sequoia in poi, dove questo trucco non basta più):
   - prova ad aprire l'app una volta con doppio clic, poi vai in **Impostazioni di Sistema → Privacy e Sicurezza**, scorri in basso fino al messaggio su "Checkpoint" e premi **Apri comunque**;
   - oppure rimuovi la quarantena da Terminale (l'app scaricata da browser ha l'attributo `com.apple.quarantine`):
     ```bash
     xattr -dr com.apple.quarantine /Applications/Checkpoint.app
     ```
4. Compare l'icona nella menu bar (nessuna icona nel Dock). Al primo avvio senza profili si apre la finestra Impostazioni.

### Permessi

In **Impostazioni → Generale → Permessi di sistema** ogni permesso ha un indicatore verde/rosso e un pulsante che apre il pannello giusto di Impostazioni di Sistema. Percorso manuale: **Impostazioni di Sistema → Privacy e Sicurezza → …**

| Permesso | Dove | Serve per | Se manca |
|---|---|---|---|
| **Accessibilità** | Privacy e Sicurezza → Accessibilità | leggere lo stato "documento modificato"; inviare Cmd+S con *Salva ora* | niente rilevamento Dirty né *Salva ora* |
| **Monitoraggio input** | Privacy e Sicurezza → Monitoraggio input | riconoscere Cmd+S (event tap passivo, sola lettura) | niente rilevamento Cmd+S |
| **Notifiche** | Notifiche → Checkpoint | solo modalità *Notifica standard macOS* | l'overlay funziona comunque |

Attiva l'interruttore accanto a **Checkpoint** in Accessibilità (e in Monitoraggio input se usi il rilevamento Cmd+S). Dopo aver concesso *Monitoraggio input* può servire riavviare l'app (pulsante *Riavvia Checkpoint* nelle Impostazioni).

Checkpoint guarda soltanto se viene premuto **Cmd+S** con l'app target in primo piano: non registra né salva ciò che scrivi.

> **Importante, firma ad-hoc:** ogni build di CI produce un'app con un'identità di firma diversa. Dopo aver installato una **nuova** versione, macOS può considerarla un'app diversa e smettere di rispettare i permessi già concessi. Se Checkpoint risulta di nuovo "rosso": in Accessibilità / Monitoraggio input seleziona la vecchia voce **Checkpoint**, premi **−** per rimuoverla, riapri l'app e concedi di nuovo il permesso.
> Per evitarlo servirebbe una firma stabile (certificato Apple Development o Developer ID), che qui non è richiesta.

### Chiavi privacy in `Info.plist`

| Chiave | Scopo |
|---|---|
| `NSAppleEventsUsageDescription` | testo del dialogo se macOS chiede di comunicare con un'altra app |
| `NSDocumentsFolderUsageDescription`, `NSDesktopFolderUsageDescription`, `NSDownloadsFolderUsageDescription` | testo del dialogo quando il monitoraggio file legge un progetto in Documenti, Scrivania o Download |
| `NSRemovableVolumesUsageDescription`, `NSNetworkVolumesUsageDescription` | idem per dischi esterni e volumi di rete |

Accessibilità e Monitoraggio input **non hanno** una chiave `Info.plist`: macOS mostra i propri dialoghi di sistema.

---

## 5. Come funziona

- **Zero consumo a riposo:** il timer da 1 s esiste solo se almeno un profilo è attivo. Senza app target aperte non ci sono timer, event tap né watcher: l'app reagisce solo alle notifiche di `NSWorkspace` (avvio/chiusura/attivazione app).
- **Profili:** ogni app ha intervallo, messaggio (`{app_name}`, `{elapsed_time}`, `{interval}`), modalità (*solo in primo piano* / *finché in esecuzione*), metodi di rilevamento e, se vuoi, notifica personalizzata.
- **Idle:** `CGEventSource.secondsSinceLastEventType`; sopra la soglia (default 2 min) i timer si fermano.
- **Rilevamento del salvataggio** (combinabili per profilo):
  1. *Stato Dirty* — legge `AXEdited` via Accessibility (polling ogni 2 s in background, mai sul main thread). L'avviso si chiude quando lo stato passa da modificato a salvato; se all'ora dell'avviso tutte le finestre sono già salvate, l'avviso viene saltato.
  2. *Cmd+S* — event tap passivo (`listenOnly`) mentre l'app target è in primo piano.
  3. *File o cartella* — FSEvents; per un file singolo osserva la cartella contenitore e confronta `modificationDate`, quindi funziona anche con i salvataggi atomici. File di lock/temporanei (`.rhl`, `.tmp`, `.lock`, file nascosti…) sono ignorati.
- **Avviso:** *Notifica standard* (con azioni *Salva ora* / *Posticipa*) oppure *banner overlay* (`NSPanel` non attivante, livello `.statusBar`, tutti gli Space, sopra le app a schermo intero) con posizione a 9 punti + offset, colori, bordo, raggio, opacità, materiale sfocato, animazioni (fade, pop, slide), bordo pulsante, barra del tempo residuo, suoni di sistema o file `.wav/.mp3/.aiff` importati, click-through, *Salva ora* e *Posticipa*.
- **Salva ora:** porta in primo piano l'app (con ripiego su LaunchServices perché in macOS 14 l'attivazione è "cooperativa"), poi invia Cmd+S con `CGEvent`.
- **Prova notifica:** pulsante nelle impostazioni, usa le impostazioni correnti (anche non salvate).
- **Avvio al login:** `SMAppService.mainApp` (interruttore in Impostazioni → Generale).

### Nota sull'attributo "documento modificato"
Nell'SDK **non esiste** `kAXDocumentEditedAttribute`: la costante reale è `kAXEditedAttribute` (`"AXEdited"`). Le app Cocoa che usano `NSWindow.isDocumentEdited` lo espongono di solito sul pulsante di chiusura, altre sulla finestra: `AccessibilityProbe` prova entrambi. App con interfaccia proprietaria (alcune app 3D/OpenGL, Blender compreso) possono non esporlo affatto. Per questo nel profilo c'è il pulsante **Verifica rilevamento Dirty**: con l'app aperta ti dice se l'attributo è disponibile. Se non lo è, restano Cmd+S e il monitoraggio file.

---

## 6. Configurazione del progetto (per chi vuole modificarla)

| Dove | Cosa |
|---|---|
| `project.yml` | target macOS 14.0, `LSUIElement` tramite `Info.plist`, `ENABLE_APP_SANDBOX = NO`, firma ad-hoc, Swift 5, bundle id `it.checkpoint.app` |
| `Sources/Checkpoint/Resources/Info.plist` | `LSUIElement = true`, versione `1.0`, chiavi privacy |
| `Sources/Checkpoint/Resources/Checkpoint.entitlements` | `com.apple.security.app-sandbox = false` (senza, `AXUIElement`, `CGEventTap` e la lettura dei file di progetto non funzionano) |
| `.github/workflows/build.yml` | runner `macos-latest`, trigger `push` + `workflow_dispatch` |

Per cambiare versione modifica `CFBundleShortVersionString` in `Info.plist` (e `MARKETING_VERSION` in `project.yml`): il nome del file `.dmg` segue la versione dell'app.

Il progetto resta in **Swift 5 language mode** (`SWIFT_VERSION: 5.0`, concurrency minimale) perché il codice usa callback C e `MainActor.assumeIsolated`, che la modalità Swift 6 rifiuterebbe.

---

## 7. Compilare in locale (facoltativo)

Con XcodeGen:

```bash
brew install xcodegen
xcodegen generate
open Checkpoint.xcodeproj      # ⌘R
```

Senza XcodeGen né Xcode (bastano i Command Line Tools):

```bash
./scripts/build_app.sh                 # → build/Checkpoint.app, firma ad-hoc
open build/Checkpoint.app

# con firma stabile (i permessi restano validi tra le build):
BUNDLE_ID=it.tuonome.Checkpoint SIGN_IDENTITY="Apple Development: Nome (TEAMID)" ./scripts/build_app.sh
```

---

## 8. Limiti noti

- Cmd+S viene riconosciuto solo "puro" (senza Shift/Option/Control): *Salva con nome* non conta.
- Con avviso persistente in modalità *Notifica standard* non si può impedire che l'utente lo chiuda dal Centro Notifiche: il promemoria si ripresenta all'intervallo successivo.
- *Salva ora* presume che Cmd+S sia la scorciatoia di salvataggio dell'app.
- L'app non è notarizzata (serve un account Apple Developer a pagamento): da qui i passaggi Gatekeeper del §4.
- Nessuna icona personalizzata dell'app (aggiungi un `AppIcon` in un Asset Catalog se vuoi).
- Interfaccia in italiano (stringhe nel codice, nessun file di localizzazione).
