# Publishing Caliper Mobile SDKs to Public Registries

This runbook documents the minimal, reproducible release pipeline (`P2-8a`) for distributing Caliper APM's four mobile SDK ecosystems:

| Platform | Registry | Package / Coordinate | Source Directory |
|---|---|---|---|
| **iOS (Swift)** | Swift Package Manager (GitHub Tag) + optional CocoaPods Trunk | `https://github.com/caliper-apm/caliper.git` (`CaliperSDK`) | Root [`Package.swift`](../Package.swift) & [`packages/sdk-ios/`](../packages/sdk-ios) |
| **Android (Kotlin + NDK)** | Maven Central Portal (`central.sonatype.com`) | `io.github.caliper-apm:caliper-core`, `io.github.caliper-apm:caliper-android`, `io.github.caliper-apm:caliper-gradle-plugin` | [`packages/sdk-android/`](../packages/sdk-android) & [`packages/gradle-plugin/`](../packages/gradle-plugin) |
| **React Native (TS)** | [Release archive](sdk-react-native.md#2-typescript-setup), public npm publication pending | `@caliper-apm/react-native` | [`packages/sdk-react-native/`](../packages/sdk-react-native) |
| **Flutter (Dart)** | pub.dev (`pub.dev`) | `caliper_flutter` | [`packages/sdk-flutter/`](../packages/sdk-flutter) |

---


## Distribution record for 1.12.1

The [GitHub release](https://github.com/caliper-apm/caliper/releases/tag/v1.12.1) and the two registries do not represent one identical source tree. The Swift package resolves to [7d6978f](https://github.com/caliper-apm/caliper/commit/7d6978f26c378615b61f77d47f7d33ede3e931b0). The tagged Android ZIP uses the earlier group. For Central use `io.github.caliper-apm` and keep Kotlin imports under `io.caliper.apm`. The [Central and pub.dev source revision](https://github.com/caliper-apm/caliper/commit/2606ba81b0fb08ff0a2cec6cb4be58fad8bb24db) postdates the tag.

At [b950be1](https://github.com/caliper-apm/caliper/commit/b950be15ebb80e286f71787b6520c5948d136977), the [repository LICENSE](../LICENSE), [React Native LICENSE](../packages/sdk-react-native/LICENSE) and both archives checked on 2026-12-22 contain the same 7,771-byte text. It differs from the [standard Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0.txt). The [Flutter source LICENSE](../packages/sdk-flutter/LICENSE) matches the standard text at that revision. Maintainer confirmation is pending for changes to the other two files. Updating this repository does not change those downloads. If your review requires the standard text in the artifact, wait for a verified replacement. The package metadata alone cannot establish the contents.

| Historical artifact | Archive SHA-256 | File checked |
| --- | --- | --- |
| [React Native 1.12.1](https://github.com/caliper-apm/caliper/releases/download/v1.12.1/caliper-apm-react-native-1.12.1.tgz) | `32e9aeba92ec504a7f7cf1d83b88028db1a3362a6a9e97b627c448a45829c693` | `package/LICENSE` |
| [Flutter 1.12.1](https://pub.dev/api/packages/caliper_flutter/versions/1.12.1) | `54268405edd1e0372f6588768c8670987c16052973b7735ded369ce0f0f73b05` | `LICENSE` |

Use the [updated RN host instructions](sdk-react-native.md#2-typescript-setup) in place of the example inside the historical archive. Its no-argument bridge lookup returns null. For a replacement, use a new version and retain the original tags. Compare LICENSE inside the staged archive and the public download against the [canonical file](https://www.apache.org/licenses/LICENSE-2.0.txt) byte for byte. Verify the package's own README in an external host before advertising its install command.

<a id="1-local-offline-preflight-zero-credentials-required"></a>

## 1. Local preflight without publishing credentials

See the [1.12.2 adapter review](adapter-candidate-1.12.2.md) for the candidate scope and host checks. Local defaults are `CALIPER_VERSION=1.12.1` for native SDKs, `CALIPER_RN_VERSION=1.12.2` and `CALIPER_FLUTTER_VERSION=1.12.2`. The release workflows still enforce their own input and tag checks.

Run from the repository root with Python 3.9 or newer. No registry upload occurs. First-time builds may download dependencies. For full coverage provide the Swift toolchain, Gradle 8 on JDK 21, an Android SDK and NDK, Node.js, npm and a Flutter installation with Dart. Run `npm ci` in `console/` to enable the TypeScript consumer check.

The command below uses the repository’s Gradle 8.11.1 wrapper. The publishing workflow uses 8.12. A system installation of Gradle 9.4.1 failed to compile the plugin due to a Kotlin metadata mismatch. Point `JAVA_HOME` at JDK 21 before starting.

```bash
GRADLE_BIN="$PWD/examples/first-event/android/gradlew" ./scripts/verify-sdk-publish-readiness.sh
```

Read the per-platform results. Record every unavailable tool or skipped build separately. Local source equality does not establish license approval or host compatibility. The checks include the following steps.
1. Root `Package.swift` parsing and a clean-room external SwiftPM consumer linking `CaliperSDK`.
2. Maven Central POM, `-sources.jar`, and `-javadoc.jar` staging for `caliper-core` and `gradle-plugin` (plus `caliper-android` release AAR when `ANDROID_HOME` is configured).
3. `@caliper-apm/react-native` unit tests, `npm pack` inspection (exact package identity, documentation, license, TypeScript sources and both native bridges), and strict consumer typecheck when `console/node_modules/.bin/tsc` is available.
4. `caliper_flutter` version identifiers, native dependencies, privacy resource, required metadata and fixtures and `dart pub publish --dry-run` (when Dart is installed).
5. `./scripts/cleanroom-guard.sh`.

---

## 2. One-Time Registry Account & Namespace Setup

The steps below describe owner operations. Finish the license and attribution review, select a new version and obtain release approval before publishing. The 1.12.1 archives above are historical records.

### A. SwiftPM (Zero External Account Needed)
SwiftPM resolves packages directly from GitHub tags using the repository root [`Package.swift`](../Package.swift).
The first tag with a root manifest is `v1.12.1`. Add the following dependency in a Swift package.
```swift
dependencies: [
    .package(url: "https://github.com/caliper-apm/caliper.git", exact: "1.12.1"),
]
```
The iOS podspec targets a local checkout. CocoaPods Trunk distribution requires separate source and path configuration. Prefer the [SwiftPM instructions](sdk-ios.md).

### B. Maven Central Portal (`io.github.caliper-apm`)
1. The project has verified `io.github.caliper-apm` in [Central Portal](https://central.sonatype.org/register/namespace/) using the `caliper-apm` GitHub organization. Use that namespace for the Maven group and plugin markers. Java and Kotlin imports still begin with `io.caliper.apm`.
2. Generate an ASCII-armored GPG signing key and publish the public key to `keys.openpgp.org` / `keyserver.ubuntu.com`.
3. Add these GitHub Actions repository secrets:
   - `CENTRAL_PORTAL_USERNAME` / `CENTRAL_PORTAL_PASSWORD` (Central Portal user token)
   - `CALIPER_SIGNING_KEY` (ASCII-armored private key) & `CALIPER_SIGNING_PASSWORD`

### C. npm (`@caliper-apm/react-native`)
1. Create the `@caliper-apm` organization on https://www.npmjs.com/ (free for public packages).
2. For the first release, publish from `packages/sdk-react-native` with `npm publish --access public` using an authorized npm login. Alternatively, configure the repository secret `NPM_TOKEN` with a scoped granular automation token. For subsequent releases, prefer [trusted publishing](https://docs.npmjs.com/trusted-publishers/) from `caliper-apm/caliper`, workflow `publish-sdks.yml`.

### D. pub.dev (`caliper_flutter`)
1. Verify the native dependencies, including the Android AAR on Maven Central. Test a Flutter host outside this checkout. For iOS, prefer SwiftPM or provide the native pod locally.
2. From `packages/sdk-flutter`, run `dart pub publish --dry-run`, then `dart pub publish` with the owner's Google account for the first release.
3. Enable [automated publishing](https://dart.dev/tools/pub/automated-publishing) in the pub.dev package Admin tab for `caliper-apm/caliper` and the tag pattern `caliper_flutter-v{{version}}`. Only push this separate tag for subsequent releases. The [Flutter workflow](../.github/workflows/publish-flutter.yml) validates the package and uses OIDC. A normal `v*` tag does not trigger the Flutter workflow.

---

## 3. Running a Release via GitHub Actions

The first Maven Central and [pub.dev](https://pub.dev/packages/caliper_flutter/versions/1.12.1) uploads used [2606ba8](https://github.com/caliper-apm/caliper/commit/2606ba81b0fb08ff0a2cec6cb4be58fad8bb24db). The original `v1.12.1` tag predates namespace verification and still uses the old Maven group. Keep that tag for SwiftPM. Use a new version and a matching source tag for future registry releases. Recheck the Flutter trusted publisher configuration before tagging.

1. Obtain approval for the intended channels and compare the candidate source with each published artifact. Use the new manifest version without a leading `v`. Confirm the registry version is free. Re-run the local checks on the exact commit.
2. For an approved adapter preflight in [Publish Mobile SDKs](../.github/workflows/publish-sdks.yml), explicitly set `dry_run=true`, `publish_npm=true` and `publish_maven=false`. Select `verify_swiftpm` and `verify_pubdev` as appropriate. All enabled version checks must match the input. The Flutter option only validates.
3. The npm upload job requires the matching `refs/tags/v<version>`, `NPM_TOKEN` and provenance support. Pushing such a tag also starts the [server and image release](../.github/workflows/release.yml), moves the `latest` image and makes a version visible to SwiftPM. Do not create that tag merely to prepare an adapter. Coordinate a full release or review the workflow separately before proceeding.
4. The [Flutter publishing workflow](../.github/workflows/publish-flutter.yml) has its own `caliper_flutter-v<version>` tag. Confirm the intended revision, pubspec, native dependency range, trusted publisher and external host tests before an authorized push. Keep Maven disabled for an adapter-only change. If releasing Maven separately, approve its signed `USER_MANAGED` deployment in Central Portal.
5. After an approved release, download the published artifacts without private credentials. Compare the versions, digests, LICENSE and package README with the staged files. Repeat the host tests and check for new events. Update installation instructions only for confirmed channels.
