# Caliper for Flutter

Send a startup event from an Android or iOS debug build to a collector on your
own computer. The plugin reuses the native Caliper client for delivery.

## Try the local 1.12.2 candidate

Check the [1.12.1 archive notice](https://github.com/caliper-apm/caliper/blob/main/docs/sdk-publishing.md#distribution-record-for-1121) and compare the startup count before and after launch with `python3 scripts/first-startup.py android --adapter flutter` in the Caliper checkout. On Simulator replace `android` with `ios`.

1. In a checkout of [Caliper](https://github.com/caliper-apm/caliper), run
   `./scripts/first-event.sh dev.caliper.first`. Open the printed link for
   your platform. The hosted demo cannot receive uploads.
2. Place the extracted candidate (with `pubspec.yaml`) in `sdk-flutter` next
   to a fresh Flutter app. In the app, run
   `flutter pub add caliper_flutter --path ../sdk-flutter` and copy
   [example/main.dart](example/main.dart) into `lib/main.dart`. Use a
   separate test app. See the [native setup guide](https://github.com/caliper-apm/caliper/blob/main/docs/sdk-flutter.md)
   for iOS 15+ (SwiftPM, or CocoaPods with a local CaliperSDK pod) and
   Android API 26+ (Maven Central). The native dependency baseline is 1.12.1.
3. Use an iOS Simulator or run `adb reverse --no-rebind tcp:8088 tcp:8088` for Android.
   On Android, grant INTERNET and allow loopback HTTP in the debug manifest only.
   Run `flutter run` and keep the app visible for 30 seconds. Check **Events
   received** in the local console and verify an increase for the Flutter adapter.
   The example UI confirms rendering only.
4. Stop the collector with Ctrl+C. On Android remove the forward with
   `adb reverse --remove tcp:8088` if you created it.

For your own app, use the same app ID in the script and SDK configuration.
Keep production builds on HTTPS with separate sampling and credentials.

## Key Capabilities

- **Flutter UI vs. Raster Fluency Attribution**: Uses `SchedulerBinding.addTimingsCallback` with `max(build, raster)` against the dynamic refresh budget to eliminate pipelined `totalSpan` false positives and split Dart UI-thread vs. Skia/Impeller Raster-thread jank.
- **Pure-Go Dart AOT DWARF Symbolication**: Captures obfuscated Release AOT stack traces (`--split-debug-info`) and resolves multi-ABI Build-IDs with `PC-1` unwinding directly inside the Caliper Go server (zero Dart SDK required on the server).
- **Global `dart:io` HTTP Monitoring**: `CaliperHttpOverrides` covers `Dio`, `package:http`, and `Image.network` with W3C `traceparent` injection and ~500× bridge traffic reduction.
- **Zero-Lie Screen Loads, Spans & Session Context**: Automatic route TTID via `CaliperNavigatorObserver`, explicit non-imputed TTFD via `reportFullyDrawn`, parent/child W3C `startSpan()`, 200-item / 32 KiB PII-scrubbed breadcrumbs, and opt-in default-OFF Zero-PII geometric wireframe capture.
- **Pure Flutter & Add-to-App Hybrid**: Attaches directly to Caliper Native Android & iOS SDKs without duplicating crash cores or disk queues.

## Documentation

- Full Flutter SDK guide: https://github.com/caliper-apm/caliper/blob/main/docs/sdk-flutter.md
- Runnable Flutter Sample & Chaos Lab: https://github.com/caliper-apm/caliper/tree/main/demo-app/flutter-sample
- Live Interactive Console Demo: https://caliper-apm.github.io/caliper/?lang=en&theme=dark

## License

Apache License 2.0 — see `LICENSE`.
