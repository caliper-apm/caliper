# Verify the first SDK event

[简体中文](first-event.zh-CN.md) · [README](../README.md) · [Explore the hosted demo](https://caliper-apm.github.io/caliper/?lang=en&theme=dark)

**Success looks like** “Waiting for the first event” changing to “✓ Events received”. The local collector starts empty. The console checks ingested event counts for your exact app ID, platform and `dev` environment. Release registration or a symbol upload alone cannot trigger the confirmation.

**Trying Caliper?** [Tell us whether the event arrived](https://github.com/caliper-apm/caliper/discussions/1). One line is enough. Include the platform, sample or own app, and time taken or where you got stuck. Keep app IDs, credentials and logs out of the public thread.

## 1. Start a local collector

Use Bash, Go 1.23+, Node.js 22.13+ and npm. Run from the repository root and leave this terminal open. The first build downloads dependencies.

```bash
./scripts/first-event.sh
```

Open [Android setup](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=android&lang=en) or [iOS setup](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&lang=en). Look for `dev.caliper.first`, `dev` and `100%` sampling. Pick one sender below and run it from the repository root in a second terminal.

## 2. Send an event

### Android debug app

Use JDK 17 or 21, Gradle 8.11.1, Android SDK 35, `adb` and one API 26+ emulator or authorized USB device. The [sample app](../examples/first-event/android) resolves version `1.12.1` from Maven Central. Only its debug build installs the agent and permits HTTP to loopback.

```bash
adb reverse tcp:8088 tcp:8088
gradle -p examples/first-event/android installDebug
adb shell am start -W -n dev.caliper.first/.FirstActivity
```

Keep the app in the foreground for about 20 seconds. You can also open `examples/first-event/android` in Android Studio and run the debug build after setting up port forwarding. If several devices are attached, check `adb devices` and select the intended device with `ANDROID_SERIAL`. For another cold start, run `adb shell am force-stop dev.caliper.first` before launching again.

### Swift sender

Use macOS 13+ with Swift 5.10+. SwiftPM resolves the `CaliperSDK` product from the repository's `1.12.1` release.

```bash
swift run --package-path examples/first-event/swift FirstEvent
```

Check for `accepted 1` and open the iOS tab. This [command-line sample](../examples/first-event/swift) exercises policy fetch, startup capture and delivery on macOS. Each run creates a temporary installation. Use the [iOS guide](sdk-ios.md) for a UIKit or SwiftUI app and measure actual startup on a device.

## 3. Confirm delivery and connect your app

Select **View startup samples** after the receipt appears. Check the successful start count and duration histogram. P90 stays blank with one sample. For hybrid apps, see the stack filter in the [Flutter example](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=flutter).

The page checks every 2.5 seconds until an event arrives. To check `event_count` directly, run the following request. For iOS, change `android` to `ios`.

```bash
curl -fsS 'http://127.0.0.1:8088/v1/releases?app_id=dev.caliper.first&env=dev&platform=android'
```

| Symptom | Check |
| --- | --- |
| Still waiting | Match the app ID, platform and `env=dev` to the printed link. For Android verify `adb reverse --list`, internet permission and the [debug-only network config](../examples/first-event/android/src/debug/res/xml/caliper_debug.xml). |
| Collector unreachable | Run `curl -fsS http://127.0.0.1:8088/healthz`. The hosted demo and the replay on port 8080 are separate. |
| Events received but P90 is blank | One event confirms delivery. Percentiles and release checks still require [enough comparable observations](release-safety.md). |

To try your own app, stop the collector with Ctrl+C. Run `./scripts/first-event.sh com.example.shop` using your debug application ID and open the new link in the terminal. Match the app ID and `env=dev` in the [Android](sdk-android.md) or [iOS](sdk-ios.md) guide. Keep one random ID per installation. For hybrid apps see [Flutter](sdk-flutter.md) and [React Native](sdk-react-native.md).

**Scope** · This in-memory collector listens on loopback. The selected app's Android and iOS policies use 100% sampling in `dev`, a five-minute lease and a cap of 500 events per install per 24 hours. Production and other apps retain the default 3% rate. Ctrl+C discards server data. Device queues have a separate lifetime. Remove the Android port mapping with `adb reverse --remove tcp:8088` when done. For physical iOS devices or production use a reachable HTTPS endpoint and a dedicated policy. See [self-hosting](self-hosting.md).
