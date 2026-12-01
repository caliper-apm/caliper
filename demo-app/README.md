# Hybrid Demo App & Chaos Lab (`demo-app/`)

A non-trivial showcase and live integration testbed:
- `android-host/` & `ios-host/` — Native core shell (complex media feed, video/gallery, native HTTP stack) + minimal pure-Native samples
- `rn-modules/` — Embedded React Native screens (streaming reader, heavy detail view) demonstrating seamless Native+RN unified telemetry
- `flutter-sample/` — Minimal Flutter app & Chaos Lab demonstrating 3-stage cold start, UI vs Raster fluency stress toggles, `dart:io` W3C `traceparent`, Release AOT `--split-debug-info` symbolication, and OFF-vs-ON Release benchmarking
- `chaos-lab/` — In-app 1-tap fault injection drawer (startup stall, scroll jank, JS LongTask storm, retention leak, crash/ANR, slow TLS/500)
- `mock-api/` — Local controllable fault backend (latency, streaming SSE, TLS/HTTP errors)
- `flows/` — Maestro automated replay flows
