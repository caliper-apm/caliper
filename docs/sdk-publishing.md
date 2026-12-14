# Publishing Caliper Mobile SDKs to Public Registries

This runbook documents the minimal, reproducible release pipeline (`P2-8a`) for distributing Caliper APM's four mobile SDK ecosystems:

| Platform | Registry | Package / Coordinate | Source Directory |
|---|---|---|---|
| **iOS (Swift)** | Swift Package Manager (GitHub Tag) + optional CocoaPods Trunk | `https://github.com/caliper-apm/caliper.git` (`CaliperSDK`) | Root [`Package.swift`](../Package.swift) & [`packages/sdk-ios/`](../packages/sdk-ios) |
| **Android (Kotlin + NDK)** | Maven Central Portal (`central.sonatype.com`) | `io.github.caliper-apm:caliper-core`, `io.github.caliper-apm:caliper-android`, `io.github.caliper-apm:caliper-gradle-plugin` | [`packages/sdk-android/`](../packages/sdk-android) & [`packages/gradle-plugin/`](../packages/gradle-plugin) |
| **React Native (TS)** | npm (`npmjs.com`) | `@caliper-apm/react-native` | [`packages/sdk-react-native/`](../packages/sdk-react-native) |
| **Flutter (Dart)** | pub.dev (`pub.dev`) | `caliper_flutter` | [`packages/sdk-flutter/`](../packages/sdk-flutter) |

---

## 1. Local Offline Preflight (Zero Credentials Required)

Before cutting a tag or triggering CI, verify all four package layouts locally:

```bash
./scripts/verify-sdk-publish-readiness.sh
```

This checks:
1. Root `Package.swift` parsing and a clean-room external SwiftPM consumer linking `CaliperSDK`.
2. Maven Central POM, `-sources.jar`, and `-javadoc.jar` staging for `caliper-core` and `gradle-plugin` (plus `caliper-android` release AAR when `ANDROID_HOME` is configured).
3. `@caliper-apm/react-native` unit tests, `npm pack` tarball allowlist (`README.md`, `LICENSE`, `src/`, zero `tests/` leakage), and strict consumer typecheck.
4. `caliper_flutter` pub.dev required metadata (`pubspec.yaml`, `README.md`, `CHANGELOG.md`, `LICENSE`) and `dart pub publish --dry-run` (when Dart is installed).
5. `./scripts/cleanroom-guard.sh`.

---

## 2. One-Time Registry Account & Namespace Setup

### A. SwiftPM (Zero External Account Needed)
SwiftPM resolves packages directly from GitHub tags using the repository root [`Package.swift`](../Package.swift).
The first tag with a root manifest is `v1.12.1`. Add the following dependency in a Swift package.
```swift
dependencies: [
    .package(url: "https://github.com/caliper-apm/caliper.git", from: "1.12.1"),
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
3. Enable [automated publishing](https://dart.dev/tools/pub/automated-publishing) in the pub.dev package Admin tab for `caliper-apm/caliper` and the tag pattern `caliper_flutter-v{{version}}`. Only push this separate tag for subsequent releases. The [Flutter workflow](../.github/workflows/publish-flutter.yml) validates the package and uses OIDC. A normal `v*` tag only releases the server, container and Swift package.

---

## 3. Running a Release via GitHub Actions

The first Maven Central and [pub.dev](https://pub.dev/packages/caliper_flutter/versions/1.12.1) uploads used [2606ba8](https://github.com/caliper-apm/caliper/commit/2606ba81b0fb08ff0a2cec6cb4be58fad8bb24db). The original `v1.12.1` tag predates namespace verification and still uses the old Maven group. Keep that tag for SwiftPM. Use a new version and a matching source tag for future registry releases. The Flutter package already trusts `caliper-apm/caliper` pushes matching `caliper_flutter-v{{version}}`.

1. Run [Publish Mobile SDKs](../.github/workflows/publish-sdks.yml) on the candidate commit with `dry_run = true` and `version = 1.12.1`. Check all four jobs. The version must match the npm and Flutter manifests.
2. After tagging, target the matching release tag (`gh workflow run publish-sdks.yml --ref "v$VERSION" -f version="$VERSION"`). For a live upload select `dry_run = false` and **only** the configured npm or Maven destinations. The Flutter checkbox always performs validation only.
3. For Maven Central (`publishingType=USER_MANAGED`), review and publish the signed deployment in Central Portal. Verify public availability and build a fresh consumer before announcing any registry package.
