## 1.12.0

- Added shared native `session_id` propagation, 200-item / 32 KiB Go-JSON PII-scrubbed breadcrumbs, `screen_load` TTID/TTFD tracking (`CaliperNavigatorObserver` auto TTID + explicit `reportFullyDrawn` TTFD), and generic parent/child W3C `startSpan()` with checkpoints.
- Added opt-in, double-gated default-OFF Zero-PII geometric `Element` wireframe PNG & `caliper.layout_snapshot.v1` JSON capture (never reading raw text or framebuffer pixels).
- Added pub.dev packaging metadata (`README.md`, `CHANGELOG.md`, `LICENSE`, `topics`, `issue_tracker`).

## 1.11.0

- Initial release of `caliper_flutter` with zero third-party Dart dependencies, CocoaPods + Flutter SwiftPM iOS support, Pure Flutter and Add-to-App modes, UI vs. Raster `flutter_frame_timings`, `CaliperHttpOverrides` with W3C `traceparent`, and Dart AOT `--split-debug-info` stack trace parsing.
