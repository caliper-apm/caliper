import type { GlobalFilters, Platform, SessionLookupResponse } from './types.ts';

export interface DemoSessions {
  sessionsByUser?: Record<string, SessionLookupResponse>;
  sessionsByInstall?: Record<string, SessionLookupResponse>;
  sessionsById?: Record<string, SessionLookupResponse>;
}

export function lookupDemoEvents(data: DemoSessions, type: SessionLookupResponse['target_type'], id: string) {
  if (!id) return [];
  const index = type === 'user_hash' ? data.sessionsByUser :
    type === 'install_hash' ? data.sessionsByInstall : data.sessionsById;
  if (index && Object.hasOwn(index, id)) return index[id].events;
  if (type !== 'session_id') return [];
  // Some sessions only occur in the user and install samples. A missing
  // session id is never evidence that an event belongs to the requested one.
  const matches = [...Object.values(data.sessionsByUser ?? {}), ...Object.values(data.sessionsByInstall ?? {})]
    .flatMap(s => s.events).filter(event => event.session_id === id);
  return Array.from(new Map(matches.map(event => [event.event_id, event])).values());
}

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

export type RolloutStage = 'early' | 'regression' | 'fixed';
export interface Comparison { baseline: string; candidate: string; early: boolean }

export function rolloutComparison(stage: RolloutStage): Comparison {
  return { baseline: demoVersions[0], candidate: demoVersions[stage === 'fixed' ? 2 : 1], early: stage === 'early' };
}

export function readComparison(params: URLSearchParams): Comparison | null {
  const baseline = params.get('baseline');
  const candidate = params.get('candidate');
  const stage = params.get('stage');
  if (baseline && candidate) return { baseline, candidate, early: stage === 'early' };
  if (params.get('tour') === 'release' && (stage === 'early' || stage === 'fixed' || stage === 'regression')) {
    return rolloutComparison(stage);
  }
  return null;
}

// Validate URL values against the active release list before any report request.
export function resolveComparison(selection: Comparison | null, versions: string[], tour: boolean): Comparison {
  if (!selection || !versions.includes(selection.baseline) || !versions.includes(selection.candidate)) {
    return { baseline: versions[0] ?? '', candidate: versions[1] ?? '', early: false };
  }
  const early = tour && selection.early && selection.baseline === demoVersions[0] && selection.candidate === demoVersions[1];
  return { ...selection, early };
}

export function writeComparison(params: URLSearchParams, comparison: Comparison) {
  const { baseline, candidate, early } = comparison;
  if (!baseline || !candidate) return;
  params.set('baseline', baseline);
  params.set('candidate', candidate);
  if (early) params.set('stage', 'early');
}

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
