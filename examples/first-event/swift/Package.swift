// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FirstEvent",
    platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/caliper-apm/caliper.git", exact: "1.12.1")],
    targets: [
        .executableTarget(name: "FirstEvent", dependencies: [
            .product(name: "CaliperSDK", package: "caliper")
        ]),
        .executableTarget(name: "HeapProbe", dependencies: [
            .product(name: "CaliperSDK", package: "caliper")
        ])
    ]
)
