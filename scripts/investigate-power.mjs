#!/usr/bin/env node
// Reproduce the demo with the collector's read-only MCP tools. No LLM required.
import { parseArgs } from 'node:util';

const { values } = parseArgs({ options: {
  server: { type: 'string', default: 'http://127.0.0.1:8080' },
  platform: { type: 'string', default: 'android' },
  app: { type: 'string', default: 'dev.caliper.demo' },
  versions: { type: 'string', default: '1.0.0,1.1.0,1.2.0' },
  scene: { type: 'string' },
} });
if (!['android', 'ios'].includes(values.platform)) throw new Error('Expected --platform android or ios');
const versions = values.versions.split(',').map(s => s.trim());
if (versions.some(s => !s) || versions.length > 10) throw new Error('Supply 1 to 10 comma-separated versions');
const url = new URL('/v1/mcp', values.server);
const headers = { 'Content-Type': 'application/json' };
if (process.env.CALIPER_API_KEY) {
  if (url.protocol !== 'https:' && !['127.0.0.1', 'localhost', '[::1]'].includes(url.hostname))
    throw new Error('Use HTTPS for remote authenticated requests');
  headers['X-Caliper-Key'] = process.env.CALIPER_API_KEY;
}
let id = 0;
async function call(name, args) {
  const response = await fetch(url, {
    method: 'POST', headers, signal: AbortSignal.timeout(15000), redirect: 'error',
    body: JSON.stringify({ jsonrpc: '2.0', id: ++id, method: 'tools/call', params: { name, arguments: args } }),
  });
  if (!response.ok) throw new Error(`${name} HTTP ${response.status}`);
  const { error, result } = await response.json();
  if (error || result?.isError) throw new Error(`${name} ${error?.message ?? result.content[0]?.text}`);
  return JSON.parse(result.content[0].text);
}

const rate = (n, d, factor) => Number.isFinite(n) && d > 0 ? Number((n * factor / d).toFixed(2)) : null;
const scope = { app_id: values.app, platform: values.platform, env: 'prod', scene: values.scene };
const reports = [];
for (const app_version of versions) {
  const args = { ...scope, app_version };
  const [res, net, fluency] = await Promise.all([
    call('caliper_resource_report', { ...args, include_power: true }),
    call('caliper_network_report', args),
    call('caliper_fluency_report', args),
  ]);
  const bg = res.power_by_state?.background ?? {};
  // CPU and device loss can have different eligible windows.
  const background = {
    samples: bg.samples ?? 0, discharge_windows: bg.drain_n ?? 0, cpu_windows: bg.cpu_n ?? 0,
    discharge_minutes: rate(bg.drain_ms, 60000, 1),
    device_loss_pp_h: rate(bg.drop_pp, bg.drain_ms, 3600000),
    process_cpu_pct: rate(bg.cpu_time_ms, bg.cpu_covered_ms, 100),
    network_kib_min: rate(bg.network_bytes, bg.network_covered_ms, 60000 / 1024),
    wake_lock_s_min: rate(bg.wake_lock_ms, bg.wake_covered_ms, 60),
    location_s_min: rate(bg.location_ms, bg.location_covered_ms, 60),
  };
  // These independent reports cover the full scope, not just the background.
  const activity = (fluency.scenes ?? []).map(({ scene, algorithm, total_frames, jank_rate_pct }) =>
    ({ scene, algorithm, total_frames, jank_rate_pct: total_frames ? jank_rate_pct : null }));
  const network = { logical_calls: net.total_calls ?? 0, failures: net.failure_breakdown ?? null };
  const mx = res.power_by_state?.system_report;
  const metric_kit = mx && {
    reports: mx.reports,
    mean_background_min: rate(mx.mx_background_ms, mx.mx_background_ms_n, 1 / 60000),
    mean_cpu_s: rate(mx.mx_cpu_ms, mx.mx_cpu_ms_n, 1 / 1000),
    mean_gpu_s: rate(mx.mx_gpu_ms, mx.mx_gpu_ms_n, 1 / 1000),
  };
  reports.push({ app_version, background, metric_kit, full_scope: { network, activity } });
}
console.log(JSON.stringify({ scope, reports }, null, 2));
