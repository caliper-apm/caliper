#!/usr/bin/env bash
# An ephemeral local collector. No seeded data, persistent policy changes or LAN listener.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-dev.caliper.first}"
port="${CALIPER_PORT:-8088}"
if [[ ! "$app" =~ ^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$ || ! "$port" =~ ^[1-9][0-9]{0,4}$ || "$port" -gt 65535 ]]; then
  echo "Usage: ./scripts/first-event.sh [app.id]" >&2
  exit 1
fi
echo "Building the collector and local console…"
(cd server && go build -o bin/caliper ./cmd/caliper)
(
  cd console
  if [[ ! -x node_modules/.bin/vite ]]; then npm ci --no-audit --no-fund; fi
  VITE_DEMO_MODE=false VITE_BASE_PATH=/ npm run build -- --outDir ../server/bin/first-console --emptyOutDir
)
base="http://127.0.0.1:$port"
echo "Local dev only · $app · 100% sampling · no seeded events · Ctrl+C clears server data"
echo "Android   $base/?setup=$app&env=dev&platform=android"
echo "iOS       $base/?setup=$app&env=dev&platform=ios"
echo "Android USB / emulator: adb reverse tcp:$port tcp:$port"
exec server/bin/caliper --addr "127.0.0.1:$port" --data-dir= --otlp-traces-endpoint= --first-app "$app" --console-dist server/bin/first-console
