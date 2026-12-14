import type { CaliperNativeBridgeSpec, JSLongTaskPayload, ApiCallSample } from './bridge.ts';
import { aggregateApiWindow } from './apiWindow.ts';
import {
  BREADCRUMB_CAPACITY,
  BreadcrumbRing,
  defaultMonotonicNowMs,
  selectBreadcrumbsForAttach,
  scrubDiagnosticText,
} from './sessionContext.ts';
import type { Breadcrumb } from './sessionContext.ts';
import { ScreenLoadHandle, normalizeScreenName } from './screenLoad.ts';
import type { ScreenLoadPayload, StartScreenLoadOptions } from './screenLoad.ts';
import { SpanHandle } from './span.ts';
import type { SpanParentLike, StartSpanOptions } from './span.ts';

export interface LongTaskEntry {
  duration: number;
}

function isSpanParentLike(value: unknown): value is SpanParentLike {
  return (
    value !== null &&
    typeof value === 'object' &&
    typeof (value as Partial<SpanParentLike>).traceId === 'string' &&
    typeof (value as Partial<SpanParentLike>).spanId === 'string'
  );
}

/**
 * First-class React Native adapter attaching JS LongTask windows, logical API denominator windows,
 * route scene boundaries, normalized breadcrumbs, `screen_load` (TTID/TTFD), generic parent/child
 * `span` traces, and uncaught JS errors onto the Native SDK timeline.
 *
 * NOTE: The Native SDK owns `session_id` and attaches it to every event routed through the bridge.
 * Zero per-call native bridge chatter: aggregates in JS memory and flushes once per window.
 */
export class CaliperReactNativeAdapter {
  private readonly bridge: CaliperNativeBridgeSpec;
  private readonly now: () => number;
  private readonly monotonicNow: () => number;
  private readonly breadcrumbs = new BreadcrumbRing(BREADCRUMB_CAPACITY);
  private readonly activeScreenLoads = new Set<ScreenLoadHandle>();
  private scene = 'unknown';
  private observationStartMs: number;
  private windowStartMs: number;
  private longTaskCount = 0;
  private totalBlockingMs = 0;
  private maxTaskMs = 0;
  private droppedEntries = 0;
  private apiSamples: ApiCallSample[] = [];
  private windowSeq = 0;

  constructor(
    bridge: CaliperNativeBridgeSpec,
    now?: () => number,
    monotonicNow?: () => number,
  ) {
    this.bridge = bridge;
    this.now = now ?? (() => Date.now());
    this.monotonicNow = monotonicNow ?? now ?? defaultMonotonicNowMs;
    const t = this.now();
    this.observationStartMs = t;
    this.windowStartMs = t;
  }

  setRouteScene(scene: string): void {
    const clean = scene.trim() || 'unknown';
    if (clean === this.scene) return;
    // Completed calls belong to the route where they completed. A new route
    // starts an independent observation period with no unfinished calls.
    if (this.apiSamples.length || this.longTaskCount || this.droppedEntries) {
      try { this.flushWindow(); } catch { /* preserve host navigation */ }
    }
    this.resetObservation();
    this.scene = clean;
    this.breadcrumbs.add({
      timestamp_ms: this.now(),
      category: 'navigation',
      message: `scene:${clean}`,
    });
    try { this.bridge.setScene(clean); } catch { /* preserve host navigation */ }
  }

  /**
   * Normalizes a breadcrumb per `spec/session-context-contract.md` (32-byte UTF-8 category with
   * `"custom"` fallback, 256-byte UTF-8 message), appends it to the local 200-item ring, and
   * forwards the normalized fields through the native bridge.
   */
  addBreadcrumb(category: string, message: string, timestampMs?: number): Breadcrumb {
    const crumb = this.breadcrumbs.add({
      timestamp_ms: timestampMs ?? this.now(),
      category,
      message,
    });
    try {
      this.bridge.addBreadcrumb(crumb.category, crumb.message);
    } catch {
      // Fail-closed: never throw from telemetry bridge.
    }
    return crumb;
  }

  /** Returns a chronological snapshot of breadcrumbs buffered in the RN adapter ring. */
  getBreadcrumbs(): Breadcrumb[] {
    return this.breadcrumbs.snapshot();
  }

  /**
   * Starts tracking one screen's TTID (and optional TTFD via `reportFullyDrawn`).
   * Emits a `screen_load` event through the native bridge so native attaches `session_id`.
   */
  startScreenLoad(screenName: string, options: StartScreenLoadOptions = {}): ScreenLoadHandle {
    const handle = new ScreenLoadHandle({
      screenName,
      scene: options.scene ?? this.scene,
      waitForFullDisplay: options.waitForFullDisplay,
      timeoutMs: options.timeoutMs,
      monotonicNowMs: options.monotonicNowMs ?? this.monotonicNow,
      scheduleTimeout: options.scheduleTimeout,
      onComplete: (payload, scene) => {
        this.bridge.enqueueEvent('screen_load', scene, null, JSON.stringify(payload));
      },
      onClosed: () => {
        this.activeScreenLoads.delete(handle);
      },
    });
    this.activeScreenLoads.add(handle);
    return handle;
  }

  /**
   * Reports Time to Full Display (TTFD) on the most recent active screen load (optionally filtered
   * by `screenName`). Never imputes TTFD when not called.
   */
  reportFullyDrawn(screenName?: string): ScreenLoadPayload | null {
    const targetName = screenName !== undefined ? normalizeScreenName(screenName) : null;
    const handles = Array.from(this.activeScreenLoads);
    for (let i = handles.length - 1; i >= 0; i -= 1) {
      const h = handles[i];
      if (h.isFinished) continue;
      if (targetName !== null && h.screenName !== targetName) continue;
      return h.reportFullyDrawn();
    }
    return null;
  }

  /**
   * Starts a generic parent/child span reusing W3C 32-hex `trace_id` / 16-hex `span_id`.
   * Ending the span emits a `span` event via `bridge.enqueueEvent` (native attaches `session_id`).
   */
  startSpan(name: string, parentOrOptions?: SpanParentLike | StartSpanOptions | null): SpanHandle {
    const opts: StartSpanOptions = isSpanParentLike(parentOrOptions)
      ? { parent: parentOrOptions }
      : (parentOrOptions ?? {});
    return new SpanHandle({
      name,
      scene: opts.scene?.trim() || this.scene,
      parent: opts.parent,
      attributes: opts.attributes,
      wallNowMs: opts.wallNowMs ?? this.now,
      monotonicNowMs: opts.monotonicNowMs ?? this.monotonicNow,
      fillRandomBytes: opts.fillRandomBytes,
      onEnd: (payload, scene) => {
        this.bridge.enqueueEvent('span', scene, null, JSON.stringify(payload));
      },
    });
  }

  /** Cancels any pending screen-load timeout timers cleanly without emitting. */
  dispose(): void {
    for (const handle of Array.from(this.activeScreenLoads)) {
      handle.cancel();
    }
    this.activeScreenLoads.clear();
  }

  recordLongTaskEntries(entries: readonly LongTaskEntry[], dropped = 0): void {
    this.droppedEntries += Math.max(0, dropped);
    for (const e of entries) {
      if (!Number.isFinite(e.duration) || e.duration < 0) continue;
      this.longTaskCount += 1;
      this.totalBlockingMs += e.duration;
      if (e.duration > this.maxTaskMs) this.maxTaskMs = e.duration;
    }
  }

  recordApiCall(sample: ApiCallSample): void {
    if (this.apiSamples.length >= 100_000) {
      try { this.flushWindow(); } catch { /* bound the buffer even during bridge failure */ }
      if (this.apiSamples.length >= 100_000) return;
    }
    this.apiSamples.push(sample);
  }

  /** Emits both js_longtask_window and network_summary with a shared window_id for correlation. */
  flushWindow(): { windowId: string; longTask: JSLongTaskPayload; network: ReturnType<typeof aggregateApiWindow> } | null {
    const endMs = this.now();
    if (endMs <= this.windowStartMs) return null;

    this.windowSeq += 1;
    const windowId = `rn-win-${this.windowSeq}`;
    const longTask: JSLongTaskPayload = {
      window_duration_ms: Math.round(endMs - this.windowStartMs),
      longtask_count: this.longTaskCount,
      total_blocking_ms: Math.round(this.totalBlockingMs),
      max_task_ms: Math.round(this.maxTaskMs),
      dropped_entries: this.droppedEntries,
    };

    const network = aggregateApiWindow(this.apiSamples, {
      observationStartMs: this.observationStartMs,
      windowStartMs: this.windowStartMs,
      windowEndMs: endMs,
    });

    if (longTask.window_duration_ms > 0 && longTask.window_duration_ms <= 300_000) {
      try { this.bridge.enqueueEvent('js_longtask_window', this.scene, windowId, JSON.stringify(longTask)); }
      catch { /* independent from the logical-call denominator */ }
    }
    if (network && network.call_count > 0) {
      try { this.bridge.enqueueEvent('network_summary', this.scene, windowId, JSON.stringify(network)); }
      catch { /* never replay a partial window into a different scene */ }
    }

    this.windowStartMs = endMs;
    this.longTaskCount = 0;
    this.totalBlockingMs = 0;
    this.maxTaskMs = 0;
    this.droppedEntries = 0;
    this.apiSamples = [];
    return { windowId, longTask, network };
  }

  captureJSError(error: Error, fatal: boolean): void {
    const frames = (error.stack ?? '')
      .split('\n')
      .slice(1, 33)
      .map(line => line.trim())
      .filter(Boolean)
      .map(line => ({ symbol: line, in_app: true }));

    const cleanMessage = scrubDiagnosticText(error.message || "error");
    const fingerprint = `js-${error.name}-${cleanMessage.slice(0, 48).replace(/[^a-zA-Z0-9_-]/g, '_')}`;
    const payload: Record<string, unknown> = {
      fingerprint,
      title: `${error.name}: ${cleanMessage}`.slice(0, 256),
      fatal,
      exception_type: error.name,
      thread_name: 'js',
      frames: frames.length > 0 ? frames : [{ symbol: error.name, in_app: true }],
    };
    const attached = selectBreadcrumbsForAttach(this.breadcrumbs.snapshot());
    if (attached.breadcrumbs.length > 0) {
      payload.breadcrumbs = attached.breadcrumbs;
    }
    this.bridge.enqueueEvent('crash', this.scene, null, JSON.stringify(payload));
  }

  /** Records a custom multi-stage business journey trace via the Native bridge. */
  recordCustomJourney(params: {
    journeyName: string;
    status?: 'success' | 'failure' | 'cancelled' | 'timeout';
    durationMs?: number;
    stages?: Array<{ name: string; duration_ms: number }>;
    errorCode?: string;
  }): void {
    const payload: Record<string, unknown> = {
      journey_name: params.journeyName,
      status: params.status ?? 'success',
    };
    if (typeof params.durationMs === 'number' && Number.isFinite(params.durationMs) && params.durationMs >= 0) {
      payload.duration_ms = params.durationMs;
    }
    if (params.errorCode) {
      payload.error_code = params.errorCode;
    }
    if (params.stages && params.stages.length > 0) {
      payload.stages = params.stages.slice(0, 16);
    }
    this.bridge.enqueueEvent('custom_scene', this.scene, null, JSON.stringify(payload));
  }

  private resetObservation(): void {
    const t = this.now();
    this.observationStartMs = t;
    this.windowStartMs = t;
    this.longTaskCount = 0;
    this.totalBlockingMs = 0;
    this.maxTaskMs = 0;
    this.droppedEntries = 0;
    this.apiSamples = [];
  }
}
