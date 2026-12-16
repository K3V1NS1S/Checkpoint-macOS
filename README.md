# Checkpoint 1.0

App nativa per macOS (Swift / SwiftUI / AppKit) che vive nella barra dei menu e ti ricorda di **salvare il progetto** mentre lavori in Rhino, Blender, AutoCAD, Adobe Suite o qualsiasi altra app.

- Nessuna icona nel Dock (`LSUIElement`), solo l'icona nella barra dei menu (attivo / standby / in pausa / allerta).
- Ogni app ha un profilo indipendente: intervallo, messaggio, modalità di monitoraggio, rilevamento del salvataggio.
- Il timer **esiste solo mentre una delle app configurate è aperta**: altrimenti non gira nulla.
- Compilazione **solo nel cloud** con GitHub Actions: non serve Xcode sul tuo Mac.

---

## 1. Come compilarla con GitHub (senza Xcode)

1. Crea un repository su GitHub (anche privato), per esempio `Checkpoint`.
2. Carica **tutto il contenuto di questa cartella** nel branch `main`.
   - Attenzione alla cartella nascosta `.github`: nel Finder premi `Cmd + Maiusc + .` per mostrare i file nascosti, poi trascina tutto nella pagina del repository («Add file → Upload files»).
   - In alternativa, da Terminale, dentro la cartella:
     ```bash
     git init -b main
     git add .
     git commit -m "Checkpoint 1.0"
     git remote add origin https://github.com/TUO-UTENTE/Checkpoint.git
     git push -u origin main
     ```
3. Apri la scheda **Actions** del repository: parte da sola il workflow **Build Checkpoint** (si può rilanciare con *Run workflow*).
4. A fine lavoro (circa 3-6 minuti) apri l'esecuzione e scarica da **Artifacts** il file `Checkpoint-1.0-macOS` → contiene `Checkpoint-1.0-macOS.zip` con `Checkpoint.app`.
5. Se la compilazione fallisce, nello stesso punto trovi l'artifact `xcodebuild-log` con il log completo.

## 2. Primo avvio

1. Decomprimi lo zip e sposta `Checkpoint.app` in `/Applications`.
2. L'app è firmata «ad-hoc» (senza account sviluppatore): al primo avvio macOS può bloccarla. Fai **clic destro → Apri → Apri**, oppure da Terminale:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Checkpoint.app
   ```
3. Al primo avvio si apre da sola la finestra Impostazioni. Nella scheda **Generale → Permessi** premi **Richiedi accesso** e attiva Checkpoint in *Impostazioni di Sistema → Privacy e Sicurezza → Accessibilità*. Il pallino diventa verde da solo.
4. Nella scheda **App** aggiungi le app da monitorare (da `/Applications`, da `~/Applications` o tra quelle in esecuzione).
5. Facoltativo: attiva **Avvia Checkpoint all'accesso**. Funziona meglio con l'app in `/Applications`.

> Ogni nuova compilazione ha una firma ad-hoc diversa: dopo aver sostituito l'app macOS può considerare il permesso di Accessibilità «scaduto». In quel caso rimuovi Checkpoint dall'elenco Accessibilità (tasto −), riaggiungilo e riattivalo.

## 3. Come funziona

### Conteggio
Il conteggio avanza solo quando:
- l'app è aperta (e, se scelto «Solo quando l'app è in primo piano», è davanti a tutte);
- l'utente non è inattivo (mouse/tastiera/tavoletta usati negli ultimi *N* secondi, configurabile);
- il documento ha modifiche non salvate, quando l'app espone il pallino (vedi sotto).

Quando raggiunge l'intervallo compare l'avviso. Il tempo `{elapsed_time}` è il **tempo di lavoro attivo** dall'ultimo salvataggio.

### Come capisce che hai salvato
| Segnale | Effetto |
|---|---|
| **Pallino «documento modificato»** (`AXDocumentEdited`) passa da modificato a salvato | azzera il conteggio e chiude l'avviso |
| **Cmd + S** premuto mentre l'app target è in primo piano | azzera il conteggio e chiude l'avviso |
| **File o cartella di progetto** (opzionale per profilo): la data di modifica cambia | azzera il conteggio e chiude l'avviso |
| Pulsante **Salva Ora** | porta l'app in primo piano e invia Cmd + S |

Nella scheda **App → Rilevamento del salvataggio** vedi in tempo reale se l'app sta esponendo il pallino.

### Notifiche
- **Notifica standard macOS** (con pulsanti *Salva Ora* e *Posticipa*) oppure **Banner personalizzato** (pannello flottante che non ruba il focus, visibile su tutti gli Space e sopra le app a schermo intero).
- Banner: posizione a 9 punti + offset fine X/Y, colori, raggio angoli, bordo, opacità, vetro sfocato, animazioni (Fade, Scala/Pop, Slide dall'alto/basso), bordo pulsante luminoso, barra del tempo residuo.
- Suoni: suoni di sistema, file `.wav` / `.mp3` / `.aiff` importati, oppure silenzioso.
- Scomparsa: automatica dopo *N* secondi oppure persistente finché non salvi.
- **Click-Through**: il banner lascia passare il mouse (utile sopra viewport CAD/3D). In questa modalità i pulsanti del banner non ci sono: usa il popover nella barra dei menu (*Salva ora / Posticipa / Ignora*).
- **Prova Notifica**: sempre disponibile in basso nelle Impostazioni.

### Variabili del messaggio
`{app_name}` → nome dell'app · `{elapsed_time}` → tempo di lavoro senza salvare (es. «12 min»).

## 4. Risoluzione dei problemi

- **Il pallino risulta sempre «salvato» e non arrivano avvisi**: alcune app espongono l'attributo senza aggiornarlo. Nel profilo dell'app disattiva *«Usa il pallino…»*: resteranno Cmd + S e il controllo file.
- **Cmd + S non viene rilevato**: abilita Checkpoint anche in *Privacy e Sicurezza → Monitoraggio input* (pulsante nella scheda Generale).
- **«Salva Ora» non salva**: serve il permesso di Accessibilità. Il comando Cmd + S è inviato sulla posizione standard del tasto S (tastiera QWERTY).
- **Controllo file/cartella**: per cartelle in Scrivania, Documenti o Download macOS può chiedere l'autorizzazione; per cartelle molto grandi vengono considerati i primi 5000 file.
- **Avvio automatico non attivabile**: sposta l'app in `/Applications` e riprova; a volte va confermato in *Impostazioni di Sistema → Generale → Elementi login*.

## 5. Struttura del repository

```
Checkpoint/
├── project.yml                         # progetto XcodeGen (macOS 14, Swift 5.9, concurrency minimal)
├── .github/workflows/build.yml         # build Release + zip + upload artifact
├── Resources/
│   ├── Info.plist                      # LSUIElement = true
│   └── Checkpoint.entitlements         # app-sandbox = false (Accessibility / CGEvent)
└── Sources/
    ├── CheckpointApp.swift             # @main + AppDelegate
    ├── Models.swift                    # profili, impostazioni, colori, testi
    ├── SettingsStore.swift             # persistenza (UserDefaults, JSON)
    ├── SystemServices.swift            # Accessibilità, idle, file, Cmd+S, Salva Ora, login
    ├── MonitorEngine.swift             # timer, rilevamento salvataggio, stato
    ├── NotificationManager.swift       # notifiche standard, suoni, regia degli avvisi
    ├── BannerWindow.swift              # NSPanel del banner + vista SwiftUI + animazioni
    ├── MenuBarController.swift         # icona dinamica + popover
    ├── SettingsWindow.swift            # finestra Impostazioni + scheda Generale
    ├── ProfilesView.swift              # scheda App: elenco, editor profilo
    └── AppearanceViews.swift           # schede Notifica, Aspetto, Suoni
```

Tutti i comandi di build stanno dentro `build.yml` (nessuno script `.sh` esterno).
