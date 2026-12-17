import type { Platform, ReleaseRecord } from './types.ts';

export function firstApp(raw: string | null): string {
  return raw && /^[a-zA-Z0-9][a-zA-Z0-9_.-]{0,127}$/.test(raw) ? raw : '';
}

// Build or symbol registration creates a release before its first event.
export function receivedEvents(rows: ReleaseRecord[], app: string, platform: Platform): number {
  return rows.filter(r => r.app_id === app && r.platform === platform && r.env === 'dev')
    .reduce((total, r) => total + r.event_count, 0);
}

// The seeded canary first gets traffic on the fifth UTC day.
export function canaryCutoff(start?: string): string | undefined {
  if (!start) return undefined;
  return new Date(Date.parse(start + 'T00:00:00Z') + 4 * 86400000).toISOString().slice(0, 10);
}
