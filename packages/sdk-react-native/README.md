# `@caliper-apm/react-native`

Optional first-class React Native adapter (Fabric / TurboModule / Hermes) for [Caliper APM](https://github.com/caliper-apm/caliper).

Layers React Native logical API denominator aggregation (`42 ns/call`, **550×** bridge traffic compression), JS Event-Loop `LongTask` monitoring, Hermes unhandled errors, `screen_load` TTID/TTFD tracking, W3C `startSpan()` waterfalls, and 200-item / 32 KiB PII-scrubbed breadcrumbs directly onto Caliper's Native Android & iOS SDKs without duplicating queues or crash cores.

## Install

```bash
npm install @caliper-apm/react-native
```

Ensure the native host integrates `io.github.caliper-apm:caliper-android` (Android) and `CaliperSDK` (iOS).

## Quickstart

```ts
import {
  CaliperReactNativeAdapter,
  resolveNativeBridge,
  wrapFetchForDenominator,
} from '@caliper-apm/react-native';

const bridge = resolveNativeBridge();
const caliperRN = new CaliperReactNativeAdapter(bridge);

globalThis.fetch = wrapFetchForDenominator(globalThis.fetch, caliperRN, {
  allowlist: [/^https:\/\/api\.example\.com\//],
});

caliperRN.setRouteScene('checkout');
```

## Documentation

- Full React Native SDK guide: https://github.com/caliper-apm/caliper/blob/main/docs/sdk-react-native.md
- Live Interactive Console Demo: https://caliper-apm.github.io/caliper/?lang=en&theme=dark

## License

Apache License 2.0 — see `LICENSE`.
