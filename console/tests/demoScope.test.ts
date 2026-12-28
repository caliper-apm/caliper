import test from 'node:test';
import assert from 'node:assert/strict';
import {
  compareKey, demoVersions, lookupDemoEvents, readComparison, readDemoVersion, readExperience,
  resolveComparison, rolloutComparison, scenarioTarget, sliceKey, writeComparison,
} from '../src/demoScope.ts';
import type { GlobalFilters, SessionLookupResponse, SessionTimelineEvent } from '../src/types.ts';

const f: GlobalFilters = { platform: 'android', env: 'prod', appVersion: '1.1.0', adapter: 'flutter', scene: 'flutter_catalog',
  deviceModel: 'Pixel 8', osVersion: 'Android 14', rangeDays: 7 };

test('static reports retain every filter and the comparison direction', () => {
  assert.equal(sliceKey(f), 'v=1.1.0|a=flutter|s=flutter_catalog|d=Pixel 8|o=Android 14@7');
  assert.equal(sliceKey({ ...f, rangeDays: 14, scene: '', deviceModel: '', osVersion: '' }), 'v=1.1.0|a=flutter|s=');
  assert.equal(compareKey('1.2.0','1.1.0','2026-12-08',f), 'flutter:1.2.0->1.1.0@7');
  assert.equal(compareKey('1.0.0','1.1.0','2026-12-08',{ ...f, adapter: 'native', endDayUtc: '2026-12-08' }),
    'native:1.0.0->1.1.0@early');
});

test('the three examples select the correct build, platform and frame algorithm', () => {
  assert.equal(scenarioTarget('crash', 'ios')?.issue, 'fp-decoder-crash-ios');
  assert.equal(scenarioTarget('flutter', 'android')?.adapter, 'flutter');
  assert.equal(scenarioTarget('release', 'ios')?.adapter, 'native');
  assert.equal(scenarioTarget('unknown', 'android'), null);
});

test('shared gate links preserve canary dates, fixes and reversed version pairs', () => {
  const versions = [...demoVersions];
  const keys = ['early', 'regression', 'fixed'] as const;
  for (const stage of keys) {
    const url = new URLSearchParams({ tour: 'release', platform: 'ios' });
    const selection = rolloutComparison(stage);
    writeComparison(url, selection);
    const reopened = resolveComparison(readComparison(new URLSearchParams(url.toString())), versions, true);
    assert.deepEqual(reopened, selection);
    assert.equal(compareKey(reopened.baseline, reopened.candidate, '2026-12-08', {
      ...f, adapter: 'native', rangeDays: 14, endDayUtc: reopened.early ? '2026-12-08' : '2026-12-17',
    }), 'native:1.0.0->' + (stage === 'fixed' ? '1.2.0' : '1.1.0') + (stage === 'early' ? '@early' : ''));
  }
  const reverse = { baseline: '1.2.0', candidate: '1.0.0', early: false };
  const params = new URLSearchParams();
  writeComparison(params, reverse);
  assert.deepEqual(resolveComparison(readComparison(params), versions, false), reverse);
  assert.deepEqual(resolveComparison(rolloutComparison('early'), versions, false), rolloutComparison('regression'));
  assert.deepEqual(resolveComparison({ ...reverse, baseline: 'unknown' }, versions, true), rolloutComparison('regression'));
  assert.deepEqual(readComparison(new URLSearchParams('tour=release&stage=fixed')), rolloutComparison('fixed'));
});

test('a lookup never substitutes the first demo user, another target type or an untagged session', () => {
  const row: SessionTimelineEvent = { event_id: 'one', session_id: 's', occurred_at_ms: 1, platform: 'android',
    env: 'prod', app_id: 'test', app_version: '1', build_number: '1', kind: 'startup', summary: 'startup', install_hash: 'i' };
  const user: SessionLookupResponse = { target_type: 'user_hash', target_hash: 'u', reason: 'test', actor: 'test',
    events: [row, { ...row, event_id: 'two', session_id: undefined }] };
  const data = { sessionsByUser: { u: user }, sessionsByInstall: { i: { ...user, target_hash: 'i', events: [row] } } };
  for (const type of ['user_hash', 'install_hash', 'session_id'] as const) {
    for (const key of ['', 'other', 'constructor']) assert.deepEqual(lookupDemoEvents(data, type, key), []);
  }
  assert.deepEqual(lookupDemoEvents(data, 'user_hash', 'u'), user.events);
  assert.deepEqual(lookupDemoEvents(data, 'install_hash', 'u'), []);
  assert.deepEqual(lookupDemoEvents(data, 'install_hash', 'i'), [row]);
  assert.deepEqual(lookupDemoEvents(data, 'session_id', 's'), [row]);
  assert.deepEqual(lookupDemoEvents({ ...data, sessionsById: { s: { ...user, events: [] } } }, 'session_id', 's'), []);
});

test('demo overview links select a known interaction and version without overriding legacy links', () => {
  for (const name of ['load', 'scroll', 'refresh']) {
    assert.equal(readExperience(name), name);
    assert.equal(scenarioTarget(name, 'ios'), null);
  }
  for (const name of ['crash', 'release', 'flutter', 'unknown', null]) {
    assert.equal(readExperience(name), undefined);
  }
  assert.equal(readDemoVersion(null), '1.1.0');
  assert.equal(readDemoVersion('1.3.0'), '1.1.0');
  assert.equal(readDemoVersion('1.0.0'), '1.0.0');
  assert.equal(readDemoVersion('1.2.0'), '1.2.0');
});
