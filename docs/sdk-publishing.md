# Publishing Caliper Mobile SDKs to Public Registries

This runbook documents the minimal, reproducible release pipeline (`P2-8a`) for distributing Caliper APM's four mobile SDK ecosystems:

| Platform | Registry | Package / Coordinate | Source Directory |
|---|---|---|---|
| **iOS (Swift)** | Swift Package Manager (GitHub Tag) + optional CocoaPods Trunk | `https://github.com/caliper-apm/caliper.git` (`CaliperSDK`) | Root [`Package.swift`](../Package.swift) & [`packages/sdk-ios/`](../packages/sdk-ios) |
| **Android (Kotlin + NDK)** | Maven Central Portal (`central.sonatype.com`) | `io.caliper.apm:caliper-core`, `io.caliper.apm:caliper-android`, `io.caliper.apm:caliper-gradle-plugin` | [`packages/sdk-android/`](../packages/sdk-android) & [`packages/gradle-plugin/`](../packages/gradle-plugin) |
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
Once `v1.12.0` (or later) is pushed, iOS consumers immediately add:
```swift
dependencies: [
    .package(url: "https://github.com/caliper-apm/caliper.git", from: "1.12.0"),
]
```
*(Optional CocoaPods Trunk)*: Update `s.source` in `packages/sdk-ios/CaliperSDK.podspec` to `:git => 'https://github.com/caliper-apm/caliper.git', :tag => "v#{s.version}"` and run `pod trunk push packages/sdk-ios/CaliperSDK.podspec`.

### B. Maven Central Portal (`io.caliper.apm`)
1. Register at https://central.sonatype.com/ and verify ownership of the `io.caliper.apm` namespace (DNS TXT record on `caliper-apm.io` or verified GitHub org namespace `io.github.caliper-apm` if preferred).
2. Generate an ASCII-armored GPG signing key and publish the public key to `keys.openpgp.org` / `keyserver.ubuntu.com`.
3. Add these GitHub Actions repository secrets:
   - `CENTRAL_PORTAL_USERNAME` / `CENTRAL_PORTAL_PASSWORD` (Central Portal user token)
   - `CALIPER_SIGNING_KEY` (ASCII-armored private key) & `CALIPER_SIGNING_PASSWORD`

### C. npm (`@caliper-apm/react-native`)
1. Create the `@caliper-apm` organization on https://www.npmjs.com/ (free for public packages).
2. Generate a Granular Access Token with publish permission to `@caliper-apm/react-native` and store it as GitHub Actions secret `NPM_TOKEN`.

### D. pub.dev (`caliper_flutter`)
1. Publish the initial version once interactively (`cd packages/sdk-flutter && dart pub publish`) to claim `caliper_flutter` under your verified publisher.
2. Enable **Automated publishing from GitHub Actions** in pub.dev package Admin settings for `caliper-apm/caliper` (uses GitHub OIDC `id-token: write` — no long-lived token required).

---

## 3. Running a Release via GitHub Actions

Use [`.github/workflows/publish-sdks.yml`](../.github/workflows/publish-sdks.yml) from the GitHub Actions tab:

1. **First run with `dry_run = true`** (default) and `version = 1.12.0` to validate SwiftPM, Maven bundle staging + checksums, `npm pack --dry-run`, and `dart pub publish --dry-run`.
2. **Re-run with `dry_run = false`** for the registries whose credentials/publishers are configured.
3. For Maven Central (`publishingType=USER_MANAGED`), review the uploaded deployment in the Sonatype Central Portal UI and click **Publish** (or switch to `AUTOMATIC` once verified).
