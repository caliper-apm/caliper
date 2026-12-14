import XCTest
@testable import CaliperSDK

private struct SessionContextFixtureRoot: Decodable {
    struct BreadcrumbRaw: Decodable {
        let timestamp_ms: Int64
        let category: String
        let message: String
    }

    struct BreadcrumbAttachCase: Decodable {
        let name: String
        let count: Int
        let category: String
        let message_repeat_unit: String
        let message_repeat_count: Int
        let expected_kept: Int
        let expected_json_bytes: Int
        let expected_first_timestamp_ms: Int64
    }

    struct BreadcrumbCapacityCase: Decodable {
        let appends: Int
        let capacity: Int
        let expected_first_timestamp_ms: Int64
        let expected_kept: Int
    }

    struct BreadcrumbNormalizationCase: Decodable {
        let input: BreadcrumbRaw
        let expected: BreadcrumbRaw
        let expected_category_len: Int
        let expected_message_len: Int
    }

    struct LaunchTypeCase: Decodable {
        let first_foreground_in_process: Bool
        let ui_retained: Bool
        let expected: String
        let expected_cold_start: Bool
    }

    struct SessionStep: Decodable {
        let event: String
        let t_ms: Int64
    }

    struct SessionRotationCase: Decodable {
        let name: String
        let steps: [SessionStep]
        let expected_session_index: [Int]
    }

    struct SpanAttributeSanitizeCase: Decodable {
        let name: String
        let input: [String: String]
        let expected: [String: String]
    }

    struct SessionContextSection: Decodable {
        let breadcrumb_attach_budget_bytes: Int
        let breadcrumb_attach_cases: [BreadcrumbAttachCase]
        let breadcrumb_capacity: BreadcrumbCapacityCase
        let breadcrumb_normalization_cases: [BreadcrumbNormalizationCase]
        let launch_type_cases: [LaunchTypeCase]
        let session_inactivity_timeout_ms: Int64
        let session_rotation_cases: [SessionRotationCase]
        let span_attribute_sanitize_cases: [SpanAttributeSanitizeCase]
    }

    let session_context: SessionContextSection
}

final class SessionContextContractTests: XCTestCase {
    private func loadSessionContextFixture() throws -> SessionContextFixtureRoot.SessionContextSection {
        let testFile = URL(fileURLWithPath: #filePath)
        // packages/sdk-ios/Tests/CaliperSDKTests/SessionContextContractTests.swift -> packages/sdk-core/fixtures/contract-vectors.json
        let fixtureURL = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("sdk-core/fixtures/contract-vectors.json")
        let data = try Data(contentsOf: fixtureURL)
        return try JSONDecoder().decode(SessionContextFixtureRoot.self, from: data).session_context
    }

    private func makeActiveClient(sessionManager: CaliperSessionManager = CaliperSessionManager()) -> CaliperClient {
        let client = CaliperClient(
            config: CaliperConfig(
                endpointURL: URL(string: "http://127.0.0.1:18080")!,
                resource: ResourceIdentity(
                    appID: "dev.caliper.demo",
                    appVersion: "1.12.0",
                    buildNumber: "1120",
                    installHash: "0123456789abcdef"
                )
            ),
            sessionManager: sessionManager
        )
        client.applyLease(PolicyLease(
            policyID: "pol-m2",
            ratePPM: 1_000_000,
            issuedAtMS: Int64(Date().timeIntervalSince1970 * 1000) - 60_000,
            leaseTTLMS: 3_600_000,
            maxEvents24h: 1000,
            enabledCollectors: ["startup", "crash", "anr", "abnormal_exit", "screen_load", "span"]
        ))
        return client
    }

    func testGoldenSessionRotationVectors() throws {
        let sc = try loadSessionContextFixture()
        XCTAssertEqual(CaliperSessionManager.defaultInactivityTimeoutMS, sc.session_inactivity_timeout_ms)

        for tc in sc.session_rotation_cases {
            let mgr = CaliperSessionManager(inactivityTimeoutMS: sc.session_inactivity_timeout_ms)
            var seenIDs: [String] = []
            var actualIndices: [Int] = []

            for step in tc.steps {
                let sid: String
                switch step.event {
                case "process_start":
                    sid = mgr.onProcessStart(atMS: step.t_ms)
                case "background":
                    sid = mgr.onBackground(atMS: step.t_ms)
                case "foreground":
                    sid = mgr.onForeground(atMS: step.t_ms)
                default:
                    XCTFail("Unknown session rotation step event: \(step.event)")
                    return
                }
                XCTAssertTrue(
                    CaliperSessionContext.isValidLowercaseUUIDv4(sid),
                    "\(tc.name): session_id must be lowercase UUIDv4, got \(sid)"
                )
                XCTAssertTrue(CaliperSessionContext.isValidSessionID(sid))
                if let idx = seenIDs.firstIndex(of: sid) {
                    actualIndices.append(idx)
                } else {
                    actualIndices.append(seenIDs.count)
                    seenIDs.append(sid)
                }
            }
            XCTAssertEqual(actualIndices, tc.expected_session_index, tc.name)
        }
    }

    func testGoldenLaunchTypeVectors() throws {
        let sc = try loadSessionContextFixture()
        for tc in sc.launch_type_cases {
            let got = CaliperLaunchType.classify(
                firstForegroundInProcess: tc.first_foreground_in_process,
                uiRetained: tc.ui_retained
            )
            XCTAssertEqual(got.rawValue, tc.expected)
            XCTAssertEqual(got.isColdStart, tc.expected_cold_start)
        }
    }

    func testGoldenBreadcrumbNormalizationAndCapacityVectors() throws {
        let sc = try loadSessionContextFixture()

        for tc in sc.breadcrumb_normalization_cases {
            let normalized = CaliperSessionContext.normalizeBreadcrumb(Breadcrumb(
                timestampMS: tc.input.timestamp_ms,
                category: tc.input.category,
                message: tc.input.message
            ))
            XCTAssertEqual(normalized.timestampMS, tc.expected.timestamp_ms)
            XCTAssertEqual(normalized.category, tc.expected.category)
            XCTAssertEqual(normalized.message, tc.expected.message)
            XCTAssertEqual(normalized.category.utf8.count, tc.expected_category_len)
            XCTAssertEqual(normalized.message.utf8.count, tc.expected_message_len)
        }

        var ring = BreadcrumbRingBuffer(capacity: sc.breadcrumb_capacity.capacity)
        for i in 1...sc.breadcrumb_capacity.appends {
            ring.append(Breadcrumb(timestampMS: Int64(i), category: "log", message: "m\(i)"))
        }
        let snap = ring.snapshot()
        XCTAssertEqual(snap.count, sc.breadcrumb_capacity.expected_kept)
        XCTAssertEqual(snap.first?.timestampMS, sc.breadcrumb_capacity.expected_first_timestamp_ms)
        XCTAssertEqual(snap.last?.timestampMS, Int64(sc.breadcrumb_capacity.appends))
    }

    func testGoldenBreadcrumbAttachAllEightVectors() throws {
        let sc = try loadSessionContextFixture()
        XCTAssertEqual(CaliperSessionContext.maxBreadcrumbsAttachBytes, sc.breadcrumb_attach_budget_bytes)
        XCTAssertEqual(sc.breadcrumb_attach_cases.count, 8)

        let baseTS: Int64 = 1_763_540_000_000
        for tc in sc.breadcrumb_attach_cases {
            let msg = String(repeating: tc.message_repeat_unit, count: tc.message_repeat_count)
            var ring = BreadcrumbRingBuffer(capacity: CaliperSessionContext.maxBreadcrumbsCapacity)
            for i in 1...tc.count {
                ring.append(Breadcrumb(
                    timestampMS: baseTS + Int64(i),
                    category: tc.category,
                    message: msg
                ))
            }
            let attached = ring.attachSnapshot(maxBytes: sc.breadcrumb_attach_budget_bytes)
            let byteCount = CaliperSessionContext.goJSONArrayByteCount(for: attached)

            XCTAssertEqual(attached.count, tc.expected_kept, "\(tc.name): kept mismatch")
            XCTAssertEqual(byteCount, tc.expected_json_bytes, "\(tc.name): byte count mismatch")
            XCTAssertLessThanOrEqual(byteCount, sc.breadcrumb_attach_budget_bytes, tc.name)
            XCTAssertEqual(attached.first?.timestampMS, tc.expected_first_timestamp_ms, "\(tc.name): first ts mismatch")
            // Chronological order check
            for j in 1..<attached.count {
                XCTAssertLessThan(attached[j - 1].timestampMS, attached[j].timestampMS, tc.name)
            }
        }
    }

    func testGoldenSpanAttributeSanitizeVectors() throws {
        let sc = try loadSessionContextFixture()
        for tc in sc.span_attribute_sanitize_cases {
            let got = CaliperSessionContext.sanitizeSpanAttributes(tc.input)
            XCTAssertEqual(got, tc.expected, tc.name)
        }
    }

    func testSessionIDEncodedInBatchEnvelopeAndRotatedAfterTimeout() throws {
        let mgr = CaliperSessionManager(inactivityTimeoutMS: 1_800_000)
        let firstSession = mgr.onProcessStart(atMS: 0)
        let client = makeActiveClient(sessionManager: mgr)

        XCTAssertTrue(client.recordScreenLoad(screenName: "home", ttidMS: 42.0, result: "success"))
        _ = mgr.onBackground(atMS: 10_000)
        let rotatedSession = mgr.onForeground(atMS: 1_810_000)
        XCTAssertNotEqual(firstSession, rotatedSession)
        XCTAssertTrue(client.recordScreenLoad(screenName: "settings", ttidMS: 18.0, result: "success"))

        let events = client.pendingEventsSnapshot()
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].sessionID, firstSession)
        XCTAssertEqual(events[1].sessionID, rotatedSession)

        let envelope = BatchEnvelope(
            sentAtMS: Int64(Date().timeIntervalSince1970 * 1000),
            resource: client.configuration.resource,
            events: events
        )
        let data = try JSONEncoder().encode(envelope)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let rawEvents = try XCTUnwrap(json["events"] as? [[String: Any]])
        XCTAssertEqual(rawEvents[0]["session_id"] as? String, firstSession)
        XCTAssertEqual(rawEvents[1]["session_id"] as? String, rotatedSession)
    }

    func testBreadcrumbAttachmentToStabilityEventsAndPIIScrubbing() throws {
        let client = makeActiveClient()
        client.addBreadcrumb(category: "", message: "contact alice@example.com with Bearer secret_tok_99")
        client.addBreadcrumb(category: "navigation", message: "opened checkout")

        let current = client.currentBreadcrumbs()
        XCTAssertEqual(current.count, 2)
        XCTAssertEqual(current[0].category, "custom")
        XCTAssertFalse(current[0].message.contains("alice@example.com"))
        XCTAssertFalse(current[0].message.contains("secret_tok_99"))
        XCTAssertTrue(current[0].message.contains("[REDACTED_EMAIL]"))
        XCTAssertTrue(current[0].message.contains("[REDACTED_TOKEN]"))

        XCTAssertTrue(client.enqueue(
            kind: "crash",
            payload: .stability(StabilityPayload(
                fingerprint: "ios-test-crash",
                title: "Test Crash",
                fatal: true,
                frames: []
            )),
            bypassSampling: true
        ))
        let events = client.pendingEventsSnapshot()
        XCTAssertEqual(events.count, 1)
        if case .stability(let st) = events[0].payload {
            XCTAssertEqual(st.breadcrumbs?.count, 2)
            XCTAssertEqual(st.breadcrumbs?.last?.message, "opened checkout")
        } else {
            XCTFail("Expected stability payload")
        }
    }

    func testWarmHotColdLaunchEmissionViaIOSAgent() throws {
        let stateDir = FileManager.default.temporaryDirectory.appendingPathComponent("caliper-m2-launch-\(UUID().uuidString)")
        defer {
            CaliperIOSAgent.resetForTesting()
            try? FileManager.default.removeItem(at: stateDir)
        }

        let cfg = CaliperConfig(
            endpointURL: URL(string: "http://127.0.0.1:18080")!,
            resource: ResourceIdentity(
                appID: "dev.caliper.demo",
                appVersion: "1.12.0",
                buildNumber: "1120",
                installHash: "0123456789abcdef"
            )
        )
        let client = CaliperIOSAgent.install(
            config: cfg,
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
                stateDirectoryURL: stateDir
            )
        )
        client.applyLease(PolicyLease(
            policyID: "pol-launch",
            ratePPM: 1_000_000,
            issuedAtMS: Int64(Date().timeIntervalSince1970 * 1000) - 60_000,
            leaseTTLMS: 3_600_000,
            maxEvents24h: 100,
            enabledCollectors: ["startup"]
        ))

        let initialSession = try XCTUnwrap(CaliperIOSAgent.currentSessionID())
        XCTAssertTrue(CaliperSessionContext.isValidLowercaseUUIDv4(initialSession))

        // 1. Cold start
        CaliperIOSAgent.markFirstContentFrame(runtimeInitMS: 5.0)
        // 2. Short background -> Hot start (UI retained)
        CaliperIOSAgent.markDidEnterBackground(atMonoMS: 10_000)
        CaliperIOSAgent.markWillEnterForeground(uiRetained: true, atMonoMS: 20_000)
        CaliperIOSAgent.markForegroundFrameRendered(atMonoMS: 20_085)
        // 3. Long background (>= 30m) + scene disconnected -> Warm start + rotated session
        CaliperIOSAgent.markDidEnterBackground(atMonoMS: 30_000)
        CaliperIOSAgent.markSceneDisconnected()
        CaliperIOSAgent.markWillEnterForeground(atMonoMS: 1_830_000)
        CaliperIOSAgent.markForegroundFrameRendered(atMonoMS: 1_830_240)

        let rotatedSession = try XCTUnwrap(CaliperIOSAgent.currentSessionID())
        XCTAssertNotEqual(initialSession, rotatedSession)

        let events = client.pendingEventsSnapshot()
        XCTAssertEqual(events.count, 3)

        if case .startup(let cold) = events[0].payload {
            XCTAssertTrue(cold.coldStart)
            XCTAssertEqual(cold.launchType, "cold")
            XCTAssertEqual(events[0].sessionID, initialSession)
        } else { XCTFail("Expected cold startup") }

        if case .startup(let hot) = events[1].payload {
            XCTAssertFalse(hot.coldStart)
            XCTAssertEqual(hot.launchType, "hot")
            XCTAssertEqual(hot.totalDurationMS, 85.0, accuracy: 0.01)
            XCTAssertEqual(events[1].sessionID, initialSession)
        } else { XCTFail("Expected hot startup") }

        if case .startup(let warm) = events[2].payload {
            XCTAssertFalse(warm.coldStart)
            XCTAssertEqual(warm.launchType, "warm")
            XCTAssertEqual(warm.totalDurationMS, 240.0, accuracy: 0.01)
            XCTAssertEqual(events[2].sessionID, rotatedSession)
        } else { XCTFail("Expected warm startup") }
    }

    func testScreenLoadTrackerLifecycleAndCodableSnakeCase() throws {
        final class FakeClock: @unchecked Sendable {
            private let lock = NSLock()
            var monoMS: Int64 = 1_000
            var wallMS: Int64 = 1_763_540_000_000
            func nowMono() -> Int64 { lock.lock(); defer { lock.unlock() }; return monoMS }
            func nowWall() -> Int64 { lock.lock(); defer { lock.unlock() }; return wallMS }
            func advance(_ delta: Int64) { lock.lock(); monoMS += delta; wallMS += delta; lock.unlock() }
        }
        final class Collector: @unchecked Sendable {
            private let lock = NSLock()
            var items: [ScreenLoadPayload] = []
            func append(_ p: ScreenLoadPayload) { lock.lock(); items.append(p); lock.unlock() }
            func snapshot() -> [ScreenLoadPayload] { lock.lock(); defer { lock.unlock() }; return items }
        }

        let clock = FakeClock()
        let collector = Collector()
        let tracker = CaliperScreenLoadTracker(
            timeoutMS: 30_000,
            monotonicClockMS: { clock.nowMono() },
            wallClockMS: { clock.nowWall() },
            scheduleTimers: false,
            onEmit: { payload, _, _ in collector.append(payload) }
        )

        // 1. TTID-only success
        let h1 = tracker.start(screenName: "home_feed")
        clock.advance(120)
        let p1 = h1.markFirstFrame()
        XCTAssertEqual(p1, ScreenLoadPayload(screenName: "home_feed", ttidMS: 120, ttfdMS: nil, result: "success"))
        // Idempotent second call
        XCTAssertNil(h1.reportFullyDrawn())

        // 2. TTID + optional TTFD
        let h2 = tracker.start(screenName: "checkout", waitForFullDisplay: true)
        clock.advance(95)
        XCTAssertNil(h2.markFirstFrame())
        clock.advance(210)
        let p2 = h2.reportFullyDrawn()
        XCTAssertEqual(p2, ScreenLoadPayload(screenName: "checkout", ttidMS: 95, ttfdMS: 305, result: "success"))

        // 3. Aborted before first frame
        let h3 = tracker.start(screenName: "detail")
        clock.advance(40)
        let p3 = h3.abort()
        XCTAssertEqual(p3, ScreenLoadPayload(screenName: "detail", ttidMS: nil, ttfdMS: nil, result: "aborted"))

        // 4. 30 s timeout without first frame
        _ = tracker.start(screenName: "slow_page")
        clock.advance(30_000)
        let timedOut = tracker.evaluateTimeouts()
        XCTAssertEqual(timedOut, [ScreenLoadPayload(screenName: "slow_page", ttidMS: nil, ttfdMS: nil, result: "timeout")])

        // 5. First frame drawn while waiting for TTFD, then timeout -> emits TTID-only success (never imputes TTFD)
        let h5 = tracker.start(screenName: "partial_page", waitForFullDisplay: true)
        clock.advance(150)
        XCTAssertNil(h5.markFirstFrame())
        clock.advance(29_850)
        let partialOut = tracker.evaluateTimeouts()
        XCTAssertEqual(partialOut, [ScreenLoadPayload(screenName: "partial_page", ttidMS: 150, ttfdMS: nil, result: "success")])

        XCTAssertEqual(collector.snapshot().count, 5)

        // Codable snake_case JSON + EventPayload.screenLoad round-trip
        let payload = ScreenLoadPayload(screenName: "checkout", ttidMS: 95.5, ttfdMS: 305.0, result: "success")
        let encoded = try JSONEncoder().encode(EventPayload.screenLoad(payload))
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(dict["screen_name"] as? String, "checkout")
        XCTAssertEqual(dict["ttid_ms"] as? Double, 95.5)
        XCTAssertEqual(dict["ttfd_ms"] as? Double, 305.0)
        XCTAssertEqual(dict["result"] as? String, "success")

        let decoded = try JSONDecoder().decode(EventPayload.self, from: encoded)
        if case .screenLoad(let roundTripped) = decoded {
            XCTAssertEqual(roundTripped, payload)
        } else {
            XCTFail("Expected .screenLoad case")
        }
    }

    func testGenericSpanParentChildCheckpointsAndCodableSnakeCase() throws {
        final class FakeClock: @unchecked Sendable {
            private let lock = NSLock()
            var monoMS: Int64 = 5_000
            var wallMS: Int64 = 1_763_540_000_000
            func nowMono() -> Int64 { lock.lock(); defer { lock.unlock() }; return monoMS }
            func nowWall() -> Int64 { lock.lock(); defer { lock.unlock() }; return wallMS }
            func advance(_ delta: Int64) { lock.lock(); monoMS += delta; wallMS += delta; lock.unlock() }
        }

        let clock = FakeClock()
        let root = CaliperSpan(
            name: "checkout_flow",
            attributes: [
                "Bad Key": "dropped",
                "x-y": "dropped",
                "cart.items": "3",
                "payment.provider": "card",
            ],
            monotonicClockMS: { clock.nowMono() },
            wallClockMS: { clock.nowWall() }
        )

        XCTAssertTrue(CaliperSessionContext.isValidTraceID(root.traceID))
        XCTAssertTrue(CaliperSessionContext.isValidSpanID(root.spanID))
        XCTAssertNil(root.parentSpanID)

        clock.advance(25)
        root.addCheckpoint("validated")
        // Out-of-range offsets must clamp into [0, duration_ms]
        root.addCheckpoint("negative_clamped", offsetMS: -50.0)
        root.addCheckpoint("overshoot_clamped", offsetMS: 9999.0)
        // Add > 16 checkpoints to verify cap of 16
        for i in 0..<20 {
            root.addCheckpoint("cp_\(i)", offsetMS: Double(i))
        }

        let child = CaliperSpan(
            name: "authorize_payment",
            parent: root,
            monotonicClockMS: { clock.nowMono() },
            wallClockMS: { clock.nowWall() }
        )
        XCTAssertEqual(child.traceID, root.traceID)
        XCTAssertEqual(child.parentSpanID, root.spanID)
        XCTAssertNotEqual(child.spanID, root.spanID)
        XCTAssertTrue(CaliperSessionContext.isValidSpanID(child.spanID))

        clock.advance(75)
        let childPayload = try XCTUnwrap(child.end(status: .error))
        XCTAssertEqual(childPayload.status, "error")
        XCTAssertEqual(childPayload.durationMS, 75.0)
        XCTAssertNil(child.end(status: .ok)) // Idempotent

        clock.advance(50)
        let rootPayload = try XCTUnwrap(root.end(status: .ok))
        XCTAssertEqual(rootPayload.durationMS, 150.0)
        XCTAssertEqual(rootPayload.status, "ok")
        XCTAssertEqual(rootPayload.attributes, ["cart.items": "3", "payment.provider": "card"])
        XCTAssertEqual(rootPayload.checkpoints?.count, 16)
        XCTAssertEqual(rootPayload.checkpoints?[0], SpanCheckpoint(name: "validated", offsetMS: 25.0))
        XCTAssertEqual(rootPayload.checkpoints?[1], SpanCheckpoint(name: "negative_clamped", offsetMS: 0.0))
        XCTAssertEqual(rootPayload.checkpoints?[2], SpanCheckpoint(name: "overshoot_clamped", offsetMS: 150.0))

        // Codable snake_case JSON + EventPayload.span round-trip
        let encoded = try JSONEncoder().encode(EventPayload.span(childPayload))
        let dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertEqual(dict["trace_id"] as? String, root.traceID)
        XCTAssertEqual(dict["span_id"] as? String, child.spanID)
        XCTAssertEqual(dict["parent_span_id"] as? String, root.spanID)
        XCTAssertEqual(dict["name"] as? String, "authorize_payment")
        XCTAssertEqual(dict["start_time_ms"] as? Int64, child.startTimeMS)
        XCTAssertEqual(dict["duration_ms"] as? Double, 75.0)
        XCTAssertEqual(dict["status"] as? String, "error")

        let rootEncoded = try JSONEncoder().encode(EventPayload.span(rootPayload))
        let rootDict = try XCTUnwrap(JSONSerialization.jsonObject(with: rootEncoded) as? [String: Any])
        let rawCPs = try XCTUnwrap(rootDict["checkpoints"] as? [[String: Any]])
        XCTAssertEqual(rawCPs[0]["name"] as? String, "validated")
        XCTAssertEqual(rawCPs[0]["offset_ms"] as? Double, 25.0)

        let decoded = try JSONDecoder().decode(EventPayload.self, from: rootEncoded)
        if case .span(let roundTripped) = decoded {
            XCTAssertEqual(roundTripped, rootPayload)
        } else {
            XCTFail("Expected .span case")
        }
    }
}
