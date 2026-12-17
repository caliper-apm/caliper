export type Platform = 'android' | 'ios';
export type EnvName = 'prod' | 'staging' | 'dev';
export type AdapterFilter = '' | 'native' | 'react-native' | 'flutter';

export interface GlobalFilters {
  appId?: string;
  platform: Platform;
  env: EnvName;
  appVersion: string;
  adapter: AdapterFilter;
  scene: string;
  deviceModel: string;
  osVersion: string;
  rangeDays: 0 | 7 | 14;
  startDayUtc?: string;
  endDayUtc?: string;
}

export interface DimensionsResponse {
  devices: string[];
  os_versions: string[];
  scenes: string[];
}

export interface HistogramBucket {
  label: string;
  lower: number;
  upper: number | null;
  count: number;
}

export interface DailyTrendPoint {
  day_utc: string;
  dominant_version?: string;
  startup_p50_ms: number | null;
  startup_p90_ms: number | null;
  startup_p95_ms: number | null;
  startup_p99_ms: number | null;
  startup_samples: number;
  jank_rate_pct: number | null;
  fluency_windows: number;
  api_success_rate_pct: number | null;
  api_p90_ms: number | null;
  api_calls: number;
  avg_cpu_pct: number | null;
  memory_p90_mib: number | null;
  memory_p95_mib: number | null;
  memory_p99_mib: number | null;
  resource_windows: number;
  crash_events: number;
  anr_events: number;
  abnormal_exit_events: number;
}

export interface DimensionSlice {
  dimension: 'version' | 'adapter' | 'scene' | 'device' | 'os';
  key: string;
  startup_p90_ms: number | null;
  startup_p95_ms: number | null;
  startup_p99_ms: number | null;
  startup_samples: number;
  jank_rate_pct: number | null;
  fluency_windows: number;
  api_success_rate_pct: number | null;
  api_p90_ms: number | null;
  api_calls: number;
  avg_cpu_pct: number | null;
  memory_p90_mib: number | null;
  issue_events: number;
}

export interface SourceHealthReport {
  status: 'healthy' | 'warning' | 'degraded';
  platform: Platform;
  storage_engine: string;
  total_stored_events: number;
  ingest_accepted: number;
  ingest_duplicates: number;
  ingest_rejected: number;
  ingest_accept_pct: number;
  total_releases: number;
  symbol_mapped_releases: number;
  symbol_coverage_pct: number | null;
  symbol_bundles_count: number;
  fluency_total_windows: number;
  fluency_zero_windows: number;
  zero_frame_ratio_pct: number | null;
  uptime_seconds: number;
}

export interface NetworkFailureCounts {
  http?: number;
  business?: number;
  parse?: number;
  network?: number;
  timeout?: number;
}

export interface HealthResponse {
  status: string;
  uptime_seconds: number;
  storage: {
    engine: string;
    total_events: number;
    release_count: number;
    issue_count: number;
  };
}

export interface ReleaseRecord {
  app_id: string;
  platform: Platform;
  env: string;
  app_version: string;
  build_number: string;
  git_sha?: string;
  symbol_id?: string;
  adapter?: string;
  binary_size_bytes?: number;
  binary_artifact_kind?: string;
  registered: boolean;
  first_seen_ms: number;
  last_seen_ms: number;
  event_count: number;
}

export interface SymbolRecord {
  symbol_id: string;
  app_id: string;
  platform: Platform;
  env: string;
  app_version: string;
  build_number: string;
  git_sha?: string;
  kind: string;
  sha256: string;
  size_bytes: number;
  uploaded_at_ms: number;
}

export interface QuantileResult {
  value: number | null;
  interval?: [number, number];
  sample_size: number;
  precision?: string;
  missing_reason?: string;
}

export interface LaunchTypeReport {
  launch_type: 'warm' | 'hot';
  success_count: number;
  aborted_count: number;
  timeout_count: number;
  total_p50_ms: QuantileResult;
  total_p90_ms: QuantileResult;
  total_p95_ms: QuantileResult;
  total_p99_ms: QuantileResult;
  total_buckets?: HistogramBucket[];
}

export interface StartupReport {
  platform: Platform;
  app_version?: string;
  success_count: number;
  aborted_count: number;
  timeout_count: number;
  staged_coverage_pct: number | null;
  total_p50_ms: QuantileResult;
  total_p90_ms: QuantileResult;
  total_p95_ms: QuantileResult;
  total_p99_ms: QuantileResult;
  native_init_p90_ms: QuantileResult;
  runtime_init_p90_ms: QuantileResult;
  first_frame_p90_ms: QuantileResult;
  total_buckets?: HistogramBucket[];
  warm?: LaunchTypeReport;
  hot?: LaunchTypeReport;
}

export interface FluencySceneReport {
  scene: string;
  algorithm: string;
  total_windows: number;
  valid_windows: number;
  zero_frame_windows: number;
  total_frames: number;
  jank_frames: number;
  jank_rate_pct: number | null;
  ui_jank_rate_pct?: number | null;
  raster_jank_rate_pct?: number | null;
  severity: string;
  missing_reason?: string;
  frame_p90_ms: QuantileResult;
  frame_buckets?: HistogramBucket[];
  stall_window_count: number;
  sample_stall_stacks?: string[][];
}

export interface ResourceSceneReport {
  scene: string;
  memory_kind?: string;
  resource_windows: number;
  avg_cpu_pct: number | null;
  cpu_missing_reason?: string;
  memory_peak_p50_mib: QuantileResult;
  memory_peak_p90_mib: QuantileResult;
  memory_peak_p95_mib: QuantileResult;
  memory_peak_p99_mib: QuantileResult;
  js_longtask_windows: number;
  js_longtask_count: number;
  avg_js_blocking_ms_per_window: number | null;
  js_max_task_ms: number | null;
}

export interface TransportOpReport {
  operation: string;
  method: string;
  sample_count: number;
  success_rate_pct: number | null;
  connection_reuse_rate_pct: number | null;
  dns_p90_ms: QuantileResult;
  tcp_p90_ms: QuantileResult;
  tls_p90_ms: QuantileResult;
  ttfb_p90_ms: QuantileResult;
  body_p90_ms: QuantileResult;
  total_p90_ms: QuantileResult;
  total_p95_ms: QuantileResult;
  total_p99_ms: QuantileResult;
}

export interface NetworkReport {
  summary_windows: number;
  total_calls: number;
  failed_calls: number;
  failure_breakdown?: NetworkFailureCounts;
  success_rate_pct: number | null;
  missing_reason?: string;
  duration_p50_ms: QuantileResult;
  duration_p90_ms: QuantileResult;
  duration_buckets?: HistogramBucket[];
  status_codes?: Record<string, number>;
  operations: TransportOpReport[];
}

export interface NetworkTransportSample {
  failure_domain?: string;
  longest_measured_stage?: string;
  longest_measured_ms?: number;
  event_id: string;
  occurred_at_ms: number;
  app_id: string;
  platform: Platform;
  env: string;
  app_version: string;
  build_number: string;
  adapter?: string;
  scene?: string;
  device_model?: string;
  os_version?: string;
  install_hash?: string;
  user_hash?: string;
  operation: string;
  method: string;
  status_code?: number;
  result: string;
  dns_ms?: number;
  tcp_ms?: number;
  tls_ms?: number;
  ttfb_ms?: number;
  body_ms?: number;
  total_ms: number;
  connection_reused?: boolean;
  protocol?: string;
  network_type?: string;
  trace_id?: string;
  span_id?: string;
}

export interface JourneyStageReport {
  name: string;
  sample_count: number;
  p50_ms: QuantileResult;
  p90_ms: QuantileResult;
  p95_ms: QuantileResult;
}

export interface CustomJourneyReport {
  journey_name: string;
  total_count: number;
  success_count: number;
  failure_count: number;
  timeout_count: number;
  cancelled_count: number;
  success_rate_pct: number | null;
  missing_reason?: string;
  duration_p50_ms: QuantileResult;
  duration_p90_ms: QuantileResult;
  duration_p95_ms: QuantileResult;
  duration_p99_ms: QuantileResult;
  duration_buckets?: HistogramBucket[];
  stages?: JourneyStageReport[];
  error_codes?: Record<string, number>;
}

export interface ScreenLoadReport {
  screen_name: string;
  total_count: number;
  success_count: number;
  aborted_count: number;
  timeout_count: number;
  success_rate_pct: number | null;
  missing_reason?: string;
  ttid_p50_ms: QuantileResult;
  ttid_p90_ms: QuantileResult;
  ttid_p95_ms: QuantileResult;
  ttid_p99_ms: QuantileResult;
  ttid_buckets?: HistogramBucket[];
  ttfd_count: number;
  ttfd_coverage_pct: number | null;
  ttfd_p50_ms: QuantileResult;
  ttfd_p90_ms: QuantileResult;
  ttfd_p95_ms: QuantileResult;
  ttfd_p99_ms: QuantileResult;
}

export interface SpanCheckpoint {
  name: string;
  offset_ms: number;
}

export interface SpanRecord {
  event_id: string;
  app_id: string;
  platform: Platform;
  env: string;
  app_version: string;
  build_number: string;
  adapter?: string;
  scene?: string;
  session_id?: string;
  trace_id: string;
  span_id: string;
  parent_span_id?: string;
  name: string;
  status: 'ok' | 'error' | 'cancelled' | string;
  start_time_ms: number;
  duration_ms: number;
  attributes?: Record<string, string>;
  checkpoints?: SpanCheckpoint[];
}

export interface SpanMetricReport {
  name: string;
  total_count: number;
  root_count: number;
  ok_count: number;
  error_count: number;
  cancelled_count: number;
  error_rate_pct: number | null;
  missing_reason?: string;
  duration_p50_ms: QuantileResult;
  duration_p90_ms: QuantileResult;
  duration_p95_ms: QuantileResult;
  duration_p99_ms: QuantileResult;
  duration_buckets?: HistogramBucket[];
}

export interface TraceSummary {
  trace_id: string;
  root_name: string;
  app_id: string;
  platform: Platform;
  env: string;
  app_version: string;
  adapter?: string;
  scene?: string;
  session_id?: string;
  start_time_ms: number;
  total_duration_ms: number;
  span_count: number;
  error_count: number;
}

export interface DiagnosticArtifactBlob {
  contentType: string;
  blob: Blob;
  text?: string;
}

export interface StackFrame {
  module?: string;
  symbol: string;
  file?: string;
  line?: number;
  address?: string;
  in_app?: boolean;
}

export interface Breadcrumb {
  timestamp_ms: number;
  category: string;
  message: string;
}

export interface IssueSummary {
  fingerprint: string;
  kind: string;
  title: string;
  fatal: boolean;
  exception_type?: string;
  exit_reason?: string;
  event_count: number;
  affected_installs: number;
  first_seen_ms: number;
  last_seen_ms: number;
  releases: string[];
  device_breakdown?: Record<string, number>;
  os_breakdown?: Record<string, number>;
  release_breakdown?: Record<string, number>;
  sample_user_hash?: string;
  sample_install_hash?: string;
  sample_session_id?: string;
  sample_event_id?: string;
  status?: IssueStatus;
  assignee?: string;
  note?: string;
  resolved_in_version?: string;
  state_updated_at_ms?: number;
  sample_frames?: StackFrame[];
  sample_breadcrumbs?: Breadcrumb[];
  symbol_status?: string;
  resolved_frames?: number;
  matched_symbols?: string[];
}

export type IssueStatus = 'open' | 'in_progress' | 'resolved' | 'ignored';

export interface IssueState {
  fingerprint: string;
  status: IssueStatus;
  assignee?: string;
  note?: string;
  resolved_in_version?: string;
  updated_at_ms: number;
}

export interface SamplingPolicy {
  policy_id: string;
  app_id: string;
  platform: Platform;
  env: string;
  rate_ppm: number;
  lease_ttl_ms: number;
  max_events_24h: number;
  enabled_collectors: string[];
  updated_at_ms?: number;
}

export interface BinarySizeComparison {
  baseline_bytes?: number;
  candidate_bytes?: number;
  baseline_kind?: string;
  candidate_kind?: string;
  delta_bytes?: number;
  delta_pct?: number;
  comparable: boolean;
  reason?: string;
}

export interface ReleaseGateReport {
  platform: Platform;
  env: string;
  baseline_version: string;
  candidate_version: string;
  verdict: 'pass' | 'block' | 'gated';
  exit_code: number;
  score_valid: boolean;
  baseline_cohort: { installs: number };
  candidate_cohort: { installs: number };
  device_mix_distance_pct?: number;
  new_fatal_issues?: number;
  missing_required: string[];
  required_metrics: string[];
  health_score: number | null;
  score_formula: string;
  candidate_symbol_bound: boolean;
  binary_size?: BinarySizeComparison;
  regressed_count: number;
  gated_count: number;
  evaluated_count: number;
  blocking_reasons: string[];
  warnings: string[];
  metrics: MetricComparison[];
  scene_findings: RegressionFinding[];
  markdown_summary: string;
}

export interface OverviewReport {
  platform: Platform;
  app_version?: string;
  startup: StartupReport;
  fluency: FluencySceneReport[];
  resources: ResourceSceneReport[];
  network: NetworkReport;
  top_issues: IssueSummary[];
}

export interface MetricComparison {
  metric_id: string;
  unit: string;
  direction: 'lower_is_better' | 'higher_is_better';
  baseline_value: number | null;
  baseline_sample_size: number;
  candidate_value: number | null;
  candidate_sample_size: number;
  absolute_delta: number | null;
  relative_pct: number | null;
  status: 'regressed' | 'improved' | 'neutral' | 'gated';
  gate_reason?: string;
  stat_test?: 'two_proportion_z' | 'histogram_ks' | 'threshold_only';
  p_value?: number;
  statistically_significant?: boolean;
  baseline_ci95?: [number, number];
  candidate_ci95?: [number, number];
}

export interface RegressionFinding {
  scope: string;
  scene?: string;
  algorithm?: string;
  impact_score: number;
  excess_jank_frames?: number;
  comparison: MetricComparison;
}

export interface RegressionScanReport {
  platform: Platform;
  baseline_version: string;
  candidate_version: string;
  alpha: number;
  verdict: string;
  regressed_count: number;
  findings: RegressionFinding[];
}

export interface SessionTimelineEvent {
  event_id: string;
  occurred_at_ms: number;
  app_id: string;
  platform: Platform;
  env: string;
  app_version: string;
  build_number: string;
  adapter?: string;
  install_hash: string;
  user_hash?: string;
  session_id?: string;
  kind: string;
  scene?: string;
  summary: string;
  breadcrumbs?: Breadcrumb[];
}

export interface SessionLookupResponse {
  target_type: 'session_id' | 'install_hash' | 'user_hash';
  target_hash: string;
  reason: string;
  actor: string;
  events: SessionTimelineEvent[];
}

export interface DiagnosticArtifactRecord {
  event_id: string;
  occurred_at_ms: number;
  app_id: string;
  platform: Platform;
  env: string;
  app_version: string;
  build_number: string;
  session_id?: string;
  artifact_type: 'screenshot' | 'layout_snapshot';
  trigger_event_id: string;
  trigger_kind: string;
  content_type: string;
  size_bytes: number;
  sha256: string;
  masked: boolean;
  width_px?: number;
  height_px?: number;
  upload_status: string;
}

export interface AuditLogEntry {
  audit_id: string;
  timestamp_ms: number;
  actor: string;
  role: string;
  action: string;
  target_type: string;
  target_hash: string;
  reason: string;
  remote_ip?: string;
  result_count: number;
}

export interface CPUProfileRecord {
  profile_id: string;
  occurred_at_ms: number;
  app_id: string;
  platform: Platform;
  env: string;
  app_version: string;
  build_number: string;
  scene: string;
  runtime: 'native' | 'hermes' | 'dart';
  thread_name?: string;
  sample_interval_ms: number;
  duration_ms: number;
  total_samples: number;
}

export interface FlameNode {
  name: string;
  depth: number;
  self_samples: number;
  total_samples: number;
  self_pct: number;
  total_pct: number;
  children?: FlameNode[];
}

export interface FlamegraphReport {
  profile_id: string;
  platform: Platform;
  app_version: string;
  build_number: string;
  scene: string;
  runtime: 'native' | 'hermes' | 'dart';
  thread_name?: string;
  sample_interval_ms: number;
  duration_ms: number;
  total_samples: number;
  symbolicated: boolean;
  root: FlameNode;
}

export interface HeapDominator {
  class_name: string;
  instance_count: number;
  retained_kib: number;
  retainer_path?: string[];
}

export interface HeapSnapshotRecord {
  snapshot_id: string;
  occurred_at_ms: number;
  platform: Platform;
  app_version: string;
  build_number: string;
  scene: string;
  trigger_reason: string;
  memory_kind: string;
  total_allocated_kib: number;
  total_retained_kib: number;
  memory_limit_kib?: number;
  dominators: HeapDominator[];
}

export interface HeapDominatorDiff {
  candidate_retainer_path?: string[];
  path_snapshot_id?: string;
  comparable?: boolean;
  class_name: string;
  baseline_mib: number;
  candidate_mib: number;
  delta_mib: number;
  baseline_instances: number;
  candidate_instances: number;
  suspect: boolean;
}

export interface HeapCompareReport {
  platform: Platform;
  baseline_version: string;
  candidate_version: string;
  baseline_retained_mib: number;
  candidate_retained_mib: number;
  delta_retained_mib: number;
  dominator_diffs: HeapDominatorDiff[];
}

export interface RemoteLogTask {
  task_id: string;
  app_id: string;
  platform: Platform;
  target_type: 'install_hash' | 'user_hash';
  target_hash: string;
  reason: string;
  requested_by: string;
  status: 'pending' | 'completed' | 'expired';
  max_bytes: number;
  created_at_ms: number;
  expires_at_ms: number;
  completed_at_ms?: number;
  uploaded_bytes?: number;
  sha256?: string;
}

export interface CompareReport {
  platform: Platform;
  baseline_version: string;
  candidate_version: string;
  verdict: 'regressed' | 'improved' | 'neutral' | 'inconclusive';
  regressed_count: number;
  gated_count: number;
  metrics: MetricComparison[];
}

export interface AlertRule {
  window_minutes?: number;
  min_failures?: number;
  delay_seconds?: number;
  journey_name?: string;
  rule_id: string;
  name: string;
  app_id: string;
  platform: Platform;
  env: string;
  app_version?: string;
  scene?: string;
  metric_id: string;
  operator: 'gt' | 'lt';
  threshold: number;
  min_samples: number;
  webhook_url: string;
  webhook_format: 'generic' | 'feishu' | 'slack' | 'discord';
  cooldown_sec: number;
  enabled: boolean;
  updated_at_ms?: number;
}

export interface AlertIncident {
  incident_id: string;
  rule_id: string;
  rule_name: string;
  app_id: string;
  platform: Platform;
  metric_id: string;
  status: 'firing' | 'resolved';
  observed_value: number | null;
  threshold: number;
  sample_size: number;
  triggered_at_ms: number;
  last_evaluated_ms: number;
  resolved_at_ms?: number;
  delivery_status?: string;
  delivery_http_status?: number;
  delivery_error?: string;
}
