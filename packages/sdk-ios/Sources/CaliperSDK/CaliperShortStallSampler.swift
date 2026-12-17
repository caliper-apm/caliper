import CaliperCrashCore
import CoreFoundation
import Foundation

/// Prepared off the main thread. The text fallback keeps old collectors readable.
struct CaliperStallEvidence {
    let frames: [StackFrame]
    let lines: [String]

    init?(_ sample: [StackFrame]) {
        guard !sample.isEmpty else { return nil }
        frames = Array(sample.prefix(32))
        lines = frames.map(\.symbol)
    }
}

/// Only one pending check, even at 120 Hz. Sleeping run loops do not schedule work.
/// No lock is held across a policy lookup, Mach suspension, or symbol conversion.
final class CaliperShortStallSampler: @unchecked Sendable {
    private let client: CaliperClient
    private let queue = DispatchQueue(label: "dev.caliper.apm.stall", qos: .utility)
    private let lock = NSLock()
    private let thresholdMS: Int64 = 80
    private var observer: CFRunLoopObserver?
    private var busySince: Int64?
    private var generation: UInt64 = 0
    private var pending = false
    private var sample: CaliperStallEvidence?
    private var nextAttemptMS: Int64 = 0
    private var quota = SlidingQuota(windowMS: 60_000, cap: 6)

    init(client: CaliperClient) { self.client = client }

    func start() {
        guard Thread.isMainThread else { return }
        let activities: CFRunLoopActivity = [.entry, .afterWaiting, .beforeSources, .beforeWaiting, .exit]
        guard let token = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, 0, { [weak self] _, activity in
            self?.observe(activity)
        }) else { return }
        lock.lock()
        guard observer == nil else { lock.unlock(); return }
        observer = token
        lock.unlock()
        caliper_register_main_thread()
        CFRunLoopAddObserver(CFRunLoopGetMain(), token, .commonModes)
    }

    func stop() {
        lock.lock()
        let old = observer
        observer = nil
        busySince = nil
        generation &+= 1
        lock.unlock()
        if let old { CFRunLoopObserverInvalidate(old) }
    }

    deinit { stop() }

    /// Invalidates any in-flight capture before the scene or foreground session changes.
    func finishWindow(continuingOnMain: Bool = false) -> CaliperStallEvidence? {
        lock.lock()
        generation &+= 1
        let result = sample
        sample = nil
        busySince = nil
        lock.unlock()
        // setScene can be followed immediately by blocking work in the same callback.
        if continuingOnMain && Thread.isMainThread { observe(.beforeSources) }
        return result
    }

    private func observe(_ activity: CFRunLoopActivity) {
        lock.lock()
        if activity == .beforeWaiting || activity == .exit {
            busySince = nil
            generation &+= 1
            lock.unlock()
            return
        }
        guard observer != nil, sample == nil, busySince == nil else { lock.unlock(); return }
        busySince = CaliperMonotonicClock.nowMS()
        guard !pending else { lock.unlock(); return }
        pending = true
        lock.unlock()
        schedule(thresholdMS)
    }

    private func schedule(_ delay: Int64) {
        queue.asyncAfter(deadline: .now() + .milliseconds(Int(delay))) { [weak self] in self?.check() }
    }

    private func check() {
        lock.lock()
        guard let since = busySince, observer != nil, sample == nil else {
            pending = false
            lock.unlock()
            return
        }
        let elapsed = CaliperMonotonicClock.nowMS() - since
        if elapsed < thresholdMS {
            lock.unlock()
            schedule(thresholdMS - elapsed)
            return
        }
        pending = false
        let token = generation
        lock.unlock()

        guard client.collectionStatus("fluency_window") == .ready else { return }
        let now = CaliperMonotonicClock.nowMS()
        lock.lock()
        guard generation == token, now >= nextAttemptMS, quota.tryConsume(timestampMS: now) else {
            lock.unlock()
            return
        }
        nextAttemptMS = now + 2_000
        lock.unlock()
        let evidence = CaliperStallEvidence(CaliperMainThreadWatchdog.captureMainThreadFrames())
        lock.lock()
        if generation == token { sample = evidence }
        lock.unlock()
    }
}
