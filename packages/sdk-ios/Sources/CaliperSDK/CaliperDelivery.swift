import Foundation

public struct DeliveryStats: Sendable {
    public internal(set) var accepted = 0
    public internal(set) var duplicates = 0
    public internal(set) var rejected = 0
    public internal(set) var dropped = 0
    public internal(set) var denied = 0
    public internal(set) var invalidReceipts = 0
    public internal(set) var refreshFailures = 0
    /// Locally malformed spool files discarded before any HTTP request.
    /// A failed upload or invalid server receipt never increments this counter.
    public internal(set) var corruptBatches = 0
    public internal(set) var evictedBatches = 0
    public internal(set) var expiredLease = 0
}

struct IngestReceipt: Decodable {
    let accepted, duplicates, rejected: Int

    static func parse(_ data: Data, expected: Int?) throws -> Self {
        guard data.count <= 1024, let r = try? JSONDecoder().decode(Self.self, from: data),
              [r.accepted, r.duplicates, r.rejected].allSatisfy({ (0...200).contains($0) }) else {
            throw URLError(.cannotParseResponse)
        }
        let total = r.accepted + r.duplicates + r.rejected
        guard (1...200).contains(total), expected == nil || total == expected else {
            throw URLError(.cannotParseResponse)
        }
        return r
    }
}

extension PolicyLease {
    func permits(_ kind: String) -> Bool {
        let key: String
        switch kind {
        case "fluency_window": key = "fluency"
        case "network_transport", "network_summary": key = "network"
        case "resource_window": key = "resources"
        case "crash", "anr", "abnormal_exit": key = "stability"
        default: key = kind
        }
        return enabledCollectors.contains(key) || enabledCollectors.contains(kind)
    }
}

private struct RemotePolicy: Decodable {
    let app_id, platform, env, policy_id: String
    let rate_ppm: UInt32
    let lease_ttl_ms: Int64
    let max_events_24h: Int
    let enabled_collectors: Set<String>
}

extension CaliperConfig {
    func fetchPolicy(session: URLSession) async throws -> PolicyLease {
        guard var components = URLComponents(url: endpointURL.appendingPathComponent("v1/policy"),
                                             resolvingAgainstBaseURL: false) else { throw URLError(.badURL) }
        components.queryItems = [URLQueryItem(name: "app_id", value: resource.appID),
                                 URLQueryItem(name: "platform", value: resource.platform),
                                 URLQueryItem(name: "env", value: resource.env)]
        guard let url = components.url else { throw URLError(.badURL) }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == url,
              data.count <= 16_384 else { throw URLError(.badServerResponse) }
        let p = try JSONDecoder().decode(RemotePolicy.self, from: data)
        guard p.app_id == resource.appID, p.env == resource.env, p.platform == resource.platform,
              !p.policy_id.isEmpty, p.rate_ppm <= 1_000_000, p.lease_ttl_ms > 0,
              (0...100_000).contains(p.max_events_24h) else { throw URLError(.cannotParseResponse) }
        return PolicyLease(policyID: p.policy_id, ratePPM: p.rate_ppm,
                           issuedAtMS: Int64(Date().timeIntervalSince1970 * 1000), leaseTTLMS: p.lease_ttl_ms,
                           maxEvents24h: p.max_events_24h, enabledCollectors: p.enabled_collectors)
    }

    static func safeOperation(_ path: String) -> String {
        let clean: String = String(path.prefix { $0 != "?" && $0 != "#" })
        let parts = clean.components(separatedBy: "/").map { part -> String in
            if part.isEmpty { return "" }
            if part.count > 32 || !part.allSatisfy({ $0.isLetter || $0 == "-" || $0 == "_" }) { return ":id" }
            return part
        }
        let route = parts.joined(separator: "/")
        return route.isEmpty ? "/" : CaliperSessionContext.truncateUTF8(route, maxBytes: 128)
    }
}

struct CrashContext: Codable, Sendable {
    let session: String
    let resource: ResourceIdentity
    let policy: String?
    let rate: Int?
    let crumbs: [Breadcrumb]

    func save(to dir: URL) throws {
        guard CaliperSessionContext.isValidSessionID(session) else { return }
        let fm = FileManager.default
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: dir.appendingPathComponent("context-" + session), options: .atomic)
        let files = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])
            .filter { $0.lastPathComponent.hasPrefix("context-") }
        if files.count > 4 {
            let sorted = files.sorted {
                let a = try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                let b = try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                return (a ?? .distantPast) > (b ?? .distantPast)
            }
            for file in sorted.dropFirst(4) { try? fm.removeItem(at: file) }
        }
    }

    static func load(from config: CaliperConfig, session: String?) -> CrashContext? {
        guard let dir = config.spoolDirectoryURL, let session,
              CaliperSessionContext.isValidSessionID(session),
              let data = try? Data(contentsOf: dir.appendingPathComponent("context-" + session)),
              data.count <= 65_536, let saved = try? JSONDecoder().decode(Self.self, from: data),
              saved.session == session, saved.resource.appID == config.resource.appID,
              saved.resource.installHash == config.resource.installHash,
              saved.resource.env == config.resource.env else { return nil }
        return saved
    }
}

public enum CallFailure: String, Sendable { case http, business, parse, network, timeout }

/// One terminal business operation including all retries.
public struct LogicalCall: Sendable {
    public let durationMS: Double
    public let failure: CallFailure?
    public init(durationMS: Double, failure: CallFailure? = nil) {
        self.durationMS = durationMS
        self.failure = failure
    }
}

extension CaliperClient {
    @discardableResult
    public func recordLogicalCalls(_ calls: [LogicalCall], windowDurationMS: Int64, scene: String? = nil) -> Bool {
        guard (1...300_000).contains(windowDurationMS), (1...100_000).contains(calls.count) else { return false }
        var summary = NetworkSummaryAccumulator()
        for call in calls {
            guard (0...600_000).contains(call.durationMS) else { return false }
            summary.recordCall(durationMS: call.durationMS, failureDomain: call.failure?.rawValue)
        }
        let payload = NetworkSummaryPayload(windowDurationMS: windowDurationMS, callCount: summary.callCount,
                                            failureCounts: summary.failureCounts, durationBuckets: summary.durationBuckets,
                                            durationSumMS: summary.durationSumMS)
        return enqueue(kind: "network_summary", payload: .networkSummary(payload), scene: scene)
    }
}
