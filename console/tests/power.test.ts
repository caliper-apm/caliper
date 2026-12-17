import test from 'node:test';
import assert from 'node:assert/strict';
import { backgroundSignals, powerSummary, powerDays, powerGroups, reportMean, type PowerBucket } from '../src/power.ts';

test('power rates merge counters and only their own exposure', () => {
  const s = powerSummary([
    { totals: { samples: 1, drop_pp: 1, drain_ms: 300000, charge_used_uah: 1250, charge_ms: 300000, cpu_time_ms: 30000, cpu_covered_ms: 300000 } },
    { totals: { samples: 1, drop_pp: 1, drain_ms: 900000, network_bytes: 0, network_covered_ms: 900000 } },
    { totals: { samples: 1, thermal_unknown: 1, source_external: 1, temp_c_sum: 39, temp_n: 1 } },
  ]);
  assert.equal(s.drain, 6);
  assert.equal(s.charge, 15);
  assert.equal(s.cpu, 10);
  assert.equal(s.temperature, 39);
  assert.equal(s.network, 0);
  assert.equal(s.wake, null);
  assert.equal(s.location, null);
  assert.deepEqual(backgroundSignals(s), []);
  const observed = powerSummary([{ totals: { cpu_time_ms: 60000, cpu_n: 10, cpu_covered_ms: 600000 } }]);
  assert.deepEqual(backgroundSignals(observed).map(signal => signal.key), ['cpu']);
});

test('no missing power measurement becomes zero or a background risk', () => {
  const s = powerSummary([{ totals: { samples: 1, legacy: 1, thermal_unknown: 1, cpu_time_ms: 100, cpu_covered_ms: 100 } }]);
  assert.equal(s.drain, null);
  assert.equal(s.thermal, 0);
  assert.equal(s.battery, null);
  assert.deepEqual(backgroundSignals(s), []);
  assert.equal(powerSummary([]).cpu, null);
});

test('days retain gaps, scopes do not combine foreground and background', () => {
  const point: PowerBucket = { day_utc: '2026-12-01', state: 'foreground', policy_id: 'a', scene: 'feed', app_version: '1', totals: { samples: 1 } };
  const rows: PowerBucket[] = [point, { ...point, state: 'background', day_utc: '2026-12-03' }];
  assert.deepEqual(powerDays(rows), ['2026-12-01','2026-12-02','2026-12-03']);
  assert.deepEqual(powerGroups(rows, r => r.state).map(s => s.samples), [1,1]);
});

test('MetricKit totals have independent denominators and never enter scene rates', () => {
  const totals = {reports: 4, mx_cpu_ms: 8000, mx_cpu_ms_n: 2, mx_background_ms: 0, mx_background_ms_n: 1};
  assert.equal(reportMean(totals, 'cpu_ms', 1000), 4);
  assert.equal(reportMean(totals, 'background_ms', 60000), 0);
  assert.equal(reportMean(totals, 'gpu_ms', 1000), null);
  assert.equal(powerSummary([{totals}]).cpu, null);
  assert.equal(powerSummary([{totals}]).drain, null);
});
