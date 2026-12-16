#!/bin/bash
# Pubblica la repository su GitHub includendo i file nascosti (.github/, .gitignore).
# Il caricamento "trascina i file" dal sito di GitHub può saltare i file che iniziano con il punto:
# git, invece, li include sempre.
#
# 1) Crea su github.com una repository VUOTA (senza README né .gitignore).
# 2) Dalla radice di questa cartella:
#      bash scripts/publish_to_github.sh https://github.com/<utente>/<repo>.git
# Serve git configurato con nome ed email (git config --global user.name / user.email) e
# l'accesso a GitHub (token o GitHub CLI) per il push.
set -euo pipefail
cd "$(dirname "$0")/.."

URL="${1:-}"
if [ -z "$URL" ]; then
  echo "Uso: bash scripts/publish_to_github.sh <url-della-repository-github>"
  exit 2
fi

bash scripts/check_repo.sh

[ -d .git ] || git init -b main
git add -A

# Il workflow deve essere tracciato da git, altrimenti GitHub non lo vedrà.
if ! git ls-files --error-unmatch .github/workflows/build.yml >/dev/null 2>&1; then
  echo "ERRORE: .github/workflows/build.yml non è tracciato da git (controlla .gitignore)."
  exit 1
fi

git diff --cached --quiet || git commit -m "Checkpoint 1.0"

if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin "$URL"
else
  git remote add origin "$URL"
fi
git branch -M main
git push -u origin main

echo
echo "Fatto. Apri la tab Actions della repository: la build parte da sola."
