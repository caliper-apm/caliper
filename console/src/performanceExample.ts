import type { powerSummary } from './power.ts';
import type { FlamegraphReport, HeapDominator, NetworkReport, ResourceSceneReport, CustomJourneyReport, FluencySceneReport, ScreenLoadReport } from './types.ts';

export interface MCPResources { power_by_state: { background?: Record<string, number> }; power_scope: string }
export type Evidence =
  | { kind: 'memory'; row?: HeapDominator }
  | { kind: 'business'; row?: NetworkReport }
  | { kind: 'cpu'; row?: ResourceSceneReport; flame?: FlamegraphReport }
  | { kind: 'power'; row?: ReturnType<typeof powerSummary> }
  | { kind: 'mcp'; row?: ReturnType<typeof powerSummary>; report: MCPResources }
  | { kind: 'scroll'; row?: FluencySceneReport }
  | { kind: 'load'; row?: ScreenLoadReport }
  | { kind: 'refresh'; row?: CustomJourneyReport };

export const feed = 'home_feed';
export const refreshJourney = 'feed_refresh_pipeline';

// Only use the server's merged estimates for this scope. In particular, a
// missing full display time cannot be replaced by a first-frame measurement.
export function measurement(evidence: Evidence): number | null {
  switch (evidence.kind) {
    case 'memory': return evidence.row ? evidence.row.retained_kib / 1024 : null;
    case 'cpu': return evidence.row?.cpu_missing_reason ? null : evidence.row?.avg_cpu_pct ?? null;
    case 'power': return evidence.row?.drain ?? null;
    case 'mcp': return evidence.row?.cpu ?? null;
    case 'business': {
      const row = evidence.row;
      return row?.total_calls && !row.missing_reason && row.failure_breakdown?.business != null
        ? 100 * row.failure_breakdown.business / row.total_calls : null;
    }
  }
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
  if (before.kind === 'memory' && after.kind === 'memory' && before.row?.class_name !== after.row?.class_name) return null;
  if (before.kind === 'scroll' && after.kind === 'scroll' &&
      before.row?.algorithm !== after.row?.algorithm) return null;
  if (before.kind === 'power' && after.kind === 'power' &&
      Math.min(before.row?.used ?? 0, after.row?.used ?? 0) < 100) return null;
  if (before.kind === 'mcp' && after.kind === 'mcp' &&
      Math.min(before.row?.raw.cpu_n ?? 0, after.row?.raw.cpu_n ?? 0) < 100) return null;
  const a = measurement(before);
  const b = measurement(after);
  return a == null || b == null ? null : b - a;
}
