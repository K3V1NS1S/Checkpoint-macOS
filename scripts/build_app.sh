#!/bin/bash
# Compila Checkpoint con Swift Package Manager e crea build/Checkpoint.app (senza XcodeGen né xcodeproj).
# Alternativa LOCALE alla build su GitHub Actions. Requisiti: macOS 14+, Xcode o Command Line Tools.
#
# Uso (dalla radice del repository):
#   ./scripts/build_app.sh                 # build release, firma ad-hoc
#   ./scripts/build_app.sh debug
#   BUNDLE_ID=it.tuonome.Checkpoint SIGN_IDENTITY="Apple Development: Nome (TEAMID)" ./scripts/build_app.sh
#
# Con la firma ad-hoc ("-") ogni ricompilazione cambia l'identità del codice: macOS può chiedere di nuovo
# Accessibilità / Monitoraggio input. Con un certificato "Apple Development" i permessi restano validi.
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
BUNDLE_ID="${BUNDLE_ID:-it.checkpoint.app}"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
RESOURCES="Sources/Checkpoint/Resources"

echo "→ swift build ($CONFIG)…"
swift build -c "$CONFIG"
BIN_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

APP="build/Checkpoint.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Checkpoint" "$APP/Contents/MacOS/Checkpoint"

# L'Info.plist usa le variabili di Xcode: qui le sostituiamo a mano.
sed -e "s/\$(EXECUTABLE_NAME)/Checkpoint/g" \
    -e "s/\$(PRODUCT_NAME)/Checkpoint/g" \
    -e "s/\$(PRODUCT_BUNDLE_IDENTIFIER)/$BUNDLE_ID/g" \
    "$RESOURCES/Info.plist" > "$APP/Contents/Info.plist"

echo "→ firma ($SIGN_IDENTITY)…"
codesign --force --sign "$SIGN_IDENTITY" --entitlements "$RESOURCES/Checkpoint.entitlements" "$APP"

echo "✓ Creato: $(pwd)/$APP"
echo "  Avvio: open \"$APP\""
