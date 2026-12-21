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
pair="$(xcrun simctl list -j | python3 -c '
import json,sys
data=json.load(sys.stdin)
for runtime in sorted(data["runtimes"],key=lambda r:tuple(int(n) for n in r["version"].split(".") if n.isdigit()),reverse=True):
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
')"
read -r model runtime <<< "$pair"
device="$(xcrun simctl create CaliperFirstEvent "$model" "$runtime")"
xcrun simctl boot "$device"
xcodebuild -quiet -project examples/first-event/ios/FirstEvent.xcodeproj \
  -scheme FirstEvent -configuration Debug -destination "platform=iOS Simulator,id=$device" \
  -derivedDataPath "$tmp/build" CODE_SIGNING_ALLOWED=NO build
app="$tmp/build/Build/Products/Debug-iphonesimulator/FirstEvent.app"
manifest="$(find "$app" -path '*CaliperSDK*.bundle/PrivacyInfo.xcprivacy' -print -quit)"
[[ -n "$manifest" ]] || { echo "Missing SDK privacy manifest in simulator app" >&2; exit 1; }
plutil -lint "$manifest"
xcrun simctl bootstatus "$device" -b
xcrun simctl install "$device" "$app"
before="$(python3 scripts/first-startup.py ios)"
xcrun simctl launch "$device" dev.caliper.first
python3 scripts/first-startup.py ios --since "$before"
if [[ -n "${CALIPER_IOS_SCREENSHOT:-}" ]]; then
  sleep 2
  xcrun simctl io "$device" screenshot "$CALIPER_IOS_SCREENSHOT"
fi
