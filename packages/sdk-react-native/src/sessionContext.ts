/**
 * Session-context contract primitives (spec/session-context-contract.md, v1.12 M2).
 *
 * Pure, dependency-free helpers shared by the React Native adapter:
 * - breadcrumb normalization (UTF-8 byte bounds, code-point safe)
 * - exact Go `encoding/json` byte sizing + breadcrumb attachment selection
 * - span attribute sanitization
 * - launch_type classification
 *
 * NOTE: the adapter never generates `session_id`. The Native SDK owns the session and attaches
 * `session_id` to every event routed through the native bridge.
 */

export const BREADCRUMB_CAPACITY = 200;
export const BREADCRUMB_CATEGORY_MAX_BYTES = 32;
export const BREADCRUMB_MESSAGE_MAX_BYTES = 256;
export const BREADCRUMB_ATTACH_BUDGET_BYTES = 32_768;
export const BREADCRUMB_DEFAULT_CATEGORY = 'custom';

export const SESSION_INACTIVITY_TIMEOUT_MS = 1_800_000;
export const MAX_DURATION_MS = 600_000;
export const SCREEN_LOAD_TIMEOUT_MS = 30_000;
export const SCREEN_NAME_MAX_BYTES = 64;

export const SPAN_NAME_MAX_BYTES = 64;
export const SPAN_MAX_ATTRIBUTES = 16;
export const SPAN_ATTR_VALUE_MAX_BYTES = 128;
export const SPAN_ATTR_KEY_PATTERN = /^[a-z0-9_.]{1,32}$/;
export const SPAN_MAX_CHECKPOINTS = 16;
export const SPAN_CHECKPOINT_NAME_MAX_BYTES = 48;

export const TRACE_ID_PATTERN = /^[a-f0-9]{32}$/;
export const SPAN_ID_PATTERN = /^[a-f0-9]{16}$/;
const ZERO_TRACE_ID = '00000000000000000000000000000000';
const ZERO_SPAN_ID = '0000000000000000';

/** Returns monotonic milliseconds when available, falling back to Date.now(). */
export function defaultMonotonicNowMs(): number {
  if (typeof globalThis.performance?.now === 'function') {
    return globalThis.performance.now();
  }
  return Date.now();
}

export function isValidTraceId(value: unknown): value is string {
  return typeof value === 'string' && TRACE_ID_PATTERN.test(value) && value !== ZERO_TRACE_ID;
}

export function isValidSpanId(value: unknown): value is string {
  return typeof value === 'string' && SPAN_ID_PATTERN.test(value) && value !== ZERO_SPAN_ID;
}

/** Generates a crypto-random (when available) non-zero lowercase hex identifier of `byteLen * 2` chars. */
export function generateNonZeroHex(byteLen: number, fillBytes?: (buf: Uint8Array) => void): string {
  const bytes = new Uint8Array(byteLen);
  if (fillBytes) {
    fillBytes(bytes);
  } else if (typeof globalThis.crypto?.getRandomValues === 'function') {
    globalThis.crypto.getRandomValues(bytes);
  } else {
    for (let i = 0; i < byteLen; i += 1) {
      bytes[i] = Math.floor(Math.random() * 256);
    }
  }
  let nonZero = false;
  let hex = '';
  for (let i = 0; i < byteLen; i += 1) {
    if (bytes[i] !== 0) nonZero = true;
    hex += bytes[i].toString(16).padStart(2, '0');
  }
  return nonZero ? hex : `${'0'.repeat(byteLen * 2 - 1)}1`;
}

const REPLACEMENT_CHAR = 0xfffd;

/** UTF-8 byte length of a single Unicode code point. */
function utf8CodePointBytes(cp: number): number {
  if (cp < 0x80) return 1;
  if (cp < 0x800) return 2;
  if (cp < 0x10000) return 3;
  return 4;
}

/**
 * Iterates the code points of a JS string. Lone (unpaired) surrogates are reported as U+FFFD,
 * matching what every UTF-8 encoder on the native side (and Go) ends up transmitting.
 */
function forEachCodePoint(input: string, fn: (cp: number, raw: string) => boolean | void): void {
  for (const ch of input) {
    let cp = ch.codePointAt(0) ?? REPLACEMENT_CHAR;
    let raw = ch;
    if (cp >= 0xd800 && cp <= 0xdfff) {
      cp = REPLACEMENT_CHAR;
      raw = '\ufffd';
    }
    if (fn(cp, raw) === false) return;
  }
}

/** Exact UTF-8 byte length (lone surrogates counted as U+FFFD, 3 bytes). */
export function utf8ByteLength(input: string): number {
  let n = 0;
  forEachCodePoint(input, cp => {
    n += utf8CodePointBytes(cp);
  });
  return n;
}

/** Truncates to at most `maxBytes` UTF-8 bytes without splitting a code point. */
export function truncateUtf8(input: string, maxBytes: number): string {
  if (maxBytes <= 0) return '';
  // Fast path: every UTF-16 unit encodes to <= 3 UTF-8 bytes.
  if (input.length * 3 <= maxBytes && !/[\ud800-\udfff]/.test(input)) return input;
  let bytes = 0;
  let out = '';
  forEachCodePoint(input, (cp, raw) => {
    const b = utf8CodePointBytes(cp);
    if (bytes + b > maxBytes) return false;
    bytes += b;
    out += raw;
    return true;
  });
  return out;
}

export interface Breadcrumb {
  timestamp_ms: number;
  category: string;
  message: string;
}

/** `category`: <= 32 UTF-8 bytes, empty -> "custom". */
export function normalizeBreadcrumbCategory(category: unknown): string {
  const raw = typeof category === 'string' ? category : category == null ? '' : String(category);
  const truncated = truncateUtf8(raw, BREADCRUMB_CATEGORY_MAX_BYTES);
  return truncated.length === 0 ? BREADCRUMB_DEFAULT_CATEGORY : truncated;
}

/** `message`: <= 256 UTF-8 bytes. */
export function scrubDiagnosticText(value: string): string {
  return value.replace(/[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}/gi, '[redacted]')
    .replace(/\bbearer\s+\S+/gi, '[redacted]')
    .replace(/\b(token|secret|password|cookie|api_key|authorization)\s*[:=]\s*\S+/gi, '[redacted]');
}

export function normalizeBreadcrumbMessage(message: unknown): string {
  const raw = typeof message === 'string' ? message : message == null ? '' : String(message);
  return truncateUtf8(raw, BREADCRUMB_MESSAGE_MAX_BYTES);
}

/** Normalizes one breadcrumb per contract (`breadcrumb_normalization_cases`). */
export function normalizeBreadcrumb(input: { timestamp_ms: number; category: unknown; message: unknown }): Breadcrumb {
  const ts = Number.isFinite(input.timestamp_ms) ? Math.trunc(input.timestamp_ms) : 0;
  return {
    timestamp_ms: ts > 0 ? ts : Date.now(),
    category: normalizeBreadcrumbCategory(input.category),
    message: scrubDiagnosticText(normalizeBreadcrumbMessage(input.message)),
  };
}

/**
 * Exact byte length of `s` once encoded as a JSON string by Go `encoding/json` (HTML escaping on).
 * Includes the surrounding quotes.
 */
export function goJsonStringBytes(s: string): number {
  let n = 2;
  forEachCodePoint(s, cp => {
    if (
      cp === 0x22 ||
      cp === 0x5c ||
      cp === 0x08 ||
      cp === 0x0c ||
      cp === 0x0a ||
      cp === 0x0d ||
      cp === 0x09
    ) {
      n += 2;
    } else if (cp < 0x20 || cp === 0x3c || cp === 0x3e || cp === 0x26 || cp === 0x2028 || cp === 0x2029) {
      n += 6;
    } else if (cp === REPLACEMENT_CHAR) {
      // Valid U+FFFD is emitted raw (3 bytes); lone surrogates were mapped to it upstream.
      n += 3;
    } else {
      n += utf8CodePointBytes(cp);
    }
  });
  return n;
}

function goJsonIntBytes(v: number): number {
  return String(Math.trunc(v)).length;
}

// {"timestamp_ms":  ,"category":  ,"message":  }
const CRUMB_FIXED_BYTES = '{"timestamp_ms":'.length + ',"category":'.length + ',"message":'.length + '}'.length;

/** Exact Go `encoding/json` size of one breadcrumb object. */
export function goJsonBreadcrumbBytes(c: Breadcrumb): number {
  return CRUMB_FIXED_BYTES + goJsonIntBytes(c.timestamp_ms) + goJsonStringBytes(c.category) + goJsonStringBytes(c.message);
}

/** Exact Go `encoding/json` size of a breadcrumb JSON array (`[]` when empty). */
export function goJsonBreadcrumbArrayBytes(crumbs: readonly Breadcrumb[]): number {
  if (crumbs.length === 0) return 2;
  let n = 2 + (crumbs.length - 1);
  for (const c of crumbs) n += goJsonBreadcrumbBytes(c);
  return n;
}

/**
 * Keeps the most recent crumbs whose exact Go JSON array serialization fits `budgetBytes`,
 * returned in chronological order (`breadcrumb_attach_cases`).
 */
export function selectBreadcrumbsForAttach(
  crumbs: readonly Breadcrumb[],
  budgetBytes: number = BREADCRUMB_ATTACH_BUDGET_BYTES,
): { breadcrumbs: Breadcrumb[]; jsonBytes: number } {
  let total = 2; // "[]"
  let start = crumbs.length;
  const floor = Math.max(0, crumbs.length - BREADCRUMB_CAPACITY);
  for (let i = crumbs.length - 1; i >= floor; i -= 1) {
    const add = goJsonBreadcrumbBytes(crumbs[i]) + (start < crumbs.length ? 1 : 0);
    if (total + add > budgetBytes) break;
    total += add;
    start = i;
  }
  return { breadcrumbs: crumbs.slice(start), jsonBytes: total };
}

/** Bounded breadcrumb ring buffer (capacity 200, oldest dropped first). */
export class BreadcrumbRing {
  private readonly capacity: number;
  private items: Breadcrumb[] = [];

  constructor(capacity: number = BREADCRUMB_CAPACITY) {
    this.capacity = Math.max(1, Math.trunc(capacity));
  }

  add(crumb: { timestamp_ms: number; category: unknown; message: unknown }): Breadcrumb {
    const n = normalizeBreadcrumb(crumb);
    this.items.push(n);
    if (this.items.length > this.capacity) {
      this.items.splice(0, this.items.length - this.capacity);
    }
    return n;
  }

  snapshot(): Breadcrumb[] {
    return this.items.slice();
  }

  get size(): number {
    return this.items.length;
  }

  clear(): void {
    this.items = [];
  }
}

function attrValueToString(v: unknown): string | null {
  if (typeof v === 'string') return v;
  if (typeof v === 'number') return Number.isFinite(v) ? String(v) : null;
  if (typeof v === 'boolean' || typeof v === 'bigint') return String(v);
  return null;
}

/**
 * Span attribute sanitization (`span_attribute_sanitize_cases`), fail-closed:
 * drop keys not matching `^[a-z0-9_.]{1,32}$`, sort ascending, keep first 16,
 * truncate values to 128 UTF-8 bytes on a code-point boundary.
 */
export function sanitizeSpanAttributes(input: Record<string, unknown> | null | undefined): Record<string, string> {
  const out: Record<string, string> = {};
  if (!input || typeof input !== 'object') return out;
  const keys = Object.keys(input)
    .filter(k => SPAN_ATTR_KEY_PATTERN.test(k) && !/(^|[_.])(authorization|cookie|password|passwd|secret|token|apikey|api_key|email|phone)([_.]|$)/.test(k))
    .sort(); // keys are ASCII after filtering, so UTF-16 order == Go byte order
  let kept = 0;
  for (const k of keys) {
    if (kept >= SPAN_MAX_ATTRIBUTES) break;
    const v = attrValueToString(input[k]);
    if (v === null) continue;
    out[k] = truncateUtf8(scrubDiagnosticText(v.split(/[?#]/, 1)[0]), SPAN_ATTR_VALUE_MAX_BYTES);
    kept += 1;
  }
  return out;
}

export type LaunchType = 'cold' | 'warm' | 'hot';

/** `launch_type_cases`: first foreground -> cold; otherwise UI retained -> hot, else warm. */
export function classifyLaunchType(
  firstForegroundInProcess: boolean,
  uiRetained: boolean,
): { launch_type: LaunchType; cold_start: boolean } {
  if (firstForegroundInProcess) return { launch_type: 'cold', cold_start: true };
  return { launch_type: uiRetained ? 'hot' : 'warm', cold_start: false };
}
