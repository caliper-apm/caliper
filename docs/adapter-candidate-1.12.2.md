# React Native and Flutter 1.12.2 merge candidate

**Local review only.** The [distribution record](sdk-publishing.md#distribution-record-for-1121) still applies to public downloads. The two 1.12.2 packages have separate version checks from the native SDKs.

## Source and scope

The review starts at `8c08b4c82fe81cc68c4cc348f43426f6a292ee29` on main. The earlier local proposal `df905ed0b5887550ba7dcddbaf6c8f49665c6cee` was based on `2606ba81b0fb08ff0a2cec6cb4be58fad8bb24db`, the 1.12.1 Central and pub.dev source. The SwiftPM tag `v1.12.1` resolves to `7d6978f26c378615b61f77d47f7d33ede3e931b0`. Keep the tag intact.

The review retains the newer ignore rules, corrected examples, Kotlin compatibility, iOS privacy resource and package description on main. All three LICENSE files retain the bytes on main. The repository and npm archive still need license review. There are no new collectors, native SDK releases or publishing workflow changes.

| Module | Local version | Change or dependency |
| --- | --- | --- |
| `@caliper-apm/react-native` | 1.12.2 | Test the local tgz with explicit runtime discovery. Both the Objective-C initializer and the injected-client initializer are available. |
| `caliper_flutter` | 1.12.2 | Align pubspec, Gradle, podspec and both native adapter identifiers. Declare the Flutter-supplied Swift package. Include standalone contract fixtures. |
| Android | 1.12.1 | Resolve `io.github.caliper-apm:caliper-android:1.12.1` from Maven Central in a separate host. |
| Apple | 1.12.1 baseline | RN host uses `CaliperSDK` at 1.12.1. Flutter SwiftPM allows compatible versions from 1.12.1. The local pod constraint is `~> 1.12.1`. Record the resolved version. |

## Repeat the checks

Run in a clean checkout with Node 22.13 or newer, npm, Python 3.9+, Flutter and Dart. Keep the package output outside the checkout. The Flutter dry run checks the tracked state as well as the archive list.

```bash
set -euo pipefail
out="$(mktemp -d)"
(cd console && npm ci --no-audit --no-fund)
(cd packages/sdk-react-native && node --test tests/*.test.ts &&
  npm pack --silent --ignore-scripts --pack-destination "$out")
python3 scripts/check-adapter-packages.py --rn-tarball "$out/caliper-apm-react-native-1.12.2.tgz"
bash scripts/check-rn-consumer.sh
(cd packages/sdk-flutter && flutter pub get &&
  dart format --output=none --set-exit-if-changed lib test example &&
  flutter analyze && flutter test && dart pub publish --dry-run)
(cd demo-app/flutter-sample && flutter pub get && flutter analyze && flutter test)
```

Use `--flutter-archive PATH` with the Python checker for a review archive rooted at `pubspec.yaml`. Compare its paths with the pub dry-run list and test the unpacked source outside the repository. When changing shared vectors, refresh `packages/sdk-flutter/test/fixtures/contract-vectors.json` from `packages/sdk-core/fixtures/contract-vectors.json`. The in-repository test checks equality.

On macOS run `bash scripts/check-rn-objc.sh`. Set `RN_PACKAGE_DIR` to the absolute path of the installed package to test the packaged bridge. This exercises Objective-C construction and the five exported selectors against the checkout's native SDK. It does not launch a React Native app.

## Host and release gates

1. Confirm [native delivery](first-event.md). Install the exact npm archive in a clean host. Copy its README example, type-check it, build Metro, register the bridge and check an increase in [`rn_smoke` successes](sdk-react-native.md#verify-an-event-from-javascript).
2. In a fresh Flutter host, install the unpacked source by path and copy `example/main.dart`. Check the [adapter-specific startup count](sdk-flutter.md) before and after launch. Record Android and iOS separately. An Android result or macOS bridge test leaves iOS host acceptance open.
3. Compare LICENSE inside each archive with the approved text before redistribution. Check channel availability again and obtain explicit approval before any publishing action. Retest public downloads independently.
4. Keep the [SDK workflow](../.github/workflows/publish-sdks.yml) dry-run only during an authorized adapter preflight, with `publish_maven=false` and the adapter version as input. An npm upload requires a matching global tag, which also triggers the [server and image release](../.github/workflows/release.yml). Flutter has a [separate tag workflow](../.github/workflows/publish-flutter.yml). A local merge review authorizes none of these actions.
