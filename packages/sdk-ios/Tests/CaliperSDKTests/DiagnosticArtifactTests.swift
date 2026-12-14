import Foundation
import XCTest
#if canImport(ImageIO)
import ImageIO
#endif
@testable import CaliperSDK

private final class ArtifactMockURLProtocol: URLProtocol, @unchecked Sendable {
    struct RecordedRequest: Sendable {
        let method: String
        let path: String
        let contentType: String?
        let contentEncoding: String?
        let apiKey: String?
        let body: Data
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var recorded: [RecordedRequest] = []
    nonisolated(unsafe) private static var handler: (@Sendable (URLRequest, Data) -> (Int, Data))?

    static func reset(handler next: @escaping @Sendable (URLRequest, Data) -> (Int, Data)) {
        lock.lock()
        recorded.removeAll()
        handler = next
        lock.unlock()
    }

    static func snapshot() -> [RecordedRequest] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var bodyData = request.httpBody ?? Data()
        if bodyData.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buf, maxLength: buf.count)
                if n > 0 {
                    bodyData.append(buf, count: n)
                } else {
                    break
                }
            }
            stream.close()
        }

        let entry = RecordedRequest(
            method: request.httpMethod ?? "GET",
            path: request.url?.path ?? "",
            contentType: request.value(forHTTPHeaderField: "Content-Type"),
            contentEncoding: request.value(forHTTPHeaderField: "Content-Encoding"),
            apiKey: request.value(forHTTPHeaderField: "X-Caliper-Key"),
            body: bodyData
        )
        Self.lock.lock()
        Self.recorded.append(entry)
        let activeHandler = Self.handler
        Self.lock.unlock()

        let (status, respBody) = activeHandler?(request, bodyData) ?? (200, Data())
        let response = HTTPURLResponse(
            url: request.url ?? URL(string: "http://127.0.0.1")!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: respBody)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class DiagnosticArtifactTests: XCTestCase {
    private var tempDir: URL!

    override func setUp() {
        super.setUp()
        CaliperIOSAgent.resetForTesting()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("caliper-m4b-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        CaliperIOSAgent.resetForTesting()
        if let dir = tempDir {
            try? FileManager.default.removeItem(at: dir)
        }
        super.tearDown()
    }

    private func makeLease(collectors: Set<String>) -> PolicyLease {
        PolicyLease(
            policyID: "pol-m4b",
            ratePPM: 1_000_000,
            issuedAtMS: Int64(Date().timeIntervalSince1970 * 1000) - 60_000,
            leaseTTLMS: 3_600_000,
            maxEvents24h: 1000,
            enabledCollectors: collectors
        )
    }

    private func makeClient(
        spoolDir: URL? = nil,
        session: URLSession = .shared,
        apiKey: String? = "test-api-key"
    ) -> CaliperClient {
        CaliperClient(
            config: CaliperConfig(
                endpointURL: URL(string: "http://127.0.0.1:18080")!,
                apiKey: apiKey,
                resource: ResourceIdentity(
                    appID: "dev.caliper.demo",
                    appVersion: "1.12.0",
                    buildNumber: "1120",
                    installHash: "0123456789abcdef"
                ),
                spoolDirectoryURL: spoolDir
            ),
            session: session
        )
    }

    private func makeMockSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.protocolClasses = [ArtifactMockURLProtocol.self]
        return URLSession(configuration: cfg)
    }

    func testDefaultOffOptionAndRemotePolicyGate() {
        let defaultOpts = CaliperIOSAgentOptions()
        XCTAssertFalse(defaultOpts.enableCrashDiagnosticArtifacts)

        let client = makeClient(spoolDir: tempDir.appendingPathComponent("spool"))
        XCTAssertFalse(client.isCollectorEnabled("diagnostic_artifact"))

        let sampleJSON = Data("{\"ok\":true}".utf8)
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "layout_snapshot",
            triggerEventID: "evt-crash-0001",
            triggerKind: "crash",
            contentType: "application/json",
            data: sampleJSON
        ))

        client.applyLease(makeLease(collectors: ["crash", "anr", "startup"]))
        XCTAssertFalse(client.isCollectorEnabled("diagnostic_artifact"))
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "layout_snapshot",
            triggerEventID: "evt-crash-0001",
            triggerKind: "crash",
            contentType: "application/json",
            data: sampleJSON
        ))

        client.applyLease(makeLease(collectors: ["crash", "anr", "diagnostic_artifact"]))
        XCTAssertTrue(client.isCollectorEnabled("diagnostic_artifact"))
        let artID = client.recordMaskedArtifact(
            artifactType: "layout_snapshot",
            triggerEventID: "evt-crash-0001",
            triggerKind: "crash",
            contentType: "application/json",
            data: sampleJSON
        )
        XCTAssertNotNil(artID)
        XCTAssertEqual(client.pendingArtifactCount(), 1)

        // Agent option OFF must block capture even when remote lease enables diagnostic_artifact.
        let agentCfg = CaliperConfig(
            endpointURL: URL(string: "http://127.0.0.1:18080")!,
            resource: ResourceIdentity(
                appID: "dev.caliper.demo",
                appVersion: "1.12.0",
                buildNumber: "1120",
                installHash: "0123456789abcdef"
            )
        )
        let offClient = CaliperIOSAgent.install(
            config: agentCfg,
            options: CaliperIOSAgentOptions(
                automaticallyRefreshPolicy: false,
                enableNativeCrash: false,
                enableFOOMDetector: false,
                enableWatchdog: false,
                enableMetricKit: false,
                enableFluencyMonitor: false,
                enableResourceMonitor: false,
                autoInstrumentViewControllers: false,
                enableThermalMonitor: false,
                enableDailyDiskAudit: false,
                stateDirectoryURL: tempDir.appendingPathComponent("agent-off")
            )
        )
        offClient.applyLease(makeLease(collectors: ["crash", "diagnostic_artifact"]))
        let blockedByOption = CaliperIOSAgent.captureMaskedArtifactForTrigger(
            triggerEventID: "evt-crash-0002",
            triggerKind: "crash"
        )
        XCTAssertNil(blockedByOption.layoutEventID)
        XCTAssertNil(blockedByOption.screenshotEventID)

        // Agent option ON + remote lease missing diagnostic_artifact must still be blocked.
        CaliperIOSAgent.resetForTesting()
        let onClient = CaliperIOSAgent.install(
            config: agentCfg,
            options: CaliperIOSAgentOptions(
                automaticallyRefreshPolicy: false,
                enableNativeCrash: false,
                enableFOOMDetector: false,
                enableWatchdog: false,
                enableMetricKit: false,
                enableFluencyMonitor: false,
                enableResourceMonitor: false,
                autoInstrumentViewControllers: false,
                enableThermalMonitor: false,
                enableDailyDiskAudit: false,
                stateDirectoryURL: tempDir.appendingPathComponent("agent-on"),
                enableCrashDiagnosticArtifacts: true
            )
        )
        onClient.applyLease(makeLease(collectors: ["crash", "anr"]))
        let blockedByPolicy = CaliperIOSAgent.captureMaskedArtifactForTrigger(
            triggerEventID: "evt-crash-0003",
            triggerKind: "crash"
        )
        XCTAssertNil(blockedByPolicy.layoutEventID)
        XCTAssertNil(blockedByPolicy.screenshotEventID)

        // Both agent option ON and remote lease enabling diagnostic_artifact -> captures both artifacts!
        onClient.applyLease(makeLease(collectors: ["crash", "anr", "diagnostic_artifact"]))
        let allowed = CaliperIOSAgent.captureMaskedArtifactForTrigger(
            triggerEventID: "evt-crash-0004",
            triggerKind: "crash"
        )
        XCTAssertNotNil(allowed.layoutEventID)
        XCTAssertNotNil(allowed.screenshotEventID)
        XCTAssertEqual(onClient.pendingArtifactCount(), 2)
    }

    func testZeroPIILayoutSnapshotSchemaSensitiveMaskingAndBounds() throws {
        // Sensitive class detection
        for cls in [
            "UILabel", "UITextField", "UITextView", "UIImageView",
            "WKWebView", "UIWebView", "UIButton", "SwiftUI.Text",
            "CustomInputBox", "SecureField", "HeaderLabel", "AvatarImage", "WebViewHost",
        ] {
            XCTAssertTrue(CaliperDiagnosticArtifactBuilder.isSensitiveViewClass(cls), "Expected sensitive: \(cls)")
        }
        for cls in ["UIWindow", "UIView", "UICollectionView", "UIStackView", "UIScrollView"] {
            XCTAssertFalse(CaliperDiagnosticArtifactBuilder.isSensitiveViewClass(cls), "Expected container: \(cls)")
        }

        // Depth pruning (> 12 levels)
        var deepNode = CaliperLayoutNode(className: "UILabel", id: "leaf_label", bounds: [10, 10, 100, 30], masked: false)
        for idx in stride(from: 19, through: 1, by: -1) {
            deepNode = CaliperLayoutNode(className: "UIView", id: "lvl_\(idx)", bounds: [0, 0, 390, 844], children: [deepNode])
        }
        let prunedDeep = CaliperDiagnosticArtifactBuilder.sanitizeTree(deepNode)
        XCTAssertEqual(treeDepth(prunedDeep), CaliperDiagnosticArtifactBuilder.maxDepth)

        // Node count pruning (> 128 nodes)
        let manyChildren = (0..<200).map { i in
            CaliperLayoutNode(className: "UILabel", id: "item_\(i)", bounds: [0, i * 4, 300, i * 4 + 3], masked: false)
        }
        let wideRoot = CaliperLayoutNode(className: "UIWindow", id: "root", bounds: [0, 0, 390, 844], children: manyChildren)
        let prunedWide = CaliperDiagnosticArtifactBuilder.sanitizeTree(wideRoot)
        XCTAssertEqual(nodeCount(prunedWide), CaliperDiagnosticArtifactBuilder.maxNodes)

        // PII scrubbing + 64-char id cap + forced masked=true on sensitive views
        let longID = "user alice@example.com Bearer secret_jwt_token_999999 " + String(repeating: "x", count: 80)
        let root = CaliperLayoutNode(
            className: "UIWindow",
            id: "root_window",
            bounds: [0, 0, 390, 844],
            children: [
                CaliperLayoutNode(className: "UILabel", id: longID, bounds: [16, 48, 374, 88], masked: false),
                CaliperLayoutNode(className: "UIImageView", id: "hero_avatar", bounds: [16, 100, 120, 204], masked: nil),
            ]
        )
        guard let jsonData = CaliperDiagnosticArtifactBuilder.encodeLayoutSnapshotJSON(
            screen: "CheckoutScreen",
            viewportWidth: 390,
            viewportHeight: 844,
            root: root
        ) else {
            XCTFail("encodeLayoutSnapshotJSON returned nil")
            return
        }

        let jsonStr = String(decoding: jsonData, as: UTF8.self)
        XCTAssertFalse(jsonStr.contains("alice@example.com"))
        XCTAssertFalse(jsonStr.contains("secret_jwt_token_999999"))

        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: jsonData) as? [String: Any])
        XCTAssertEqual(obj["schema"] as? String, "caliper.layout_snapshot.v1")
        XCTAssertEqual(obj["masked"] as? Bool, true)
        XCTAssertEqual(obj["pii_mode"] as? String, "zero_text_zero_image")
        XCTAssertEqual(obj["screen"] as? String, "CheckoutScreen")
        let vp = try XCTUnwrap(obj["viewport"] as? [String: Any])
        XCTAssertEqual(vp["width"] as? Int, 390)
        XCTAssertEqual(vp["height"] as? Int, 844)

        let rootObj = try XCTUnwrap(obj["root"] as? [String: Any])
        let children = try XCTUnwrap(rootObj["children"] as? [[String: Any]])
        XCTAssertEqual(children.count, 2)
        XCTAssertEqual(children[0]["class"] as? String, "UILabel")
        XCTAssertEqual(children[0]["masked"] as? Bool, true)
        let scrubbedID = try XCTUnwrap(children[0]["id"] as? String)
        XCTAssertLessThanOrEqual(scrubbedID.count, 64)
        XCTAssertTrue(scrubbedID.contains("[REDACTED_EMAIL]"))
        XCTAssertEqual(children[1]["class"] as? String, "UIImageView")
        XCTAssertEqual(children[1]["masked"] as? Bool, true)
    }

    func testRenderMaskedWireframePNGValidRFC2083AndDecodable() throws {
        let root = CaliperLayoutNode(
            className: "UIWindow",
            id: "main_win",
            bounds: [0, 0, 390, 844],
            children: [
                CaliperLayoutNode(className: "UILabel", id: "nav_title", bounds: [20, 52, 220, 82]),
                CaliperLayoutNode(className: "UIImageView", id: "banner_img", bounds: [16, 100, 374, 340]),
                CaliperLayoutNode(className: "UITextField", id: "email_field", bounds: [16, 360, 374, 410]),
                CaliperLayoutNode(className: "UIButton", id: "pay_btn", bounds: [16, 740, 374, 796]),
            ]
        )

        let rendered = try XCTUnwrap(CaliperDiagnosticArtifactBuilder.renderMaskedWireframePNG(
            viewportWidth: 390,
            viewportHeight: 844,
            root: root,
            targetWidth: 240
        ))
        XCTAssertEqual(rendered.widthPx, 240)
        XCTAssertEqual(rendered.heightPx, 519)
        XCTAssertLessThan(rendered.data.count, 64 * 1024)

        // Verify 8-byte PNG signature
        let expectedSig: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        XCTAssertEqual(Array(rendered.data.prefix(8)), expectedSig)

        // Walk PNG chunks: IHDR, IDAT, IEND
        var offset = 8
        var seenTypes: [String] = []
        let bytes = [UInt8](rendered.data)
        while offset + 12 <= bytes.count {
            let chunkLen = Int(
                (UInt32(bytes[offset]) << 24)
                | (UInt32(bytes[offset + 1]) << 16)
                | (UInt32(bytes[offset + 2]) << 8)
                | UInt32(bytes[offset + 3])
            )
            let chunkType = String(decoding: bytes[(offset + 4)..<(offset + 8)], as: UTF8.self)
            seenTypes.append(chunkType)
            let dataStart = offset + 8
            let dataEnd = dataStart + chunkLen
            XCTAssertLessThanOrEqual(dataEnd + 4, bytes.count)
            if chunkType == "IHDR" {
                XCTAssertEqual(chunkLen, 13)
                let w = Int(
                    (UInt32(bytes[dataStart]) << 24)
                    | (UInt32(bytes[dataStart + 1]) << 16)
                    | (UInt32(bytes[dataStart + 2]) << 8)
                    | UInt32(bytes[dataStart + 3])
                )
                let h = Int(
                    (UInt32(bytes[dataStart + 4]) << 24)
                    | (UInt32(bytes[dataStart + 5]) << 16)
                    | (UInt32(bytes[dataStart + 6]) << 8)
                    | UInt32(bytes[dataStart + 7])
                )
                XCTAssertEqual(w, rendered.widthPx)
                XCTAssertEqual(h, rendered.heightPx)
            }
            offset = dataEnd + 4
        }
        XCTAssertEqual(offset, bytes.count)
        XCTAssertEqual(seenTypes, ["IHDR", "IDAT", "IEND"])

        #if canImport(ImageIO)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(rendered.data as CFData, nil))
        let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(cgImage.width, rendered.widthPx)
        XCTAssertEqual(cgImage.height, rendered.heightPx)
        #endif
    }

    func testRecordMaskedArtifactValidation2MiBLimitAndCodableRoundTrip() throws {
        let client = makeClient(spoolDir: tempDir.appendingPathComponent("spool"))
        client.applyLease(makeLease(collectors: ["diagnostic_artifact"]))

        let tiny = Data([0x01, 0x02, 0x03])
        // Empty rejected
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "screenshot", triggerEventID: "evt-crash-1001", triggerKind: "crash",
            contentType: "image/png", data: Data()
        ))
        // > 2 MiB rejected
        let oversized = Data(repeating: 0xAB, count: CaliperDiagnosticArtifactBuilder.maxArtifactBytes + 1)
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "screenshot", triggerEventID: "evt-crash-1001", triggerKind: "crash",
            contentType: "image/png", data: oversized
        ))
        // Invalid artifact type
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "video", triggerEventID: "evt-crash-1001", triggerKind: "crash",
            contentType: "image/png", data: tiny
        ))
        // Mismatched content type
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "screenshot", triggerEventID: "evt-crash-1001", triggerKind: "crash",
            contentType: "application/json", data: tiny
        ))
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "layout_snapshot", triggerEventID: "evt-crash-1001", triggerKind: "crash",
            contentType: "image/png", data: tiny
        ))
        // Invalid trigger kind
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "screenshot", triggerEventID: "evt-crash-1001", triggerKind: "fluency_window",
            contentType: "image/png", data: tiny
        ))
        // Short trigger_event_id
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "screenshot", triggerEventID: "short", triggerKind: "crash",
            contentType: "image/png", data: tiny
        ))
        // Huge dimensions
        XCTAssertNil(client.recordMaskedArtifact(
            artifactType: "screenshot", triggerEventID: "evt-crash-1001", triggerKind: "crash",
            contentType: "image/png", data: tiny, widthPx: 9000, heightPx: 100
        ))

        // Valid payload & round-trip
        let jsonBody = Data("{\"schema\":\"caliper.layout_snapshot.v1\",\"masked\":true}".utf8)
        let eventID = try XCTUnwrap(client.recordMaskedArtifact(
            artifactType: "layout_snapshot",
            triggerEventID: "evt-anr-2026",
            triggerKind: "anr",
            contentType: "application/json",
            data: jsonBody,
            widthPx: 390,
            heightPx: 844,
            scene: "Feed"
        ))
        let events = client.pendingEventsSnapshot()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].eventID, eventID)
        XCTAssertEqual(events[0].kind, "diagnostic_artifact")

        let encoded = try JSONEncoder().encode(events[0])
        let decoded = try JSONDecoder().decode(TelemetryEvent.self, from: encoded)
        guard case .diagnosticArtifact(let payload) = decoded.payload else {
            XCTFail("Expected .diagnosticArtifact payload")
            return
        }
        XCTAssertEqual(payload.artifactType, "layout_snapshot")
        XCTAssertEqual(payload.triggerEventID, "evt-anr-2026")
        XCTAssertEqual(payload.triggerKind, "anr")
        XCTAssertEqual(payload.contentType, "application/json")
        XCTAssertEqual(payload.sizeBytes, Int64(jsonBody.count))
        XCTAssertEqual(payload.sha256, CaliperDiagnosticArtifactBuilder.sha256Hex(jsonBody))
        XCTAssertEqual(payload.sha256.count, 64)
        XCTAssertTrue(payload.masked)
        XCTAssertEqual(payload.widthPx, 390)
        XCTAssertEqual(payload.heightPx, 844)
    }

    func testArtifactSpoolTraversalGuardFIFOEvictionAndFlushUploadLifecycle() async throws {
        // 1. Spool path traversal guard & max-8 eviction
        let spool = CaliperArtifactSpool(directoryURL: tempDir.appendingPathComponent("spool-unit"), maxEntries: 8)
        XCTAssertFalse(spool.save(eventID: "../evil-0001", contentType: "image/png", data: Data([1, 2, 3])))
        XCTAssertFalse(spool.save(eventID: "nested/id001", contentType: "image/png", data: Data([1, 2, 3])))
        XCTAssertFalse(spool.save(eventID: "short", contentType: "image/png", data: Data([1, 2, 3])))
        for idx in 1...10 {
            let id = String(format: "evt-art-%04d", idx)
            XCTAssertTrue(spool.save(eventID: id, contentType: "application/json", data: Data("{\"i\":\(idx)}".utf8)))
        }
        XCTAssertEqual(spool.count(), 8)
        let loaded = spool.loadAll().map(\.eventID)
        XCTAssertEqual(loaded, (3...10).map { String(format: "evt-art-%04d", $0) })

        // 2. Flush lifecycle: 200 -> cleaned up; 400 -> cleaned up; 503 -> retained then retried!
        let clientSpoolDir = tempDir.appendingPathComponent("client-spool")
        let client = makeClient(spoolDir: clientSpoolDir, session: makeMockSession(), apiKey: "secret-k")
        client.applyLease(makeLease(collectors: ["diagnostic_artifact"]))

        let payloadData = Data("{\"schema\":\"caliper.layout_snapshot.v1\",\"masked\":true}".utf8)
        let art200 = try XCTUnwrap(client.recordMaskedArtifact(
            artifactType: "layout_snapshot",
            triggerEventID: "evt-crash-3001",
            triggerKind: "crash",
            contentType: "application/json",
            data: payloadData
        ))

        ArtifactMockURLProtocol.reset { req, _ in
            let p = req.url?.path ?? ""
            if p.hasSuffix("/v1/ingest") { return (202, Data(#"{"accepted":1,"duplicates":0,"rejected":0}"#.utf8)) }
            if p.contains(art200) { return (200, Data()) }
            return (404, Data())
        }
        let sent1 = try await client.flush()
        XCTAssertEqual(sent1, 1)
        XCTAssertEqual(client.pendingArtifactCount(), 0)

        let reqs1 = ArtifactMockURLProtocol.snapshot()
        XCTAssertEqual(reqs1.count, 2)
        XCTAssertTrue(reqs1[0].path.hasSuffix("/v1/ingest"))
        XCTAssertTrue(reqs1[1].path.hasSuffix("/v1/diagnostics/artifacts/\(art200)/upload"))
        XCTAssertEqual(reqs1[1].contentType, "application/json")
        XCTAssertEqual(reqs1[1].contentEncoding, "gzip")
        XCTAssertEqual(reqs1[1].apiKey, "secret-k")
        XCTAssertEqual(Array(reqs1[1].body.prefix(2)), [0x1F, 0x8B])

        // 4xx permanent error cleans up spool
        let art400 = try XCTUnwrap(client.recordMaskedArtifact(
            artifactType: "layout_snapshot",
            triggerEventID: "evt-crash-3002",
            triggerKind: "crash",
            contentType: "application/json",
            data: payloadData
        ))
        ArtifactMockURLProtocol.reset { req, _ in
            let p = req.url?.path ?? ""
            if p.hasSuffix("/v1/ingest") { return (202, Data(#"{"accepted":1,"duplicates":0,"rejected":0}"#.utf8)) }
            if p.contains(art400) { return (400, Data()) }
            return (200, Data())
        }
        _ = try await client.flush()
        XCTAssertEqual(client.pendingArtifactCount(), 0)

        // 5xx transient error retains artifact on disk and succeeds on retry flush
        let art503 = try XCTUnwrap(client.recordMaskedArtifact(
            artifactType: "layout_snapshot",
            triggerEventID: "evt-crash-3003",
            triggerKind: "crash",
            contentType: "application/json",
            data: payloadData
        ))
        ArtifactMockURLProtocol.reset { req, _ in
            let p = req.url?.path ?? ""
            if p.hasSuffix("/v1/ingest") { return (202, Data(#"{"accepted":1,"duplicates":0,"rejected":0}"#.utf8)) }
            if p.contains(art503) { return (503, Data()) }
            return (200, Data())
        }
        _ = try await client.flush()
        XCTAssertEqual(client.pendingArtifactCount(), 1)

        ArtifactMockURLProtocol.reset { _, _ in (200, Data()) }
        _ = try await client.flush()
        XCTAssertEqual(client.pendingArtifactCount(), 0)
    }

    func testNSExceptionTriggerEventIDCorrelation() throws {
        let crashDir = tempDir.appendingPathComponent("crash-corr", isDirectory: true)
        try FileManager.default.createDirectory(at: crashDir, withIntermediateDirectories: true)

        let triggerID = "evt-nsex-12345678"
        try triggerID.write(
            to: crashDir.appendingPathComponent("last_nsexception_event_id.txt"),
            atomically: true,
            encoding: .utf8
        )
        let tombstone = """
        mechanism=nsexception
        exception=NSRangeException
        reason=index 5 beyond bounds [0 .. 2]
        code=0
        fault_addr=0x0
        timestamp_ms=1700000000000
        scene=Checkout
        """
        try tombstone.write(
            to: crashDir.appendingPathComponent("crash-001.tombstone"),
            atomically: true,
            encoding: .utf8
        )

        let client = makeClient(spoolDir: tempDir.appendingPathComponent("corr-spool"))
        let reporter = CaliperNativeCrashReporter(directoryURL: crashDir)
        let ingested = reporter.ingestPendingReports(into: client)
        XCTAssertEqual(ingested, 1)

        let events = client.pendingEventsSnapshot()
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].kind, "crash")
        XCTAssertEqual(events[0].eventID, triggerID)
    }

    private func treeDepth(_ node: CaliperLayoutNode) -> Int {
        guard let children = node.children, !children.isEmpty else { return 1 }
        return 1 + (children.map(treeDepth).max() ?? 0)
    }

    private func nodeCount(_ node: CaliperLayoutNode) -> Int {
        1 + (node.children?.reduce(0) { $0 + nodeCount($1) } ?? 0)
    }
}
