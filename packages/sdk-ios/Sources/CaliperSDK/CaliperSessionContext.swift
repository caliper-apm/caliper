import Foundation
#if canImport(Darwin)
import Darwin
#endif
#if canImport(Security)
import Security
#endif

/// Monotonic millisecond clock suitable for session inactivity and span/screen-load durations.
/// Uses Darwin `CLOCK_MONOTONIC_RAW`, which advances monotonically including across device sleep
/// and is unaffected by wall-clock / NTP adjustments.
public enum CaliperMonotonicClock {
    public static func nowMS() -> Int64 {
        #if canImport(Darwin)
        return Int64(clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1_000_000)
        #else
        return Int64(ProcessInfo.processInfo.systemUptime * 1000.0)
        #endif
    }
}

/// Shared Zero-PII scrubber (emails and Bearer tokens) reused by breadcrumbs and diagnostic ring logs.
public enum CaliperPIIScrubber {
    private static let emailRegex = try? NSRegularExpression(
        pattern: "[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\\.[A-Za-z]{2,}"
    )
    private static let bearerRegex = try? NSRegularExpression(
        pattern: "(?i)(bearer\\s+)[A-Za-z0-9._-]+"
    )

    private static let secretRegex = try? NSRegularExpression(
        pattern: #"(?i)([?&]?[a-z_]*(?:password|token|session_id|api_key|secret|authorization|cookie)\s*[:=]\s*)[^&\s,;]+"#
    )

    public static func scrub(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        var out = text
        if let emailRx = emailRegex {
            out = emailRx.stringByReplacingMatches(
                in: out,
                range: NSRange(out.startIndex..., in: out),
                withTemplate: "[REDACTED_EMAIL]"
            )
        }
        if let bearerRx = bearerRegex {
            out = bearerRx.stringByReplacingMatches(
                in: out,
                range: NSRange(out.startIndex..., in: out),
                withTemplate: "$1[REDACTED_TOKEN]"
            )
        }
        if let secretRegex {
            out = secretRegex.stringByReplacingMatches(in: out,
                range: NSRange(out.startIndex..., in: out), withTemplate: "$1[REDACTED]")
        }
        return out
    }
}

/// Language-neutral v1.12 M2 session-context contract primitives (byte-for-byte parity with
/// `spec/session-context-contract.md` and `packages/sdk-core/fixtures/contract-vectors.json`).
public enum CaliperSessionContext {
    public static let sessionInactivityTimeoutMS: Int64 = 1_800_000
    public static let maxBreadcrumbsCapacity = 200
    public static let maxBreadcrumbsAttachBytes = 32_768
    public static let maxBreadcrumbCategoryBytes = 32
    public static let maxBreadcrumbMessageBytes = 256

    public static let maxSpanAttributes = 16
    public static let maxSpanAttrKeyLength = 32
    public static let maxSpanAttrValueBytes = 128
    public static let maxSpanCheckpoints = 16
    public static let maxSpanCheckpointNameBytes = 48
    public static let maxSpanNameBytes = 64
    public static let maxScreenNameBytes = 64
    public static let maxDurationMS: Double = 600_000.0
    public static let defaultScreenLoadTimeoutMS: Int64 = 30_000

    private static let zeroTraceID = "00000000000000000000000000000000"
    private static let zeroSpanID = "0000000000000000"

    /// Truncates `input` to at most `maxBytes` UTF-8 bytes without splitting any Unicode scalar (code point).
    public static func truncateUTF8(_ input: String, maxBytes: Int) -> String {
        guard maxBytes > 0 else { return "" }
        if input.utf8.count <= maxBytes {
            return input
        }
        let scalars = input.unicodeScalars
        var bytesUsed = 0
        var idx = scalars.startIndex
        while idx < scalars.endIndex {
            let scalar = scalars[idx]
            let len = scalar.utf8.count
            if bytesUsed + len > maxBytes {
                break
            }
            bytesUsed += len
            idx = scalars.index(after: idx)
        }
        return String(scalars[..<idx])
    }

    /// Normalizes a breadcrumb on append per contract:
    /// - `category`: truncated to 32 UTF-8 bytes without splitting a code point; empty -> `"custom"`.
    /// - `message`: truncated to 256 UTF-8 bytes without splitting a code point.
    /// - `timestamp_ms`: positive wall-clock epoch milliseconds.
    public static func normalizeBreadcrumb(_ crumb: Breadcrumb) -> Breadcrumb {
        let ts = crumb.timestampMS > 0
            ? crumb.timestampMS
            : max(1, Int64(Date().timeIntervalSince1970 * 1000))
        let truncatedCat = truncateUTF8(crumb.category, maxBytes: maxBreadcrumbCategoryBytes)
        let cat = truncatedCat.isEmpty ? "custom" : truncatedCat
        let msg = truncateUTF8(crumb.message, maxBytes: maxBreadcrumbMessageBytes)
        return Breadcrumb(timestampMS: ts, category: cat, message: msg)
    }

    /// Exact escaped content byte count of a string inside JSON quotes under Go `encoding/json` rules:
    /// - `"`, `\`, `\b`, `\f`, `\n`, `\r`, `\t` -> 2 bytes
    /// - other control chars `< 0x20`, HTML `<`, `>`, `&`, and U+2028 / U+2029 -> 6 bytes
    /// - all other Unicode scalars -> their UTF-8 byte length.
    public static func goJSONStringContentByteCount(_ value: String) -> Int {
        var total = 0
        for scalar in value.unicodeScalars {
            let v = scalar.value
            switch v {
            case 0x22, // "
                 0x5C, // \
                 0x08, // \b
                 0x0C, // \f
                 0x0A, // \n
                 0x0D, // \r
                 0x09: // \t
                total += 2
            case 0x00..<0x20,
                 0x3C,   // <
                 0x3E,   // >
                 0x26,   // &
                 0x2028, // LINE SEPARATOR
                 0x2029: // PARAGRAPH SEPARATOR
                total += 6
            default:
                total += scalar.utf8.count
            }
        }
        return total
    }

    /// Exact Go `encoding/json` serialized byte count for one `Breadcrumb` JSON object:
    /// `{"timestamp_ms":N,"category":"...","message":"..."}`
    public static func goJSONObjectByteCount(for crumb: Breadcrumb) -> Int {
        // Fixed bytes: `{"timestamp_ms":` (16) + `,"category":"` (13) + `","message":"` (13) + `"}` (2) = 44
        44
            + decimalByteCount(crumb.timestampMS)
            + goJSONStringContentByteCount(crumb.category)
            + goJSONStringContentByteCount(crumb.message)
    }

    /// Exact Go `encoding/json` serialized byte count for a JSON array of `Breadcrumb` objects.
    public static func goJSONArrayByteCount(for crumbs: [Breadcrumb]) -> Int {
        guard !crumbs.isEmpty else { return 2 }
        var total = 2 // '[' + ']'
        for (idx, crumb) in crumbs.enumerated() {
            if idx > 0 { total += 1 } // ','
            total += goJSONObjectByteCount(for: crumb)
        }
        return total
    }

    /// Keeps the most recent contiguous crumbs (up to `maxCount`, chronological order) whose exact
    /// Go `encoding/json` array serialization is `<= maxBytes` (default 32 768 bytes).
    public static func attachBreadcrumbs(
        _ crumbs: [Breadcrumb],
        maxBytes: Int = maxBreadcrumbsAttachBytes,
        maxCount: Int = maxBreadcrumbsCapacity
    ) -> [Breadcrumb] {
        guard !crumbs.isEmpty, maxBytes >= 2, maxCount > 0 else { return [] }
        let limit = min(crumbs.count, maxCount)
        var keptReversed: [Breadcrumb] = []
        keptReversed.reserveCapacity(limit)
        var totalBytes = 2 // "[]"
        for crumb in crumbs.suffix(limit).reversed() {
            let normalized = normalizeBreadcrumb(crumb)
            let itemBytes = goJSONObjectByteCount(for: normalized)
            let addedBytes = keptReversed.isEmpty ? itemBytes : (1 + itemBytes)
            if totalBytes + addedBytes > maxBytes {
                break
            }
            totalBytes += addedBytes
            keptReversed.append(normalized)
        }
        return keptReversed.reversed()
    }

    /// Checks whether a span attribute key matches `^[a-z0-9_.]{1,32}$`.
    public static func isValidSpanAttributeKey(_ key: String) -> Bool {
        let utf8 = key.utf8
        guard !utf8.isEmpty, utf8.count <= maxSpanAttrKeyLength else { return false }
        for b in utf8 {
            let ok = (b >= 0x61 && b <= 0x7A) // a-z
                || (b >= 0x30 && b <= 0x39)   // 0-9
                || b == 0x5F                  // _
                || b == 0x2E                  // .
            if !ok { return false }
        }
        return true
    }

    /// Fail-closed span attribute sanitization:
    /// - Drop keys not matching `^[a-z0-9_.]{1,32}$`
    /// - Sort remaining keys ascending and keep the first 16
    /// - Truncate each value to at most 128 UTF-8 bytes without splitting a code point.
    public static func sanitizeSpanAttributes(_ raw: [String: String]) -> [String: String] {
        guard !raw.isEmpty else { return [:] }
        let validSortedKeys = raw.keys
            .filter { isValidSpanAttributeKey($0) && $0.range(of: #"(^|[_.])(authorization|cookie|password|passwd|secret|token|apikey|api_key|email|phone)([_.]|$)"#, options: .regularExpression) == nil }
            .sorted()
            .prefix(maxSpanAttributes)
        var out: [String: String] = [:]
        out.reserveCapacity(validSortedKeys.count)
        for key in validSortedKeys {
            if let val = raw[key] {
                let safe = CaliperPIIScrubber.scrub(String(val.prefix { $0 != "?" && $0 != "#" }))
                out[key] = truncateUTF8(safe, maxBytes: maxSpanAttrValueBytes)
            }
        }
        return out
    }

    /// Sanitizes a span name into 1..64 UTF-8 bytes (fallback `"span"`).
    public static func sanitizeSpanName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let truncated = truncateUTF8(trimmed, maxBytes: maxSpanNameBytes)
        return truncated.isEmpty ? "span" : truncated
    }

    /// Sanitizes a span checkpoint name into 1..48 UTF-8 bytes, returning `nil` if empty.
    public static func sanitizeCheckpointName(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let truncated = truncateUTF8(trimmed, maxBytes: maxSpanCheckpointNameBytes)
        return truncated.isEmpty ? nil : truncated
    }

    /// Sanitizes a screen name into 1..64 UTF-8 bytes (fallback `"unknown"`).
    public static func sanitizeScreenName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let truncated = truncateUTF8(trimmed, maxBytes: maxScreenNameBytes)
        return truncated.isEmpty ? "unknown" : truncated
    }

    /// Validates server session_id syntax: `^[A-Za-z0-9-]{8,64}$`.
    public static func isValidSessionID(_ value: String) -> Bool {
        let utf8 = value.utf8
        guard utf8.count >= 8, utf8.count <= 64 else { return false }
        for b in utf8 {
            let ok = (b >= 0x41 && b <= 0x5A) // A-Z
                || (b >= 0x61 && b <= 0x7A)   // a-z
                || (b >= 0x30 && b <= 0x39)   // 0-9
                || b == 0x2D                  // -
            if !ok { return false }
        }
        return true
    }

    /// Validates lowercase RFC 4122 UUIDv4 format (`xxxxxxxx-xxxx-4xxx-[89ab]xxx-xxxxxxxxxxxx`).
    public static func isValidLowercaseUUIDv4(_ value: String) -> Bool {
        let bytes = Array(value.utf8)
        guard bytes.count == 36 else { return false }
        for (i, b) in bytes.enumerated() {
            if i == 8 || i == 13 || i == 18 || i == 23 {
                if b != 0x2D { return false } // '-'
                continue
            }
            if i == 14 {
                if b != 0x34 { return false } // '4'
                continue
            }
            if i == 19 {
                let validVariant = (b == 0x38 || b == 0x39 || b == 0x61 || b == 0x62) // 8, 9, a, b
                if !validVariant { return false }
                continue
            }
            let isHex = (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66)
            if !isHex { return false }
        }
        return true
    }

    /// Validates non-zero 32 lowercase hex W3C trace ID.
    public static func isValidTraceID(_ value: String) -> Bool {
        value.utf8.count == 32 && value != zeroTraceID && isLowerHex(value)
    }

    /// Validates non-zero 16 lowercase hex W3C span ID.
    public static func isValidSpanID(_ value: String) -> Bool {
        value.utf8.count == 16 && value != zeroSpanID && isLowerHex(value)
    }

    private static func isLowerHex(_ s: String) -> Bool {
        for b in s.utf8 {
            let ok = (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66)
            if !ok { return false }
        }
        return true
    }

    private static func decimalByteCount(_ value: Int64) -> Int {
        if value == 0 { return 1 }
        if value == Int64.min { return 20 }
        var count = 0
        var n = value
        if n < 0 {
            count += 1
            n = -n
        }
        while n > 0 {
            count += 1
            n /= 10
        }
        return count
    }
}

/// Thread-safe session lifecycle manager emitting cryptographically random lowercase UUIDv4
/// `session_id` values with monotonic-clock rotation per `spec/session-context-contract.md`:
/// - `process_start` always starts a new session
/// - `foreground` after a `background` starts a new session iff `foreground.t - background.t >= 1_800_000` ms
/// - `foreground` without a preceding `background` keeps the current session.
public final class CaliperSessionManager: @unchecked Sendable {
    public static let defaultInactivityTimeoutMS: Int64 = CaliperSessionContext.sessionInactivityTimeoutMS

    private let lock = NSLock()
    private let inactivityTimeoutMS: Int64
    private let clockMS: @Sendable () -> Int64
    private let idGenerator: @Sendable () -> String

    private var _sessionID: String
    private var backgroundedAtMS: Int64?

    public init(
        inactivityTimeoutMS: Int64 = CaliperSessionManager.defaultInactivityTimeoutMS,
        monotonicClockMS: @escaping @Sendable () -> Int64 = { CaliperMonotonicClock.nowMS() },
        idGenerator: @escaping @Sendable () -> String = { CaliperSessionManager.generateSessionID() }
    ) {
        self.inactivityTimeoutMS = max(1, inactivityTimeoutMS)
        self.clockMS = monotonicClockMS
        self.idGenerator = idGenerator
        self._sessionID = idGenerator()
    }

    /// Generates a cryptographically secure lowercase RFC 4122 UUIDv4 string (Zero-PII).
    public static func generateSessionID() -> String {
        var bytes = [UInt8](repeating: 0, count: 16)
        var generated = false
        #if canImport(Security)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess {
            generated = true
        }
        #endif
        if !generated {
            return UUID().uuidString.lowercased()
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x40 // Version 4
        bytes[8] = (bytes[8] & 0x3F) | 0x80 // Variant 10xx
        let hex = Array("0123456789abcdef".utf8)
        var out: [UInt8] = []
        out.reserveCapacity(36)
        for (i, b) in bytes.enumerated() {
            if i == 4 || i == 6 || i == 8 || i == 10 {
                out.append(0x2D) // '-'
            }
            out.append(hex[Int(b >> 4)])
            out.append(hex[Int(b & 0x0F)])
        }
        return String(decoding: out, as: UTF8.self)
    }

    public var currentSessionID: String {
        lock.lock()
        defer { lock.unlock() }
        return _sessionID
    }

    @discardableResult
    public func onProcessStart(atMS: Int64? = nil) -> String {
        lock.lock()
        defer { lock.unlock() }
        _ = atMS ?? clockMS()
        _sessionID = idGenerator()
        backgroundedAtMS = nil
        return _sessionID
    }

    @discardableResult
    public func onBackground(atMS: Int64? = nil) -> String {
        lock.lock()
        defer { lock.unlock() }
        let now = atMS ?? clockMS()
        if backgroundedAtMS == nil {
            backgroundedAtMS = now
        }
        return _sessionID
    }

    @discardableResult
    public func onForeground(atMS: Int64? = nil) -> String {
        lock.lock()
        defer { lock.unlock() }
        let now = atMS ?? clockMS()
        if let bg = backgroundedAtMS, now - bg >= inactivityTimeoutMS {
            _sessionID = idGenerator()
        }
        backgroundedAtMS = nil
        return _sessionID
    }
}

/// Deterministic launch-type classification per `spec/session-context-contract.md` §3.
public enum CaliperLaunchType: String, Codable, Sendable, Equatable {
    case cold
    case warm
    case hot

    public var isColdStart: Bool {
        self == .cold
    }

    public static func classify(firstForegroundInProcess: Bool, uiRetained: Bool) -> CaliperLaunchType {
        if firstForegroundInProcess {
            return .cold
        }
        return uiRetained ? .hot : .warm
    }
}

/// Pure Foundation state machine tracking cold/warm/hot foreground launch transitions
/// with monotonic timing (keeps warm/hot launches strictly separated from cold starts).
public final class CaliperLaunchTracker: @unchecked Sendable {
    private struct PendingResume {
        let launchType: CaliperLaunchType
        let startMonoMS: Int64
    }

    private let lock = NSLock()
    private let clockMS: @Sendable () -> Int64
    private var firstForegroundInProcess = true
    private var hasBackgrounded = false
    private var pendingResume: PendingResume?

    public init(monotonicClockMS: @escaping @Sendable () -> Int64 = { CaliperMonotonicClock.nowMS() }) {
        self.clockMS = monotonicClockMS
    }

    /// Marks that the initial process foreground/cold launch has occurred.
    public func markInitialForegroundCompleted() {
        lock.lock()
        firstForegroundInProcess = false
        lock.unlock()
    }

    /// Records app entry into background. If a warm/hot foreground resume was still pending,
    /// returns an `aborted` non-cold `StartupPayload`.
    @discardableResult
    public func onBackground(atMS: Int64? = nil) -> StartupPayload? {
        lock.lock()
        defer { lock.unlock() }
        let now = atMS ?? clockMS()
        firstForegroundInProcess = false
        hasBackgrounded = true
        guard let pending = pendingResume else {
            return nil
        }
        pendingResume = nil
        let dur = min(max(0.0, Double(now - pending.startMonoMS)), CaliperSessionContext.maxDurationMS)
        return StartupPayload(
            totalDurationMS: dur,
            coldStart: false,
            launchType: pending.launchType.rawValue,
            startAnchor: "will_enter_foreground",
            endAnchor: "did_enter_background",
            result: "aborted"
        )
    }

    /// Begins timing a warm or hot foreground return after a previous background transition.
    /// Returns `nil` when invoked before any backgrounding (initial cold start owns first foreground).
    @discardableResult
    public func onWillEnterForeground(uiRetained: Bool, atMS: Int64? = nil) -> CaliperLaunchType? {
        lock.lock()
        defer { lock.unlock() }
        guard hasBackgrounded else {
            return nil
        }
        let now = atMS ?? clockMS()
        let launchType = CaliperLaunchType.classify(
            firstForegroundInProcess: firstForegroundInProcess,
            uiRetained: uiRetained
        )
        guard !launchType.isColdStart else {
            return nil
        }
        pendingResume = PendingResume(launchType: launchType, startMonoMS: now)
        return launchType
    }

    /// Completes any pending warm/hot foreground resume and returns its `StartupPayload`
    /// (`cold_start=false`, explicit `launch_type="warm"|"hot"`).
    @discardableResult
    public func completeForegroundLaunch(atMS: Int64? = nil) -> StartupPayload? {
        lock.lock()
        defer { lock.unlock() }
        guard let pending = pendingResume else {
            return nil
        }
        pendingResume = nil
        let now = atMS ?? clockMS()
        let dur = min(max(0.0, Double(now - pending.startMonoMS)), CaliperSessionContext.maxDurationMS)
        return StartupPayload(
            totalDurationMS: dur,
            firstFrameMS: dur,
            coldStart: false,
            launchType: pending.launchType.rawValue,
            startAnchor: "will_enter_foreground",
            endAnchor: "first_content_frame",
            result: "success"
        )
    }

    public func reset() {
        lock.lock()
        firstForegroundInProcess = true
        hasBackgrounded = false
        pendingResume = nil
        lock.unlock()
    }
}
