# Flutter First-Class Adapter Guide (`packages/sdk-flutter`)

> Current working tree · [Collection and gate migration](release-safety.md). Installed agents refresh the collector policy automatically. Logical network outcomes and full display require explicit app signals. Historical device numbers apply only to the builds named in the report.

Caliper APM treats Flutter as a **first-class optional adapter plugin (`caliper_flutter`)** layered directly onto the Native Android (`sdk-android`) and iOS (`sdk-ios`) SDKs — preserving **zero Flutter dependencies** inside the Native SDKs while sharing one unified offline spool, sampling lease, breadcrumb ring, crash core, and session timeline.

---

## 1. Architectural Highlights

- **100% Native Foundation Reused**: NDK C/C++ crashes, SIGQUIT ANR, Android `ApplicationExitInfo` (LMK/OOM), iOS C/Mach crashes, 9-branch FOOM detection, Watchdog, MetricKit, and PSS / `phys_footprint` + CPU sampling come directly from `CaliperAndroidAgent` & `CaliperIOSAgent`.
- **Zero-Lie Flutter Fluency (`flutter_frame_timings`)**: Captures `SchedulerBinding.instance.addTimingsCallback` and evaluates the bottleneck pipeline stage `max(buildDuration, rasterDuration)` against the display's real refresh budget (`1000 / refreshRateHz`), avoiding pipelined `totalSpan` false positives while staying strictly isolated from `android_frame_metrics_*` and `ios_display_link`.
- **Pure-Go Dart AOT DWARF Symbolication (`flutter_dwarf`)**: Upload `flutter build --obfuscate --split-debug-info=build/symbols` directly with `caliper-symbols`. Caliper's zero-CGO Go server matches exact multi-ABI Build-IDs (`arm64` / `armeabi-v7a` / `x64` / iOS `LC_UUID`), applies `PC - 1` return-address adjustment, and expands DWARF inline frames — **no Dart/Flutter SDK required on the server**.
- **500× Channel Compression & `dart:io` W3C Tracing**: `CaliperHttpOverrides` intercepts `package:http`, `Dio`, and `Image.network` (which bypass OkHttp / `URLSession`), aggregates allowlisted logical API denominators into 19-bucket windows in Dart memory, and injects W3C `traceparent` headers without fabricating DNS/TCP/TLS sub-timings.

---

## 2. Verify a pure Flutter debug app

> **iOS warning for 1.12.1.** The published plugin's SwiftPM manifest omits `FlutterFramework`, so a Flutter host may fail to build. CocoaPods requires a local `CaliperSDK` pod. The [1.12.2 candidate](adapter-candidate-1.12.2.md) declares the Flutter-supplied dependency but is unreleased. End-to-end delivery in a Flutter iOS host still needs verification.

Run `./scripts/first-event.sh` in the Caliper repository and open the printed link for your platform. Choose one of the following paths in a disposable host.

**Published package on Android.** Use API 26+, Maven Central, `adb reverse --no-rebind tcp:8088 tcp:8088` and the [debug-only loopback HTTP policy](sdk-android.md). Read the [archive notice](sdk-publishing.md#distribution-record-for-1121) and [native requirements](https://pub.dev/packages/caliper_flutter/versions/1.12.1). Install without a path override and check that `pubspec.lock` lists `caliper_flutter` 1.12.1 from pub.dev.

```bash
flutter pub add caliper_flutter:1.12.1
```

**Local candidate on iOS or Android.** Use a fresh app and follow the [package README](../packages/sdk-flutter/README.md). For iOS 15+, build a Flutter-generated Simulator host with SwiftPM and check the resolved native SDK version. On Android this path also tests the fix for the Kotlin Gradle Plugin warning. Set the path relative to the host's `pubspec.yaml` and run `flutter pub get`.

```yaml
dependencies:
  caliper_flutter:
    path: ../caliper/packages/sdk-flutter
```

Use a disposable host. Copy [the debug example from this checkout](../packages/sdk-flutter/example/main.dart) to the host’s `lib/main.dart`. The example bundled in the historical archive may differ. Keep the collector running.

1. In the Caliper checkout, run `before="$(python3 scripts/first-startup.py android --adapter flutter)"`.
2. In another terminal, run `flutter run` from the host. Keep the app in the foreground for 30 seconds. The sample marks the first content frame.
3. In the first terminal, run `python3 scripts/first-startup.py android --adapter flutter --since "$before"`. Expect a new Flutter startup. Use `ios` in both commands for Simulator. Follow the [first-event checklist](first-event.md) if delivery fails. On Android remove the mapping with `adb reverse --remove tcp:8088` only if you created it.

If Gradle cannot find `jlink`, use a full JDK 17 or 21 for the app’s Gradle build.
The screen itself confirms only
that Flutter rendered. The sample skips SDK initialization outside debug builds.

---

## 3. Add-to-App Hybrid Setup

If your host app already installs `CaliperAndroidAgent` / `CaliperIOSAgent` natively for Native screens, attach Flutter without duplicating native initialization:

```dart
await CaliperFlutter.init(
  CaliperFlutterConfig(
    endpointUrl: 'https://apm.example.com',
    appId: 'com.example.shop',
    appVersion: '2.1.0',
    buildNumber: '210',
    attachToExistingNative: true,
    pureFlutterMode: false,
    apiAllowlist: ['api.example.com'],
    tracePropagationTargets: ['api.example.com'],
  ),
);
```

---

## 4. Custom Multi-Stage Business Journeys & Manual Errors

```dart
final journey = CaliperFlutter.startJourney('checkout_submit');
await validateCart();
journey.markStage('validate_cart');
await submitPayment();
journey.markStage('payment_rpc');
journey.finish(status: 'success');

// Capture handled Dart errors with full symbolic or AOT obfuscated stacks:
try {
  await riskyOperation();
} catch (err, stack) {
  CaliperFlutter.captureException(err, stack, fatal: false);
}
```

---

## 5. Session Context, Screen Loads & Generic Spans (v1.12 M2)

The Native Android (`CaliperAndroidAgent`) and iOS (`CaliperIOSAgent`) SDKs own `session_id` and attach it to every event routed over `dev.caliper.apm/flutter` — `caliper_flutter` never generates a separate `session_id` in Dart.

### Bounded Breadcrumbs

```dart
// Normalizes category (<= 32 UTF-8 B, empty -> "custom") and message (<= 256 UTF-8 B),
// buffers in a 200-item ring, and forwards normalized fields to Native.
CaliperFlutter.addBreadcrumb('ui.tap', 'Submitted checkout');
```

Uncaught and manual `CaliperFlutter.captureException(...)` payloads attach the most recent breadcrumbs that fit within the exact 32 KiB Go `encoding/json` byte budget.

### Screen Load Tracking (`screen_load`, TTID / optional TTFD)

`CaliperNavigatorObserver` automatically tracks `screen_load` TTID on route `didPush` and `didReplace` via `SchedulerBinding.instance.addPostFrameCallback`, aborts unfinished screen loads on `didPop`/`didRemove`/`didReplace`, and enforces a 30 s timeout:

```dart
MaterialApp(
  navigatorObservers: [
    CaliperNavigatorObserver(
      // Optional: routes that will explicitly call reportFullyDrawn() after data loads
      waitForFullDisplayPredicate: (screen) => screen == 'checkout',
    ),
  ],
  home: const HomeScreen(),
);

// Inside CheckoutScreen once primary content is rendered:
CaliperFlutter.reportFullyDrawn(screenName: 'checkout');

// Or track custom screens manually:
final load = CaliperFlutter.startScreenLoad('product_modal');
load.markInitialDisplay();
```

### Generic Parent/Child Spans (`span`)

```dart
final root = CaliperFlutter.startSpan(
  'checkout_submit',
  attributes: {'cart.items': 2, 'payment.provider': 'card'},
);
root.addCheckpoint('cart_validated');

final child = CaliperFlutter.startSpan('payment_rpc', parent: root);
child.end(status: 'ok');

root.end(status: 'ok');
```

Spans reuse W3C non-zero lowercase hex `trace_id` (32 chars) and `span_id` (16 chars), sanitize attributes fail-closed (`^[a-z0-9_.]{1,32}$`, max 16 sorted keys, <= 128 UTF-8 B values), clamp up to 16 checkpoints into `[0, duration_ms]`, and measure duration with a monotonic `Stopwatch` clamped to `[0, 600000]`.

### Opt-In Masked Post-Crash Layout Snapshots & Wireframes (Default OFF)

Set `enableCrashDiagnosticArtifacts: true` in `CaliperFlutterConfig` (default `false`) AND enable `"diagnostic_artifact"` in the server's `/v1/policy` (default OFF). On fatal Dart exceptions, Caliper walks public `WidgetsBinding.instance.rootElement` bounds (`ValueKey<String>` IDs scrubbed, never reading `Text.data` / `RichText.text` / `EditableText` / raw pixels) to emit a bounded `caliper.layout_snapshot.v1` JSON tree (`maxDepth = 12`, `maxNodes = 128`) and a masked wireframe PNG (`<= 2 MiB`) via the native bridge (`recordDiagnosticArtifact`), which enforces remote policy gating, SHA-256 verification, and offline disk spooling.

---

## 6. Upload Flutter `--split-debug-info` Symbols in CI

Pass the entire `--split-debug-info` output directory directly — `caliper-symbols` automatically uploads every ABI `.symbols` DWARF binary (`arm64`, `armeabi-v7a`, `x64`, or iOS `arm64`) with SHA-256 verification and Build-ID binding:

```bash
# Android Release AOT
flutter build apk --release --obfuscate --split-debug-info=build/symbols/android
caliper-symbols upload \
  --server https://apm.example.com \
  --app-id com.example.shop \
  --platform android \
  --version 2.1.0 --build 210 \
  --git-sha "$(git rev-parse --short=12 HEAD)" \
  --kind flutter_dwarf \
  --file build/symbols/android/

# iOS Release AOT
flutter build ipa --release --obfuscate --split-debug-info=build/symbols/ios
caliper-symbols upload \
  --server https://apm.example.com \
  --app-id com.example.shop \
  --platform ios \
  --version 2.1.0 --build 210 \
  --git-sha "$(git rev-parse --short=12 HEAD)" \
  --kind flutter_dwarf \
  --file build/symbols/ios/
```

---

## 7. Verification Status (`AGENTS.md` §4)

- **Pure-Dart Contract, Session Context & Masked Artifacts (`lib/src/session_context.dart`, `lib/src/diagnostic_artifact.dart`, `lib/src/contract.dart`)**: **Implemented + Contract-Verified** — passes `dart analyze` with zero issues and standalone pure-Dart verification harnesses asserting every `session_context` golden vector in `packages/sdk-core/fixtures/contract-vectors.json` plus FIPS 180-4 SHA-256 vectors, `caliper.layout_snapshot.v1` pruning/masking, and RFC 2083 masked wireframe PNG encoding (independently decoded via Python `zlib` + `sips`).
- **Flutter Widget / Observer / Plugin Integration (`test/golden_contract_test.dart`, `test/session_context_test.dart`, `test/diagnostic_artifact_test.dart`, `CaliperFlutterPlugin.swift`, `CaliperFlutterPlugin.kt`)**: **Implemented**. Run `flutter test` in the [plugin directory](../packages/sdk-flutter) for the current checkout.
- **Host verification** · A separate Android debug host using the 1.12.1 pub.dev package produced a new Flutter startup on an emulator. Repeat the receipt check for each host. Apple host verification and physical Release OFF-vs-ON measurements remain open.
