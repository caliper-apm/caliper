# Flutter First-Class Adapter Guide (`packages/sdk-flutter`)

Caliper APM treats Flutter as a **first-class optional adapter plugin (`caliper_flutter`)** layered directly onto the Native Android (`sdk-android`) and iOS (`sdk-ios`) SDKs — preserving **zero Flutter dependencies** inside the Native SDKs while sharing one unified offline spool, sampling lease, breadcrumb ring, crash core, and session timeline.

---

## 1. Architectural Highlights

- **100% Native Foundation Reused**: NDK C/C++ crashes, SIGQUIT ANR, Android `ApplicationExitInfo` (LMK/OOM), iOS C/Mach crashes, 9-branch FOOM detection, Watchdog, MetricKit, and PSS / `phys_footprint` + CPU sampling come directly from `CaliperAndroidAgent` & `CaliperIOSAgent`.
- **Zero-Lie Flutter Fluency (`flutter_frame_timings`)**: Captures `SchedulerBinding.instance.addTimingsCallback` and evaluates the bottleneck pipeline stage `max(buildDuration, rasterDuration)` against the display's real refresh budget (`1000 / refreshRateHz`), avoiding pipelined `totalSpan` false positives while staying strictly isolated from `android_frame_metrics_*` and `ios_display_link`.
- **Pure-Go Dart AOT DWARF Symbolication (`flutter_dwarf`)**: Upload `flutter build --obfuscate --split-debug-info=build/symbols` directly with `caliper-symbols`. Caliper's zero-CGO Go server matches exact multi-ABI Build-IDs (`arm64` / `armeabi-v7a` / `x64` / iOS `LC_UUID`), applies `PC - 1` return-address adjustment, and expands DWARF inline frames — **no Dart/Flutter SDK required on the server**.
- **500× Channel Compression & `dart:io` W3C Tracing**: `CaliperHttpOverrides` intercepts `package:http`, `Dio`, and `Image.network` (which bypass OkHttp / `URLSession`), aggregates allowlisted logical API denominators into 19-bucket windows in Dart memory, and injects W3C `traceparent` headers without fabricating DNS/TCP/TLS sub-timings.

---

## 2. Pure Flutter Setup (3 Lines)

Add `caliper_flutter` to `pubspec.yaml`:

```yaml
dependencies:
  caliper_flutter:
    path: ../packages/sdk-flutter
```

Initialize in `main.dart`:

```dart
import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await CaliperFlutter.init(
    CaliperFlutterConfig(
      endpointUrl: 'https://apm.example.com',
      apiKey: const String.fromEnvironment('CALIPER_API_KEY'),
      appId: 'com.example.shop',
      appVersion: '2.1.0',
      buildNumber: '210',
      apiAllowlist: ['api.example.com'],
      tracePropagationTargets: ['api.example.com'],
    ),
  );

  runApp(
    MaterialApp(
      navigatorObservers: [CaliperNavigatorObserver()],
      home: const HomeScreen(),
    ),
  );
}
```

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

## 5. Upload Flutter `--split-debug-info` Symbols in CI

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
