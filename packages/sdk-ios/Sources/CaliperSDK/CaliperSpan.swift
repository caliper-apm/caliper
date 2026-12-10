import Foundation

/// Terminal status of a generic span (`spec/session-context-contract.md` §5).
public enum CaliperSpanStatus: String, Codable, Sendable, Equatable {
    case ok
    case error
    case cancelled

    public static func from(_ raw: String) -> CaliperSpanStatus {
        CaliperSpanStatus(rawValue: raw) ?? .ok
    }
}

/// Thread-safe, fail-closed parent/child generic span reusing W3C 32-hex `trace_id` / 16-hex `span_id`.
///
/// Guarantees per `spec/session-context-contract.md` §5:
/// - Random non-zero hex IDs; child inherits parent's `trace_id` and guarantees `parent_span_id != span_id`
/// - Monotonic `duration_ms` clamped to `[0, 600_000]`
/// - Attribute sanitization (keys matching `^[a-z0-9_.]{1,32}$`, sorted ascending, first 16, values <= 128 UTF-8 bytes)
/// - Up to 16 checkpoints, names 1..48 UTF-8 bytes, `offset_ms` clamped to `[0, duration_ms]`.
public final class CaliperSpan: @unchecked Sendable {
    public let traceID: String
    public let spanID: String
    public let parentSpanID: String?
    public let name: String
    public let startTimeMS: Int64

    public var traceContext: CaliperTraceContext {
        CaliperTraceContext(traceID: traceID, spanID: spanID, sampled: true)
    }

    private let lock = NSLock()
    private let startMonoMS: Int64
    private let monotonicClockMS: @Sendable () -> Int64
    private let wallClockMS: @Sendable () -> Int64
    private let onEnd: (@Sendable (SpanPayload, Int64) -> Void)?

    private var rawAttributes: [String: String]
    private var rawCheckpoints: [SpanCheckpoint] = []
    private var ended = false

    public init(
        name: String,
        parent: CaliperSpan? = nil,
        attributes: [String: String] = [:],
        monotonicClockMS: @escaping @Sendable () -> Int64 = { CaliperMonotonicClock.nowMS() },
        wallClockMS: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        onEnd: (@Sendable (SpanPayload, Int64) -> Void)? = nil
    ) {
        if let parent {
            self.traceID = parent.traceID
            self.parentSpanID = parent.spanID
            self.spanID = CaliperTraceContext.newSpanID(excluding: parent.spanID)
        } else {
            self.traceID = CaliperTraceContext.newTraceID()
            self.parentSpanID = nil
            self.spanID = CaliperTraceContext.newSpanID()
        }
        self.name = CaliperSessionContext.sanitizeSpanName(name)
        self.monotonicClockMS = monotonicClockMS
        self.wallClockMS = wallClockMS
        self.startMonoMS = monotonicClockMS()
        self.startTimeMS = max(1, wallClockMS())
        self.rawAttributes = attributes
        self.onEnd = onEnd
    }

    /// Sets or updates an attribute on the span (sanitized fail-closed upon `end`).
    @discardableResult
    public func setAttribute(_ key: String, value: String) -> CaliperSpan {
        lock.lock()
        if !ended {
            rawAttributes[key] = value
        }
        lock.unlock()
        return self
    }

    /// Merges multiple attributes onto the span (sanitized fail-closed upon `end`).
    @discardableResult
    public func setAttributes(_ attributes: [String: String]) -> CaliperSpan {
        guard !attributes.isEmpty else { return self }
        lock.lock()
        if !ended {
            for (k, v) in attributes {
                rawAttributes[k] = v
            }
        }
        lock.unlock()
        return self
    }

    /// Records a named checkpoint at the current monotonic offset relative to span start.
    /// Up to 16 checkpoints are kept; names are normalized to 1..48 UTF-8 bytes; offsets are clamped at `end`.
    @discardableResult
    public func addCheckpoint(_ name: String) -> CaliperSpan {
        let nowMono = monotonicClockMS()
        let rawOffset = Double(nowMono - startMonoMS)
        return addCheckpoint(name, offsetMS: rawOffset)
    }

    /// Records a named checkpoint with an explicit millisecond offset (clamped to `[0, duration_ms]` at `end`).
    @discardableResult
    public func addCheckpoint(_ name: String, offsetMS: Double) -> CaliperSpan {
        guard let safeName = CaliperSessionContext.sanitizeCheckpointName(name) else {
            return self
        }
        let finiteOffset = offsetMS.isFinite ? offsetMS : 0.0
        lock.lock()
        if !ended && rawCheckpoints.count < CaliperSessionContext.maxSpanCheckpoints {
            rawCheckpoints.append(SpanCheckpoint(name: safeName, offsetMS: finiteOffset))
        }
        lock.unlock()
        return self
    }

    /// Finishes the span idempotently, builds the contract-compliant `SpanPayload`, and emits it.
    /// Subsequent calls to `end` return `nil`.
    @discardableResult
    public func end(status: CaliperSpanStatus = .ok) -> SpanPayload? {
        let endMono = monotonicClockMS()
        let endWall = max(1, wallClockMS())

        lock.lock()
        guard !ended else {
            lock.unlock()
            return nil
        }
        ended = true
        let attrsCopy = rawAttributes
        let checkpointsCopy = rawCheckpoints
        lock.unlock()

        let durationMS = min(
            max(0.0, Double(endMono - startMonoMS)),
            CaliperSessionContext.maxDurationMS
        )
        let sanitizedAttrs = CaliperSessionContext.sanitizeSpanAttributes(attrsCopy)
        let clampedCheckpoints: [SpanCheckpoint] = checkpointsCopy
            .prefix(CaliperSessionContext.maxSpanCheckpoints)
            .map { cp in
                SpanCheckpoint(
                    name: cp.name,
                    offsetMS: min(max(0.0, cp.offsetMS), durationMS)
                )
            }

        let payload = SpanPayload(
            traceID: traceID,
            spanID: spanID,
            parentSpanID: parentSpanID,
            name: name,
            startTimeMS: startTimeMS,
            durationMS: durationMS,
            status: status.rawValue,
            attributes: sanitizedAttrs.isEmpty ? nil : sanitizedAttrs,
            checkpoints: clampedCheckpoints.isEmpty ? nil : clampedCheckpoints
        )
        onEnd?(payload, endWall)
        return payload
    }

    /// String-status overload (`"ok"` | `"error"` | `"cancelled"`; unknown values default fail-closed to `.ok`).
    @discardableResult
    public func end(status: String) -> SpanPayload? {
        end(status: CaliperSpanStatus.from(status))
    }
}
