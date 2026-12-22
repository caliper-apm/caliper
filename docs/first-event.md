# Verify the first SDK event

[简体中文](first-event.zh-CN.md) · [README](../README.md) · [Explore the hosted demo](https://caliper-apm.github.io/caliper/?lang=en&theme=dark)

**Success looks like** “Waiting for the first event” changing to “✓ Events received”. The local collector starts empty. The console checks ingested event counts for your exact app ID, platform and `dev` environment. Release registration or a symbol upload alone cannot trigger the confirmation.

**Trying Caliper?** [Tell us whether the event arrived](https://github.com/caliper-apm/caliper/discussions/1). One line is enough. Include the platform, sample or own app, and time taken or where you got stuck. Keep app IDs, credentials and logs out of the public thread.

<details>
<summary>View Android and iOS receipts from real SDK runs</summary>

The Android API 36 emulator and the iPhone 16 Pro Simulator (iOS 18.5) sent events to separate local collectors. Each script also checks that the platform’s startup count increases.

<img src="assets/first-android-receipt.png" width="220" alt="Android · Event received"> <img src="assets/first-ios-receipt.png" width="224" alt="iOS · Startup received">

</details>

## 1. Start a local collector

Use Bash, Go 1.23+, Node.js 22.13+ and npm. The automated checks also use Python 3.9+. Run from the repository root and leave this terminal open. The first build downloads dependencies.

```bash
# In an existing checkout, just run the last command from the repository root.
git clone https://github.com/caliper-apm/caliper.git
cd caliper
./scripts/first-event.sh
```

Open [Android setup](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=android&lang=en) or [iOS setup](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&lang=en). Look for `dev.caliper.first`, `dev` and `100%` sampling. Pick one sender below and run it from the repository root in a second terminal.

## 2. Send an event

| Choose a sender | Code being tested | Receipt |
| --- | --- | --- |
| [Android](#android) | Published AAR from Maven Central | Native startup count increases |
| [iOS Simulator](#ios) | Local Swift package | New startup for the iOS sample |
| [Swift on macOS](#swift-sender) | Tagged SwiftPM package | `accepted 1` |
| [Flutter](sdk-flutter.md#2-verify-a-pure-flutter-debug-app) | pub.dev plugin in a separate host | New startup with `--adapter flutter` |
| [React Native](sdk-react-native.md#verify-an-event-from-javascript) | Release archive and registered host module | New `rn_smoke` screen event from JS |

The receipt counts all events. Record a baseline before launching the app and check the specific increase in the table, especially if the host already sends native events. `scripts/first-startup.py` checks `dev.caliper.first` on loopback port 8088 in `dev`. For a different app ID, use the link printed by the collector and match that ID in API requests. The replay on 8080 contains simulated data. Verify each SDK separately and review [historical package differences](sdk-publishing.md#distribution-record-for-1121).

<a id="android"></a>
### Android debug app

Start an API 26+ emulator or authorize a USB device. Install JDK 17 or 21, Android SDK Platform 35 and Platform-Tools. In a second terminal at the repository root, run

```bash
./scripts/try-android.sh
```

The script checks the local policy, JDK and device, builds the [sample](../examples/first-event/android) with the included Gradle 8.11.1 wrapper, installs the APK and cold starts the app. Expect `android · dev.caliper.first · dev · startup 0 → 1`. The check compares the current startup count with a baseline so old events cannot pass a second run.

- With multiple devices, use `adb devices` and select one with `ANDROID_SERIAL=emulator-5554 ./scripts/try-android.sh`. Substitute your serial.
- The script removes only the port forward it created. For ongoing Android Studio debugging, set `adb reverse --no-rebind tcp:8088 tcp:8088` yourself first and run the Debug variant.
- Only the Debug variant depends on `caliper-android:1.12.1` from Maven Central, requests internet access and allows loopback HTTP. See the [Android guide](sdk-android.md) for your app.

<a id="ios"></a>
### iOS Simulator app

With full Xcode and an iOS Simulator runtime on macOS, run

```bash
./scripts/try-ios.sh
```

This creates a temporary iPhone Simulator, builds the [SwiftUI sample](../examples/first-event/ios) against the local package, checks its bundled privacy manifest and verifies a new iOS startup in the collector. Only the temporary device is removed. To watch the receipt in the app, open `examples/first-event/ios/FirstEvent.xcodeproj` in Xcode and run Debug on an iPhone Simulator.

The sample uses one fixed test installation and installs the agent only in Simulator Debug builds. Generate a stable random identifier per install in your own app. See the [iOS integration and offline tests](sdk-ios.md). To try the published Swift package separately, use the macOS sender below.

### Swift sender

Use macOS 13+ with Swift 5.10+. SwiftPM resolves the `CaliperSDK` product from the repository's `1.12.1` release.

```bash
swift run --package-path examples/first-event/swift FirstEvent
```

Check for `accepted 1` and open the iOS tab. This [command-line sample](../examples/first-event/swift) exercises policy fetch, startup capture and delivery on macOS. Each run creates a temporary installation. Use the [iOS guide](sdk-ios.md) for a UIKit or SwiftUI app and measure actual startup on a device.

## 3. Confirm delivery and connect your app

Select **View startup samples** after the receipt appears. Check the successful start count and duration histogram. P90 stays blank with one sample. For hybrid apps, see the stack filter in the [Flutter example](https://caliper-apm.github.io/caliper/?lang=en&theme=dark&tour=flutter).

Open **Integration check** to inspect frames, windows with stacks, full displays, journeys and network activity across all dev builds and installs of the selected app and platform. If a signal is **Disabled**, open **View policy**. For example, even at 100% sampling, journeys require `custom_scene`. After saving a policy, wait for lease renewal, repeat the action and select **Check again**. **Not observed** means no matching record has arrived. A dropped frame alone does not guarantee a same-window stack.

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

**Scope** · This in-memory collector listens on loopback. The selected app's Android and iOS policies use 100% sampling in `dev`, a five-minute lease and a cap of 500 events per install per 24 hours. Production and other apps retain the default 3% rate. Ctrl+C discards server data. Device queues have a separate lifetime. Remove any manually created Android port mapping with `adb reverse --remove tcp:8088` when done. For physical iOS devices or production use a reachable HTTPS endpoint and a dedicated policy. See [self-hosting](self-hosting.md).

<a id="heap-probe"></a>

## Optional experiment · What keeps the image cache alive?

On macOS, leave `./scripts/first-event.sh` from step 1 running with the default `dev.caliper.first` app. In a second terminal, run this command from the repository root.

```bash
swift run --package-path examples/first-event/swift HeapProbe
```

The [sample](../examples/first-event/swift/Sources/HeapProbe/main.swift) sends two synthetic probe summaries through `CaliperExternalProbeBridge` in the published Swift SDK. It prints `accepted 1` twice and verifies the difference and reference path returned by the collector. Its local lease permits one heap event per build. The sample leaves server policies untouched and performs no heap scan.

Open [Diagnostics](http://127.0.0.1:8088/?setup=dev.caliper.first&env=dev&platform=ios&tab=diagnostics&lang=en). Find `ImageCache`, which retains 8 MiB on `1.0` and 32 MiB on `1.1`. Expand **Candidate retainer path** to see `AppRoot → GridController → ImageCache`. The 24 MiB increase flags a suspected leak. In an app, check whether the same path survives leaving the screen and clearing the cache.

**Connect your probe** · Use the installed app client, enable `heap_snapshot` in its policy and keep `bypassSampling: false`. Map your probe's output to KiB, instance counts and reviewed class names. Supply `retainerPath` only when the probe recorded it. Otherwise pass `nil`. Omit raw heaps, object contents and user text. Keep the sample's fixed path, test lease and expected delta local to this experiment. The [Android bridge](../packages/sdk-android/caliper-core/src/main/kotlin/io/caliper/apm/CaliperExternalProbeBridge.kt) accepts the same summary fields.
