# iOS Native SDK Integration Guide (`packages/sdk-ios`)

> Current working tree · [Collection and gate migration](release-safety.md). Installed agents refresh the collector policy automatically. Logical network outcomes and full display require explicit app signals. Historical device numbers apply only to the builds named in the report.

`CaliperSDK` is a Swift package with a C crash core and no React Native or third-party dependencies.

**Try it on a simulator.** Run `./scripts/first-event.sh` and then `./scripts/try-ios.sh` in a second terminal. The [SwiftUI app](../examples/first-event/ios) uses this checkout. The [macOS sender](first-event.md#swift-sender) uses the published tag. See [what each test covers](#offline-delivery) and the [offline case study in Chinese](ios-delivery.zh-CN.md).

The [power and thermal integration guide](power.md#ios) covers the opt-in source preview, policy switch, measurement limits and verification. These new APIs are absent from the published 1.12.1 package.

---

## 1. Installation (Swift Package Manager)

In Xcode, choose **File → Add Package Dependencies**, enter
`https://github.com/caliper-apm/caliper.git`, choose **Exact Version** and enter **1.12.1**, and add **CaliperSDK** to the app target.
In a Swift package, use these dependency declarations.

```swift
// Package.dependencies
.package(url: "https://github.com/caliper-apm/caliper.git", exact: "1.12.1")

// Target.dependencies
.product(name: "CaliperSDK", package: "caliper")
```

If the host package and the `caliper` checkout are siblings, use `.package(path: "../caliper/packages/sdk-ios")` with
`.product(name: "CaliperSDK", package: "sdk-ios")` instead. Choose one source to avoid duplicate targets.

---

## 2. Verify a debug build

Record the revision in Xcode's resolved package list. The [Simulator example](../examples/first-event/ios) builds the local checkout. The [macOS sender](../examples/first-event/swift/Package.swift) resolves the published version and should print `accepted 1`. Neither test measures physical iPhone overhead.

For an SDK receipt without building an iOS app, run the [Swift command-line sample](first-event.md). To use an **iOS simulator** with your own host, stop the sample collector with Ctrl+C. Then run `./scripts/first-event.sh com.example.shop` with your debug bundle ID. Call `installCaliperForDebug()` once from your debug app's launch callback. Set the product version and build in the app target.

```swift
import CaliperSDK
import UIKit

#if DEBUG
@MainActor
func installCaliperForDebug() {
    guard let appID = Bundle.main.bundleIdentifier else { return }
    let defaults = UserDefaults.standard
    let key = "caliper.debug.install"
    let installation = defaults.string(forKey: key)
        ?? UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    defaults.set(installation, forKey: key)
    let identity = ResourceIdentity(
        appID: appID, env: "dev",
        appVersion: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0",
        buildNumber: Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1",
        sdkVersion: "1.12.1", installHash: installation,
        osVersion: "iOS \(UIDevice.current.systemVersion)",
        deviceModel: UIDevice.current.model
    )
    _ = CaliperIOSAgent.install(config: CaliperConfig(
        endpointURL: URL(string: "http://127.0.0.1:8088")!, resource: identity
    ))
}
#endif
```

Call `CaliperIOSAgent.markFirstContentFrame()` once when meaningful content first appears, for example in the first view controller's `viewDidAppear`. Open the iOS URL printed by the script. Keep `sdkVersion` aligned with the version resolved by SwiftPM. For device testing and deployment use your reachable HTTPS endpoint, appropriate environment, credentials and sampling policy. The sample's `UIDevice.current.model` is a broad family label.

- **SwiftUI screens**: attach `.caliperScene("home_feed")` on root views.
- **WKWebView / H5**: call `CaliperWKWebViewBridge.attach(to: webView.configuration.userContentController, client: client)` for NavigationTiming, FCP, JS errors, and blank-screen detection.
- **URLSession auto-metrics & W3C `traceparent`**: use `CaliperAutoURLSessionDelegate.makeSession(client: client, forwardingTo: yourDelegate)` and wrap outbound requests via `proxy.instrumentedRequest(req)` (or `req.withCaliperTraceparent()`) to propagate W3C `traceparent` to allowlisted backend hosts and correlate `trace_id`/`span_id` on `network_transport` samples + `GET /v1/otlp/export/traces` without disturbing SSL pinning or auth callbacks.

---

<a id="offline-delivery"></a>
### Offline delivery and privacy checks

Run `swift test --package-path packages/sdk-ios --filter OfflineDeliveryTests` with full Xcode. The tests use a temporary spool and a session-scoped URL protocol. A malformed local file must not stop a valid offline batch or a new startup. A malformed HTTP receipt must retain both batches for retry. Check `client.deliveryStats().corruptBatches` for discarded files and `invalidReceipts` for responses. Unreadable files are left in place. These changes and the packaged privacy manifest are newer than tag `1.12.1`.

The simulator app disables crash interception, watchdog, MetricKit, fluency and resource probes. Its receipt covers delivery only. For a production review, verify a physical Release build, the symbol upload and the host app’s consent and retention policies. The SDK sends an installation identifier to the configured collector. Some integrations also supply a user hash or interaction data. The bundled [API reason manifest](../packages/sdk-ios/Sources/CaliperSDK/PrivacyInfo.xcprivacy) covers elapsed-time measurement and reading modification dates to prune old crash context files inside the app container. Review the final archive’s [privacy report](https://developer.apple.com/documentation/bundleresources/privacy-manifest-files) for the data your app actually collects, including app-owned preferences such as the identifier storage above.

## 3. Custom Multi-Stage Business Journeys

```swift
client.recordCustomJourney(
    journeyName: "article_open_to_readable",
    status: "success",
    durationMS: 185.0,
    stages: [
        SceneStage(name: "cache_lookup", durationMS: 14.0),
        SceneStage(name: "api_fetch", durationMS: 96.0),
        SceneStage(name: "promotion_draw", durationMS: 75.0),
    ],
    scene: "streaming_reader"
)
```

---

## 4. Session Context, Breadcrumbs, Launch Types, Screen Loads & Spans (`v1.12`)

Every event enqueued through `CaliperClient` carries a locally generated, Zero-PII lowercase UUIDv4 `session_id` (`CaliperSessionManager`) rotated on process start and when returning to foreground after `>= 30 min` (`1_800_000 ms`) in background using a monotonic clock (`CLOCK_MONOTONIC_RAW`).

- **Bounded Breadcrumbs (200 items / 32 KiB Go JSON budget)**:
  ```swift
  CaliperIOSAgent.addBreadcrumb(category: "checkout", message: "tapped pay button")
  ```
  Breadcrumbs are PII-scrubbed off the main thread (`CaliperPIIScrubber`), normalized (`category` ≤ 32 UTF-8 bytes, empty → `"custom"`; `message` ≤ 256 UTF-8 bytes, code-point-safe), and attached chronologically within the exact 32 768-byte Go `encoding/json` budget to `crash`, `anr` (watchdog/hang), and `abnormal_exit` (FOOM) payloads.
- **Cold / Warm / Hot Launch Types**:
  `markFirstContentFrame(...)` emits `startup` with `cold_start: true` and `launch_type: "cold"`. Subsequent background → foreground transitions tracked by `CaliperIOSAgent` emit separate non-cold `startup` events (`cold_start: false`, `launch_type: "hot"` when the UI scene remained retained or `"warm"` after `UIScene.didDisconnectNotification`) without mixing them into cold-start distributions.
- **Screen Load Tracking (`screen_load`, TTID / optional TTFD)**:
  ```swift
  let load = CaliperIOSAgent.startScreenLoad("product_detail", waitForFullDisplay: true)
  // On first rendered frame (TTID):
  load?.markFirstFrame()
  // Optional, only when async content finishes rendering (TTFD >= TTID; never imputed):
  load?.reportFullyDrawn()
  // Or if the user leaves before first frame (emits result = "aborted"; auto-timeouts at 30 s):
  // load?.abort()
  ```
- **Generic Parent / Child Spans (`span`)**:
  ```swift
  let root = CaliperIOSAgent.startSpan(name: "checkout_flow", attributes: ["payment.method": "card"])
  root?.addCheckpoint("cart_validated")
  let child = CaliperIOSAgent.startSpan(name: "authorize_payment", parent: root)
  child?.end(status: .ok)
  root?.end(status: .ok)
  ```
  Spans generate random non-zero W3C hex IDs (child inherits parent's `trace_id` with `parent_span_id != span_id`), sanitize attributes fail-closed (`^[a-z0-9_.]{1,32}$`, sorted ascending, first 16, values ≤ 128 UTF-8 bytes), and clamp up to 16 checkpoint offsets to `[0, duration_ms]`.

> **Verification Status (`AGENTS.md` §4):**
> - **Implemented & Contract-Verified**: Pure Foundation primitives, `CaliperClient` / `CaliperIOSAgent` emission, `ScreenLoadPayload` / `SpanPayload` Codable models, and all `session_context` vectors in `packages/sdk-core/fixtures/contract-vectors.json` (including all 8 `breadcrumb_attach_cases`) are verified on macOS via `swiftc`.
> - **Pending Xcode / Physical Device Gates**: `#if canImport(UIKit) && os(iOS)` lifecycle observer wiring (`UIApplication` / `UIScene` notifications) requires Xcode / iOS Simulator CI validation; `E2E-Verified` (Chaos Lab) and `Benchmark-Verified` (physical iOS Release OFF-vs-ON overhead) gates remain pending M6/M4.

---

## 5. Native `.dSYM` / `.dSYM.zip` DWARF Upload (CLI & Fastlane)

Caliper parses **native Mach-O DWARF binaries** (Thin, Universal/Fat arm64, and `.dSYM.zip`) in pure Go with zero external `llvm-symbolizer` dependency — extracting Mach-O `LC_UUID`, resolving both absolute virtual addresses and `__TEXT`-relative offsets, demangling **both Swift 5+ (`$s...` / `_$s...`) and Itanium C++ (`_Z...`)** symbols, and expanding `DW_TAG_inlined_subroutine` inline chains.

Upload a raw `.dSYM` bundle directory directly via CLI (`caliper-symbols` auto-zips directories in memory):
```bash
caliper-symbols upload \
  --server https://apm.example.com --api-key "$CALIPER_API_KEY" \
  --app-id com.example.app --platform ios --version 1.6.0 --build 160 \
  --kind dsym --file build/MyApp.app.dSYM
```

Or use [`packages/fastlane-plugin`](../packages/fastlane-plugin) in your `Fastfile`:

```ruby
lane :release do
  build_app(scheme: "MyApp")
  caliper_upload_symbols(
    server_url: "https://apm.example.com",
    api_key: ENV["CALIPER_API_KEY"],
    app_id: "com.example.app",
    app_version: get_version_number,
    build_number: get_build_number,
    kind: "dsym",
    symbol_file: lane_context[SharedValues::DSYM_OUTPUT_PATH]
  )
end
```

---

## 5b. Opt-In Masked Crash / Watchdog Diagnostic Artifacts (Default OFF)

Caliper supports optional post-crash (`NSException`) and post-Watchdog-hang **Zero-PII** layout snapshots (`caliper.layout_snapshot.v1`) and masked wireframe PNG screenshots (`image/png`) using public UIKit geometry only — never reading `UILabel.text`, `UITextField.text`, `accessibilityLabel`, or raw screen pixels:

```swift
CaliperIOSAgent.install(
    config: config,
    options: CaliperIOSAgentOptions(
        enableCrashDiagnosticArtifacts: true // default is false
    )
)
```

Capture activates **only** when BOTH `enableCrashDiagnosticArtifacts = true` locally AND the active remote `/v1/policy` lease includes `"diagnostic_artifact"` in `enabled_collectors` (default OFF). Watchdog hang captures never block on `DispatchQueue.main`; payloads are bounded (`maxDepth = 12`, `maxNodes = 128`, `<= 2 MiB`), disk-spooled under `<spoolDir>/artifacts/` (cap 8 files), and uploaded gzipped to `POST /v1/diagnostics/artifacts/{event_id}/upload` with SHA-256 verification right after `/v1/ingest` succeeds.

---

## 6. Historical device measurements for `v1.8.1`

The [historical report](../benchmarks/REPORT.md) covers an iPhone 13 Pro Max (A15 Bionic, 120 Hz ProMotion, iOS `27.2.1`, `-O wholemodule`). Recheck the current SDK using the [physical Release protocol](../benchmarks/README.md).

- Cold start (18 launches per variant) increased by `3.98 ms` at P50 and `1.51 ms` at P90. **P95 rose from 210.08 to 227.92 ms** (`+17.84 ms` or `+8.49%`), exceeding both the 15 ms and 1.5% limits.
- ProMotion Scroll Fluency (`CADisplayLink`): **`+0.00%` aggregate jank** (3/517 vs 3/516 frames)
- Resident Memory (`phys_footprint`): **`+0.34 MiB`** (gate ≤ 4 MiB — **11.8× under**)
- Active Scroll CPU (`getrusage`): **`+0.10%` of 1 core** (gate ≤ 1% — **10× under**)
- Stripped arm64 Mach-O Binary Delta: **`+247.5 KiB`** (gate < 500 KB)
- Self-Induced Crashes: **`0 / 20`**
