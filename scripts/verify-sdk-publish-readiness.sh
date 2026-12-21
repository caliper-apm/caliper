#!/usr/bin/env bash
# Offline preflight check for public SDK registry publishing (P2-8a):
#   1. SwiftPM (repo root Package.swift + packages/sdk-ios standalone consumer)
#   2. Maven Central (caliper-core + gradle-plugin staged POM/sources/javadoc;
#      caliper-android release AAR when ANDROID_HOME is available)
#   3. npm (@caliper-apm/react-native tarball contents + clean consumer typecheck)
#   4. pub.dev (caliper_flutter manifest/files + dart pub publish --dry-run when Dart is installed)
#   5. Clean-Room & Secret Leak Guard
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERSION="${CALIPER_VERSION:-1.12.1}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "=== [1/5] SwiftPM root manifest & consumer check ==="
for p in packages/sdk-ios/Sources/CaliperCrashCore/include packages/sdk-ios/Sources/CaliperSDK packages/sdk-ios/Tests/CaliperSDKTests; do
  test -d "$ROOT_DIR/$p" || { echo "  [FAIL] Missing SwiftPM path $p"; exit 1; }
done
if command -v swift >/dev/null 2>&1; then
  swiftc -parse "$ROOT_DIR/Package.swift"
  echo "  [OK] Root Package.swift syntax and target paths verified"

  SWIFT_DUMP_ERR="$TMP_DIR/swift-dump.err"
  if (cd "$ROOT_DIR" && swift package dump-package >/dev/null 2>"$SWIFT_DUMP_ERR"); then
    echo "  [OK] Root Package.swift manifest resolved cleanly by SwiftPM"
    ROOT_PKG_NAME="$(basename "$ROOT_DIR")"
    SWIFT_CONSUMER="$TMP_DIR/swift-root-consumer"
    mkdir -p "$SWIFT_CONSUMER/Sources/Consumer"
    cat > "$SWIFT_CONSUMER/Package.swift" <<SWIFT
// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "RootConsumer",
    platforms: [.macOS(.v13), .iOS(.v15)],
    dependencies: [.package(path: "$ROOT_DIR")],
    targets: [
        .executableTarget(
            name: "Consumer",
            dependencies: [.product(name: "CaliperSDK", package: "$ROOT_PKG_NAME")]
        )
    ]
)
SWIFT
    cat > "$SWIFT_CONSUMER/Sources/Consumer/main.swift" <<'SWIFT'
import Foundation
import CaliperSDK
let cfg = CaliperConfig(
    endpointURL: URL(string: "https://collector.invalid")!,
    resource: ResourceIdentity(appID: "dev.caliper.root", appVersion: "1.0.0", buildNumber: "1", installHash: "0011223344556677")
)
let _ = CaliperClient(config: cfg)
print("Root SwiftPM consumer linked CaliperSDK cleanly")
SWIFT
    (cd "$SWIFT_CONSUMER" && swift run -c release Consumer)
  elif [[ -z "${CI:-}" ]] && grep -q "ManifestAPI" "$SWIFT_DUMP_ERR"; then
    echo "  [INFO] Host CommandLineTools lacks full Xcode ManifestAPI linker; root SwiftPM build executes on macOS CI (publish-sdks.yml)"
  else
    cat "$SWIFT_DUMP_ERR" >&2
    exit 1
  fi
else
  echo "  [SKIP] swift not installed on this host"
fi

echo "=== [2/5] Maven Central staging & POM check (v${VERSION}) ==="
if command -v "${GRADLE_BIN:-gradle}" >/dev/null 2>&1; then
  STAGING="$TMP_DIR/maven-staging"
  mkdir -p "$STAGING"
  (
    cd "$ROOT_DIR/packages/sdk-android"
    "${GRADLE_BIN:-gradle}" -PcaliperVersion="$VERSION" -PcaliperMavenStagingDir="$STAGING" \
      :caliper-core:test :caliper-core:publishAllPublicationsToStagingDirRepository
  )
  CORE_POM="$STAGING/io/github/caliper-apm/caliper-core/$VERSION/caliper-core-$VERSION.pom"
  test -s "$CORE_POM"
  test -s "$STAGING/io/github/caliper-apm/caliper-core/$VERSION/caliper-core-$VERSION-sources.jar"
  test -s "$STAGING/io/github/caliper-apm/caliper-core/$VERSION/caliper-core-$VERSION-javadoc.jar"
  grep -q "<name>The Apache License, Version 2.0</name>" "$CORE_POM"
  echo "  [OK] io.github.caliper-apm:caliper-core:$VERSION staged (jar + sources + javadoc + POM)"

  (
    cd "$ROOT_DIR/packages/gradle-plugin"
    "${GRADLE_BIN:-gradle}" -PcaliperVersion="$VERSION" -PcaliperMavenStagingDir="$STAGING" \
      test publishAllPublicationsToStagingDirRepository
  )
  PLUGIN_POM="$STAGING/io/github/caliper-apm/caliper-gradle-plugin/$VERSION/caliper-gradle-plugin-$VERSION.pom"
  test -s "$PLUGIN_POM"
  grep -q "<name>The Apache License, Version 2.0</name>" "$PLUGIN_POM"
  echo "  [OK] io.github.caliper-apm:caliper-gradle-plugin:$VERSION staged (jar + marker POMs + sources + javadoc)"

  ANDROID_SDK_DIR="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
  if [[ -n "$ANDROID_SDK_DIR" ]]; then
    NDK_ARGS=()
    if [[ -n "${CALIPER_NDK_VERSION:-}" ]]; then
      NDK_ARGS+=("-PcaliperNdkVersion=${CALIPER_NDK_VERSION}")
    elif [[ -d "$ANDROID_SDK_DIR/ndk" ]]; then
      INSTALLED_NDK="$(find "$ANDROID_SDK_DIR/ndk" -mindepth 1 -maxdepth 1 -type d -exec test -f '{}/source.properties' \; -print | sort -V | tail -n 1)"
      if [[ -n "$INSTALLED_NDK" ]]; then
        NDK_ARGS+=("-PcaliperNdkVersion=$(basename "$INSTALLED_NDK")")
      fi
    fi
    (
      cd "$ROOT_DIR/packages/sdk-android"
      "${GRADLE_BIN:-gradle}" -PwithAndroid=true "${NDK_ARGS[@]}" -PcaliperVersion="$VERSION" -PcaliperMavenStagingDir="$STAGING" \
        :caliper-android:publishReleasePublicationToStagingDirRepository
    )
    test -s "$STAGING/io/github/caliper-apm/caliper-android/$VERSION/caliper-android-$VERSION.aar"
    test -s "$STAGING/io/github/caliper-apm/caliper-android/$VERSION/caliper-android-$VERSION.pom"
    grep -q "<name>The Apache License, Version 2.0</name>" "$STAGING/io/github/caliper-apm/caliper-android/$VERSION/caliper-android-$VERSION.pom"
    echo "  [OK] io.github.caliper-apm:caliper-android:$VERSION staged (release AAR + sources + javadoc + POM)"
  else
    echo "  [INFO] ANDROID_HOME not set; skipped :caliper-android AAR staging (runs in CI publish-sdks.yml)"
  fi
else
  echo "  [SKIP] gradle not installed on this host"
fi

echo "=== [3/5] npm (@caliper-apm/react-native) tarball & consumer check ==="
if command -v npm >/dev/null 2>&1; then
  (
    cd "$ROOT_DIR/packages/sdk-react-native"
    node --test tests/*.test.ts
    TARBALL="$(npm pack --silent --pack-destination "$TMP_DIR")"
    echo "  [OK] Packed $TARBALL"
    tar -tzf "$TMP_DIR/$TARBALL" | grep -q 'package/README.md'
    tar -tzf "$TMP_DIR/$TARBALL" | grep -q 'package/LICENSE'
    tar -tzf "$TMP_DIR/$TARBALL" | grep -q 'package/src/index.ts'
    if tar -tzf "$TMP_DIR/$TARBALL" | grep -q 'package/tests/'; then
      echo "  [FAIL] tests/ leaked into npm tarball"
      exit 1
    fi
  )
  if [[ -x "$ROOT_DIR/console/node_modules/.bin/tsc" ]]; then
    bash "$ROOT_DIR/scripts/check-rn-consumer.sh"
  else
    echo "  [INFO] console/node_modules not installed; skipped check-rn-consumer.sh"
  fi
else
  echo "  [SKIP] npm not installed on this host"
fi

echo "=== [4/5] pub.dev (caliper_flutter) package completeness check ==="
for req in pubspec.yaml README.md CHANGELOG.md LICENSE lib/caliper_flutter.dart ios/caliper_flutter.podspec android/build.gradle; do
  test -s "$ROOT_DIR/packages/sdk-flutter/$req" || { echo "  [FAIL] Missing packages/sdk-flutter/$req"; exit 1; }
done
grep -q "^version: ${VERSION}$" "$ROOT_DIR/packages/sdk-flutter/pubspec.yaml"
grep -Fq "sdkVersion: String = \"${VERSION}\"" "$ROOT_DIR/packages/sdk-ios/Sources/CaliperSDK/CaliperModels.swift" || {
  echo "iOS ResourceIdentity.sdkVersion must match $VERSION" >&2
  exit 1
}
echo "  [OK] Required pub.dev files & version ${VERSION} verified"
if command -v dart >/dev/null 2>&1; then
  (cd "$ROOT_DIR/packages/sdk-flutter" && dart pub publish --dry-run)
else
  echo "  [INFO] dart not installed locally; dart pub publish --dry-run runs in CI publish-sdks.yml"
fi

echo "=== [5/5] Clean-Room & Secret Leak Guard ==="
bash "$ROOT_DIR/scripts/cleanroom-guard.sh"

echo "=== All SDK publish readiness checks passed for v${VERSION} ==="
