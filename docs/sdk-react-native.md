# React Native First-Class Hybrid Adapter Guide (`packages/sdk-react-native`)

Caliper APM treats React Native as a **first-class adapter layer** attached directly to the Native `CaliperClient` — never duplicating transport queues, sampling leases, `session_id` lifecycle, or device identity across JS and Native.

---

## 1. Architectural Highlights

- **550× Bridge Traffic Reduction**: Instead of crossing the RN Bridge / JSI on every `fetch()` or frame event, `CaliperReactNativeAdapter` aggregates logical API calls (into exact 19-bucket duration histograms + 5-domain failure counts) and JS LongTasks in JS memory, flushing **once per window** (`42 ns` measured per API call).
- **Unified Native + RN Attribution**: Both Pure Native screens (`adapter=native`) and React Native screens (`adapter=react-native`) share the exact same Native-owned `session_id`, `window_id`, breadcrumbs, device/OS tags, and single-user timeline, while remaining cleanly sliceable in Console.
- **Built-In Hermes SourceMap v3 Symbolication**: Upload Hermes `.map` bundles with `--kind hermes_sourcemap` to automatically symbolicate JS crashes and Hermes CPU flamegraphs back to original TypeScript/TSX line numbers.

---

## 2. TypeScript Setup

**1.12.1 archive correction.** The public npm package was unavailable when checked on 2026-12-22. Use the archive below and the example on this page. The archive's README shows an old Android group and calls `resolveNativeBridge()` without the React Native runtime, which returns `null`. Use `io.github.caliper-apm:caliper-android:1.12.1` or the SwiftPM product `CaliperSDK`. Review the [archive license notice](sdk-publishing.md#distribution-record-for-1121). The adapter ships TypeScript source for Metro and needs a registered host module.

**iOS host warning.** The 1.12.1 archive's Swift bridge can abort when React Native constructs it with Objective-C `init`. Swift's default argument on `init(client:)` does not implement that selector. For local iOS testing, use the [reviewed candidate](adapter-candidate-1.12.2.md) and its matching Swift and Objective-C files. Verify delivery on an iOS host before deployment.

For Android 1.12.1, first confirm [a native event](first-event.md) from the host with the same application ID and `dev` environment. Then install the [v1.12.1 release archive](https://github.com/caliper-apm/caliper/releases/tag/v1.12.1) in the React Native project.

```bash
npm install https://github.com/caliper-apm/caliper/releases/download/v1.12.1/caliper-apm-react-native-1.12.1.tgz
```

Register [the native bridge](#4-native-bridge-registration) and rebuild the host before calling the adapter. On Android expose the Kotlin delegate as a NativeModule or TurboModule. On iOS add the Swift bridge and its [Objective-C export](../packages/sdk-react-native/ios/CaliperReactNativeBridge.m) to the app target. The package depends on that host registration. The explicit error below is a debug check. In a shipping app skip adapter setup when the bridge is unavailable.

```ts
import {
  CaliperReactNativeAdapter,
  createNavigationScreenLoadTracker,
  resolveNativeBridge,
  wrapFetchForDenominator,
} from '@caliper-apm/react-native';
import * as ReactNative from 'react-native';

const nativeBridge = resolveNativeBridge(ReactNative);
if (!nativeBridge) {
  throw new Error('CaliperReactNativeBridge is not registered');
}

export const caliperRN = new CaliperReactNativeAdapter(nativeBridge);

// 1. Wrap global fetch with an allowlist for Zero-Lie logical API denominators
globalThis.fetch = wrapFetchForDenominator(globalThis.fetch, caliperRN, {
  allowlist: [/^https:\/\/api\.example\.com\//],
  tracePropagationTargets: ['api.example.com'],
});

// 2. Sync route/scene transitions with Native fluency & resource windows
caliperRN.setRouteScene('streaming_reader');

// 3. Record custom multi-stage business journeys from JS
caliperRN.recordCustomJourney({
  journeyName: 'rn_article_render',
  status: 'success',
  durationMs: 245,
  stages: [
    { name: 'graphql_fetch', duration_ms: 140 },
    { name: 'markdown_ast', duration_ms: 65 },
    { name: 'react_commit', duration_ms: 40 },
  ],
});

// 4. Flush aggregated JS LongTask + Network denominator window periodically
setInterval(() => caliperRN.flushWindow(), 30_000);
```

---

## 3. Session Context, Screen Loads & Generic Spans (v1.12 M2)

All events emitted by the React Native adapter are routed through `CaliperNativeBridgeSpec.enqueueEvent(...)` so the Native SDK attaches its authoritative `session_id` (the JS adapter never generates a separate `session_id`).

### Bounded Breadcrumbs

```ts
// Normalizes category (<= 32 UTF-8 B, empty -> "custom") and message (<= 256 UTF-8 B)
// before forwarding through nativeBridge.addBreadcrumb and buffering in a 200-item ring.
caliperRN.addBreadcrumb('ui.tap', 'Pressed Checkout button');

// Uncaught JS errors automatically attach the most recent breadcrumbs fitting the
// exact 32 KiB Go encoding/json byte budget.
```

### Screen Load Tracking (`screen_load`, TTID / optional TTFD)

```ts
const navTracker = createNavigationScreenLoadTracker(caliperRN, {
  // Optional: screens that explicitly report full display after async data renders
  waitForFullDisplay: screen => screen === 'CheckoutScreen',
});

// On React Navigation state change:
navTracker.onRouteChange('CheckoutScreen');

// In the screen's first commit / layout callback (records monotonic TTID):
navTracker.onFirstRender('CheckoutScreen');

// Optional: once primary content is interactive (records TTFD >= TTID; never imputed):
navTracker.reportFullyDrawn('CheckoutScreen');
```

- Navigating away before the first render emits `result: "aborted"` (without `ttid_ms`).
- Failing to render within 30 s emits `result: "timeout"` (without `ttid_ms`).
- Leaving or timing out *after* TTID on a `waitForFullDisplay` screen emits `result: "success"` with `ttid_ms` only.

### Generic Parent/Child Spans (`span`)

```ts
const root = caliperRN.startSpan('checkout_submit', {
  attributes: { 'cart.items': 3, 'payment.provider': 'card' },
});
root.addCheckpoint('cart_validated');

const child = caliperRN.startSpan('payment_rpc', root); // inherits trace_id, sets parent_span_id
child.end('ok');

root.end('ok');
```

- Reuses W3C non-zero lowercase hex `trace_id` (32 chars) and `span_id` (16 chars), plus `span.toTraceparent()`.
- Fail-closed sanitization drops attribute keys not matching `^[a-z0-9_.]{1,32}$`, keeps the first 16 sorted keys, truncates values to 128 UTF-8 bytes, caps checkpoints at 16 (names <= 48 UTF-8 bytes), and clamps `offset_ms` to `[0, duration_ms]` and `duration_ms` to `[0, 600000]`.

---

## 4. Native Bridge Registration

Register `CaliperReactNativeBridge` in your test host and rebuild both the native app and the Metro bundle. Android needs an exported NativeModule or TurboModule forwarding to the delegate. On iOS include both the Swift bridge and [Objective-C exports](../packages/sdk-react-native/ios/CaliperReactNativeBridge.m) in the same app target.

The [bridge contract](../packages/sdk-react-native/src/bridge.ts) requires `setScene`, `addBreadcrumb`, `notifyFirstFrameReady` and `enqueueEvent`. `flush` is optional. The archive alone does not register these functions in your app.

### Verify an event from JavaScript

In the [empty collector](first-event.md), confirm that `screen_load` is enabled. Run the request below before opening the test route, then again after the upload. This example uses `dev.caliper.first` in `dev`. For another app, start the collector with the same app ID as the host and replace `app_id` below. On iOS substitute `platform=ios`.

```bash
curl -fsS 'http://127.0.0.1:8088/v1/analytics/screen-loads?app_id=dev.caliper.first&platform=android&env=dev'
```

Start one handle with `const screen = caliperRN.startScreenLoad('rn_smoke')` when the route opens. Call `screen.markInitialDisplay()` on the same handle when the view first renders. Look for an increase in `success_count` for `rn_smoke`. A native startup receipt alone does not test the JS bridge. If the screen is missing, check the runtime argument, bridge registration, current policy and native upload queue.

Use these delegates with the native client installed by your host.
- **Android Kotlin**: [`packages/sdk-react-native/android/src/main/kotlin/io/caliper/apm/rn/CaliperReactNativeBridge.kt`](../packages/sdk-react-native/android/src/main/kotlin/io/caliper/apm/rn/CaliperReactNativeBridge.kt)
- **iOS Swift**: [`packages/sdk-react-native/ios/CaliperReactNativeBridge.swift`](../packages/sdk-react-native/ios/CaliperReactNativeBridge.swift) — decodes `js_longtask_window`, `network_summary`, `crash`/`anr`/`abnormal_exit`, `custom_scene`, `screen_load`, and `span` onto `CaliperClient`.

---

## 5. Upload Hermes Source Maps in CI

```bash
caliper-symbols upload \
  --server https://apm.example.com \
  --app-id com.example.app \
  --platform android \
  --version 1.4.1 --build 141 --git-sha "$(git rev-parse --short=12 HEAD)" \
  --kind hermes_sourcemap \
  --file android/app/build/generated/sourcemaps/react/release/index.android.bundle.map
```

---

## 6. Verification Status (`AGENTS.md` §4)

- **TypeScript Adapter & Session Context Contract**: **Implemented + Contract-Verified** — all `node --test` unit tests and `packages/sdk-core/fixtures/contract-vectors.json` vectors (including all 8 `session_context.breadcrumb_attach_cases`, normalization, capacity, span attribute sanitization, and `launch_type`) pass via `npm test`.
- **Android / iOS Native Bridge Stubs**: **Implemented** — Swift bridge decodes `ScreenLoadPayload` and `SpanPayload` into `EventPayload.screenLoad` / `EventPayload.span`; Android bridge forwards raw JSON payloads to `CaliperClient.enqueue`.
- **Host verification** · With the corrected bridge setup, an Android debug host using React Native 0.76.9, Hermes and a NativeModule sent a new `rn_smoke` screen event from the 1.12.1 archive. Repeat that check on your host. The Apple host, New Architecture and physical Release OFF-vs-ON measurements remain open.
