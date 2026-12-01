# Caliper APM — Flutter Sample App & Chaos Lab (`demo-app/flutter-sample`)

A minimal, zero-third-party-dependency Flutter application demonstrating **Caliper APM** end-to-end on Android and iOS:

- **3-Stage Cold Start** (`process_start` → Native init → Flutter Engine `markRuntimeInitDone()` → first content frame)
- **UI vs Raster Fluency Attribution (`flutter_frame_timings`)** in `CatalogScreen` with live toggles for **Dart UI Stress** vs **Skia/Impeller Raster Stress** (`BackdropFilter` + `Opacity` saveLayers)
- **Multi-Stage Custom Journey + `dart:io` W3C `traceparent`** in `CheckoutScreen` (`validate_cart` → `payment_rpc` → `render_receipt`)
- **1-Tap Flutter Chaos Lab** in `ChaosLabScreen` (handled & unhandled Dart AOT exceptions, 250 ms UI stall, mock-api HTTP requests, manual flush)
- **OFF-vs-ON Release AOT Overhead Benchmarking** via `--dart-define=CALIPER_ENABLED=false|true`

---

## 1. Local Quickstart (Requires Flutter >= 3.16)

1. Start Caliper server (`:8080`) and `demo-app/mock-api` (`:8090`):
   ```bash
   (cd ../../server && go run ./cmd/caliper --addr 127.0.0.1:8080)
   (cd ../mock-api && go run . --addr 127.0.0.1:8090)
   ```
2. Generate platform runners once (`android/` & `ios/` are intentionally omitted from Git to keep the repo minimal and Clean-Room):
   ```bash
   flutter create --platforms=android,ios .
   flutter pub get
   ```
3. On physical Android devices connected over USB, forward localhost cleanly:
   ```bash
   adb reverse tcp:8080 tcp:8080
   adb reverse tcp:8090 tcp:8090
   ```
4. Run unit/widget tests or launch on device:
   ```bash
   flutter analyze
   flutter test
   flutter run --release \
     --dart-define=CALIPER_ENDPOINT=http://127.0.0.1:8080 \
     --dart-define=MOCK_API_BASE=http://127.0.0.1:8090
   ```

---

## 2. Verify Release AOT Obfuscated DWARF Symbolication

Build an obfuscated Release binary with split DWARF symbols and upload all ABI `.symbols` automatically:

```bash
./scripts/build-and-upload-symbols.sh android http://127.0.0.1:8080 2.0.0 200
# or iOS:
./scripts/build-and-upload-symbols.sh ios http://127.0.0.1:8080 2.0.0 200
```

Then tap **"1. Capture Handled Dart Error (AOT DWARF Ready)"** in **Flutter Chaos Lab** and inspect the auto-symbolicated Dart source file and line in Console 2.4 (`Stack = Flutter`).

---

## 3. Reproducible OFF-vs-ON Release AOT Overhead Benchmark

```bash
# Baseline APK (Caliper SDK OFF)
flutter build apk --release --dart-define=CALIPER_ENABLED=false
cp build/app/outputs/flutter-apk/app-release.apk /tmp/flutter-off.apk

# Instrumented APK (Caliper SDK ON + obfuscated AOT)
flutter build apk --release --obfuscate --split-debug-info=build/symbols --dart-define=CALIPER_ENABLED=true
cp build/app/outputs/flutter-apk/app-release.apk /tmp/flutter-on.apk

# Compare exact APK delta against NORTH_STAR.md (< 300 KB Android / < 500 KB iOS)
ls -lh /tmp/flutter-off.apk /tmp/flutter-on.apk
```
