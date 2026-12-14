import {
  MAX_DURATION_MS,
  SPAN_CHECKPOINT_NAME_MAX_BYTES,
  SPAN_MAX_CHECKPOINTS,
  SPAN_NAME_MAX_BYTES,
  defaultMonotonicNowMs,
  generateNonZeroHex,
  isValidSpanId,
  isValidTraceId,
  sanitizeSpanAttributes,
  truncateUtf8,
} from './sessionContext.ts';

export type SpanStatus = 'ok' | 'error' | 'cancelled';

export interface SpanCheckpoint {
  name: string;
  offset_ms: number;
}

export interface SpanPayload {
  trace_id: string;
  span_id: string;
  parent_span_id?: string;
  name: string;
  start_time_ms: number;
  duration_ms: number;
  status: SpanStatus;
  attributes?: Record<string, string>;
  checkpoints?: SpanCheckpoint[];
}

export interface SpanParentLike {
  readonly traceId: string;
  readonly spanId: string;
}

export interface StartSpanOptions {
  parent?: SpanParentLike | null;
  attributes?: Record<string, unknown>;
  scene?: string;
  wallNowMs?: () => number;
  monotonicNowMs?: () => number;
  fillRandomBytes?: (buf: Uint8Array) => void;
}

const VALID_SPAN_STATUSES = new Set<string>(['ok', 'error', 'cancelled']);

function normalizeSpanName(name: string): string {
  const trimmed = typeof name === 'string' ? name.trim() : '';
  const truncated = truncateUtf8(trimmed, SPAN_NAME_MAX_BYTES);
  return truncated.length > 0 ? truncated : 'unnamed_span';
}

function normalizeCheckpointName(name: string): string {
  const trimmed = typeof name === 'string' ? name.trim() : '';
  return truncateUtf8(trimmed, SPAN_CHECKPOINT_NAME_MAX_BYTES);
}

function generateDistinctSpanId(parentSpanId: string | undefined, fillBytes?: (buf: Uint8Array) => void): string {
  for (let attempt = 0; attempt < 4; attempt += 1) {
    const id = generateNonZeroHex(8, fillBytes);
    if (!parentSpanId || id !== parentSpanId) return id;
  }
  // Guaranteed distinct non-zero 16-hex fallback even under a constant mocked RNG.
  if (!parentSpanId) return '0000000000000001';
  const last = parentSpanId.endsWith('1') ? '2' : '1';
  return `${parentSpanId.slice(0, 15)}${last}`;
}

/**
 * Bounded parent/child generic span reusing W3C 32-hex `trace_id` and 16-hex `span_id`.
 * Fail-closed: sanitizes attributes per contract, clamps checkpoint offsets to `[0, duration_ms]`,
 * measures duration via monotonic clock, and emits at most once via `onEnd`.
 */
export class SpanHandle implements SpanParentLike {
  readonly traceId: string;
  readonly spanId: string;
  readonly parentSpanId?: string;
  readonly name: string;
  readonly startTimeMs: number;
  readonly scene: string;

  private readonly wallNow: () => number;
  private readonly monotonicNow: () => number;
  private readonly fillRandomBytes?: (buf: Uint8Array) => void;
  private readonly onEnd: (payload: SpanPayload, scene: string) => void;
  private readonly startMonoMs: number;
  private readonly rawAttributes: Record<string, unknown> = {};
  private readonly rawCheckpoints: Array<{ name: string; offsetMs: number }> = [];
  private ended = false;

  constructor(params: {
    name: string;
    scene: string;
    parent?: SpanParentLike | null;
    attributes?: Record<string, unknown>;
    wallNowMs?: () => number;
    monotonicNowMs?: () => number;
    fillRandomBytes?: (buf: Uint8Array) => void;
    onEnd: (payload: SpanPayload, scene: string) => void;
  }) {
    this.wallNow = params.wallNowMs ?? (() => Date.now());
    this.monotonicNow = params.monotonicNowMs ?? defaultMonotonicNowMs;
    this.fillRandomBytes = params.fillRandomBytes;
    this.onEnd = params.onEnd;
    this.name = normalizeSpanName(params.name);
    this.scene = params.scene;

    const parent = params.parent;
    if (parent && isValidTraceId(parent.traceId) && isValidSpanId(parent.spanId)) {
      this.traceId = parent.traceId;
      this.parentSpanId = parent.spanId;
    } else {
      this.traceId = generateNonZeroHex(16, this.fillRandomBytes);
      this.parentSpanId = undefined;
    }
    this.spanId = generateDistinctSpanId(this.parentSpanId, this.fillRandomBytes);

    const wall = Math.trunc(this.wallNow());
    this.startTimeMs = Number.isFinite(wall) && wall > 0 ? wall : Date.now();
    this.startMonoMs = this.monotonicNow();

    if (params.attributes) {
      this.setAttributes(params.attributes);
    }
  }

  get isEnded(): boolean {
    return this.ended;
  }

  /** Formats this span as a W3C `traceparent` header value (`00-<trace_id>-<span_id>-01`). */
  toTraceparent(sampled = true): string {
    return `00-${this.traceId}-${this.spanId}-${sampled ? '01' : '00'}`;
  }

  setAttribute(key: string, value: unknown): this {
    if (!this.ended) {
      this.rawAttributes[key] = value;
    }
    return this;
  }

  setAttributes(attributes: Record<string, unknown>): this {
    if (!this.ended && attributes && typeof attributes === 'object') {
      for (const [k, v] of Object.entries(attributes)) {
        this.rawAttributes[k] = v;
      }
    }
    return this;
  }

  /** Records a bounded named checkpoint (max 16 per span, name truncated to 48 UTF-8 bytes). */
  addCheckpoint(name: string, offsetMs?: number): this {
    if (this.ended || this.rawCheckpoints.length >= SPAN_MAX_CHECKPOINTS) return this;
    const normalizedName = normalizeCheckpointName(name);
    if (normalizedName.length === 0) return this;
    const rawOffset =
      typeof offsetMs === 'number' && Number.isFinite(offsetMs)
        ? offsetMs
        : this.monotonicNow() - this.startMonoMs;
    this.rawCheckpoints.push({ name: normalizedName, offsetMs: rawOffset });
    return this;
  }

  /** Starts a child span inheriting this span's `trace_id` and setting `parent_span_id = this.spanId`. */
  startChild(
    name: string,
    options?: { attributes?: Record<string, unknown>; scene?: string },
  ): SpanHandle {
    return new SpanHandle({
      name,
      scene: options?.scene?.trim() || this.scene,
      parent: this,
      attributes: options?.attributes,
      wallNowMs: this.wallNow,
      monotonicNowMs: this.monotonicNow,
      fillRandomBytes: this.fillRandomBytes,
      onEnd: this.onEnd,
    });
  }

  /**
   * Ends the span, measures monotonic duration in `[0, 600000]`, sanitizes attributes,
   * clamps checkpoints to `[0, duration_ms]`, and emits a `span` event once.
   */
  end(status: SpanStatus = 'ok'): SpanPayload | null {
    if (this.ended) return null;
    this.ended = true;

    const rawDuration = this.monotonicNow() - this.startMonoMs;
    const durationMs = !Number.isFinite(rawDuration) || rawDuration <= 0
      ? 0
      : Math.min(rawDuration, MAX_DURATION_MS);
    const safeStatus: SpanStatus = VALID_SPAN_STATUSES.has(status) ? status : 'ok';

    const payload: SpanPayload = {
      trace_id: this.traceId,
      span_id: this.spanId,
      name: this.name,
      start_time_ms: this.startTimeMs,
      duration_ms: durationMs,
      status: safeStatus,
    };
    if (this.parentSpanId) {
      payload.parent_span_id = this.parentSpanId;
    }

    const sanitizedAttrs = sanitizeSpanAttributes(this.rawAttributes);
    if (Object.keys(sanitizedAttrs).length > 0) {
      payload.attributes = sanitizedAttrs;
    }

    if (this.rawCheckpoints.length > 0) {
      payload.checkpoints = this.rawCheckpoints.slice(0, SPAN_MAX_CHECKPOINTS).map(c => ({
        name: c.name,
        offset_ms: !Number.isFinite(c.offsetMs) || c.offsetMs <= 0
          ? 0
          : Math.min(c.offsetMs, durationMs),
      }));
    }

    try {
      this.onEnd(payload, this.scene);
    } catch {
      // Fail-closed: never throw from span telemetry.
    }
    return payload;
  }
}
