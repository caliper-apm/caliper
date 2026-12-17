export interface Outcomes {
  confirmed: number;
  exposed_installs?: number;
  converted_installs?: number;
  crossovers?: number;
  started: number;
  matched: number;
  completed: number;
  success: number;
  failure: number;
  timeout: number;
  cancelled: number;
  timed: number;
  on_time: number;
  excess_ms: number;
  feedback_n: number;
  feedback_ms: number;
  success_pct: number | null;
  transfers: number;
  measured: number;
  wire: number;
  waste: number;
  unknown_bytes: number;
}
export interface ResourceUse {
  count: number;
  measured: number;
  wire: number;
  waste: number;
  reasons: Record<string, number>;
  retries: number;
  retry_bytes: number;
  cache_known: number;
  hits: number;
}
export interface ActionGroup {
  sample_rate_ppm: number;
  app: string;
  name: string;
  scene: string;
  version: string;
  build: string;
  policy: string;
  budget_ms: number;
  total: Outcomes;
  installs: number;
  affected: number;
  bands: Outcomes[];
  devices: Record<string, Outcomes>;
  networks: Record<string, Outcomes>;
  days: Record<string, Outcomes>;
  experiments?: Record<string, Record<string, Outcomes>>;
  resources?: Record<string, ResourceUse>;
  examples?: {
    at: number;
    status: string;
    duration_ms: number | null;
    feedback_ms: number | null;
    error?: string;
    network?: string;
    tier?: string;
    variant?: string;
    stages?: { name: string; duration_ms: number }[];
    transfers?: { resource: string; disposition: string; wire_bytes?: number; retry?: boolean }[];
  }[];
}
export interface ImpactReport {
  groups: ActionGroup[];
  missing_reason?: string;
}

export function ratio(n: number, d: number, minimum = 10) {
  return d >= minimum && d > 0 ? (100 * n) / d : null;
}
export const keyOf = (g: ActionGroup) =>
  JSON.stringify([g.sample_rate_ppm, g.app, g.name, g.scene, g.version, g.build, g.policy, g.budget_ms]);
export function compareImpact(g: ActionGroup, baseline: ActionGroup[]) {
  const matches = baseline.filter(
    (b) =>
      b.app === g.app &&
      b.sample_rate_ppm === g.sample_rate_ppm &&
      b.policy === g.policy &&
      b.name === g.name &&
      b.scene === g.scene &&
      b.version !== g.version &&
      b.budget_ms === g.budget_ms,
  );
  if (matches.length !== 1 || !g.policy || !g.sample_rate_ppm || g.installs < 100 || matches[0].installs < 100)
    return null;
  const b = matches[0].total;
  if (b.success_pct == null || g.total.success_pct == null) return null;
  const pp = g.total.success_pct - b.success_pct;
  return {
    extra: Math.round((-pp * g.total.completed) / 100),
    pp,
    relative: b.success_pct > 0 ? (100 * pp) / b.success_pct : null,
  };
}
export function calendar(days: Record<string, Outcomes>, start?: string, end?: string) {
  const observed = Object.keys(days).sort();
  const first = Date.parse(start || observed[0]),
    last = Date.parse(end || observed[observed.length - 1]);
  const slots: string[] = [];
  for (let t = Math.max(first, last - 365 * 86400000); t <= last; t += 86400000)
    slots.push(new Date(t).toISOString().slice(0, 10));
  return slots;
}
export function wasteShare(o: Outcomes) {
  return o.measured >= 10 ? ratio(o.waste, o.wire, 1) : null;
}
