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
        .package(path: "../../../sdk-ios"),
    ],
    targets: [
        .target(
            name: "caliper_flutter",
            dependencies: [
                .product(name: "CaliperSDK", package: "sdk-ios"),
            ],
            path: "../Classes"
        ),
    ]
)
