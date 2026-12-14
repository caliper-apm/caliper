# `caliper_flutter`

First-class Flutter adapter plugin for [Caliper APM](https://github.com/caliper-apm/caliper) with **zero third-party Dart dependencies** and both **CocoaPods & Flutter SwiftPM** support on iOS.

## Key Capabilities

- **Flutter UI vs. Raster Fluency Attribution**: Uses `SchedulerBinding.addTimingsCallback` with `max(build, raster)` against the dynamic refresh budget to eliminate pipelined `totalSpan` false positives and split Dart UI-thread vs. Skia/Impeller Raster-thread jank.
- **Pure-Go Dart AOT DWARF Symbolication**: Captures obfuscated Release AOT stack traces (`--split-debug-info`) and resolves multi-ABI Build-IDs with `PC-1` unwinding directly inside the Caliper Go server (zero Dart SDK required on the server).
- **Global `dart:io` HTTP Monitoring**: `CaliperHttpOverrides` covers `Dio`, `package:http`, and `Image.network` with W3C `traceparent` injection and ~500× bridge traffic reduction.
- **Zero-Lie Screen Loads, Spans & Session Context**: Automatic route TTID via `CaliperNavigatorObserver`, explicit non-imputed TTFD via `reportFullyDrawn`, parent/child W3C `startSpan()`, 200-item / 32 KiB PII-scrubbed breadcrumbs, and opt-in default-OFF Zero-PII geometric wireframe capture.
- **Pure Flutter & Add-to-App Hybrid**: Attaches directly to Caliper Native Android & iOS SDKs without duplicating crash cores or disk queues.

## Quickstart

Android requires minSdk 26 and `io.github.caliper-apm:caliper-android:1.12.1` via Maven Central or an included native project. On iOS 15 and later, use SwiftPM. CocoaPods users must also provide a local `CaliperSDK` pod from the native SDK checkout.

```yaml
dependencies:
  caliper_flutter: ^1.12.1
```

```dart
import 'package:caliper_flutter/caliper_flutter.dart';
import 'package:flutter/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CaliperFlutter.init(
    CaliperFlutterConfig(
      endpointUrl: 'https://apm.example.com',
      apiKey: const String.fromEnvironment('CALIPER_API_KEY'),
      appId: 'com.example.app',
      appVersion: '1.1.0',
      buildNumber: '110',
    ),
  );
  runApp(
    MaterialApp(
      navigatorObservers: [CaliperNavigatorObserver()],
      home: const SizedBox.shrink(),
    ),
  );
}
```

## Documentation

- Full Flutter SDK guide: https://github.com/caliper-apm/caliper/blob/main/docs/sdk-flutter.md
- Runnable Flutter Sample & Chaos Lab: https://github.com/caliper-apm/caliper/tree/main/demo-app/flutter-sample
- Live Interactive Console Demo: https://caliper-apm.github.io/caliper/?lang=en&theme=dark

## License

Apache License 2.0 — see `LICENSE`.
