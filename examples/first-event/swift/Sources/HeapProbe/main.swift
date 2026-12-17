// Local example. Replace the two synthetic summaries with sanitized output from a probe.
// No heap dump, object value, or user input is needed.
import Foundation
import CaliperSDK

struct CacheSummary {
    let allocatedKiB: Double
    let retainedKiB: Double
    let cacheKiB: Double
    let imageCount: Int64
    let path: [String]?
}

let endpoint = URL(string: "http://127.0.0.1:8088")!
let appID = "dev.caliper.first"
let scene = "image_grid"
let install = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()

func send(_ summary: CacheSummary, version: String, build: String) async throws {
    let client = CaliperClient(config: CaliperConfig(
        endpointURL: endpoint,
        resource: ResourceIdentity(
            appID: appID, env: "dev", appVersion: version, buildNumber: build,
            sdkVersion: "1.12.1", installHash: install, deviceModel: "SwiftPM heap example"
        )
    ))
    // One explicitly opted-in local sample per build. In an app, use the managed
    // client and enable heap_snapshot in the app's collector policy.
    client.applyLease(PolicyLease(
        policyID: "local-heap-example", ratePPM: 1_000_000,
        issuedAtMS: Int64(Date().timeIntervalSince1970 * 1000), leaseTTLMS: 60_000,
        maxEvents24h: 1, enabledCollectors: ["heap_snapshot"]
    ))
    let queued = CaliperExternalProbeBridge.ingestExternalHeapSnapshot(
        client: client, triggerReason: "manual",
        totalAllocatedKiB: summary.allocatedKiB, totalRetainedKiB: summary.retainedKiB,
        dominators: [HeapDominator(
            className: "ImageCache", instanceCount: summary.imageCount,
            retainedKiB: summary.cacheKiB, retainerPath: summary.path
        )],
        scene: scene, bypassSampling: false
    )
    guard queued, try await client.flush() == 1, client.deliveryStats().accepted == 1 else {
        throw URLError(.badServerResponse)
    }
    print("Heap snapshot · \(version) · accepted 1")
}

// Check the same comparison and path that the console will display.
struct Report: Decodable {
    struct Change: Decodable {
        let class_name: String
        let delta_mib: Double
        let suspect: Bool
        let candidate_retainer_path: [String]?
    }
    let dominator_diffs: [Change]
}

do {
    let path = ["AppRoot", "GridController", "ImageCache"]
    try await send(CacheSummary(allocatedKiB: 96 * 1024, retainedKiB: 48 * 1024,
                                cacheKiB: 8 * 1024, imageCount: 32, path: nil), version: "1.0", build: "1")
    try await send(CacheSummary(allocatedKiB: 128 * 1024, retainedKiB: 72 * 1024,
                                cacheKiB: 32 * 1024, imageCount: 128, path: path), version: "1.1", build: "2")

    var request = URLRequest(url: endpoint.appendingPathComponent("v1/diagnostics/heap/compare"))
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = try JSONEncoder().encode([
        "app_id": appID, "env": "dev", "platform": "ios", "scene": scene,
        "baseline_version": "1.0", "candidate_version": "1.1"
    ])
    let (data, response) = try await URLSession.shared.data(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200,
          let change = try JSONDecoder().decode(Report.self, from: data)
              .dominator_diffs.first(where: { $0.class_name == "ImageCache" }),
          change.delta_mib == 24, change.suspect, change.candidate_retainer_path == path else {
        print("Unexpected ImageCache comparison. Check the two versions and the image_grid scene.")
        throw URLError(.badServerResponse)
    }
    print("ImageCache +\(change.delta_mib) MiB · \(path.joined(separator: " → "))")
    print("\(endpoint)/?setup=\(appID)&env=dev&platform=ios&tab=diagnostics")
} catch {
    print("HeapProbe failed. Start a clean collector with ./scripts/first-event.sh on port 8088. \(error)")
    exit(1)
}
