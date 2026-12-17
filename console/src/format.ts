import type { QuantileResult } from './types.ts';

const MISSING_LABELS: Record<string, string> = {
  insufficient_distinct_installs: 'Too few distinct installs',
  incomplete_install_evidence: 'Incomplete install evidence',
  incompatible_memory_kind: 'Different memory measurements',
  missing_device_mix: 'Incomplete model data',
  device_mix_changed: 'Device mix differs by more than 20 pp',
  mixed_build_app_or_policy: 'Mixed build, app or policy',
  missing_ttfd: 'Full display unavailable',
  no_observations: 'No observations',
  insufficient_samples: 'Insufficient samples',
  missing_denominator: 'Missing denominator',
  histogram_overflow: 'Overflow (>120s)',
  incompatible_policy: 'Incompatible policy',
  incompatible_algorithm: 'Mixed algorithms',
  baseline_no_observations: 'Baseline missing',
  candidate_no_observations: 'Candidate missing',
  baseline_insufficient_samples: 'Baseline n < gate',
  candidate_insufficient_samples: 'Candidate n < gate',
  baseline_missing_denominator: 'Baseline missing denom',
  candidate_missing_denominator: 'Candidate missing denom',
  baseline_incompatible_algorithm: 'Baseline mixed algo',
  candidate_incompatible_algorithm: 'Candidate mixed algo',
  statistically_insignificant: 'Not statistically significant (p ≥ 0.01)',
};

const METRIC_LABELS: Record<string, string> = {
  fatal_install_rate_pct: 'Fatal crashes · affected installs',
  anr_install_rate_pct: 'ANR · affected installs',
  hang_install_rate_pct: 'Hang · affected installs',
  screen_ttfd_p90_ms: 'Full display P90',
  screen_ttfd_coverage_pct: 'Full display coverage',
  startup_cold_p50_ms: 'Cold Start P50',
  startup_cold_p90_ms: 'Cold Start P90',
  startup_cold_p95_ms: 'Cold Start P95',
  startup_cold_p99_ms: 'Cold Start P99',
  fluency_jank_rate_pct: 'Fluency Jank Rate',
  scene_fluency_jank_rate_pct: 'Scene Jank Rate',
  resource_cpu_avg_pct: 'Avg Process CPU',
  resource_memory_peak_p90_mib: 'Peak Memory P90',
  resource_memory_peak_p95_mib: 'Peak Memory P95',
  resource_memory_peak_p99_mib: 'Peak Memory P99',
  scene_memory_peak_p90_mib: 'Scene Peak Memory P90',
  network_api_success_rate_pct: 'API Success Rate',
  network_api_p90_ms: 'API Duration P90',
};

export function missingLabel(reason?: string): string {
  if (!reason) return 'Unavailable';
  return MISSING_LABELS[reason] ?? reason.replace(/_/g, ' ');
}

export function metricLabel(metricId: string): string {
  return METRIC_LABELS[metricId] ?? metricId;
}

/** Zero-Lie formatting: null MUST never render as "0" or "0.0%". */
export function formatValue(value: number | null | undefined, unit: string, missingReason?: string): string {
  if (value === null || value === undefined || !Number.isFinite(value)) {
    return missingReason ? `— (${missingLabel(missingReason)})` : '—';
  }
  if (unit === '%') return `${value.toFixed(2)}%`;
  if (unit === 'ms') return `${Math.round(value).toLocaleString('en-US')} ms`;
  if (unit === 'MiB') return `${Math.round(value).toLocaleString('en-US')} MiB`;
  return `${value.toFixed(2)} ${unit}`.trim();
}

export function formatQuantile(q: QuantileResult | undefined, unit: string): { main: string; sub: string } {
  if (!q) return { main: '—', sub: 'No data' };
  if (q.value === null || q.missing_reason) {
    return {
      main: '—',
      sub: `${missingLabel(q.missing_reason)} · n=${q.sample_size.toLocaleString('en-US')}`,
    };
  }
  const fmtBound = (b: number) => (b >= 10 ? Math.round(b).toLocaleString('en-US') : b.toFixed(1));
  const interval = q.interval ? `(${fmtBound(q.interval[0])}–${fmtBound(q.interval[1])} ${unit}] · ` : '';
  const prec = q.precision === 'ddsketch_2pct' ? ' · ±2%' : '';
  return {
    main: formatValue(q.value, unit),
    sub: `${interval}n=${q.sample_size.toLocaleString('en-US')}${prec}`,
  };
}

export function formatDelta(delta: number | null, unit: string, relPct: number | null): string {
  if (delta === null || !Number.isFinite(delta)) return '—';
  const sign = delta > 0 ? '+' : '';
  const absPart = unit === '%' ? `${sign}${delta.toFixed(2)} pp` : `${sign}${Math.round(delta)} ${unit}`;
  if (relPct === null || !Number.isFinite(relPct)) {
    return absPart;
  }
  const relSign = relPct > 0 ? '+' : '';
  return `${absPart} (${relSign}${relPct.toFixed(1)}%)`;
}

export function formatTime(ms?: number): string {
  if (!ms) return '—';
  return new Date(ms).toISOString().replace('T', ' ').slice(0, 19) + ' UTC';
}

export function formatPValue(p?: number): string {
  if (p === undefined || p === null || !Number.isFinite(p)) return '—';
  if (p < 0.0001) return 'p < 0.0001';
  return `p = ${p.toFixed(4)}`;
}

export function statTestLabel(test?: string): string {
  if (test === 'two_proportion_z') return '2-Prop Z-test';
  if (test === 'ddsketch_ks') return 'DDSketch KS';
  if (test === 'histogram_ks') return 'Histogram KS';
  if (test === 'threshold_only') return 'Threshold gate';
  return '—';
}

// A report contains a bounded sample of stacks, not every stall window.
// Group identical ordered frame lists without conflating different callers.
export function groupStackSamples(samples: string[][] = []) {
  const groups = new Map<string, { frames: string[]; count: number }>();
  for (const frames of samples) {
    const key = JSON.stringify(frames);
    const group = groups.get(key);
    if (group) group.count++;
    else groups.set(key, { frames, count: 1 });
  }
  return Array.from(groups.values());
}
