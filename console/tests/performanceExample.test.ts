import test from 'node:test';
import assert from 'node:assert/strict';
import { difference, feed, measurement, refreshJourney, type Evidence } from '../src/performanceExample.ts';
import type { FluencySceneReport, QuantileResult } from '../src/types.ts';

const q = (value: number | null): QuantileResult => ({ value, sample_size: 100 });

function scroll(overrides: Partial<FluencySceneReport> = {}): Evidence {
  return { kind: 'scroll', row: {
    scene: feed, algorithm: 'ios_display_link', total_windows: 10, valid_windows: 10,
    zero_frame_windows: 0, total_frames: 100, jank_frames: 3, jank_rate_pct: 3, severity: 'warning',
    frame_p90_ms: q(15), stall_window_count: 1, ...overrides,
  } };
}

test('jank compares percentage points and keeps missing or incompatible windows out of the delta', () => {
  const smooth = scroll({ jank_frames: 0, jank_rate_pct: 0 });
  assert.equal(difference(scroll(), smooth), -3);
  assert.equal(difference(smooth, scroll()), 3);
  assert.equal(measurement(scroll({ total_frames: 0, jank_rate_pct: 0 })), null);
  assert.equal(measurement(scroll({ jank_rate_pct: null })), null);
  assert.equal(measurement(scroll({ missing_reason: 'incompatible_algorithm' })), null);
  assert.equal(difference(scroll(), scroll({ algorithm: 'flutter_frame_timings' })), null);
  assert.equal(difference(scroll(), { kind: 'scroll' }), null);
});

test('first display never substitutes for missing or gated full display', () => {
  const load = (ttfd: QuantileResult): Evidence => ({ kind: 'load', row: {
    screen_name: feed, total_count: 100, success_count: 100, aborted_count: 0, timeout_count: 0,
    success_rate_pct: 100, ttid_p50_ms: q(50), ttid_p90_ms: q(100), ttid_p95_ms: q(120), ttid_p99_ms: q(150),
    ttfd_count: 100, ttfd_coverage_pct: 100, ttfd_p50_ms: q(150), ttfd_p90_ms: ttfd,
    ttfd_p95_ms: q(400), ttfd_p99_ms: q(500),
  } });
  assert.equal(measurement(load(q(null))), null);
  assert.equal(measurement(load({ ...q(200), missing_reason: 'insufficient_samples' })), null);
  assert.equal(difference(load(q(350)), load(q(200))), -150);
  assert.equal(difference(load(q(200)), scroll()), null);
});

test('refresh uses the measured end-to-end P90 independently of the stage percentiles', () => {
  const refresh: Evidence = { kind: 'refresh', row: {
    journey_name: refreshJourney, total_count: 100, success_count: 100, failure_count: 0,
    timeout_count: 0, cancelled_count: 0, success_rate_pct: 100,
    duration_p50_ms: q(180), duration_p90_ms: q(270), duration_p95_ms: q(320), duration_p99_ms: q(400),
    stages: ['network_fetch', 'json_decode'].map(name => ({
      name, sample_count: 100, p50_ms: q(80), p90_ms: q(200), p95_ms: q(260),
    })),
  } };
  assert.equal(measurement(refresh), 270);
  assert.equal(difference({ kind: 'refresh' }, refresh), null);
});
