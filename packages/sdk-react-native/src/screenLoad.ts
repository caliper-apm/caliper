import {
  MAX_DURATION_MS,
  SCREEN_LOAD_TIMEOUT_MS,
  SCREEN_NAME_MAX_BYTES,
  defaultMonotonicNowMs,
  truncateUtf8,
} from './sessionContext.ts';

export type ScreenLoadResult = 'success' | 'aborted' | 'timeout';

export interface ScreenLoadPayload {
  screen_name: string;
  ttid_ms?: number;
  ttfd_ms?: number;
  result: ScreenLoadResult;
}

export type TimeoutScheduler = (callback: () => void, delayMs: number) => () => void;

export interface StartScreenLoadOptions {
  /** Override scene attached to the emitted `screen_load` event (defaults to normalized screen name). */
  scene?: string;
  /**
   * When `true`, `markInitialDisplay()` records `ttid_ms` and keeps the handle open until
   * `reportFullyDrawn()` is called (or the screen aborts / times out, in which case `ttid_ms`
   * is still emitted with `result: 'success'` and `ttfd_ms` is omitted — never imputed).
   * Defaults to `false`.
   */
  waitForFullDisplay?: boolean;
  /** Timeout in milliseconds before emitting `result: 'timeout'` if first frame never arrives (default: 30_000). */
  timeoutMs?: number;
  /** Optional monotonic clock override (defaults to adapter monotonic clock / `performance.now`). */
  monotonicNowMs?: () => number;
  /** Optional custom timeout scheduler (primarily for deterministic unit tests). */
  scheduleTimeout?: TimeoutScheduler;
}

export function normalizeScreenName(screenName: string): string {
  const trimmed = typeof screenName === 'string' ? screenName.trim() : '';
  const truncated = truncateUtf8(trimmed, SCREEN_NAME_MAX_BYTES);
  return truncated.length > 0 ? truncated : 'unknown';
}

function clampDurationMs(rawMs: number): number {
  if (!Number.isFinite(rawMs) || rawMs <= 0) return 0;
  return Math.min(rawMs, MAX_DURATION_MS);
}

function defaultScheduleTimeout(callback: () => void, delayMs: number): () => void {
  const timer = setTimeout(callback, delayMs);
  if (typeof (timer as { unref?: () => void }).unref === 'function') {
    (timer as { unref?: () => void }).unref?.();
  }
  return () => clearTimeout(timer);
}

/**
 * Tracks one screen's Time to Initial Display (TTID) and optional Time to Full Display (TTFD).
 * Emits at most one `screen_load` payload and guarantees:
 * - `ttid_ms` is always present when `result === 'success'`
 * - `ttfd_ms` is emitted only when `reportFullyDrawn()` is explicitly called and is always `>= ttid_ms`
 * - `aborted` / `timeout` before first frame omit `ttid_ms` and `ttfd_ms`
 */
export class ScreenLoadHandle {
  readonly screenName: string;
  readonly scene: string;
  private readonly monotonicNow: () => number;
  private readonly waitForFullDisplay: boolean;
  private readonly onComplete: (payload: ScreenLoadPayload, scene: string) => void;
  private readonly onClosed?: () => void;
  private readonly startMonoMs: number;
  private cancelTimer: (() => void) | null = null;
  private recordedTtidMs: number | null = null;
  private pendingTtfdMs: number | null = null;
  private finished = false;

  constructor(params: {
    screenName: string;
    scene?: string;
    waitForFullDisplay?: boolean;
    timeoutMs?: number;
    monotonicNowMs?: () => number;
    scheduleTimeout?: TimeoutScheduler;
    onComplete: (payload: ScreenLoadPayload, scene: string) => void;
    onClosed?: () => void;
  }) {
    this.screenName = normalizeScreenName(params.screenName);
    this.scene = params.scene?.trim() || this.screenName;
    this.waitForFullDisplay = params.waitForFullDisplay === true;
    this.monotonicNow = params.monotonicNowMs ?? defaultMonotonicNowMs;
    this.onComplete = params.onComplete;
    this.onClosed = params.onClosed;
    this.startMonoMs = this.monotonicNow();

    const timeoutMs = params.timeoutMs ?? SCREEN_LOAD_TIMEOUT_MS;
    if (Number.isFinite(timeoutMs) && timeoutMs > 0) {
      const scheduler = params.scheduleTimeout ?? defaultScheduleTimeout;
      this.cancelTimer = scheduler(() => {
        this.timeout();
      }, timeoutMs);
    }
  }

  get isFinished(): boolean {
    return this.finished;
  }

  get ttidMs(): number | null {
    return this.recordedTtidMs;
  }

  /** Marks the first rendered frame / React commit callback (TTID). */
  markInitialDisplay(): ScreenLoadPayload | null {
    if (this.finished) return null;
    if (this.recordedTtidMs === null) {
      this.recordedTtidMs = clampDurationMs(this.monotonicNow() - this.startMonoMs);
    }
    if (this.pendingTtfdMs !== null) {
      const ttfd = Math.max(this.recordedTtidMs, this.pendingTtfdMs);
      return this.emit({
        screen_name: this.screenName,
        ttid_ms: this.recordedTtidMs,
        ttfd_ms: ttfd,
        result: 'success',
      });
    }
    if (!this.waitForFullDisplay) {
      return this.emit({
        screen_name: this.screenName,
        ttid_ms: this.recordedTtidMs,
        result: 'success',
      });
    }
    return null;
  }

  /**
   * Explicitly reports Time to Full Display (TTFD).
   * Never imputed automatically; always clamped so `ttfd_ms >= ttid_ms`.
   */
  reportFullyDrawn(): ScreenLoadPayload | null {
    if (this.finished) return null;
    const elapsed = clampDurationMs(this.monotonicNow() - this.startMonoMs);
    if (this.recordedTtidMs !== null) {
      const ttfd = Math.max(this.recordedTtidMs, elapsed);
      return this.emit({
        screen_name: this.screenName,
        ttid_ms: this.recordedTtidMs,
        ttfd_ms: ttfd,
        result: 'success',
      });
    }
    // Called before first frame (e.g., cached data ready immediately); hold until TTID fires.
    this.pendingTtfdMs = elapsed;
    return null;
  }

  /**
   * Called when the user navigates away before completion.
   * Emits `result: 'aborted'` if first frame never rendered, or `result: 'success'` (TTID only)
   * if first frame had already rendered while waiting for optional TTFD.
   */
  abort(): ScreenLoadPayload | null {
    if (this.finished) return null;
    if (this.recordedTtidMs !== null) {
      return this.emit({
        screen_name: this.screenName,
        ttid_ms: this.recordedTtidMs,
        result: 'success',
      });
    }
    return this.emit({
      screen_name: this.screenName,
      result: 'aborted',
    });
  }

  /**
   * Called when the 30 s screen-load timeout expires.
   * Emits `result: 'timeout'` if first frame never rendered, or `result: 'success'` (TTID only)
   * if first frame had already rendered while waiting for optional TTFD.
   */
  timeout(): ScreenLoadPayload | null {
    if (this.finished) return null;
    if (this.recordedTtidMs !== null) {
      return this.emit({
        screen_name: this.screenName,
        ttid_ms: this.recordedTtidMs,
        result: 'success',
      });
    }
    return this.emit({
      screen_name: this.screenName,
      result: 'timeout',
    });
  }

  /** Silently cancels pending timers without emitting (used on teardown/dispose). */
  cancel(): void {
    if (this.finished) return;
    this.finished = true;
    this.clearTimer();
    this.onClosed?.();
  }

  private emit(payload: ScreenLoadPayload): ScreenLoadPayload {
    this.finished = true;
    this.clearTimer();
    try {
      this.onComplete(payload, this.scene);
    } catch {
      // Fail-closed: never throw from screen-load telemetry.
    }
    this.onClosed?.();
    return payload;
  }

  private clearTimer(): void {
    if (this.cancelTimer) {
      try {
        this.cancelTimer();
      } catch {
        // ignore
      }
      this.cancelTimer = null;
    }
  }
}

export interface NavigationScreenLoadHost {
  setRouteScene(scene: string): void;
  startScreenLoad(screenName: string, options?: StartScreenLoadOptions): ScreenLoadHandle;
}

export interface NavigationScreenLoadTrackerOptions {
  /** Predicate selecting routes that explicitly invoke `reportFullyDrawn()` after TTID. */
  waitForFullDisplay?: (screenName: string) => boolean;
  /** Default timeout in ms before emitting `timeout` (default: 30_000). */
  timeoutMs?: number;
  /**
   * Optional first-frame scheduler invoked on every `onRouteChange` (e.g., `requestAnimationFrame`
   * or a React commit callback wrapper). If omitted, call `onFirstRender()` from your screen's
   * first commit/layout callback.
   */
  scheduleFirstRender?: (callback: () => void) => (() => void) | void;
  /** Optional timeout scheduler override for deterministic tests. */
  scheduleTimeout?: TimeoutScheduler;
}

/**
 * Navigation helper for React Navigation / Expo Router / custom RN routers:
 * - starts a `screen_load` timer on route change and syncs the active scene
 * - aborts any unfinished prior route's screen load when the user leaves early
 * - marks TTID on first render/commit callback and optionally records TTFD via `reportFullyDrawn()`
 */
export class NavigationScreenLoadTracker {
  private readonly host: NavigationScreenLoadHost;
  private readonly options: NavigationScreenLoadTrackerOptions;
  private activeHandle: ScreenLoadHandle | null = null;
  private cancelScheduledRender: (() => void) | null = null;

  constructor(host: NavigationScreenLoadHost, options: NavigationScreenLoadTrackerOptions = {}) {
    this.host = host;
    this.options = options;
  }

  get activeScreenLoad(): ScreenLoadHandle | null {
    return this.activeHandle && !this.activeHandle.isFinished ? this.activeHandle : null;
  }

  /** Call when navigation transitions to a new route/screen. */
  onRouteChange(
    routeName: string,
    overrides?: { waitForFullDisplay?: boolean; timeoutMs?: number },
  ): ScreenLoadHandle {
    this.abortActive();
    const normalized = normalizeScreenName(routeName);
    this.host.setRouteScene(normalized);

    const waitForFullDisplay =
      overrides?.waitForFullDisplay ?? this.options.waitForFullDisplay?.(normalized) ?? false;
    const handle = this.host.startScreenLoad(normalized, {
      scene: normalized,
      waitForFullDisplay,
      timeoutMs: overrides?.timeoutMs ?? this.options.timeoutMs,
      scheduleTimeout: this.options.scheduleTimeout,
    });
    this.activeHandle = handle;

    if (this.options.scheduleFirstRender) {
      const cancel = this.options.scheduleFirstRender(() => {
        if (this.activeHandle === handle && !handle.isFinished) {
          handle.markInitialDisplay();
        }
      });
      this.cancelScheduledRender = typeof cancel === 'function' ? cancel : null;
    }

    return handle;
  }

  /** Call from the screen's first render / `useEffect` / `onLayout` commit callback to record TTID. */
  onFirstRender(routeName?: string): ScreenLoadPayload | null {
    const active = this.activeScreenLoad;
    if (!active) return null;
    if (routeName !== undefined && normalizeScreenName(routeName) !== active.screenName) {
      return null;
    }
    return active.markInitialDisplay();
  }

  /** Call when the screen's primary content finishes loading to record optional TTFD. */
  reportFullyDrawn(routeName?: string): ScreenLoadPayload | null {
    const active = this.activeScreenLoad;
    if (!active) return null;
    if (routeName !== undefined && normalizeScreenName(routeName) !== active.screenName) {
      return null;
    }
    return active.reportFullyDrawn();
  }

  /** Call when the active route blurs/unmounts before completing initial display. */
  abortActive(routeName?: string): ScreenLoadPayload | null {
    this.clearScheduledRender();
    const active = this.activeScreenLoad;
    if (!active) return null;
    if (routeName !== undefined && normalizeScreenName(routeName) !== active.screenName) {
      return null;
    }
    const payload = active.abort();
    if (this.activeHandle === active) {
      this.activeHandle = null;
    }
    return payload;
  }

  /** Silently cancels pending timers/render callbacks without emitting. */
  dispose(): void {
    this.clearScheduledRender();
    if (this.activeHandle) {
      this.activeHandle.cancel();
      this.activeHandle = null;
    }
  }

  private clearScheduledRender(): void {
    if (this.cancelScheduledRender) {
      try {
        this.cancelScheduledRender();
      } catch {
        // ignore
      }
      this.cancelScheduledRender = null;
    }
  }
}

export function createNavigationScreenLoadTracker(
  host: NavigationScreenLoadHost,
  options: NavigationScreenLoadTrackerOptions = {},
): NavigationScreenLoadTracker {
  return new NavigationScreenLoadTracker(host, options);
}
