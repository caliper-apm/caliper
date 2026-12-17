import test from 'node:test';
import assert from 'node:assert/strict';
import { compareKey, readDemoVersion, readExperience, scenarioTarget, sliceKey } from '../src/demoScope.ts';
import type { GlobalFilters } from '../src/types.ts';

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
