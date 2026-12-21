import Foundation
import XCTest
@testable import CaliperSDK

// Intercept only this test's ephemeral session. No DNS or shared handlers.
private final class ReceiptProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        let body = url.host == "invalid.test" ? "{}" : #"{"accepted":1,"duplicates":0,"rejected":0}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

final class OfflineDeliveryTests: XCTestCase {
    private func client(in dir: URL, host: String = "receipt.test") -> CaliperClient {
        let session = URLSessionConfiguration.ephemeral
        session.protocolClasses = [ReceiptProtocol.self]
        let c = CaliperClient(config: CaliperConfig(
            endpointURL: URL(string: "https://\(host)")!,
            resource: ResourceIdentity(appID: "dev.caliper.first", appVersion: "1", buildNumber: "1",
                                       installHash: "0000111122223333"),
            spoolDirectoryURL: dir
        ), session: URLSession(configuration: session))
        c.applyLease(PolicyLease(policyID: "test", ratePPM: 1_000_000,
            issuedAtMS: Int64(Date().timeIntervalSince1970 * 1000) - 100,
            leaseTTLMS: 60_000, maxEvents24h: 10, enabledCollectors: ["startup"]))
        return c
    }

    func testCorruptLocalFilesDoNotBlockExistingAndNewEvents() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let disk = CaliperDiskQueue(directoryURL: dir)
        XCTAssertTrue(disk.enqueue(Data("{".utf8)))
        XCTAssertTrue(disk.enqueue(Data(#"{"events":[]}"#.utf8)))
        let old = client(in: dir)
        old.recordFirstStartup(StartupPayload(totalDurationMS: 112))
        old.spoolPendingEventsForCrash()
        XCTAssertEqual(disk.count(), 3)
        let active = client(in: dir)
        active.recordFirstStartup(StartupPayload(totalDurationMS: 93))
        let accepted = try await active.flush()
        XCTAssertEqual(accepted, 2)
        XCTAssertEqual(active.deliveryStats().accepted, 2)
        XCTAssertEqual(active.deliveryStats().corruptBatches, 2)
        XCTAssertEqual(active.deliveryStats().invalidReceipts, 0)
        XCTAssertEqual(disk.count(), 0)
    }

    func testInvalidServerReceiptKeepsOfflineAndCurrentBatchesForRetry() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let disk = CaliperDiskQueue(directoryURL: dir)
        let c = client(in: dir, host: "invalid.test")
        c.recordFirstStartup(StartupPayload(totalDurationMS: 101))
        c.spoolPendingEventsForCrash()
        c.recordFirstStartup(StartupPayload(totalDurationMS: 108))
        do {
            _ = try await c.flush()
            XCTFail("Malformed receipt must fail")
        } catch {
            XCTAssertEqual(c.deliveryStats().invalidReceipts, 1)
            XCTAssertEqual(c.deliveryStats().corruptBatches, 0)
        }
        XCTAssertEqual(disk.count(), 2)
        let recovered = try await client(in: dir).flush()
        XCTAssertEqual(recovered, 2)
        XCTAssertEqual(disk.count(), 0)
    }
}
