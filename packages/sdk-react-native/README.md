# `@caliper-apm/react-native`

Optional first-class React Native adapter (Fabric / TurboModule / Hermes) for [Caliper APM](https://github.com/caliper-apm/caliper).

Layers React Native logical API denominator aggregation (`42 ns/call`, **550×** bridge traffic compression), JS Event-Loop `LongTask` monitoring, Hermes unhandled errors, `screen_load` TTID/TTFD tracking, W3C `startSpan()` waterfalls, and 200-item / 32 KiB PII-scrubbed breadcrumbs directly onto Caliper's Native Android & iOS SDKs without duplicating queues or crash cores.

## Install

Metro consumes the TypeScript source in this package. For version 1.12.1 follow the [corrected host setup](https://github.com/caliper-apm/caliper/blob/main/docs/sdk-react-native.md) and check the [archive notice](https://github.com/caliper-apm/caliper/blob/main/docs/sdk-publishing.md#distribution-record-for-1121). The historical archive's no-argument bridge lookup returns null.

```bash
npm install https://github.com/caliper-apm/caliper/releases/download/v1.12.1/caliper-apm-react-native-1.12.1.tgz
```

Ensure the native host integrates `io.github.caliper-apm:caliper-android` (Android) and `CaliperSDK` (iOS). Follow the [bridge registration guide](https://github.com/caliper-apm/caliper/blob/main/docs/sdk-react-native.md#4-native-bridge-registration) and rebuild the host.

## Debug quickstart

```ts
import {
  CaliperReactNativeAdapter,
  resolveNativeBridge,
  wrapFetchForDenominator,
} from '@caliper-apm/react-native';

import * as ReactNative from 'react-native';

const bridge = resolveNativeBridge(ReactNative);
if (!bridge) throw new Error('Register CaliperReactNativeBridge in the debug host');
const caliperRN = new CaliperReactNativeAdapter(bridge);

globalThis.fetch = wrapFetchForDenominator(globalThis.fetch, caliperRN, {
  allowlist: [/^https:\/\/api\.example\.com\//],
});

caliperRN.setRouteScene('checkout');
```

To verify the bridge, [send a screen event](https://github.com/caliper-apm/caliper/blob/main/docs/sdk-react-native.md#verify-an-event-from-javascript) and check that the `rn_smoke` count increases.

## Documentation

- Full React Native SDK guide: https://github.com/caliper-apm/caliper/blob/main/docs/sdk-react-native.md
- Live Interactive Console Demo: https://caliper-apm.github.io/caliper/?lang=en&theme=dark

## License

Check the included `LICENSE` and the [1.12.1 archive comparison](https://github.com/caliper-apm/caliper/blob/main/docs/sdk-publishing.md#distribution-record-for-1121) before redistribution.
