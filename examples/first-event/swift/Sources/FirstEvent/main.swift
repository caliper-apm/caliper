// macOS smoke test of the Swift SDK's actual policy request and HTTP receipt.
// Each temporary process is an isolated test install. Use a persisted ID in an app.
import Foundation
import CaliperSDK

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
defer { try? FileManager.default.removeItem(at: root) }
let config = CaliperConfig(
    endpointURL: URL(string: "http://127.0.0.1:8088")!,
    resource: ResourceIdentity(
        appID: "dev.caliper.first", env: "dev", appVersion: "1.0", buildNumber: "1",
        sdkVersion: "1.12.1", installHash: UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
        deviceModel: "SwiftPM smoke test"
    )
)
let client = CaliperIOSAgent.install(config: config, options: CaliperIOSAgentOptions(
    enableNativeCrash: false, enableFOOMDetector: false, enableWatchdog: false,
    enableMetricKit: false, enableFluencyMonitor: false, enableResourceMonitor: false,
    autoInstrumentViewControllers: false, enableThermalMonitor: false,
    enableDailyDiskAudit: false, stateDirectoryURL: root
))
CaliperIOSAgent.markFirstContentFrame()
for _ in 0..<60 {
    try await Task.sleep(nanoseconds: 250_000_000)
    if client.isCollectorEnabled("startup") {
        do {
            _ = try await client.flush()
        } catch {
            print("Delivery failed. Check ./scripts/first-event.sh on port 8088. \(error)")
            exit(1)
        }
        if client.deliveryStats().accepted > 0 { break }
    }
}
let stats = client.deliveryStats()
guard stats.accepted > 0 else {
    print("No receipt. Check scripts/first-event.sh, port 8088 and dev.caliper.first. Stats: \(stats)")
    exit(1)
}
print("Swift SDK · dev.caliper.first · dev · accepted \(stats.accepted)")
