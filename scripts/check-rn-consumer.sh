#!/usr/bin/env bash
# Type-check an isolated app against the local npm tarball. No publishing or registry access.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$root/packages/sdk-react-native"
package="$(npm pack --silent --ignore-scripts --pack-destination "$tmp")"
cd "$tmp"
printf '%s\n' '{"private":true,"type":"module"}' > package.json
npm install --ignore-scripts --offline --legacy-peer-deps --no-audit --no-fund "./$package" >/dev/null
cat > consumer.ts <<'TS'
import {
  CaliperReactNativeAdapter, type CaliperNativeBridgeSpec, wrapFetchForDenominator,
} from '@caliper-apm/react-native';
declare const nativeBridge: CaliperNativeBridgeSpec;
const caliperRN = new CaliperReactNativeAdapter(nativeBridge);
globalThis.fetch = wrapFetchForDenominator(globalThis.fetch, caliperRN, { allowlist: [/^https:\/\/api\.example\.com\//] });
caliperRN.setRouteScene('checkout');
const response: Promise<Response> = globalThis.fetch(new Request('https://api.example.com/test'));
caliperRN.flushWindow();
TS
"$root/console/node_modules/.bin/tsc" --noEmit --strict --target ES2022 --module ESNext \
  --moduleResolution bundler --lib es2022,dom --allowImportingTsExtensions consumer.ts
echo "Consumer type check passed for $package"
