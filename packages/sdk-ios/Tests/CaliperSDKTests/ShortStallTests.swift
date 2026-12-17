import Foundation
import XCTest
@testable import CaliperSDK

final class ShortStallTests: XCTestCase {
    private var config: CaliperConfig {
        CaliperConfig(endpointURL: URL(string: "https://collector.invalid")!,
                      resource: ResourceIdentity(appID: "dev.caliper.stall", appVersion: "2",
                                                 buildNumber: "20", installHash: "0000111122223333"))
    }

    private func policy(_ kinds: Set<String>) -> PolicyLease {
        PolicyLease(policyID: "test", ratePPM: 1_000_000,
                    issuedAtMS: Int64(Date().timeIntervalSince1970 * 1000) - 1000,
                    leaseTTLMS: 60_000, maxEvents24h: 20, enabledCollectors: kinds)
    }

    private func blockMain() {
        let done = expectation(description: "main run loop resumed")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(50)) {
            Thread.sleep(forTimeInterval: 0.3)
            done.fulfill()
        }
        wait(for: [done], timeout: 4)
    }

    func testStructuredSampleBoundAndLegacyFallback() throws {
        XCTAssertFalse(CaliperIOSAgentOptions().enableShortStallStacks)
        let frame = StackFrame(module: "Gallery", symbol: "draw", address: "0x5704",
                               buildID: "abcd", inApp: true, addressKind: "return")
        let evidence = try XCTUnwrap(CaliperStallEvidence(Array(repeating: frame, count: 60)))
        XCTAssertEqual(evidence.frames.count, 32)
        XCTAssertEqual(evidence.lines.count, 32)
        XCTAssertNil(CaliperStallEvidence([]))
        let p = FluencyWindowPayload(windowDurationMS: 120, frameCount: 1, jankFrameCount: 1,
                                     stallStack: evidence.lines, stallFrames: evidence.frames)
        let data = try JSONEncoder().encode(p)
        let text = String(decoding: data, as: UTF8.self)
        for field in ["stall_stack", "stall_frames", "address_kind", "build_id"] {
            XCTAssertTrue(text.contains(field))
        }
        XCTAssertEqual(try JSONDecoder().decode(FluencyWindowPayload.self, from: data).stallFrames?.first, frame)
    }

    func testMainRunLoopSampleRespectsPolicyWindowAndCooldown() throws {
        XCTAssertTrue(Thread.isMainThread)
        let c = CaliperClient(config: config)
        c.applyLease(policy(["startup"]))
        let sampler = CaliperShortStallSampler(client: c)
        sampler.start()
        defer { sampler.stop() }
        blockMain()
        XCTAssertNil(sampler.finishWindow())
        c.applyLease(policy(["fluency"]))
        blockMain()
        let frames = try XCTUnwrap(sampler.finishWindow()?.frames)
        XCTAssertEqual(frames.first?.addressKind, "pc")
        XCTAssertTrue(frames.dropFirst().allSatisfy { $0.addressKind == "return" })
        XCTAssertTrue(frames.contains { $0.buildID?.isEmpty == false && $0.address?.hasPrefix("0x") == true })
        XCTAssertNil(sampler.finishWindow())
        blockMain()
        XCTAssertNil(sampler.finishWindow(), "throttle across scene changes")
        XCTAssertTrue(c.pendingEventsSnapshot().isEmpty)
    }

    #if os(iOS)
    @inline(never)
    private static func renderGallery() {
        CaliperIOSAgent.setScene("gallery")
        Thread.sleep(forTimeInterval: 0.3) // Verify this call against the simulator dSYM.
    }

    func testUIKitAgentAttachesStackOnlyToBlockedWindowWithoutANR() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        CaliperIOSAgent.resetForTesting()
        defer {
            CaliperIOSAgent.resetForTesting()
            try? FileManager.default.removeItem(at: dir)
        }
        let c = CaliperIOSAgent.install(config: config, options: CaliperIOSAgentOptions(
            automaticallyRefreshPolicy: false, enableNativeCrash: false, enableFOOMDetector: false,
            enableWatchdog: false, enableMetricKit: false, enableFluencyMonitor: true, enableResourceMonitor: false,
            autoInstrumentViewControllers: false, enableThermalMonitor: false, enableDailyDiskAudit: false,
            stateDirectoryURL: dir, enableShortStallStacks: true))
        c.applyLease(policy(["fluency", "anr"]))
        let done = expectation(description: "route opened")
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(100)) {
            ShortStallTests.renderGallery()
            done.fulfill()
        }
        wait(for: [done], timeout: 4)
        CaliperIOSAgent.setScene("other")
        CaliperIOSAgent.setScene("done")
        let events = c.pendingEventsSnapshot()
        XCTAssertFalse(events.contains { $0.kind == "anr" })
        let samples = events.filter { event in
            guard case .fluency(let p) = event.payload else { return false }
            return p.stallFrames?.first?.addressKind == "pc" && p.stallStack?.isEmpty == false
        }
        XCTAssertEqual(samples.compactMap(\.scene), ["gallery"])
        // Carry the exact SDK payload to the loopback collector on the build host.
        let batch = BatchEnvelope(sentAtMS: Int64(Date().timeIntervalSince1970 * 1000),
                                  resource: config.resource, events: samples)
        let attachment = XCTAttachment(data: try JSONEncoder().encode(batch), uniformTypeIdentifier: "public.json")
        attachment.name = "stall-envelope"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
    #endif
}
