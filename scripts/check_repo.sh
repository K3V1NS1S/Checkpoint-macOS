#!/bin/bash
# Verifica che la repository sia completa (file nascosti inclusi) e che workflow, project.yml e scripts
# siano allineati tra loro. Viene eseguito anche dal workflow GitHub Actions come primo passo.
#
# Uso, dalla radice della repository:   bash scripts/check_repo.sh
set -u
cd "$(dirname "$0")/.." || exit 1

fail=0
ok()  { printf '  ok     %s\n' "$1"; }
bad() { printf '  MANCA  %s\n' "$1"; fail=1; }

echo "File richiesti (la radice è: $(pwd)):"
for f in \
  .github/workflows/build.yml \
  .gitignore \
  project.yml \
  Package.swift \
  README.md \
  scripts/build_app.sh \
  scripts/check_repo.sh \
  scripts/publish_to_github.sh \
  Sources/Checkpoint/Resources/Info.plist \
  Sources/Checkpoint/Resources/Checkpoint.entitlements \
  Sources/Checkpoint/App/CheckpointApp.swift
do
  if [ -f "$f" ]; then ok "$f"; else bad "$f"; fi
done

echo "Cartelle dei sorgenti:"
for d in App Models Managers Views Resources; do
  if [ -d "Sources/Checkpoint/$d" ]; then ok "Sources/Checkpoint/$d/"; else bad "Sources/Checkpoint/$d/"; fi
done

n=$(find Sources/Checkpoint -name '*.swift' | wc -l | tr -d ' ')
if [ "$n" -ge 27 ]; then ok "$n file .swift"; else bad "file .swift: trovati $n, attesi almeno 27"; fi

echo "Coerenza tra project.yml, workflow e scripts:"
expect() {  # $1 = file, $2 = testo da trovare, $3 = descrizione
  if [ -f "$1" ] && grep -qF -- "$2" "$1"; then ok "$3"; else bad "$3   (cercavo '$2' in $1)"; fi
}
expect project.yml "path: Sources/Checkpoint"                                                   "project.yml: sorgenti in Sources/Checkpoint"
expect project.yml "INFOPLIST_FILE: Sources/Checkpoint/Resources/Info.plist"                    "project.yml: usa il file Info.plist scritto a mano"
expect project.yml "CODE_SIGN_ENTITLEMENTS: Sources/Checkpoint/Resources/Checkpoint.entitlements" "project.yml: usa Checkpoint.entitlements"
expect project.yml "ENABLE_APP_SANDBOX: NO"                                                     "project.yml: App Sandbox disattivato"
expect project.yml "CODE_SIGN_IDENTITY: \"-\""                                                  "project.yml: firma ad-hoc"
expect .github/workflows/build.yml "xcodegen generate --spec project.yml"                       "workflow: genera il progetto da project.yml"
expect .github/workflows/build.yml "-project Checkpoint.xcodeproj"                              "workflow: progetto Checkpoint.xcodeproj"
expect .github/workflows/build.yml "-scheme Checkpoint"                                         "workflow: scheme Checkpoint"
expect .github/workflows/build.yml "CODE_SIGN_IDENTITY=\"-\""                                   "workflow: CODE_SIGN_IDENTITY=\"-\""
expect .github/workflows/build.yml "CODE_SIGNING_REQUIRED=NO"                                   "workflow: CODE_SIGNING_REQUIRED=NO"
expect .github/workflows/build.yml "Sources/Checkpoint/Resources/Checkpoint.entitlements"       "workflow: stessi entitlements di project.yml"
expect .github/workflows/build.yml "runs-on: macos-latest"                                      "workflow: runner macos-latest"
expect .github/workflows/build.yml "workflow_dispatch"                                          "workflow: avvio manuale"
expect scripts/build_app.sh "Sources/Checkpoint/Resources"                                      "build_app.sh: stessa cartella Resources"
expect Package.swift "path: \"Sources/Checkpoint\""                                             "Package.swift: stessa cartella sorgenti"
expect Sources/Checkpoint/Resources/Info.plist "<key>LSUIElement</key>"                         "Info.plist: LSUIElement presente"
expect Sources/Checkpoint/Resources/Info.plist "<key>NSAppleEventsUsageDescription</key>"       "Info.plist: NSAppleEventsUsageDescription presente"
expect Sources/Checkpoint/Resources/Checkpoint.entitlements "com.apple.security.app-sandbox"    "entitlements: app-sandbox presente"

echo
if [ "$fail" -eq 0 ]; then
  echo "Tutto a posto: la repository è completa e coerente."
else
  echo "Problemi trovati. Se manca .github o .gitignore, i file nascosti non sono stati copiati/caricati:"
  echo "usa 'bash scripts/publish_to_github.sh <url>' oppure 'git add -A' da Terminale (vedi README)."
  exit 1
fi
