import type { CustomJourneyReport, FluencySceneReport, ScreenLoadReport } from './types.ts';

export type Evidence =
  | { kind: 'scroll'; row?: FluencySceneReport }
  | { kind: 'load'; row?: ScreenLoadReport }
  | { kind: 'refresh'; row?: CustomJourneyReport };

export const feed = 'home_feed';
export const refreshJourney = 'feed_refresh_pipeline';

// Only use the server's merged estimates for this scope. In particular, a
// missing full display time cannot be replaced by a first-frame measurement.
export function measurement(evidence: Evidence): number | null {
  if (evidence.kind === 'scroll') {
    const frame = evidence.row;
    if (!frame?.total_frames || frame.missing_reason || !frame.algorithm) return null;
    return frame.jank_rate_pct ?? null;
  }
  const q = evidence.kind === 'load' ? evidence.row?.ttfd_p90_ms : evidence.row?.duration_p90_ms;
  return q?.missing_reason ? null : q?.value ?? null;
}

export function difference(before: Evidence, after: Evidence): number | null {
  if (before.kind !== after.kind) return null;
  if (before.kind === 'scroll' && after.kind === 'scroll' &&
      before.row?.algorithm !== after.row?.algorithm) return null;
  const a = measurement(before);
  const b = measurement(after);
  return a == null || b == null ? null : b - a;
}
