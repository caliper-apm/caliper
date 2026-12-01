#!/usr/bin/env bash
set -euo pipefail

# Build a Release AOT obfuscated Flutter artifact with --split-debug-info and upload all
# generated ABI .symbols DWARF files to a running Caliper APM server via caliper-symbols.
#
# Usage:
#   ./scripts/build-and-upload-symbols.sh android http://127.0.0.1:8080 2.0.0 200 [API_KEY]
#   ./scripts/build-and-upload-symbols.sh ios     http://127.0.0.1:8080 2.0.0 200 [API_KEY]

PLATFORM="${1:-android}"
SERVER_URL="${2:-http://127.0.0.1:8080}"
APP_VERSION="${3:-2.0.0}"
BUILD_NUMBER="${4:-200}"
API_KEY="${5:-}"
APP_ID="${CALIPER_APP_ID:-dev.caliper.flutter}"

SAMPLE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_ROOT="$(cd "$SAMPLE_DIR/../.." && pwd)"
SYMBOLS_DIR="$SAMPLE_DIR/build/caliper-symbols/$PLATFORM-$APP_VERSION-$BUILD_NUMBER"
mkdir -p "$SYMBOLS_DIR"

if ! command -v flutter >/dev/null 2>&1; then
  echo "error: flutter CLI not found in PATH" >&2
  exit 1
fi

cd "$SAMPLE_DIR"
if [[ ! -d "$PLATFORM" ]]; then
  echo "[1/4] Generating missing $PLATFORM platform runner via flutter create..."
  flutter create --platforms="$PLATFORM" .
fi

echo "[2/4] Building Release AOT obfuscated $PLATFORM binary + split DWARF symbols..."
BINARY_ARG=()
case "$PLATFORM" in
  android)
    flutter build apk --release --obfuscate --split-debug-info="$SYMBOLS_DIR" \
      --dart-define=CALIPER_ENABLED=true \
      --dart-define=CALIPER_ENDPOINT="$SERVER_URL" \
      --dart-define=APP_VERSION="$APP_VERSION" \
      --dart-define=BUILD_NUMBER="$BUILD_NUMBER"
    APK_PATH="$SAMPLE_DIR/build/app/outputs/flutter-apk/app-release.apk"
    [[ -f "$APK_PATH" ]] && BINARY_ARG=(--binary-file "$APK_PATH" --binary-artifact-kind apk)
    ;;
  ios)
    flutter build ios --release --no-codesign --obfuscate --split-debug-info="$SYMBOLS_DIR" \
      --dart-define=CALIPER_ENABLED=true \
      --dart-define=CALIPER_ENDPOINT="$SERVER_URL" \
      --dart-define=APP_VERSION="$APP_VERSION" \
      --dart-define=BUILD_NUMBER="$BUILD_NUMBER"
    ;;
  *)
    echo "error: platform must be android or ios (got $PLATFORM)" >&2
    exit 2
    ;;
esac

echo "[3/4] Building caliper-symbols Go CLI..."
CLI_BIN="$(mktemp -d)/caliper-symbols"
(cd "$REPO_ROOT/packages/cli-symbols" && go build -o "$CLI_BIN" .)

GIT_SHA="$(git -C "$REPO_ROOT" rev-parse --short=12 HEAD 2>/dev/null || true)"
KEY_ARG=()
[[ -n "$API_KEY" ]] && KEY_ARG=(--api-key "$API_KEY")
SHA_ARG=()
[[ -n "$GIT_SHA" ]] && SHA_ARG=(--git-sha "$GIT_SHA")

echo "[4/4] Uploading all ABI *.symbols DWARF bundles from $SYMBOLS_DIR..."
"$CLI_BIN" upload \
  --server "$SERVER_URL" \
  --app-id "$APP_ID" \
  --platform "$PLATFORM" \
  --version "$APP_VERSION" \
  --build "$BUILD_NUMBER" \
  --kind flutter_dwarf \
  --adapter flutter \
  --file "$SYMBOLS_DIR" \
  "${SHA_ARG[@]}" \
  "${KEY_ARG[@]}" \
  "${BINARY_ARG[@]}"
