#!/usr/bin/env bash
# Physical device preflight. This script neither launches an app nor produces measurements.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-auto}" # auto | android | ios | check

echo "================================================================"
echo "  Caliper APM Physical Device Preflight (OFF vs ON)"
echo "================================================================"

detect_android() {
  if ! command -v adb >/dev/null 2>&1; then
    echo "[android] adb not found on PATH."
    return 1
  fi
  local devs
  devs="$(adb devices | awk 'NR>1 && $2=="device" {print $1}')"
  if [ -z "$devs" ]; then
    echo "[android] No physical Android device attached via USB/adb."
    return 1
  fi
  local serial model sdk abi candidate virtual
  serial=""
  while IFS= read -r candidate; do
    [[ "$candidate" == emulator-* ]] && continue
    virtual="$(adb -s "$candidate" shell getprop ro.kernel.qemu 2>/dev/null | tr -d '\r')" || continue
    [[ "$virtual" == "1" ]] && continue
    virtual="$(adb -s "$candidate" shell getprop ro.boot.qemu 2>/dev/null | tr -d '\r')" || continue
    [[ "$virtual" == "1" ]] && continue
    serial="$candidate"
    break
  done <<< "$devs"
  if [[ -z "$serial" ]]; then
    echo "[android] No eligible physical device. Skipping emulator targets."
    return 1
  fi
  model="$(adb -s "$serial" shell getprop ro.product.model | tr -d '\r')"
  sdk="$(adb -s "$serial" shell getprop ro.build.version.sdk | tr -d '\r')"
  abi="$(adb -s "$serial" shell getprop ro.product.cpu.abi | tr -d '\r')"
  echo "[android] Detected device: model=\"$model\" api=$sdk abi=$abi serial=$serial"
  echo "[android] Create an interleaved measurement plan with:"
  echo "  python3 $ROOT_DIR/benchmarks/verify-device-runs.py --plan android --matrix > android-runs.json"
  return 0
}

detect_ios() {
  if ! command -v xcrun >/dev/null 2>&1; then
    echo "[ios] xcrun not found (macOS + Xcode required)."
    return 1
  fi
  local dev_list=""
  if xcrun devicectl list devices >/dev/null 2>&1; then
    dev_list="$(xcrun devicectl list devices 2>/dev/null | grep -E 'iPhone|iPad' | grep -iE '(^|[[:space:]])(connected|available)([[:space:]]|$)' || true)"
  fi
  if [ -z "$dev_list" ]; then
    echo "[ios] No connected physical iOS device detected via xcrun devicectl."
    return 1
  fi
  echo "[ios] Detected physical iOS hardware:"
  echo "$dev_list"
  echo "[ios] Create an interleaved measurement plan with:"
  echo "  python3 $ROOT_DIR/benchmarks/verify-device-runs.py --plan ios --matrix > ios-runs.json"
  return 0
}

FOUND=0
if [ "$MODE" = "auto" ] || [ "$MODE" = "android" ] || [ "$MODE" = "check" ]; then
  if detect_android; then FOUND=1; fi
fi
if [ "$MODE" = "auto" ] || [ "$MODE" = "ios" ] || [ "$MODE" = "check" ]; then
  if detect_ios; then FOUND=1; fi
fi

if [ "$FOUND" -eq 0 ]; then
  echo ""
  echo "[result] status=pending_physical_device"
  echo "  Zero-Lie policy: emulator/simulator numbers are NEVER substituted for physical device Release gates."
  echo "  Attach 1 mid-tier Android device (adb) and/or 1 physical iOS device (Xcode) and re-run:"
  echo "    ./benchmarks/collect-device-bench.sh"
  exit 0
fi
