import Foundation
import XCTest
@testable import CaliperSDK

final class DeliveryTests: XCTestCase {
    private let resource = ResourceIdentity(appID: "dev.caliper.delivery", appVersion: "2",
        buildNumber: "20", installHash: "0000111122223333")

    private func makeClient() -> CaliperClient {
        CaliperClient(config: CaliperConfig(endpointURL: URL(string: "https://collector.invalid")!, resource: resource))
    }

    private func lease(_ collectors: Set<String>, cap: Int = 1) -> PolicyLease {
        PolicyLease(policyID: "test", ratePPM: 1_000_000,
            issuedAtMS: Int64(Date().timeIntervalSince1970 * 1000) - 1000,
            leaseTTLMS: 60_000, maxEvents24h: cap, enabledCollectors: collectors)
    }

    func testActionRecordsOnePairAndRespectsQuota() throws {
        let c = makeClient()
        XCTAssertNil(c.beginAction(name: "open", scene: "feed", budgetMS: 800))
        c.applyLease(lease(["custom_scene"], cap: 2))
        XCTAssertNil(c.beginAction(name: "open", scene: "feed", budgetMS: 800, experiment: "prefetch"))
        let a = try XCTUnwrap(c.beginAction(name: "open", scene: "feed", budgetMS: 800,
            experiment: "prefetch", variant: "off", deviceTier: "low", networkQuality: "weak"))
        a.firstFeedback()
        XCTAssertTrue(a.checkpoint("decode"))
        XCTAssertFalse(a.transfer(resource: "file/name", wireBytes: 1, disposition: "used"))
        XCTAssertFalse(a.transfer(resource: "image", wireBytes: 1, disposition: "used", cacheHit: true))
        XCTAssertTrue(a.transfer(resource: "image", wireBytes: 512, disposition: "after_exit", retry: true))
        XCTAssertTrue(a.finish("cancelled"))
        XCTAssertFalse(a.finish("success"))
        XCTAssertNil(c.beginAction(name: "open", scene: "feed", budgetMS: 800))
        let events = c.pendingEventsSnapshot()
        XCTAssertEqual(events.count, 2)
        let data = try JSONEncoder().encode(events)
        let rows = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let payloads = rows.compactMap { $0["payload"] as? [String: Any] }
        XCTAssertEqual(payloads.compactMap { $0["status"] as? String }, ["started", "cancelled"])
        XCTAssertEqual(Set(payloads.compactMap { $0["attempt_id"] as? String }).count, 1)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("wire_bytes"))
    }

    func testRenewalPreservesCapAndHonorsCollectors() {
        let c = makeClient()
        let payload = EventPayload.startup(StartupPayload(totalDurationMS: 400))
        c.applyLease(lease(["network"]))
        XCTAssertFalse(c.enqueue(kind: "startup", payload: payload))
        c.applyLease(lease(["startup"]))
        XCTAssertTrue(c.enqueue(kind: "startup", payload: payload))
        c.applyLease(lease(["startup"]))
        XCTAssertFalse(c.enqueue(kind: "startup", payload: payload))
        XCTAssertEqual(c.deliveryStats().denied, 2)
    }

    func testReceiptChecksAndPrivacy() throws {
        let data = Data(#"{"accepted":1,"duplicates":1,"rejected":1}"#.utf8)
        XCTAssertEqual(try IngestReceipt.parse(data, expected: 3).accepted, 1)
        XCTAssertThrowsError(try IngestReceipt.parse(data, expected: 2))
        XCTAssertThrowsError(try IngestReceipt.parse(Data(), expected: 1))
        XCTAssertEqual(CaliperConfig.safeOperation("/order/12345?secret=abc"), "/order/:id")
        XCTAssertEqual(CaliperSessionContext.sanitizeSpanAttributes(["access.token": "opaque", "route": "/list?q=private"]), ["route": "/list"])
        XCTAssertFalse(CaliperPIIScrubber.scrub("password=opaque").contains("opaque"))
    }

    func testInteractionAndSessionIsolation() throws {
        let c = makeClient()
        c.applyLease(lease(["span", "ui_action"]))
        XCTAssertFalse(c.recordAction(gesture: "tap", control: "alice@example.com"))
        XCTAssertTrue(c.recordAction(gesture: "tap", control: "checkout.submit"))
        XCTAssertTrue(try String(decoding: JSONEncoder().encode(c.pendingEventsSnapshot()), as: UTF8.self)
            .contains("ui.tap.checkout.submit"))
        _ = c.onBackground(atMS: 1)
        _ = c.onForeground(atMS: 1_800_002)
        XCTAssertTrue(c.currentBreadcrumbs().isEmpty)
    }

    func testTombstonePreservesPriorSessionAndBuild() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let config = CaliperConfig(endpointURL: URL(string: "https://collector.invalid")!,
                                   resource: resource, spoolDirectoryURL: dir)
        let c = CaliperClient(config: config)
        c.addBreadcrumb(category: "nav", message: "new-only")
        let prior = ResourceIdentity(appID: resource.appID, appVersion: "1", buildNumber: "10",
                                     installHash: resource.installHash)
        let ctx = CrashContext(session: "prior-session", resource: prior, policy: "test", rate: 1_000_000,
            crumbs: [Breadcrumb(timestampMS: 1000, category: "nav", message: "old-only")])
        try ctx.save(to: dir)
        let report = "session_id=prior-session\nexception=SIGSEGV\ntimestamp_ms=2000\nscene=checkout\n"
        try report.write(to: dir.appendingPathComponent("old.tombstone"), atomically: true, encoding: .utf8)
        XCTAssertEqual(CaliperNativeCrashReporter(directoryURL: dir).ingestPendingReports(into: c), 1)
        let files = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        let body = try String(contentsOf: XCTUnwrap(files.first { $0.path.hasSuffix(".batch.json") }), encoding: .utf8)
        XCTAssertTrue(body.contains(#""app_version":"1""#))
        XCTAssertTrue(body.contains("prior-session") && body.contains("old-only"))
        XCTAssertFalse(body.contains("new-only"))
    }

    func testLogicalCallDenominator() throws {
        let client = makeClient()
        client.applyLease(lease(["network"]))
        XCTAssertFalse(client.recordLogicalCalls([], windowDurationMS: 1000))
        XCTAssertFalse(client.recordLogicalCalls([LogicalCall(durationMS: .nan)], windowDurationMS: 1000))
        XCTAssertTrue(client.recordLogicalCalls([LogicalCall(durationMS: 200),
            LogicalCall(durationMS: 80, failure: .business)], windowDurationMS: 1000, scene: "checkout"))
        let event = try XCTUnwrap(client.pendingEventsSnapshot().first)
        XCTAssertEqual(event.kind, "network_summary")
        guard case .networkSummary(let summary) = event.payload else { return XCTFail("missing summary") }
        XCTAssertEqual(summary.failureCounts.business, 1)
        XCTAssertEqual(summary.callCount, 2)
        XCTAssertEqual(summary.durationBuckets.count, 19)
        XCTAssertEqual(summary.durationBuckets.reduce(0, +), 2)
    }

    func testSingleWatchdogIncidentUntilAcknowledgement() {
        let detected = DispatchSemaphore(value: 0)
        let recovered = DispatchSemaphore(value: 0)
        let watcher = CaliperMainThreadWatchdog(thresholdMS: 50, pollIntervalMS: 100,
            onRecovered: { duration in
                if duration >= 140 { recovered.signal() }
            }, onHangFrames: { _, _ in detected.signal() })
        watcher.start { ack in
            DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(160)) { ack() }
        }
        defer { watcher.stop() }
        XCTAssertTrue(detected.wait(timeout: .now() + 2) == .success)
        XCTAssertTrue(recovered.wait(timeout: .now() + 2) == .success)
        XCTAssertTrue(detected.wait(timeout: .now()) == .timedOut)
    }

    func testPendingBatchRetainedUntilReceipt() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let queue = CaliperDiskQueue(directoryURL: dir, maxFiles: 1)
        XCTAssertTrue(queue.enqueue(Data("one".utf8)))
        XCTAssertTrue(queue.enqueue(Data("two".utf8)))
        XCTAssertEqual(queue.evictedBatches, 1)
        let file = try XCTUnwrap(queue.pendingFiles().first)
        XCTAssertEqual(queue.count(), 1)
        XCTAssertEqual(try Data(contentsOf: file), Data("two".utf8))
        queue.acknowledge(file)
        XCTAssertEqual(queue.count(), 0)
    }
}
