// swift-tools-version: 5.10
// Root Swift Package manifest so iOS apps can depend directly on:
//   .package(url: "https://github.com/caliper-apm/caliper.git", from: "1.12.1")
// The nested packages/sdk-ios/Package.swift remains intact for standalone subpackage builds.
import PackageDescription

let package = Package(
    name: "CaliperSDK",
    platforms: [
        .iOS(.v15),
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "CaliperSDK",
            targets: ["CaliperSDK"]
        ),
    ],
    targets: [
        .target(
            name: "CaliperCrashCore",
            dependencies: [],
            path: "packages/sdk-ios/Sources/CaliperCrashCore",
            publicHeadersPath: "include"
        ),
        .target(
            name: "CaliperSDK",
            dependencies: ["CaliperCrashCore"],
            path: "packages/sdk-ios/Sources/CaliperSDK",
            resources: [.process("PrivacyInfo.xcprivacy")]
        ),
        .testTarget(
            name: "CaliperSDKTests",
            dependencies: ["CaliperSDK"],
            path: "packages/sdk-ios/Tests/CaliperSDKTests"
        ),
    ]
)
