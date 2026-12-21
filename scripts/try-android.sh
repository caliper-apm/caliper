#!/usr/bin/env bash
# Run only the debug sample. Forwarding is temporary and never replaces a user's mapping.
set -euo pipefail
cd "$(dirname "$0")/.."
fail() { echo "$*" >&2; exit 1; }
command -v python3 >/dev/null || fail "Install Python 3 to verify the local receipt."
python3 scripts/first-startup.py android >/dev/null
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
if [[ -z "$sdk" && -d "$HOME/Library/Android/sdk" ]]; then sdk="$HOME/Library/Android/sdk"; fi
if [[ -z "$sdk" && -d "$HOME/Android/Sdk" ]]; then sdk="$HOME/Android/Sdk"; fi
[[ -f "$sdk/platforms/android-35/android.jar" ]] || fail "Set ANDROID_HOME and install Android SDK Platform 35 in Android Studio."
export ANDROID_HOME="$sdk"
adb="$sdk/platform-tools/adb"
[[ -x "$adb" ]] || fail "Install Android SDK Platform-Tools in Android Studio."

java_major() {
  "$1" -version 2>&1 | awk -F '"' '/version "/ {split($2,v,"."); print v[1]; exit}'
}
java_bin="${JAVA_HOME:+$JAVA_HOME/bin/}java"
major="$(java_major "$java_bin" || true)"
if [[ "$major" != 17 && "$major" != 21 ]] && [[ -x /usr/libexec/java_home ]]; then
  for version in 17 21; do
    if home="$(/usr/libexec/java_home -F -v "$version" 2>/dev/null)"; then
      export JAVA_HOME="$home"
      major="$(java_major "$home/bin/java")"
      break
    fi
  done
fi
[[ "$major" == 17 || "$major" == 21 ]] || fail "Set JAVA_HOME to JDK 17 or 21."

serial="${ANDROID_SERIAL:-}"
if [[ -z "$serial" ]]; then
  ready="$("$adb" devices | awk '$2=="device" {print $1}')"
  [[ -n "$ready" ]] || fail "Start an API 26+ emulator or authorize a USB device. Check adb devices."
  [[ "$ready" != *$'\n'* ]] || fail "Multiple devices. Select one with ANDROID_SERIAL=<serial> ./scripts/try-android.sh"
  serial="$ready"
fi
device() { "$adb" -s "$serial" "$@"; }
[[ "$(device get-state)" == device ]] || fail "Selected device is unavailable."
api="$(device shell getprop ro.build.version.sdk | tr -d '\r')"
[[ "$api" =~ ^[0-9]+$ && "$api" -ge 26 ]] || fail "Select an Android API 26+ device."

project=examples/first-event/android
echo "Android API $api · JDK $major · Gradle wrapper · Maven Central"
"$project/gradlew" -p "$project" --console=plain assembleDebug
mapping="$(device reverse --list | tr -d '\r' | awk '$2=="tcp:8088" {print $3}')"
if [[ -z "$mapping" ]]; then
  device reverse --no-rebind tcp:8088 tcp:8088
  trap 'device reverse --remove tcp:8088 >/dev/null 2>&1 || true' EXIT
elif [[ "$mapping" != tcp:8088 ]]; then
  fail "Device port 8088 already forwards to $mapping. Choose another device or resolve the mapping."
fi
apks=("$project"/build/outputs/apk/debug/*.apk)
[[ ${#apks[@]} -eq 1 && -f "${apks[0]}" ]] || fail "Expected exactly one debug APK in $project/build/outputs/apk/debug."
device install -r "${apks[0]}"
device shell am force-stop dev.caliper.first
before="$(python3 scripts/first-startup.py android)"
device shell am start -W -n dev.caliper.first/.FirstActivity
python3 scripts/first-startup.py android --since "$before"
