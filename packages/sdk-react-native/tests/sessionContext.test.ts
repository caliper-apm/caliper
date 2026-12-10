import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import {
  BREADCRUMB_ATTACH_BUDGET_BYTES,
  BREADCRUMB_CAPACITY,
  BreadcrumbRing,
  CaliperReactNativeAdapter,
  SCREEN_LOAD_TIMEOUT_MS,
  classifyLaunchType,
  createNavigationScreenLoadTracker,
  goJsonBreadcrumbArrayBytes,
  goJsonStringBytes,
  normalizeBreadcrumb,
  sanitizeSpanAttributes,
  selectBreadcrumbsForAttach,
  truncateUtf8,
  utf8ByteLength,
} from '../src/index.ts';
import type {
  Breadcrumb,
  CaliperNativeBridgeSpec,
  ScreenLoadPayload,
  SpanPayload,
} from '../src/index.ts';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const fixturePath = path.resolve(__dirname, '../../sdk-core/fixtures/contract-vectors.json');
const fixture = JSON.parse(fs.readFileSync(fixturePath, 'utf8'));
const sc = fixture.session_context;

const RE_TRACE_ID = /^[a-f0-9]{32}$/;
const RE_SPAN_ID = /^[a-f0-9]{16}$/;
const RE_SPAN_ATTR = /^[a-z0-9_.]{1,32}$/;
const ZERO_TRACE_ID = '00000000000000000000000000000000';
const ZERO_SPAN_ID = '0000000000000000';

/** Mirrors authoritative server validation in server/internal/protocol/types.go. */
function assertValidScreenLoadPayload(p: ScreenLoadPayload): void {
  assert.ok(utf8ByteLength(p.screen_name) >= 1 && utf8ByteLength(p.screen_name) <= 64);
  assert.ok(['success', 'aborted', 'timeout'].includes(p.result));
  if (p.ttid_ms !== undefined) {
    assert.ok(Number.isFinite(p.ttid_ms) && p.ttid_ms >= 0 && p.ttid_ms <= 600_000);
  }
  if (p.ttfd_ms !== undefined) {
    assert.ok(Number.isFinite(p.ttfd_ms) && p.ttfd_ms >= 0 && p.ttfd_ms <= 600_000);
    assert.ok(p.ttid_ms !== undefined, 'ttfd_ms requires ttid_ms');
    assert.ok(p.ttfd_ms >= p.ttid_ms, 'ttfd_ms must be >= ttid_ms');
  }
  if (p.result === 'success') {
    assert.ok(p.ttid_ms !== undefined, 'ttid_ms required on success');
  }
  assert.equal('session_id' in p, false, 'adapter must not attach session_id inside payload');
}

/** Mirrors authoritative server validation in server/internal/protocol/types.go. */
function assertValidSpanPayload(p: SpanPayload): void {
  assert.match(p.trace_id, RE_TRACE_ID);
  assert.notEqual(p.trace_id, ZERO_TRACE_ID);
  assert.match(p.span_id, RE_SPAN_ID);
  assert.notEqual(p.span_id, ZERO_SPAN_ID);
  if (p.parent_span_id !== undefined) {
    assert.match(p.parent_span_id, RE_SPAN_ID);
    assert.notEqual(p.parent_span_id, ZERO_SPAN_ID);
    assert.notEqual(p.parent_span_id, p.span_id);
  }
  assert.ok(utf8ByteLength(p.name) >= 1 && utf8ByteLength(p.name) <= 64);
  assert.ok(Number.isInteger(p.start_time_ms) && p.start_time_ms > 0);
  assert.ok(Number.isFinite(p.duration_ms) && p.duration_ms >= 0 && p.duration_ms <= 600_000);
  assert.ok(['ok', 'error', 'cancelled'].includes(p.status));
  if (p.attributes !== undefined) {
    const entries = Object.entries(p.attributes);
    assert.ok(entries.length <= 16);
    for (const [k, v] of entries) {
      assert.match(k, RE_SPAN_ATTR);
      assert.ok(utf8ByteLength(v) <= 128);
    }
  }
  if (p.checkpoints !== undefined) {
    assert.ok(p.checkpoints.length <= 16);
    for (const c of p.checkpoints) {
      assert.ok(utf8ByteLength(c.name) >= 1 && utf8ByteLength(c.name) <= 48);
      assert.ok(Number.isFinite(c.offset_ms) && c.offset_ms >= 0 && c.offset_ms <= p.duration_ms);
    }
  }
  assert.equal('session_id' in p, false, 'adapter must not attach session_id inside payload');
}

test('session_context golden vectors: breadcrumb normalization', () => {
  assert.ok(sc.breadcrumb_normalization_cases.length >= 6);
  for (const tc of sc.breadcrumb_normalization_cases) {
    const got = normalizeBreadcrumb(tc.input);
    assert.deepEqual(got, tc.expected);
    assert.equal(utf8ByteLength(got.category), tc.expected_category_len);
    assert.equal(utf8ByteLength(got.message), tc.expected_message_len);
  }
});

test('session_context golden vectors: breadcrumb ring capacity (200, oldest dropped first)', () => {
  const cap = sc.breadcrumb_capacity;
  assert.equal(BREADCRUMB_CAPACITY, cap.capacity);
  const ring = new BreadcrumbRing(cap.capacity);
  for (let i = 1; i <= cap.appends; i += 1) {
    ring.add({ timestamp_ms: i, category: 'log', message: `m${i}` });
  }
  const snap = ring.snapshot();
  assert.equal(snap.length, cap.expected_kept);
  assert.equal(snap[0].timestamp_ms, cap.expected_first_timestamp_ms);
  assert.equal(snap[snap.length - 1].timestamp_ms, cap.appends);
});

test('session_context golden vectors: all 8 breadcrumb attach cases (exact Go JSON bytes)', () => {
  assert.equal(sc.breadcrumb_attach_budget_bytes, BREADCRUMB_ATTACH_BUDGET_BYTES);
  assert.equal(sc.breadcrumb_attach_cases.length, 8);
  const baseTs = 1_763_540_000_000;

  for (const tc of sc.breadcrumb_attach_cases) {
    const crumbs: Breadcrumb[] = [];
    const msg = tc.message_repeat_unit.repeat(tc.message_repeat_count);
    for (let i = 1; i <= tc.count; i += 1) {
      crumbs.push(normalizeBreadcrumb({
        timestamp_ms: baseTs + i,
        category: tc.category,
        message: msg,
      }));
    }
    const sel = selectBreadcrumbsForAttach(crumbs, sc.breadcrumb_attach_budget_bytes);
    assert.equal(sel.breadcrumbs.length, tc.expected_kept, `${tc.name}: kept`);
    assert.equal(sel.jsonBytes, tc.expected_json_bytes, `${tc.name}: jsonBytes`);
    assert.equal(
      goJsonBreadcrumbArrayBytes(sel.breadcrumbs),
      tc.expected_json_bytes,
      `${tc.name}: recomputed array bytes`,
    );
    assert.equal(
      sel.breadcrumbs[0].timestamp_ms,
      tc.expected_first_timestamp_ms,
      `${tc.name}: first timestamp`,
    );
    assert.equal(
      sel.breadcrumbs[sel.breadcrumbs.length - 1].timestamp_ms,
      baseTs + tc.count,
      `${tc.name}: last timestamp`,
    );
  }
});

test('goJsonStringBytes handles HTML chars, line separators, control chars, and lone surrogates', () => {
  assert.equal(goJsonStringBytes('\b\f\n\r\t"\\'), 2 + 7 * 2);
  assert.equal(goJsonStringBytes('<>&\u2028\u2029\u0000\u001f'), 2 + 7 * 6);
  // Lone high surrogate maps to U+FFFD (3 UTF-8 bytes)
  assert.equal(goJsonStringBytes('\ud800'), 2 + 3);
  assert.equal(truncateUtf8('😀😀', 5), '😀');
});

test('session_context golden vectors: span attribute sanitization', () => {
  assert.ok(sc.span_attribute_sanitize_cases.length >= 2);
  for (const tc of sc.span_attribute_sanitize_cases) {
    const got = sanitizeSpanAttributes(tc.input);
    assert.deepEqual(got, tc.expected, tc.name);
    for (const [k, v] of Object.entries(got)) {
      assert.match(k, RE_SPAN_ATTR, `${tc.name}: key ${k}`);
      assert.ok(utf8ByteLength(v) <= 128, `${tc.name}: val bytes for ${k}`);
    }
  }
});

test('session_context golden vectors: launch_type classification', () => {
  assert.equal(sc.launch_type_cases.length, 4);
  for (const tc of sc.launch_type_cases) {
    const got = classifyLaunchType(tc.first_foreground_in_process, tc.ui_retained);
    assert.equal(got.launch_type, tc.expected);
    assert.equal(got.cold_start, tc.expected_cold_start);
  }
});

test('RN adapter normalizes breadcrumbs before bridge forwarding and attaches bounded trail on JS error', () => {
  let clock = 1_763_540_000_000;
  const forwardedCrumbs: Array<{ category: string; message: string }> = [];
  const sent: Array<{ kind: string; scene: string; windowId: string | null; payload: Record<string, unknown> }> = [];
  const bridge: CaliperNativeBridgeSpec = {
    setScene: () => {},
    addBreadcrumb: (category, message) => {
      forwardedCrumbs.push({ category, message });
    },
    notifyFirstFrameReady: () => {},
    enqueueEvent: (kind, scene, windowId, payloadJson) => {
      sent.push({ kind, scene, windowId, payload: JSON.parse(payloadJson) });
    },
  };

  const adapter = new CaliperReactNativeAdapter(bridge, () => clock);
  clock += 1;
  const c1 = adapter.addBreadcrumb('', 'empty category becomes custom');
  assert.equal(c1.category, 'custom');
  assert.deepEqual(forwardedCrumbs[0], { category: 'custom', message: 'empty category becomes custom' });

  clock += 1;
  const c2 = adapter.addBreadcrumb('日本語カテゴリー名前が長すぎる', 'a'.repeat(300));
  assert.equal(c2.category, '日本語カテゴリー名前');
  assert.equal(utf8ByteLength(c2.category), 30);
  assert.equal(utf8ByteLength(c2.message), 256);
  assert.deepEqual(forwardedCrumbs[1], { category: c2.category, message: c2.message });

  // Fill > 32 KiB worth of crumbs and verify captureJSError trims to exact budget
  for (let i = 0; i < 200; i += 1) {
    clock += 1;
    adapter.addBreadcrumb('log', '\b\f'.repeat(128));
  }
  assert.equal(adapter.getBreadcrumbs().length, 200);

  adapter.captureJSError(new Error('boom'), true);
  assert.equal(sent.length, 1);
  assert.equal(sent[0].kind, 'crash');
  const crumbs = sent[0].payload.breadcrumbs as Breadcrumb[];
  assert.ok(Array.isArray(crumbs));
  assert.equal(crumbs.length, 57);
  assert.ok(goJsonBreadcrumbArrayBytes(crumbs) <= BREADCRUMB_ATTACH_BUDGET_BYTES);
  assert.equal('session_id' in sent[0].payload, false);
});

test('screen_load tracker covers TTID, optional TTFD, early TTFD, abort, timeout, and monotonic isolation', () => {
  let wall = 1_763_540_000_000;
  let mono = 1_000;
  const sent: Array<{ kind: string; scene: string; payload: ScreenLoadPayload }> = [];
  const scenes: string[] = [];
  const timers: Array<{ delayMs: number; cb: () => void; cancelled: boolean }> = [];

  const scheduleTimeout = (cb: () => void, delayMs: number) => {
    const entry = { delayMs, cb, cancelled: false };
    timers.push(entry);
    return () => {
      entry.cancelled = true;
    };
  };

  const bridge: CaliperNativeBridgeSpec = {
    setScene: s => scenes.push(s),
    addBreadcrumb: () => {},
    notifyFirstFrameReady: () => {},
    enqueueEvent: (kind, scene, _w, payloadJson) => {
      sent.push({ kind, scene, payload: JSON.parse(payloadJson) });
    },
  };

  const adapter = new CaliperReactNativeAdapter(bridge, () => wall, () => mono);
  const nav = createNavigationScreenLoadTracker(adapter, {
    waitForFullDisplay: name => name === 'CheckoutScreen' || name === 'FeedScreen',
    scheduleTimeout,
  });

  // 1. Standard route: TTID emitted immediately on first render, no ttfd_ms imputed.
  nav.onRouteChange('HomeScreen');
  assert.equal(timers[0].delayMs, SCREEN_LOAD_TIMEOUT_MS);
  // Wall clock jumps backwards (NTP adjustment) while monotonic advances +42 ms.
  wall -= 5_000;
  mono += 42;
  const homePayload = nav.onFirstRender('HomeScreen');
  assert.ok(homePayload);
  assertValidScreenLoadPayload(homePayload);
  assert.equal(homePayload.screen_name, 'HomeScreen');
  assert.equal(homePayload.result, 'success');
  assert.equal(homePayload.ttid_ms, 42);
  assert.equal(homePayload.ttfd_ms, undefined);
  assert.equal(timers[0].cancelled, true);

  // 2. waitForFullDisplay route: TTID then reportFullyDrawn -> both ttid_ms and ttfd_ms emitted.
  nav.onRouteChange('CheckoutScreen');
  mono += 65;
  assert.equal(nav.onFirstRender(), null); // waiting for TTFD
  mono += 185;
  const checkoutPayload = adapter.reportFullyDrawn('CheckoutScreen');
  assert.ok(checkoutPayload);
  assertValidScreenLoadPayload(checkoutPayload);
  assert.equal(checkoutPayload.ttid_ms, 65);
  assert.equal(checkoutPayload.ttfd_ms, 250);
  assert.equal(checkoutPayload.result, 'success');
  // Idempotent second call
  assert.equal(nav.reportFullyDrawn(), null);

  // 3. reportFullyDrawn called BEFORE first frame (cached data) -> ttfd_ms clamped >= ttid_ms.
  const cached = adapter.startScreenLoad('CachedScreen', { scheduleTimeout });
  mono += 10;
  assert.equal(cached.reportFullyDrawn(), null);
  mono += 20;
  const cachedPayload = cached.markInitialDisplay();
  assert.ok(cachedPayload);
  assertValidScreenLoadPayload(cachedPayload);
  assert.equal(cachedPayload.ttid_ms, 30);
  assert.equal(cachedPayload.ttfd_ms, 30);

  // 4. Aborted before first frame when navigating away early -> no ttid_ms/ttfd_ms.
  nav.onRouteChange('SlowDetailsScreen');
  mono += 120;
  nav.onRouteChange('ProfileScreen');
  const aborted = sent.find(e => e.payload.screen_name === 'SlowDetailsScreen');
  assert.ok(aborted);
  assertValidScreenLoadPayload(aborted.payload);
  assert.equal(aborted.payload.result, 'aborted');
  assert.equal(aborted.payload.ttid_ms, undefined);
  assert.equal(aborted.payload.ttfd_ms, undefined);

  // 5. Timeout after 30 s with no first frame -> result: 'timeout', no ttid_ms/ttfd_ms.
  const profileTimer = timers[timers.length - 1];
  assert.equal(profileTimer.cancelled, false);
  profileTimer.cb();
  const timedOut = sent.find(e => e.payload.screen_name === 'ProfileScreen');
  assert.ok(timedOut);
  assertValidScreenLoadPayload(timedOut.payload);
  assert.equal(timedOut.payload.result, 'timeout');
  assert.equal(timedOut.payload.ttid_ms, undefined);
  assert.equal(timedOut.payload.ttfd_ms, undefined);

  // 6. waitForFullDisplay route aborted AFTER TTID -> emits success with ttid_ms only (never imputes ttfd_ms).
  nav.onRouteChange('FeedScreen');
  mono += 55;
  nav.onFirstRender();
  mono += 500;
  const feedAborted = nav.abortActive();
  assert.ok(feedAborted);
  assertValidScreenLoadPayload(feedAborted);
  assert.equal(feedAborted.result, 'success');
  assert.equal(feedAborted.ttid_ms, 55);
  assert.equal(feedAborted.ttfd_ms, undefined);

  // 7. Long UTF-8 screen name truncated safely on code-point boundary.
  const longLoad = adapter.startScreenLoad('画面'.repeat(20), { scheduleTimeout });
  mono += 15;
  const longPayload = longLoad.markInitialDisplay();
  assert.ok(longPayload);
  assertValidScreenLoadPayload(longPayload);
  assert.ok(utf8ByteLength(longPayload.screen_name) <= 64);

  assert.ok(sent.every(e => e.kind === 'screen_load'));
  assert.deepEqual(scenes, ['HomeScreen', 'CheckoutScreen', 'SlowDetailsScreen', 'ProfileScreen', 'FeedScreen']);

  nav.dispose();
  adapter.dispose();
});

test('generic span API supports parent/child trace inheritance, sanitization, clamped checkpoints, and distinct IDs', () => {
  let wall = 1_763_540_000_500;
  let mono = 5_000;
  const sent: Array<{ kind: string; scene: string; payload: SpanPayload }> = [];
  const bridge: CaliperNativeBridgeSpec = {
    setScene: () => {},
    addBreadcrumb: () => {},
    notifyFirstFrameReady: () => {},
    enqueueEvent: (kind, scene, _w, payloadJson) => {
      sent.push({ kind, scene, payload: JSON.parse(payloadJson) });
    },
  };

  const adapter = new CaliperReactNativeAdapter(bridge, () => wall, () => mono);
  adapter.setRouteScene('checkout');

  // Force constant RNG bytes to verify non-zero & distinct child span_id guarantees.
  const constantAllZero = (buf: Uint8Array) => buf.fill(0);
  const root = adapter.startSpan('checkout_flow', {
    attributes: {
      'Bad Key': 'dropped',
      'http.method': 'POST',
      'cart.items': 3,
      'retry': false,
    },
    fillRandomBytes: constantAllZero,
  });
  assert.match(root.toTraceparent(), /^00-[a-f0-9]{32}-[a-f0-9]{16}-01$/);

  mono += 25;
  root.addCheckpoint('validate_cart');
  // Explicitly out-of-range checkpoints must clamp into [0, duration_ms]
  root.addCheckpoint('negative_offset', -50);
  root.addCheckpoint('future_offset', 999_999);
  root.addCheckpoint(''); // blank dropped
  root.addCheckpoint('a'.repeat(80)); // truncated to 48 bytes

  const child = adapter.startSpan('payment_rpc', root);
  assert.equal(child.traceId, root.traceId);
  assert.equal(child.parentSpanId, root.spanId);
  assert.notEqual(child.spanId, root.spanId);

  const grandchild = child.startChild('sign_request');
  assert.equal(grandchild.traceId, root.traceId);
  assert.equal(grandchild.parentSpanId, child.spanId);
  assert.notEqual(grandchild.spanId, child.spanId);

  mono += 35;
  const gcPayload = grandchild.end('ok');
  mono += 40;
  const childPayload = child.end('error');
  // Second end is idempotent no-op
  assert.equal(child.end('cancelled'), null);

  // Wall clock jumps backwards; monotonic still yields 100 ms total for root
  wall -= 10_000;
  const rootPayload = root.end('ok');

  assert.ok(gcPayload && childPayload && rootPayload);
  assertValidSpanPayload(gcPayload);
  assertValidSpanPayload(childPayload);
  assertValidSpanPayload(rootPayload);

  assert.equal(rootPayload.parent_span_id, undefined);
  assert.equal(rootPayload.duration_ms, 100);
  assert.deepEqual(rootPayload.attributes, {
    'cart.items': '3',
    'http.method': 'POST',
    retry: 'false',
  });
  assert.equal(rootPayload.checkpoints?.length, 4);
  assert.deepEqual(rootPayload.checkpoints?.[0], { name: 'validate_cart', offset_ms: 25 });
  assert.deepEqual(rootPayload.checkpoints?.[1], { name: 'negative_offset', offset_ms: 0 });
  assert.deepEqual(rootPayload.checkpoints?.[2], { name: 'future_offset', offset_ms: 100 });
  assert.equal(utf8ByteLength(rootPayload.checkpoints?.[3].name ?? ''), 48);

  assert.equal(childPayload.trace_id, rootPayload.trace_id);
  assert.equal(childPayload.parent_span_id, rootPayload.span_id);
  assert.equal(childPayload.status, 'error');
  assert.equal(childPayload.duration_ms, 75);

  assert.equal(gcPayload.trace_id, rootPayload.trace_id);
  assert.equal(gcPayload.parent_span_id, childPayload.span_id);
  assert.equal(gcPayload.duration_ms, 35);

  assert.equal(sent.length, 3);
  assert.ok(sent.every(e => e.kind === 'span' && e.scene === 'checkout'));
});

test('span enforces 16-checkpoint cap and 600000 ms max duration', () => {
  let mono = 100;
  const sent: SpanPayload[] = [];
  const bridge: CaliperNativeBridgeSpec = {
    setScene: () => {},
    addBreadcrumb: () => {},
    notifyFirstFrameReady: () => {},
    enqueueEvent: (_k, _s, _w, payloadJson) => {
      sent.push(JSON.parse(payloadJson));
    },
  };
  const adapter = new CaliperReactNativeAdapter(bridge, () => 1_763_540_000_000, () => mono);
  const span = adapter.startSpan('long_job');
  for (let i = 0; i < 25; i += 1) {
    mono += 10;
    span.addCheckpoint(`cp_${i}`);
  }
  mono += 900_000;
  const payload = span.end('cancelled');
  assert.ok(payload);
  assertValidSpanPayload(payload);
  assert.equal(payload.duration_ms, 600_000);
  assert.equal(payload.status, 'cancelled');
  assert.equal(payload.checkpoints?.length, 16);
  assert.equal(sent.length, 1);
});

test('navigation tracker scheduleFirstRender fires TTID and cancels cleanly on early route change; invalid span parent fails closed', () => {
  let mono = 500;
  const sent: Array<{ kind: string; payload: Record<string, unknown> }> = [];
  const bridge: CaliperNativeBridgeSpec = {
    setScene: () => {},
    addBreadcrumb: () => {},
    notifyFirstFrameReady: () => {},
    enqueueEvent: (kind, _s, _w, payloadJson) => {
      sent.push({ kind, payload: JSON.parse(payloadJson) });
    },
  };
  const adapter = new CaliperReactNativeAdapter(bridge, () => 1_763_540_000_000, () => mono);

  const scheduledRenders: Array<{ cb: () => void; cancelled: boolean }> = [];
  const nav = createNavigationScreenLoadTracker(adapter, {
    timeoutMs: 0,
    scheduleFirstRender: cb => {
      const entry = { cb, cancelled: false };
      scheduledRenders.push(entry);
      return () => {
        entry.cancelled = true;
      };
    },
  });

  nav.onRouteChange('SplashScreen');
  mono += 10;
  nav.onRouteChange('MainScreen');
  assert.equal(scheduledRenders[0].cancelled, true);
  // Stale callback must be ignored
  scheduledRenders[0].cb();

  mono += 35;
  scheduledRenders[1].cb();
  const screenEvents = sent.filter(e => e.kind === 'screen_load');
  assert.equal(screenEvents.length, 2);
  assert.equal(screenEvents[0].payload.screen_name, 'SplashScreen');
  assert.equal(screenEvents[0].payload.result, 'aborted');
  assert.equal(screenEvents[1].payload.screen_name, 'MainScreen');
  assert.equal(screenEvents[1].payload.result, 'success');
  assert.equal(screenEvents[1].payload.ttid_ms, 35);

  // Invalid all-zero parent fails closed to fresh valid root trace
  const safeRoot = adapter.startSpan('safe_root', {
    parent: { traceId: ZERO_TRACE_ID, spanId: ZERO_SPAN_ID },
  });
  mono += 12;
  const sp = safeRoot.end('ok');
  assert.ok(sp);
  assertValidSpanPayload(sp);
  assert.equal(sp.parent_span_id, undefined);

  nav.dispose();
  adapter.dispose();
});
