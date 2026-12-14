#!/usr/bin/env bash
# A separate Swift package uses the public CaliperSDK product, without @testable imports.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
ln -s "$root/packages/sdk-ios" sdk-ios
cat > Package.swift <<'SWIFT'
// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "Consumer", platforms: [.macOS(.v13), .iOS(.v15)],
    dependencies: [.package(path: "sdk-ios")],
    targets: [.executableTarget(name: "Consumer",
        dependencies: [.product(name: "CaliperSDK", package: "sdk-ios")])])
SWIFT
mkdir -p Sources/Consumer
cat > Sources/Consumer/main.swift <<'SWIFT'
import Foundation
import CaliperSDK
let config = CaliperConfig(endpointURL: URL(string: "https://collector.invalid")!,
    resource: ResourceIdentity(appID: "dev.caliper.consumer", appVersion: "1",
        buildNumber: "10", installHash: "0000111122223333"))
let client = CaliperClient(config: config)
let options = CaliperIOSAgentOptions(automaticallyRefreshPolicy: false)
precondition(!options.automaticallyRefreshPolicy)
precondition(!client.recordLogicalCalls([LogicalCall(durationMS: 100)], windowDurationMS: 500))
print("Swift client initialized, missing policy denied the sample")
SWIFT
swift run -c release Consumer
