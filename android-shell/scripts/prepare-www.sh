#!/usr/bin/env bash
# Copies the Vayro web app (repo root) into android-shell/www for Capacitor.
set -euo pipefail
HERE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
WWW="$HERE/www"
rm -rf "$WWW"; mkdir -p "$WWW"
# Everything at the repo root except dev/build stuff.
EXCLUDES=(android-shell app_flutter .github .git tests screens supabase node_modules www
          README.md deploy.sh firebase.json schema.sql download.html .gitignore .nojekyll)
shopt -s dotglob nullglob
for p in "$ROOT"/*; do
  n="$(basename "$p")"
  skip=0
  for e in "${EXCLUDES[@]}"; do [[ "$n" == "$e" ]] && skip=1; done
  [[ "$n" == *.zip || "$n" == *.apk || "$n" == *.jks || "$n" == *.md ]] && skip=1
  [[ $skip == 1 ]] && continue
  cp -R "$p" "$WWW/"
done
test -f "$WWW/index.html" || { echo "index.html missing in www" >&2; exit 1; }
echo "www ready: $(find "$WWW" -type f | wc -l) files, $(du -sh "$WWW" | cut -f1)"
