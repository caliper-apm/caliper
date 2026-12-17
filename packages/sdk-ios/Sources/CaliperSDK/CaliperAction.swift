import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct CaliperTransfer: Codable, Sendable {
    public let resource: String
    public let wireBytes: Int64?
    public let disposition: String
    public let retry: Bool
    public let cacheHit: Bool?

    enum CodingKeys: String, CodingKey {
        case resource, disposition, retry
        case wireBytes = "wire_bytes"
        case cacheHit = "cache_hit"
    }
}

private func validLabel(_ value: String) -> Bool {
    let bytes = value.utf8
    func letter(_ b: UInt8) -> Bool { (65...90).contains(b) || (97...122).contains(b) }
    guard let first = bytes.first, letter(first), bytes.prefix(49).count <= 48 else { return false }
    return bytes.allSatisfy { letter($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 || $0 == 95 }
}

public extension CaliperClient {
    /// Begin one logical attempt. Returns nil when sampling, policy or quota denies the start.
    func beginAction(
        name: String, scene: String, budgetMS: Int,
        experiment: String? = nil, variant: String? = nil, deviceTier: String? = nil, networkQuality: String? = nil
    ) -> CaliperAction? {
        guard validLabel(name), validLabel(scene), (1...600000).contains(budgetMS),
              (experiment == nil) == (variant == nil),
              experiment.map(validLabel) ?? true, variant.map(validLabel) ?? true,
              deviceTier.map({ ["low", "mid", "high"].contains($0) }) ?? true,
              networkQuality.map({ ["normal", "weak", "offline"].contains($0) }) ?? true else { return nil }
        var p = CustomScenePayload(journeyName: name, status: "started")
        p.attemptID = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        p.budgetMS = budgetMS
        p.experiment = experiment
        p.variant = variant
        p.deviceTier = deviceTier
        p.networkQuality = networkQuality
        let action = CaliperAction(self, scene, p)
        return enqueue(kind: "custom_scene", payload: .customScene(p), scene: scene) ? action : nil
    }
}

public final class CaliperAction: @unchecked Sendable {
    private let lock = NSLock()
    private let client: CaliperClient
    private let scene: String
    private let began = ProcessInfo.processInfo.systemUptime
    private var p: CustomScenePayload
    private var last: Double = 0
    private var finished = false
    private var elapsed: Double { (ProcessInfo.processInfo.systemUptime - began) * 1000 }

    fileprivate init(_ client: CaliperClient, _ scene: String, _ payload: CustomScenePayload) {
        self.client = client
        self.scene = scene
        self.p = payload
    }

    public func firstFeedback() {
        lock.lock()
        defer { lock.unlock() }
        if !finished && p.feedbackMS == nil { p.feedbackMS = elapsed }
    }

    @discardableResult public func checkpoint(_ name: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, validLabel(name), (p.stages?.count ?? 0) < 16 else { return false }
        let now = elapsed
        if p.stages == nil { p.stages = [] }
        p.stages?.append(SceneStage(name: name, durationMS: now - last))
        last = now
        return true
    }

    @discardableResult public func transfer(
        resource: String, wireBytes: Int64?, disposition: String, retry: Bool = false, cacheHit: Bool? = nil
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, validLabel(resource), (p.transfers?.count ?? 0) < 16,
              wireBytes.map({ (0...(1 << 40)).contains($0) }) ?? true,
              cacheHit != true || wireBytes == 0,
              ["used", "unused_prefetch", "duplicate", "after_exit", "failed_retry", "unknown"].contains(disposition)
        else { return false }
        if p.transfers == nil { p.transfers = [] }
        p.transfers?.append(CaliperTransfer(resource: resource, wireBytes: wireBytes,
                                           disposition: disposition, retry: retry, cacheHit: cacheHit))
        return true
    }

    /// Attribute one URLSession transaction once its actual use is known.
    @available(iOS 13.0, macOS 10.15, *)
    @discardableResult public func transfer(
        resource: String, transaction: URLSessionTaskTransactionMetrics, disposition: String, retry: Bool = false
    ) -> Bool {
        let local = transaction.resourceFetchType == .localCache
        let network = transaction.resourceFetchType == .networkLoad
        let measured = transaction.countOfResponseBodyBytesReceived
        return transfer(resource: resource, wireBytes: local ? 0 : (network && measured >= 0 ? measured : nil),
                        disposition: disposition, retry: retry, cacheHit: local ? true : (network ? false : nil))
    }

    @discardableResult public func finish(_ status: String, errorCode: String? = nil) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !finished, ["success", "failure", "timeout", "cancelled"].contains(status),
              errorCode.map(validLabel) ?? true else { return false }
        finished = true
        let duration = elapsed
        guard (0...600000).contains(duration) else { return false }
        p.status = status
        p.durationMS = duration
        p.errorCode = errorCode
        return client.enqueue(kind: "custom_scene", payload: .customScene(p), scene: scene)
    }
}
