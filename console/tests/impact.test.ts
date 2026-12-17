import assert from 'node:assert/strict';
import test from 'node:test';
import { calendar, compareImpact, keyOf, ratio, wasteShare, type ActionGroup } from '../src/impact.ts';

test('impact uses the current volume and rejects incompatible or ambiguous comparisons', () => {
  const scope = {
    app: 'media',
    name: 'play',
    scene: 'feed',
    version: '2',
    policy: 'native',
    budget_ms: 1500,
    sample_rate_ppm: 100000,
    installs: 100,
    total: { success_pct: 70, completed: 100 },
  } as ActionGroup;
  const old = { ...scope, version: '1', total: { ...scope.total, success_pct: 90, completed: 300 } };
  assert.equal(compareImpact(scope, [old])?.extra, 20);
  assert.equal(compareImpact(old, [scope])?.extra, -60);
  assert.equal(compareImpact(scope, [old, old]), null);
  assert.equal(compareImpact(scope, [{ ...old, total: { ...old.total, success_pct: 0 } }])?.relative, null);
  for (const change of [
    { policy: 'other' },
    { sample_rate_ppm: 10 },
    { scene: 'detail' },
    { app: 'other' },
    { budget_ms: 500 },
    { version: '2' },
  ]) {
    assert.equal(compareImpact(scope, [{ ...old, ...change }]), null);
    if (change.version !== '2') assert.notEqual(keyOf(scope), keyOf({ ...scope, ...change }));
  }
  assert.equal(compareImpact(scope, [{ ...old, installs: 99 }]), null);
});
test('missing days, unknown bytes and insufficient outcomes never turn into success', () => {
  assert.equal(ratio(8, 9), null);
  assert.equal(ratio(0, 10), 0);
  assert.equal(wasteShare({ measured: 0, wire: 100, waste: 0 } as any), null);
  assert.equal(wasteShare({ measured: 3, wire: 0, waste: 0 } as any), null);
  assert.equal(wasteShare({ measured: 10, wire: 100, waste: 20 } as any), 20);
  assert.deepEqual(calendar({}, '2026-06-30', '2026-07-02'), ['2026-06-30', '2026-07-01', '2026-07-02']);
});
