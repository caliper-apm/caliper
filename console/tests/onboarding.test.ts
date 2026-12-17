import test from 'node:test';
import assert from 'node:assert/strict';
import { canaryCutoff, firstApp, receivedEvents } from '../src/onboarding.ts';

test('only ingested events from the selected dev application and platform confirm setup', () => {
  const row = { app_id: 'dev.caliper.first', platform: 'android' as const, env: 'dev', event_count: 0,
    app_version: '1', build_number: '1', registered: true, first_seen_ms: 1, last_seen_ms: 1 };
  const unrelated = [row, { ...row, env: 'prod', event_count: 4 },
    { ...row, app_id: 'dev.caliper.demo', event_count: 100 }, { ...row, platform: 'ios' as const, event_count: 1 }];
  assert.equal(receivedEvents(unrelated, row.app_id, 'android'), 0);
  assert.equal(receivedEvents([...unrelated, { ...row, event_count: 2 }], row.app_id, 'android'), 2);
  assert.equal(firstApp(row.app_id), row.app_id);
  assert.equal(firstApp('invalid&platform=ios'), '');
  assert.equal(firstApp(null), '');
});

test('canary dates stay in UTC across year boundaries', () => {
  assert.equal(canaryCutoff('2026-12-30'), '2027-01-03');
  assert.equal(canaryCutoff(), undefined);
});

import { signalPolicy } from '../src/onboarding.ts';

test('a 100% lease is independent of per-signal permissions and event receipts', () => {
  assert.equal(signalPolicy(['fluency'], 1000000, 'custom_scene'), 'disabled');
  assert.equal(signalPolicy(['fluency'], 1000000, 'fluency_window'), 'allowed');
  assert.equal(signalPolicy(['network_summary'], 1000000, 'network_transport'), 'disabled');
  assert.equal(signalPolicy(['network'], 1, 'network_transport'), 'allowed');
  assert.equal(signalPolicy(['custom_scene'], 0, 'custom_scene'), 'paused');
});
