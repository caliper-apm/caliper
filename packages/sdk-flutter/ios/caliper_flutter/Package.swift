// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "caliper_flutter",
    platforms: [
        .iOS(.v15),
    ],
    products: [
        .library(
            name: "caliper-flutter",
            targets: ["caliper_flutter"]
        ),
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework"),
        .package(url: "https://github.com/caliper-apm/caliper.git", from: "1.12.1"),
    ],
    targets: [
        .target(
            name: "caliper_flutter",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                .product(name: "CaliperSDK", package: "caliper"),
            ],
            path: "Sources/caliper_flutter",
            resources: [.process("PrivacyInfo.xcprivacy")]
        ),
    ]
)
