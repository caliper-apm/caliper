#!/usr/bin/env python3
"""Check the adapter/native version split and locally packed files, without uploading."""
import argparse
import json
import os
from pathlib import Path
import tarfile

PACKAGES = Path(__file__).resolve().parents[1] / "packages"
RN = PACKAGES / "sdk-react-native"
FLUTTER = PACKAGES / "sdk-flutter"


def require(condition, message):
    if not condition:
        raise SystemExit(f"[FAIL] {message}")


def declaration(path, expected):
    # Compare whole declarations, ignoring indentation and column alignment.
    lines = {" ".join(line.split()) for line in path.read_text().splitlines()}
    require(expected in lines, f"{path.name} should contain {expected!r}")


def check_archive(archive, root, prefix, patterns):
    # Never extract an untrusted archive. Require an exact, duplicate-free file set.
    expected = {}
    for pattern in patterns:
        files = [p for p in root.glob(pattern) if p.is_file()]
        require(files, f"Missing source {root.name}/{pattern}")
        for path in files:
            expected[prefix + path.relative_to(root).as_posix()] = path
    with tarfile.open(archive, "r:gz") as package:
        for item in package:
            path = expected.pop(item.name, None)
            require(item.isfile() and path, f"Unexpected or duplicate entry {item.name}")
            require(0 < item.size == path.stat().st_size, f"Size mismatch for {item.name}")
            require(package.extractfile(item).read() == path.read_bytes(), f"Contents differ for {item.name}")
    require(not expected, f"Missing archive entries {sorted(expected)}")
    print(f"[OK] {archive.name} matches the local sources, including LICENSE")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rn-tarball", type=Path)
    parser.add_argument("--flutter-archive", type=Path, help="Local review archive rooted at pubspec.yaml")
    args = parser.parse_args()
    native = os.environ.get("CALIPER_VERSION") or "1.12.1"
    rn = os.environ.get("CALIPER_RN_VERSION") or "1.12.2"
    flutter = os.environ.get("CALIPER_FLUTTER_VERSION") or "1.12.2"
    manifest = json.loads((RN / "package.json").read_text())
    require(manifest["name"] == "@caliper-apm/react-native" and manifest["version"] == rn,
            f"Expected @caliper-apm/react-native {rn}")
    declaration(PACKAGES / "sdk-ios/Sources/CaliperSDK/CaliperModels.swift",
                f'sdkVersion: String = "{native}",')
    declaration(PACKAGES / "sdk-android/caliper-core/src/main/kotlin/io/caliper/apm/CaliperRuntime.kt",
                f'val sdkVersion: String = "{native}",')

    plugin = "ios/caliper_flutter/Sources/caliper_flutter/"
    kotlin = "android/src/main/kotlin/io/caliper/apm/flutter/CaliperFlutterPlugin.kt"
    declaration(FLUTTER / "pubspec.yaml", "name: caliper_flutter")
    declaration(FLUTTER / "pubspec.yaml", f"version: {flutter}")
    declaration(FLUTTER / "android/build.gradle", f"version '{flutter}'")
    declaration(FLUTTER / "android/build.gradle", f"api 'io.github.caliper-apm:caliper-android:{native}'")
    declaration(FLUTTER / kotlin, f'const val SDK_VERSION = "{flutter}"')
    declaration(FLUTTER / "ios/caliper_flutter.podspec", f"s.version = '{flutter}'")
    declaration(FLUTTER / "ios/caliper_flutter.podspec", f"s.dependency 'CaliperSDK', '~> {native}'")
    declaration(FLUTTER / (plugin + "CaliperFlutterPlugin.swift"), f'public static let sdkVersion = "{flutter}"')
    swift = FLUTTER / "ios/caliper_flutter/Package.swift"
    declaration(swift, f'.package(url: "https://github.com/caliper-apm/caliper.git", from: "{native}"),')
    declaration(swift, '.package(name: "FlutterFramework", path: "../FlutterFramework"),')
    declaration(swift, '.product(name: "FlutterFramework", package: "FlutterFramework"),')
    declaration(swift, '.product(name: "CaliperSDK", package: "caliper"),')
    declaration(swift, 'resources: [.process("PrivacyInfo.xcprivacy")]')
    print(f"[OK] Native {native}, React Native {rn}, Flutter {flutter}")

    common = ["README.md", "CHANGELOG.md", "LICENSE"]
    if args.rn_tarball:
        check_archive(args.rn_tarball, RN, "package/", common + [
            "package.json", "src/index.ts", "src/**/*.ts",
            "android/src/main/kotlin/io/caliper/apm/rn/CaliperReactNativeBridge.kt",
            "ios/CaliperReactNativeBridge.swift", "ios/CaliperReactNativeBridge.m",
        ])
    if args.flutter_archive:
        check_archive(args.flutter_archive, FLUTTER, "", common + [
            "pubspec.yaml", "lib/caliper_flutter.dart", "lib/**/*.dart", "example/main.dart",
            "test/**/*.dart", "test/fixtures/contract-vectors.json",
            "android/build.gradle", "android/consumer-rules.pro", kotlin,
            "ios/caliper_flutter.podspec", "ios/caliper_flutter/Package.swift",
            plugin + "CaliperFlutterPlugin.swift", plugin + "PrivacyInfo.xcprivacy",
        ])


if __name__ == "__main__":
    main()
