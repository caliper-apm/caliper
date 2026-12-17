export type ActivityState = 'foreground' | 'background' | 'unknown' | 'system_report';
export interface PowerBucket {
  day_utc: string;
  app_version: string;
  scene: string;
  state: ActivityState;
  policy_id: string;
  totals: Record<string, number>;
}
export interface PowerReport { buckets: PowerBucket[] | null }

// Merge durations and deltas before division. An unavailable counter has
// no denominator and must never become a reassuring zero on the chart.
export function powerSummary(rows: Pick<PowerBucket, 'totals'>[]) {
  const sum: Record<string, number> = Object.create(null);
  for (const row of rows) for (const [key, value] of Object.entries(row.totals)) {
    sum[key] = (sum[key] ?? 0) + value;
  }
  const ratio = (value: string, exposure: string, factor = 1) =>
    sum[exposure] > 0 && Number.isFinite(sum[value]) ? sum[value] * factor / sum[exposure] : null;
  const samples = sum.samples ?? 0;
  return {
    samples, legacy: sum.legacy ?? 0, hot: sum.hot ?? 0,
    thermal: samples - (sum.thermal_unknown ?? 0),
    observedMs: sum.observed_ms, usedMs: sum.drain_ms, used: sum.drain_n ?? 0,
    external: sum.source_external ?? 0, mixed: sum.source_mixed ?? 0,
    battery: ratio('battery_pct_sum', 'battery_n'), temperature: ratio('temp_c_sum', 'temp_n'),
    footprint: ratio('footprint_mib_sum', 'footprint_n'),
    drain: ratio('drop_pp', 'drain_ms', 3600000),
    charge: ratio('charge_used_uah', 'charge_ms', 3600),
    cpu: ratio('cpu_time_ms', 'cpu_covered_ms', 100),
    network: ratio('network_bytes', 'network_covered_ms', 60000 / 1024),
    wake: ratio('wake_lock_ms', 'wake_covered_ms', 60),
    location: ratio('location_ms', 'location_covered_ms', 60),
    raw: sum,
  };
}

export function powerGroups(rows: PowerBucket[], key: (row: PowerBucket) => string) {
  const groups = new Map<string, PowerBucket[]>();
  for (const row of rows) {
    const k = key(row);
    const part = groups.get(k) ?? [];
    part.push(row);
    groups.set(k, part);
  }
  return Array.from(groups, ([name, group]) => ({ name, rows: group, ...powerSummary(group) }));
}

export function powerDays(rows: PowerBucket[], from?: string, to?: string) {
  const actual = rows.map(r => r.day_utc).sort();
  const start = Date.parse(from || actual[0]);
  const end = Date.parse(to || actual.at(-1) || '');
  if (!Number.isFinite(start + end) || end < start) return [];
  // Guard against an unbounded axis when querying a long retention period.
  const days = [];
  for (let t = Math.max(start, end - 365 * 86400000); t <= end; t += 86400000) {
    days.push(new Date(t).toISOString().slice(0, 10));
  }
  return days;
}

// Triage hints only. Compare each signal with its own observed duration.
// Never infer a problem from device battery loss alone.
export const minPowerSamples = 10;
export function displayedRate(group: ReturnType<typeof powerSummary>, key: 'drain' | 'cpu' | 'network' | 'wake' | 'location' | 'charge') {
  return group.raw[key + '_n'] >= minPowerSamples ? group[key] : null;
}

export function backgroundSignals(group: ReturnType<typeof powerSummary>) {
  const candidates = [
    ['cpu', 'cpu_covered_ms', 5, '%'],
    ['network', 'network_covered_ms', 256, ' KiB/min'],
    ['wake', 'wake_covered_ms', 6, ' s/min'],
    ['location', 'location_covered_ms', 10, ' s/min'],
  ] as const;
  return candidates.flatMap(([key, coverage, threshold, unit]) => {
    const value = displayedRate(group, key);
    const duration = group.raw[coverage];
    if (value == null || value < threshold || !(duration >= 300000)) return [];
    return [{ key, value, threshold, unit, minutes: duration / 60000 }];
  });
}

export function reportMean(raw: Record<string, number>, metric: string, unit: number) {
  const n = raw['mx_' + metric + '_n'];
  const value = raw['mx_' + metric];
  return n > 0 && Number.isFinite(value) ? value / (n * unit) : null;
}
