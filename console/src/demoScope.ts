import type { GlobalFilters, Platform } from './types.ts';

// Both the 14-day and "all" views cover the entire seeded history.
export function sliceKey(f: GlobalFilters): string {
  const device = f.deviceModel || f.osVersion ? `|d=${f.deviceModel}|o=${f.osVersion}` : '';
  return `v=${f.appVersion}|a=${f.adapter}|s=${f.scene}${device}${f.rangeDays === 7 ? '@7' : ''}`;
}

export function compareKey(baseline: string, candidate: string, earlyDay: string, f?: GlobalFilters) {
  const suffix = f?.endDayUtc === earlyDay ? '@early' : f?.rangeDays === 7 ? '@7' : '';
  return `${f?.adapter ? f.adapter + ':' : ''}${baseline}->${candidate}${suffix}`;
}

export const scenarios = ['crash', 'flutter', 'release'] as const;
export type Scenario = typeof scenarios[number];

export function scenarioTarget(scenario: string | null, platform: Platform) {
  switch (scenario) {
    case 'crash': return { tab: 'stability', adapter: '', version: '1.1.0', issue: 'fp-decoder-crash-' + platform } as const;
    case 'flutter': return { tab: 'fluency', adapter: 'flutter', version: '1.1.0', issue: null } as const;
    case 'release': return { tab: 'overview', adapter: 'native', version: '', issue: null } as const;
    default: return null;
  }
}

export const experiences = ['memory', 'cpu', 'business', 'power', 'load', 'scroll', 'refresh', 'mcp'] as const;
export type Experience = typeof experiences[number];
export const demoVersions = ['1.0.0', '1.1.0', '1.2.0'] as const;

export function readExperience(value: string | null) {
  return experiences.find(key => key === value);
}

export function readDemoVersion(value: string | null) {
  return demoVersions.find(version => version === value) ?? '1.1.0';
}

export function exampleTarget(name: Experience) {
  if (name === 'memory' || name === 'cpu') return { tab: 'diagnostics', scene: '' } as const;
  if (name === 'business') return { tab: 'resources', scene: '' } as const;
  if (name === 'power' || name === 'mcp') return { tab: 'power', scene: '' } as const;
  return { tab: 'fluency', scene: name === 'refresh' ? '' : 'home_feed' } as const;
}
