import CaliperSDK
import SwiftUI

@main
struct FirstEventApp: App {
    #if DEBUG && targetEnvironment(simulator)
    // This isolated demo treats repeat launches as one synthetic installation.
    // A real app should generate and persist its own random, per-install identifier.
    private let client = CaliperIOSAgent.install(config: CaliperConfig(
        endpointURL: URL(string: "http://127.0.0.1:8088")!,
        resource: ResourceIdentity(
            appID: "dev.caliper.first", env: "dev", appVersion: "1.0",
            buildNumber: "1", installHash: "00112233445566778899aabbccddeeff",
            deviceModel: "iOS Simulator"
        )
    ), options: CaliperIOSAgentOptions(
        enableNativeCrash: false, enableFOOMDetector: false, enableWatchdog: false,
        enableMetricKit: false, enableFluencyMonitor: false, enableResourceMonitor: false,
        autoInstrumentViewControllers: false, enableThermalMonitor: false,
        enableDailyDiskAudit: false,
        stateDirectoryURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    ))
    #endif

    var body: some Scene {
        WindowGroup {
            #if DEBUG && targetEnvironment(simulator)
            ReceiptView(client: client)
            #else
            Text("Open the Debug scheme on an iOS Simulator to send a local event.")
            #endif
        }
    }
}

private struct ReceiptView: View {
    let client: CaliperClient
    @State private var status = "Waiting for policy"
    @State private var detail = "Start ./scripts/first-event.sh on your Mac."
    @State private var accepted = false
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Label("CALIPER   /   iOS", systemImage: "waveform.path.ecg")
                .font(.subheadline.bold()).foregroundColor(.teal)
            Spacer()
            Image(systemName: accepted ? "checkmark.circle.fill" : failed ? "exclamationmark.triangle" : "clock")
                .font(.system(size: 54)).foregroundColor(failed ? .orange : .teal)
            Text(status).font(.largeTitle.bold())
            Text(detail).font(.body).foregroundColor(.secondary)
            Spacer()
            VStack(alignment: .leading, spacing: 8) {
                Text("dev.caliper.first").font(.headline)
                Text("startup  ·  dev  ·  127.0.0.1:8088").font(.footnote.monospaced())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(18).background(.teal.opacity(0.09), in: RoundedRectangle(cornerRadius: 16))
        }
        .padding(28)
        .task { await verify() }
    }

    @MainActor private func verify() async {
        NSLog("CaliperFirstEvent · view appeared")
        CaliperIOSAgent.markFirstContentFrame()
        for _ in 0..<200 {
            if Task.isCancelled { return }
            let stats = client.deliveryStats()
            if stats.accepted > 0 {
                NSLog("CaliperFirstEvent · received %ld", stats.accepted)
                status = "Startup received"
                detail = "The local collector accepted the event. Open the iOS link printed in your terminal."
                accepted = true
                return
            }
            if stats.rejected > 0 || stats.invalidReceipts > 0 {
                NSLog("CaliperFirstEvent · rejected %ld, invalid %ld", stats.rejected, stats.invalidReceipts)
                status = "Check the receipt"
                detail = "The collector rejected the event or returned an invalid receipt. Check its logs."
                failed = true
                return
            }
            if client.isCollectorEnabled("startup") {
                status = "Sending startup"
                detail = "Waiting for an ingestion receipt."
                do { _ = try await client.flush() } catch {
                    NSLog("CaliperFirstEvent · upload failed (%ld)", (error as NSError).code)
                    break
                }
            }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        if !Task.isCancelled {
            let stats = client.deliveryStats()
            NSLog("CaliperFirstEvent · refresh failures %ld, dropped %ld", stats.refreshFailures, stats.dropped)
            status = "No receipt yet"
            detail = "Check port 8088 and the dev.caliper.first policy. Restart the app after starting the collector."
            failed = true
        }
    }
}
