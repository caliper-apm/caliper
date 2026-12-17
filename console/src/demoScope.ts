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
