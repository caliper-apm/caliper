#!/usr/bin/env bash
# Exercise the construction path used by React Native on Apple platforms.
# Swift's default arguments do not implement Objective-C's -init.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
ln -s "$root/packages/sdk-ios" sdk-ios
mkdir -p Sources/Registration/include Sources/Probe
cp "${RN_PACKAGE_DIR:-$root/packages/sdk-react-native}/ios/CaliperReactNativeBridge.swift" Sources/Probe/
cat >Package.swift <<'SWIFT'
// swift-tools-version: 5.10
import PackageDescription
let package = Package(
    name: "BridgeRegression", platforms: [.macOS(.v13)],
    dependencies: [.package(path: "sdk-ios")],
    targets: [
        .target(name: "Registration"),
        .executableTarget(name: "Probe", dependencies: [
            "Registration", .product(name: "CaliperSDK", package: "sdk-ios")
        ])
    ])
SWIFT
cat >Sources/Registration/include/Registration.h <<'OBJC'
#import <Foundation/Foundation.h>
FOUNDATION_EXPORT id _Nullable createRegisteredBridge(void);
OBJC
cat >Sources/Registration/Registration.m <<'OBJC'
#import "Registration.h"
id createRegisteredBridge(void) {
    Class cls = NSClassFromString(@"CaliperReactNativeBridge");
    return [[cls alloc] init];
}
OBJC
cat >Sources/Probe/main.swift <<'SWIFT'
import Foundation
import Registration

guard let bridge = createRegisteredBridge() as? CaliperReactNativeBridge else {
    fatalError("Could not construct the registered bridge")
}
let selectors = ["setScene:", "addBreadcrumb:message:", "notifyFirstFrameReady:",
                 "enqueueEvent:scene:windowId:payloadJson:", "flush"]
for selector in selectors {
    precondition(bridge.responds(to: NSSelectorFromString(selector)), selector)
}
precondition(!CaliperReactNativeBridge.requiresMainQueueSetup())
_ = CaliperReactNativeBridge(client: nil)
print("Objective-C bridge construction and all \(selectors.count) exported methods passed")
SWIFT
swift run "$@" Probe
