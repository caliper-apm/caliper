## 1.12.2 (candidate)

- Keep the native dependency baseline at 1.12.1 and identify Flutter events as 1.12.2 on both platforms.
- Declare the Flutter-supplied `FlutterFramework` dependency for SwiftPM and retain the privacy manifest.
- Include shared test vectors for standalone contract tests and check them against sdk-core in the repository.
- Use the local example for host verification. Exclude local SwiftPM build products and lockfiles.

## 1.12.1

- Resolve the Android SDK from `io.github.caliper-apm` and align the minimum Android API level with the native library (26).
- Align Android and iOS dependencies with Caliper 1.12.1. SwiftPM now fetches the tagged native SDK when the plugin is installed outside the monorepo.
- Keep the Swift plugin source inside the package for both Flutter SwiftPM and CocoaPods builds.

## 1.12.0

- Added shared native `session_id` propagation, 200-item / 32 KiB Go-JSON PII-scrubbed breadcrumbs, `screen_load` TTID/TTFD tracking (`CaliperNavigatorObserver` auto TTID + explicit `reportFullyDrawn` TTFD), and generic parent/child W3C `startSpan()` with checkpoints.
- Added opt-in, double-gated default-OFF Zero-PII geometric `Element` wireframe PNG & `caliper.layout_snapshot.v1` JSON capture (never reading raw text or framebuffer pixels).
- Added pub.dev packaging metadata (`README.md`, `CHANGELOG.md`, `LICENSE`, `topics`, `issue_tracker`).

## 1.11.0

- Initial release of `caliper_flutter` with zero third-party Dart dependencies, CocoaPods + Flutter SwiftPM iOS support, Pure Flutter and Add-to-App modes, UI vs. Raster `flutter_frame_timings`, `CaliperHttpOverrides` with W3C `traceparent`, and Dart AOT `--split-debug-info` stack trace parsing.
