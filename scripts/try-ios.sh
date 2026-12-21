#!/usr/bin/env bash
# Smoke-test the checkout using an isolated iPhone Simulator. Never reset user devices.
set -euo pipefail
cd "$(dirname "$0")/.."
if ! xcrun --find simctl >/dev/null 2>&1; then
  echo "Install full Xcode and an iOS Simulator runtime. For the macOS-only sender see docs/first-event.md." >&2
  exit 1
fi
python3 scripts/first-startup.py ios >/dev/null
tmp="$(mktemp -d)"
device=""
cleanup() {
  if [[ -n "$device" ]]; then
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
    xcrun simctl delete "$device" >/dev/null || true
  fi
  rm -rf "$tmp"
}
trap cleanup EXIT
# Match the selected Xcode SDK before trying newer installed runtimes.
sdk="$(xcrun --sdk iphonesimulator --show-sdk-version)"
pair="$(xcrun simctl list -j | python3 -c '
import json,sys
data=json.load(sys.stdin)
def rank(runtime):
    version = tuple(int(n) for n in runtime["version"].split(".") if n.isdigit())
    return (runtime["version"] == sys.argv[1], version)
for runtime in sorted(data["runtimes"], key=rank, reverse=True):
    if not runtime["isAvailable"] or not runtime["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-"):
        continue
    models=[d["deviceTypeIdentifier"] for d in data["devices"].get(runtime["identifier"],[])
            if "iPhone" in d.get("deviceTypeIdentifier","") and d["isAvailable"]]
    models.extend(t["identifier"] for t in runtime.get("supportedDeviceTypes",[]) if t["name"].startswith("iPhone"))
    if models:
        print(models[0],runtime["identifier"])
        break
else:
    sys.exit("Install an iOS Simulator runtime in Xcode Settings → Components.")
' "$sdk")"
read -r model runtime <<< "$pair"
echo "Building for $model · $runtime · SDK $sdk"
device="$(xcrun simctl create CaliperFirstEvent "$model" "$runtime")"
xcodebuild -quiet -project examples/first-event/ios/FirstEvent.xcodeproj \
  -scheme FirstEvent -configuration Debug -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$tmp/build" build
app="$tmp/build/Build/Products/Debug-iphonesimulator/FirstEvent.app"
manifest="$(find "$app" -path '*CaliperSDK*.bundle/PrivacyInfo.xcprivacy' -print -quit)"
[[ -n "$manifest" ]] || { echo "Missing SDK privacy manifest in simulator app" >&2; exit 1; }
plutil -lint "$manifest"
echo "Booting the isolated simulator and waiting for SpringBoard"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
before="$(python3 scripts/first-startup.py ios)"
xcrun simctl launch "$device" dev.caliper.first
result=0
python3 scripts/first-startup.py ios --since "$before" --timeout 180 || result=$?
if [[ -n "${CALIPER_IOS_SCREENSHOT:-}" ]]; then
  sleep 4
  xcrun simctl io "$device" screenshot "$CALIPER_IOS_SCREENSHOT"
fi
if [[ $result -ne 0 ]]; then
  xcrun simctl spawn "$device" log show --last 5m --style compact \
    --predicate 'process == "FirstEvent" AND eventMessage CONTAINS "CaliperFirstEvent"' || true
  exit "$result"
fi
