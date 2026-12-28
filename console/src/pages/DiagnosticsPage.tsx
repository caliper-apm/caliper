import { useEffect, useMemo, useRef, useState, type FormEvent } from 'react';
import type { ECBasicOption } from 'echarts/types/dist/shared';
import { api, IS_DEMO_MODE } from '../api.ts';
import { EChart } from '../components/EChart.tsx';
import { formatQuantile, formatTime, formatValue, missingLabel } from '../format.ts';
import { t, type Lang } from '../i18n.ts';
import type {
  CPUProfileRecord,
  FlameNode,
  FlamegraphReport,
  GlobalFilters,
  HeapCompareReport,
  ReleaseRecord,
  RemoteLogTask,
  SessionLookupResponse,
  SpanMetricReport,
  SpanRecord,
  TraceSummary,
} from '../types.ts';

interface Props {
  focus?: import('../demoScope.ts').Experience;
  onReviewFix?: () => void;
  filters: GlobalFilters;
  releases: ReleaseRecord[];
  refreshTick: number;
  lang: Lang;
  initialTarget?: { targetType: 'session_id' | 'user_hash' | 'install_hash'; hash: string } | null;
  onClearInitialTarget?: () => void;
  onMutated: () => void;
}

interface FlatBar {
  node: FlameNode;
  xPct: number;
  widthPct: number;
  row: number;
}

function flattenFlame(root: FlameNode): { bars: FlatBar[]; maxDepth: number } {
  const bars: FlatBar[] = [];
  let maxDepth = 0;
  const rootTotal = Math.max(root.total_samples, 1);

  function walk(node: FlameNode, xPct: number, row: number) {
    if (row > maxDepth) maxDepth = row;
    const widthPct = (node.total_samples / rootTotal) * 100;
    bars.push({ node, xPct, widthPct, row });
    let cursor = xPct;
    for (const child of node.children ?? []) {
      const childW = (child.total_samples / rootTotal) * 100;
      walk(child, cursor, row + 1);
      cursor += childW;
    }
  }
  walk(root, 0, 0);
  return { bars, maxDepth };
}

function barColor(runtime: 'native' | 'hermes' | 'dart', selfPct: number, depth: number): string {
  if (selfPct >= 40) return '#f53f3f';
  if (selfPct >= 20) return '#ff7d00';
  if (runtime === 'hermes') return depth % 2 === 0 ? '#722ed1' : '#551db0';
  if (runtime === 'dart') return depth % 2 === 0 ? '#027dfd' : '#02569b';
  return depth % 2 === 0 ? '#165dff' : '#0fc6c2';
}

interface WaterfallItem {
  span: SpanRecord;
  depth: number;
}

function buildWaterfallTree(spans: SpanRecord[]): { items: WaterfallItem[]; traceStartMs: number; traceSpanMs: number } {
  if (spans.length === 0) return { items: [], traceStartMs: 0, traceSpanMs: 1 };
  const byId = new Map<string, SpanRecord>();
  for (const s of spans) byId.set(s.span_id, s);

  const childrenMap = new Map<string, SpanRecord[]>();
  const roots: SpanRecord[] = [];
  for (const s of spans) {
    if (s.parent_span_id && byId.has(s.parent_span_id) && s.parent_span_id !== s.span_id) {
      const list = childrenMap.get(s.parent_span_id) ?? [];
      list.push(s);
      childrenMap.set(s.parent_span_id, list);
    } else {
      roots.push(s);
    }
  }
  const byStart = (a: SpanRecord, b: SpanRecord) =>
    a.start_time_ms - b.start_time_ms || a.span_id.localeCompare(b.span_id);
  roots.sort(byStart);
  for (const list of childrenMap.values()) list.sort(byStart);

  const items: WaterfallItem[] = [];
  const visited = new Set<string>();
  function walk(node: SpanRecord, depth: number) {
    if (visited.has(node.span_id)) return;
    visited.add(node.span_id);
    items.push({ span: node, depth });
    for (const ch of childrenMap.get(node.span_id) ?? []) {
      walk(ch, depth + 1);
    }
  }
  for (const r of roots) walk(r, 0);
  for (const s of spans) {
    if (!visited.has(s.span_id)) walk(s, 0);
  }

  let minStart = Number.POSITIVE_INFINITY;
  let maxEnd = Number.NEGATIVE_INFINITY;
  for (const s of spans) {
    if (s.start_time_ms < minStart) minStart = s.start_time_ms;
    const end = s.start_time_ms + Math.max(s.duration_ms, 0.1);
    if (end > maxEnd) maxEnd = end;
  }
  const traceStartMs = Number.isFinite(minStart) ? minStart : 0;
  const traceSpanMs = Math.max(maxEnd - traceStartMs, 1);
  return { items, traceStartMs, traceSpanMs };
}

export function DiagnosticsPage({ focus, filters, releases, refreshTick, lang, initialTarget, onClearInitialTarget, onMutated, onReviewFix }: Props) {
  const [profiles, setProfiles] = useState<CPUProfileRecord[]>([]);
  const [selectedProfileId, setSelectedProfileId] = useState('');
  const [flamegraph, setFlamegraph] = useState<FlamegraphReport | null>(null);
  const [zoomRoot, setZoomRoot] = useState<FlameNode | null>(null);
  const [hoveredNode, setHoveredNode] = useState<FlameNode | null>(null);

  // Generic Span Metrics & Waterfall Explorer (v1.12 M5+)
  const [spanMetrics, setSpanMetrics] = useState<SpanMetricReport[]>([]);
  const [traces, setTraces] = useState<TraceSummary[]>([]);
  const [selectedTraceId, setSelectedTraceId] = useState('');
  const [traceSpans, setTraceSpans] = useState<SpanRecord[]>([]);
  const [selectedSpan, setSelectedSpan] = useState<SpanRecord | null>(null);
  const [otlpTracePreview, setOtlpTracePreview] = useState('');

  const [heapDiff, setHeapDiff] = useState<HeapCompareReport | null>(null);

  // Audited single-user trace lookup
  const [lookupType, setLookupType] = useState<'session_id' | 'user_hash' | 'install_hash'>('user_hash');
  const [lookupHash, setLookupHash] = useState('0000111122223333');
  const [lookupReason, setLookupReason] = useState('');
  const [lookupResult, setLookupResult] = useState<SessionLookupResponse | null>(null);
  const lookupRequest = useRef(0);
  const [timelineKindFilter, setTimelineKindFilter] = useState<string>('all');

  // Remote log retrieval tasks
  const [tasks, setTasks] = useState<RemoteLogTask[]>([]);
  const [taskReason, setTaskReason] = useState('');
  const [viewedLog, setViewedLog] = useState<{ task: RemoteLogTask; content: string } | null>(null);

  const [error, setError] = useState('');
  const [statusMsg, setStatusMsg] = useState('');

  useEffect(() => {
    if (!initialTarget) return;
    setLookupType(initialTarget.targetType);
    setLookupHash(initialTarget.hash);
    if (!lookupReason) {
      setLookupReason('INC-TRIAGE 异常样本单点追查');
    }
    setStatusMsg(
      lang === 'zh'
        ? `已从异常详情带入目标 ${initialTarget.targetType}=${initialTarget.hash}，确认工单原因后点击「执行强审计单点追查」`
        : `Pre-filled ${initialTarget.targetType}=${initialTarget.hash} from issue drawer — confirm audit reason and run lookup`,
    );
    onClearInitialTarget?.();
  }, [initialTarget]);

  useEffect(() => {
    lookupRequest.current++;
    setLookupResult(null);
    setTimelineKindFilter('all');
  }, [lookupHash, lookupType, filters.platform]);

  const filteredTimelineEvents = useMemo(() => {
    const evs = lookupResult?.events ?? [];
    if (timelineKindFilter === 'all') return evs;
    return evs.filter(ev => {
      if (timelineKindFilter === 'stability') return ev.kind === 'crash' || ev.kind === 'anr' || ev.kind === 'abnormal_exit';
      if (timelineKindFilter === 'network') return ev.kind.startsWith('network_');
      if (timelineKindFilter === 'resource') return ev.kind === 'resource_window' || ev.kind === 'js_longtask';
      return ev.kind === timelineKindFilter;
    });
  }, [lookupResult, timelineKindFilter]);

  const uniqueVersions = useMemo(() => Array.from(new Set(releases.map(r => r.app_version))).sort(), [releases]);

  useEffect(() => {
    let active = true;
    setError('');
    Promise.all([
      api.cpuProfiles(filters),
      api.remoteLogTasks(filters.platform),
      api.traces(filters, 40),
      api.spanMetrics(filters, 40),
    ])
      .then(([pRes, tRes, trRes, smRes]) => {
        if (!active) return;
        const pList = pRes.profiles ?? [];
        setProfiles(pList);
        setTasks(tRes.tasks ?? []);
        setSpanMetrics(smRes.spans ?? []);
        if (pList.length > 0) {
          // Prefer regressed v1.1.0 profile by default for immediate symbolicated demo!
          const preferred = focus === 'cpu' ? pList.find(p => p.runtime === 'native' && p.scene === 'home_feed') ?? pList[0]
            : pList.find(p => p.app_version === '1.1.0') ?? pList[0];
          setSelectedProfileId(prev => (pList.some(p => p.profile_id === prev) ? prev : preferred.profile_id));
        } else {
          setSelectedProfileId('');
          setFlamegraph(null);
        }
        const trList = trRes.traces ?? [];
        setTraces(trList);
        if (trList.length > 0) {
          setSelectedTraceId(prev => (trList.some(tr => tr.trace_id === prev) ? prev : trList[0].trace_id));
        } else {
          setSelectedTraceId('');
          setTraceSpans([]);
          setSelectedSpan(null);
        }
      })
      .catch(err => { if (active) setError(String(err)); });
    return () => { active = false; };
  }, [JSON.stringify(filters), refreshTick]);

  useEffect(() => {
    if (!selectedTraceId) return;
    let active = true;
    setOtlpTracePreview('');
    api.traceSpans(selectedTraceId, filters)
      .then(res => {
        if (!active) return;
        const list = res.spans ?? [];
        setTraceSpans(list);
        const root = list.find(s => !s.parent_span_id) ?? list[0] ?? null;
        setSelectedSpan(root);
      })
      .catch(err => { if (active) setError(String(err)); });
    return () => { active = false; };
  }, [selectedTraceId, JSON.stringify(filters)]);

  useEffect(() => {
    if (!selectedProfileId) return;
    let active = true;
    api.flamegraph(selectedProfileId)
      .then(fg => {
        if (!active) return;
        setFlamegraph(fg);
        setZoomRoot(null);
        setHoveredNode(null);
      })
      .catch(err => { if (active) setError(String(err)); });
    return () => { active = false; };
  }, [selectedProfileId]);

  useEffect(() => {
    if (uniqueVersions.length < 2) {
      setHeapDiff(null);
      return;
    }
    let active = true;
    const pair = focus === 'memory' && filters.appVersion === '1.2.0' ? ['1.1.0', '1.2.0'] : uniqueVersions;
    api.compareHeap(filters, pair[0], pair[1])
      .then(d => { if (active) setHeapDiff(d); })
      .catch(() => { if (active) setHeapDiff(null); });
    return () => { active = false; };
  }, [filters.platform, filters.env, filters.scene, filters.appVersion, focus, uniqueVersions.join(','), refreshTick]);

  const heapChartOption: ECBasicOption = useMemo(() => {
    const diffs = (heapDiff?.dominator_diffs ?? []).filter(d => d.comparable !== false).slice(0, 8);
    return {
      tooltip: { trigger: 'axis', axisPointer: { type: 'shadow' } },
      legend: { top: 0, right: 10, textStyle: { fontSize: 11 } },
      grid: { top: 30, right: 24, bottom: 24, left: 150 },
      xAxis: { type: 'value', name: 'MiB', splitLine: { lineStyle: { color: '#f2f3f5' } } },
      yAxis: { type: 'category', data: diffs.map(d => d.class_name), axisLabel: { color: '#4e5969', fontSize: 11 } },
      series: [
        { name: `v${heapDiff?.baseline_version ?? ''}`, type: 'bar', barMaxWidth: 14, data: diffs.map(d => d.baseline_mib), itemStyle: { color: '#94bfff', borderRadius: [0, 3, 3, 0] } },
        {
          name: `v${heapDiff?.candidate_version ?? ''}`,
          type: 'bar',
          barMaxWidth: 14,
          data: diffs.map(d => ({
            value: d.candidate_mib,
            itemStyle: { color: d.suspect ? '#f53f3f' : '#165dff', borderRadius: [0, 3, 3, 0] },
          })),
        },
      ],
    };
  }, [heapDiff]);

  async function runSessionLookup(e: FormEvent) {
    e.preventDefault();
    const request = ++lookupRequest.current;
    setLookupResult(null);
    setError('');
    setStatusMsg('');
    try {
      const trimmed = lookupHash.trim();
      const res = lookupType === 'session_id'
        ? await api.sessionTimeline(trimmed, { reason: lookupReason.trim(), platform: filters.platform })
        : await api.lookupSession({
            userHash: lookupType === 'user_hash' ? trimmed : undefined,
            installHash: lookupType === 'install_hash' ? trimmed : undefined,
            reason: lookupReason.trim(),
            platform: filters.platform,
          });
      if (request !== lookupRequest.current) return;
      setLookupResult(res);
      if (!IS_DEMO_MODE) {
        setStatusMsg(`${lang === 'zh' ? '已记录强审计追查日志' : 'Audited lookup recorded'}: ${res.target_type}=${res.target_hash} (${res.events.length} events)`);
      }
      onMutated();
    } catch (err) {
      if (request === lookupRequest.current) setError(String(err));
    }
  }

  async function createTask(e: FormEvent) {
    e.preventDefault();
    setError('');
    setStatusMsg('');
    try {
      const created = await api.createRemoteLogTask({
        app_id: releases[0]?.app_id || 'dev.caliper.demo',
        platform: filters.platform,
        target_type: lookupType === 'install_hash' ? 'install_hash' : 'user_hash',
        target_hash: lookupHash.trim(),
        reason: taskReason.trim(),
      });
      setStatusMsg(`${lang === 'zh' ? '已下发强审计远程日志任务' : 'Created remote log task'} ${created.task_id}`);
      setTaskReason('');
      onMutated();
    } catch (err) {
      setError(String(err));
    }
  }

  async function inspectTaskLog(task: RemoteLogTask) {
    setError('');
    try {
      const res = await api.remoteLogContent(task.task_id, `console-inspect-${task.task_id}`);
      setViewedLog(res);
    } catch (err) {
      setError(String(err));
    }
  }

  async function previewTraceOtlp() {
    if (!selectedTraceId) return;
    setError('');
    try {
      const data = await api.otlpExportTraces(filters, selectedTraceId, 100);
      setOtlpTracePreview(JSON.stringify(data, null, 2));
    } catch (err) {
      setError(String(err));
    }
  }

  const waterfall = useMemo(() => buildWaterfallTree(traceSpans), [traceSpans]);
  const activeTrace = useMemo(() => traces.find(tr => tr.trace_id === selectedTraceId) ?? null, [traces, selectedTraceId]);

  const spanMetricsChartOption: ECBasicOption = useMemo(() => {
    const top = [...spanMetrics].slice(0, 8);
    return {
      tooltip: { trigger: 'axis', axisPointer: { type: 'shadow' } },
      legend: { top: 0, right: 10, textStyle: { fontSize: 11, color: '#86909c' } },
      grid: { top: 30, right: 18, bottom: 38, left: 52 },
      xAxis: {
        type: 'category',
        data: top.map(s => s.name),
        axisLabel: { interval: 0, color: '#86909c', fontSize: 10.5, rotate: top.length > 5 ? 16 : 0 },
      },
      yAxis: {
        type: 'value',
        name: 'ms',
        nameTextStyle: { color: '#86909c' },
        axisLabel: { color: '#86909c', fontSize: 11 },
        splitLine: { lineStyle: { color: 'rgba(134, 144, 156, 0.18)' } },
      },
      series: [
        {
          name: 'P50',
          type: 'bar',
          barMaxWidth: 20,
          data: top.map(s => (s.duration_p50_ms.value != null ? Math.round(s.duration_p50_ms.value) : null)),
          itemStyle: { color: '#0fc6c2', borderRadius: [3, 3, 0, 0] },
        },
        {
          name: 'P90',
          type: 'bar',
          barMaxWidth: 20,
          data: top.map(s => (s.duration_p90_ms.value != null ? Math.round(s.duration_p90_ms.value) : null)),
          itemStyle: { color: '#165dff', borderRadius: [3, 3, 0, 0] },
        },
        {
          name: 'P95',
          type: 'bar',
          barMaxWidth: 20,
          data: top.map(s => (s.duration_p95_ms.value != null ? Math.round(s.duration_p95_ms.value) : null)),
          itemStyle: { color: '#ff7d00', borderRadius: [3, 3, 0, 0] },
        },
      ],
    };
  }, [spanMetrics]);

  const activeRoot = zoomRoot ?? flamegraph?.root ?? null;
  const flameLayout = activeRoot ? flattenFlame(activeRoot) : null;

  return (
    <>
      {error && <div className="banner red"><span>{error}</span></div>}
      {statusMsg && <div className="banner green"><span>{statusMsg}</span></div>}

      <div className="card cpu-profile">
        <div className="card-header">
          <div>
            <h2 className="card-title">{t(lang, 'flameTitle')}</h2>
            <p className="card-sub">
              {lang === 'zh'
                ? '自动通过构建绑定 R8 / Hermes SourceMap v3 / iOS dSYM 还原真实源码行 · 点击任意帧块缩放子树'
                : 'Auto-symbolicated via build-bound R8 / SourceMap v3 / dSYM · click any frame to zoom'}
            </p>
          </div>
          <div className="filter-group">
            <select value={selectedProfileId} onChange={e => setSelectedProfileId(e.target.value)} aria-label="CPU Profile">
              {profiles.map(p => (
                <option key={p.profile_id} value={p.profile_id}>
                  v{p.app_version} · {p.runtime.toUpperCase()} · {p.scene} ({p.total_samples} samples)
                </option>
              ))}
            </select>
            {zoomRoot && <button className="btn primary" onClick={() => setZoomRoot(null)}>{lang === 'zh' ? '重置缩放' : 'Reset Zoom'}</button>}
          </div>
        </div>

        {flamegraph && flameLayout ? (
          <>
            <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginBottom: 10, alignItems: 'center' }}>
              <span className={`badge ${flamegraph.runtime === 'hermes' ? 'purple' : 'blue'}`}>{flamegraph.runtime.toUpperCase()}</span>
              <span className={`badge ${flamegraph.symbolicated ? 'green' : 'slate'}`}>
                {flamegraph.symbolicated ? (lang === 'zh' ? '已自动符号化' : 'Auto-Symbolicated') : 'Raw'}
              </span>
              <span className="mono kpi-meta">
                scene={flamegraph.scene} · thread={flamegraph.thread_name || 'main'} · {flamegraph.sample_interval_ms}ms · {flamegraph.total_samples} samples
              </span>
            </div>

            <div className="flame-details">
              {hoveredNode ? (
                <span className="mono">
                  <strong style={{ color: '#6aa1ff' }}>{hoveredNode.name}</strong> — Total: <strong>{hoveredNode.total_pct.toFixed(1)}%</strong> ({hoveredNode.total_samples}) · Self: <strong style={{ color: '#ff9a2e' }}>{hoveredNode.self_pct.toFixed(1)}%</strong> ({hoveredNode.self_samples})
                </span>
              ) : (
                <span>
                  {lang === 'zh' ? '选择帧块查看函数采样占比，点击可放大调用路径。' : 'Select a frame to check its sample share. Click to zoom.'}
                </span>
              )}
            </div>

            <div style={{ position: 'relative', height: (flameLayout.maxDepth + 1) * 30 + 10, background: '#141923', borderRadius: 6, overflow: 'hidden' }}>
              {flameLayout.bars.map((bar, idx) => (
                <button
                  key={`${bar.row}-${bar.xPct}-${idx}`}
                  type="button"
                  onClick={() => { setHoveredNode(bar.node); setZoomRoot(bar.node); }}
                  onFocus={() => setHoveredNode(bar.node)}
                  onMouseEnter={() => setHoveredNode(bar.node)}
                  title={`${bar.node.name} | total ${bar.node.total_pct}% | self ${bar.node.self_pct}%`}
                  style={{
                    position: 'absolute',
                    left: `${bar.xPct}%`,
                    width: `calc(${Math.max(bar.widthPct, 0.8)}% - 2px)`,
                    top: bar.row * 30 + 5,
                    height: 25,
                    background: barColor(flamegraph.runtime, bar.node.self_pct, bar.row),
                    color: '#fff',
                    border: 'none',
                    borderRadius: 3,
                    padding: '0 7px',
                    fontSize: 11,
                    fontFamily: 'ui-monospace, SFMono-Regular, Menlo, monospace',
                    textAlign: 'left',
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    whiteSpace: 'nowrap',
                    cursor: 'pointer',
                  }}
                >
                  {bar.node.name.replace(/^com\.caliper\.demo\.feed\./, '')} ({bar.node.total_pct}%)
                </button>
              ))}
            </div>
          </>
        ) : (
          <div className="empty">{lang === 'zh' ? '当前筛选条件下暂无 CPU 火焰图样本。' : 'No CPU profiles in current scope.'}</div>
        )}
        {onReviewFix && <div className="example-footer">
          <span>{t(lang, 'cpuNote')}</span>
          <div className="case-actions"><button type="button" className="btn primary" onClick={onReviewFix}>{t(lang, 'reviewFix')} →</button></div>
        </div>}
      </div>

      {spanMetrics.length > 0 && (
        <div className="card">
          <div className="card-header">
            <div>
              <h2 className="card-title">{t(lang, 'spanMetricsTitle')}</h2>
              <p className="card-sub">
                {lang === 'zh'
                  ? '按通用 Span 名称聚合 Zero-Lie P50/P90/P95/P99 分位与错误率（n ≥ 10 展示门禁）'
                  : 'Zero-Lie per-span-name P50/P90/P95/P99 quantiles & error rates (n ≥ 10 display gate)'}
              </p>
            </div>
            <span className="badge blue">{spanMetrics.length} {lang === 'zh' ? '类操作' : 'operations'}</span>
          </div>
          <EChart option={spanMetricsChartOption} height={225} />
          <div className="table-wrap" style={{ marginTop: 12, maxHeight: 300, overflowY: 'auto' }}>
            <table>
              <thead>
                <tr>
                  <th>Span</th>
                  <th style={{ whiteSpace: 'nowrap' }}>Samples</th>
                  <th style={{ whiteSpace: 'nowrap' }}>Error %</th>
                  <th style={{ whiteSpace: 'nowrap' }}>P50</th>
                  <th style={{ whiteSpace: 'nowrap' }}>P90</th>
                  <th style={{ whiteSpace: 'nowrap' }}>P95 / P99</th>
                </tr>
              </thead>
              <tbody>
                {spanMetrics.map(sp => (
                  <tr key={sp.name}>
                    <td className="mono">
                      <strong>{sp.name}</strong>
                      {sp.root_count > 0 && <span className="badge slate" style={{ marginLeft: 6 }}>root</span>}
                    </td>
                    <td className="mono" style={{ whiteSpace: 'nowrap' }}>{sp.total_count}</td>
                    <td style={{ whiteSpace: 'nowrap' }}>
                      {sp.error_rate_pct != null ? (
                        <span className={`badge ${sp.error_rate_pct > 5 ? 'red' : sp.error_rate_pct > 0 ? 'amber' : 'green'}`}>
                          {formatValue(sp.error_rate_pct, '%')}
                        </span>
                      ) : (
                        <span className="kpi-meta">{missingLabel(sp.missing_reason)}</span>
                      )}
                    </td>
                    <td className="mono" style={{ whiteSpace: 'nowrap' }}>{formatQuantile(sp.duration_p50_ms, 'ms').main}</td>
                    <td className="mono" style={{ whiteSpace: 'nowrap' }}><strong>{formatQuantile(sp.duration_p90_ms, 'ms').main}</strong></td>
                    <td className="mono kpi-meta" style={{ whiteSpace: 'nowrap' }}>
                      {formatQuantile(sp.duration_p95_ms, 'ms').main} / {formatQuantile(sp.duration_p99_ms, 'ms').main}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      )}

      <div className="card">
        <div className="card-header">
          <div>
            <h2 className="card-title">{t(lang, 'spanWaterfallTitle')}</h2>
            <p className="card-sub">
              {lang === 'zh'
                ? '基于 W3C trace_id / span_id 的客户端父子 Span 瀑布与 Checkpoint 打点 · 原生支持 OTLP Trace 导出与回流'
                : 'Hierarchical client parent/child span waterfall with checkpoint markers & live OTLP trace export'}
            </p>
          </div>
          <div className="filter-group">
            <span className="badge blue">{traces.length} {lang === 'zh' ? '条链路' : 'traces'}</span>
            {selectedTraceId && (
              <button className="btn" type="button" onClick={previewTraceOtlp}>
                {lang === 'zh' ? '导出 OTLP Trace' : 'Export OTLP Trace'}
              </button>
            )}
          </div>
        </div>

        {traces.length > 0 ? (
          <div className="grid-2" style={{ alignItems: 'start' }}>
            <div className="table-wrap" style={{ maxHeight: 380, overflowY: 'auto' }}>
              <table>
                <thead>
                  <tr>
                    <th>{lang === 'zh' ? '根 Span / Trace' : 'Root Span / Trace'}</th>
                    <th>{lang === 'zh' ? '场景' : 'Scene'}</th>
                    <th>Spans</th>
                    <th>{lang === 'zh' ? '总耗时' : 'Duration'}</th>
                    <th>{lang === 'zh' ? '版本' : 'Release'}</th>
                  </tr>
                </thead>
                <tbody>
                  {traces.map(tr => {
                    const isActive = tr.trace_id === selectedTraceId;
                    return (
                      <tr
                        key={tr.trace_id}
                        className="clickable"
                        style={isActive ? { background: 'var(--primary-soft)' } : undefined}
                        onClick={() => setSelectedTraceId(tr.trace_id)}
                      >
                        <td className="mono">
                          <strong>{tr.root_name}</strong>
                          <div className="kpi-meta">{tr.trace_id.slice(0, 16)}…</div>
                        </td>
                        <td className="mono">{tr.scene || '—'}</td>
                        <td style={{ whiteSpace: 'nowrap' }}>
                          <span className="badge blue">{tr.span_count}</span>
                          {tr.error_count > 0 && <span className="badge red" style={{ marginLeft: 4, whiteSpace: 'nowrap' }}>{tr.error_count} err</span>}
                        </td>
                        <td className="mono"><strong>{Math.round(tr.total_duration_ms)} ms</strong></td>
                        <td><span className="badge slate">v{tr.app_version}</span></td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>

            <div>
              {activeTrace && (
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 6, marginBottom: 6 }}>
                  <div style={{ display: 'flex', gap: 6, alignItems: 'center', flexWrap: 'wrap' }}>
                    <strong className="mono">{activeTrace.root_name}</strong>
                    <span className="badge slate mono">{activeTrace.trace_id.slice(0, 12)}…</span>
                    {activeTrace.scene && <span className="badge blue mono">{activeTrace.scene}</span>}
                  </div>
                  <span className="mono kpi-meta">
                    0 ms — {Math.round(waterfall.traceSpanMs / 2)} ms — {Math.round(waterfall.traceSpanMs)} ms
                  </span>
                </div>
              )}

              <div className="waterfall-list">
                {waterfall.items.map(({ span, depth }) => {
                  const leftPct = Math.max(0, Math.min(99, ((span.start_time_ms - waterfall.traceStartMs) / waterfall.traceSpanMs) * 100));
                  const widthPct = Math.max(1.4, Math.min(100 - leftPct, (span.duration_ms / waterfall.traceSpanMs) * 100));
                  const isSelected = selectedSpan?.span_id === span.span_id;
                  const barCls = `waterfall-bar${depth > 0 ? ' is-child' : ''}${span.status === 'error' ? ' status-error' : span.status === 'cancelled' ? ' status-cancelled' : ''}`;
                  return (
                    <button
                      key={span.span_id}
                      type="button"
                      className={`waterfall-row${isSelected ? ' selected' : ''}`}
                      onClick={() => setSelectedSpan(span)}
                    >
                      <div className="waterfall-label" style={{ paddingLeft: depth * 14 }}>
                        {depth > 0 && <span className="kpi-meta">└</span>}
                        <span className={`badge ${span.status === 'error' ? 'red' : span.status === 'cancelled' ? 'amber' : 'green'}`}>
                          {span.status}
                        </span>
                        <span className="waterfall-name" title={span.name}>{span.name}</span>
                      </div>
                      <div className="waterfall-track">
                        <div
                          className={barCls}
                          style={{ left: `${leftPct}%`, width: `${widthPct}%` }}
                          title={`${span.name} · ${span.duration_ms.toFixed(1)} ms (${span.status})`}
                        />
                        {(span.checkpoints ?? []).map((cp, idx) => {
                          const cpLeft = Math.max(0, Math.min(100, ((span.start_time_ms + cp.offset_ms - waterfall.traceStartMs) / waterfall.traceSpanMs) * 100));
                          return (
                            <span
                              key={`${cp.name}-${idx}`}
                              className="waterfall-cp"
                              style={{ left: `${cpLeft}%` }}
                              title={`Checkpoint: ${cp.name} @ +${Math.round(cp.offset_ms)}ms`}
                            />
                          );
                        })}
                      </div>
                      <div className="mono" style={{ textAlign: 'right', fontSize: 11.5, fontWeight: 600 }}>
                        {Math.round(span.duration_ms)} ms
                      </div>
                    </button>
                  );
                })}
              </div>

              {selectedSpan && (
                <div className="waterfall-detail">
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', flexWrap: 'wrap', gap: 6 }}>
                    <div style={{ display: 'flex', gap: 6, alignItems: 'center', flexWrap: 'wrap' }}>
                      <strong className="mono">{selectedSpan.name}</strong>
                      <span className={`badge ${selectedSpan.status === 'error' ? 'red' : selectedSpan.status === 'cancelled' ? 'amber' : 'green'}`}>
                        {selectedSpan.status}
                      </span>
                      <span className="mono kpi-meta">span:{selectedSpan.span_id}</span>
                      {selectedSpan.parent_span_id && <span className="mono kpi-meta">parent:{selectedSpan.parent_span_id}</span>}
                    </div>
                    {selectedSpan.session_id && (
                      <button
                        type="button"
                        className="btn"
                        onClick={() => {
                          setLookupType('session_id');
                          setLookupHash(selectedSpan.session_id!);
                          if (!lookupReason) setLookupReason('SPAN-TRACE 会话上下文追查');
                          setStatusMsg(
                            lang === 'zh'
                              ? `已填入 session_id=${selectedSpan.session_id} 至下方单点追查表单`
                              : `Pre-filled session_id=${selectedSpan.session_id} into Audited Lookup below`,
                          );
                        }}
                      >
                        {lang === 'zh' ? '追查所属会话 ↓' : 'Trace Session ↓'}
                      </button>
                    )}
                  </div>

                  {selectedSpan.checkpoints && selectedSpan.checkpoints.length > 0 && (
                    <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', alignItems: 'center' }}>
                      <span className="kpi-meta">{lang === 'zh' ? '打点 Checkpoints:' : 'Checkpoints:'}</span>
                      {selectedSpan.checkpoints.map((cp, idx) => (
                        <span key={`${cp.name}-${idx}`} className="badge amber mono">
                          ◆ {cp.name} (+{Math.round(cp.offset_ms)}ms)
                        </span>
                      ))}
                    </div>
                  )}

                  {selectedSpan.attributes && Object.keys(selectedSpan.attributes).length > 0 && (
                    <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', alignItems: 'center' }}>
                      <span className="kpi-meta">{lang === 'zh' ? '脱敏属性 Attributes:' : 'Attributes:'}</span>
                      {Object.entries(selectedSpan.attributes).map(([k, v]) => (
                        <span key={k} className="badge slate mono">{k}={v}</span>
                      ))}
                    </div>
                  )}
                </div>
              )}

              {otlpTracePreview && (
                <div style={{ marginTop: 10 }}>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 4 }}>
                    <span className="kpi-meta mono">GET /v1/otlp/export/traces?trace_id={selectedTraceId}</span>
                    <button type="button" className="btn ghost" onClick={() => setOtlpTracePreview('')}>
                      {lang === 'zh' ? '收起' : 'Hide'}
                    </button>
                  </div>
                  <pre className="stack-box" style={{ maxHeight: 200, overflow: 'auto' }}>{otlpTracePreview}</pre>
                </div>
              )}
            </div>
          </div>
        ) : (
          <div className="empty">{lang === 'zh' ? '当前筛选条件下暂无通用 Span 链路数据。' : 'No span traces in current scope.'}</div>
        )}
      </div>

      <div className="grid-2" data-focus={focus === 'memory' || undefined}>
        <div className="card">
          <div className="card-header">
            <div>
              <h2 className="card-title">{t(lang, 'heapTitle')}</h2>
              <p className="card-sub">{lang === 'zh' ? '零 PII 类级别 Dominator 对比（绝不上传原始字符串/业务数据）' : 'Zero-PII class-level retention comparison'}</p>
            </div>
            {heapDiff && (
              <span className={`badge ${heapDiff.delta_retained_mib >= 32 ? 'red' : 'green'}`}>
                v{heapDiff.baseline_version} → v{heapDiff.candidate_version}: {heapDiff.delta_retained_mib >= 0 ? '+' : ''}{heapDiff.delta_retained_mib} MiB
              </span>
            )}
          </div>
          {heapDiff && heapDiff.dominator_diffs.length > 0 ? <EChart option={heapChartOption} height={225} /> : <div className="empty">—</div>}
        </div>

        <div className="card">
          <div className="card-header">
            <div>
              <h2 className="card-title">{lang === 'zh' ? 'Dominator 泄漏嫌疑明细' : 'Leak Suspect Breakdown'}</h2>
              <p className="card-sub">{lang === 'zh' ? '单类内存净增 ≥ +16 MiB 自动标记 LEAK SUSPECT' : 'Classes growing ≥ +16 MiB flagged as LEAK SUSPECT'}</p>
            </div>
          </div>
          <div className="table-wrap">
            <table>
              <thead><tr><th>Class</th><th>Baseline</th><th>Candidate</th><th>Delta</th><th>Status</th></tr></thead>
              <tbody>
                {(heapDiff?.dominator_diffs ?? []).map(d => (
                  <tr key={d.class_name}>
                    <td className="mono">
                      <strong>{d.class_name}</strong>
                      {!!d.candidate_retainer_path?.length && (
                        <details open={focus === 'memory' && d.suspect || undefined} style={{ maxWidth: 340 }}>
                          <summary style={{ cursor: 'pointer', color: 'var(--accent)' }}>
                            {lang === 'zh' ? '查看候选版引用链' : 'Candidate retainer path'}
                          </summary>
                          <ol style={{ paddingLeft: 20, whiteSpace: 'normal', overflowWrap: 'anywhere' }}>
                            {d.candidate_retainer_path.map((node, i) => <li key={i}>{node}</li>)}
                          </ol>
                          <small>{d.path_snapshot_id}</small>
                        </details>
                      )}
                    </td>
                    {d.comparable === false ? (
                      <td colSpan={4}>{lang === 'zh' ? '仅单侧快照含此类型，无法比较' : 'Type missing from one snapshot set'}</td>
                    ) : <>
                    <td className="mono">{d.baseline_mib.toFixed(1)} MiB</td>
                    <td className="mono">{d.candidate_mib.toFixed(1)} MiB</td>
                    <td className="mono"><strong>{d.delta_mib >= 0 ? '+' : ''}{d.delta_mib.toFixed(1)} MiB</strong></td>
                    <td><span className={`badge ${d.suspect ? 'red' : 'slate'}`}>{d.suspect ? 'LEAK SUSPECT' : 'normal'}</span></td>
                    </>}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </div>
      </div>

      <div className="grid-2">
        <div className="card">
          <div className="card-header">
            <div>
              <h2 className="card-title">{t(lang, 'uidTitle')}</h2>
              <p className="card-sub">{IS_DEMO_MODE ? t(lang, 'demoAudit') :
                lang === 'zh' ? '仅接受非 PII 哈希 · 强制工单原因 · Fail-Closed 写入安全审计日志' : 'Hex hash only · mandatory ticket reason · fail-closed audit log'}</p>
            </div>
            <span className="badge amber">RBAC + Audit</span>
          </div>
          <form onSubmit={runSessionLookup} style={{ marginBottom: 12 }}>
            <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', marginBottom: 8, alignItems: 'center' }}>
              <span className="kpi-meta">{lang === 'zh' ? '内置演示哈希：' : 'Demo hashes:'}</span>
              {[
                { hash: '0000111122223333', label: lang === 'zh' ? '中端机 VIP (0000…3333)' : 'Mid-tier VIP' },
                { hash: '1111222233334444', label: lang === 'zh' ? '旗舰机健康 (1111…4444)' : 'Flagship OK' },
                { hash: '2222333344445555', label: lang === 'zh' ? '低端机高崩 (2222…5555)' : 'Budget Crash' },
              ].map(preset => (
                <button
                  key={preset.hash}
                  type="button"
                  className="btn ghost"
                  style={{ padding: '2px 8px', fontSize: 11 }}
                  onClick={() => {
                    setLookupType('user_hash');
                    setLookupHash(preset.hash);
                    if (!lookupReason) setLookupReason('INC-1042 单点用户体验排查');
                  }}
                >
                  {preset.label}
                </button>
              ))}
            </div>
            <div className="form-grid">
              <label className="field">{lang === 'zh' ? '标识类型' : 'Target Type'}
                <select value={lookupType} onChange={e => setLookupType(e.target.value as 'session_id' | 'user_hash' | 'install_hash')}>
                  <option value="session_id">session_id</option>
                  <option value="user_hash">user_hash</option>
                  <option value="install_hash">install_hash</option>
                </select>
              </label>
              <label className="field">{lang === 'zh' ? '标识值 (UUID / 哈希)' : 'Identifier (UUID / Hash)'}
                <input value={lookupHash} onChange={e => setLookupHash(e.target.value)} required />
              </label>
              <label className="field">{lang === 'zh' ? '审计原因 / 工单号 (必填)' : 'Audit Reason / Ticket'}
                <input value={lookupReason} onChange={e => setLookupReason(e.target.value)} placeholder="INC-1042 VIP 卡顿排查" required />
              </label>
            </div>
            <div style={{ marginTop: 10, display: 'flex', gap: 8, flexWrap: 'wrap' }}>
              <button className="btn primary" type="submit">{lang === 'zh' ? '执行强审计单点追查' : 'Run Audited Lookup'}</button>
              {!!lookupResult?.events.length && (
                <button
                  type="button"
                  className="btn"
                  onClick={() => setTaskReason(lookupReason || `INC-LOG-${lookupHash.slice(0, 6)}`)}
                >
                  {lang === 'zh' ? '填入右侧远程日志捞取 →' : 'Prefill Remote Log Pull →'}
                </button>
              )}
            </div>
          </form>
          {IS_DEMO_MODE && lookupResult?.events.length === 0 ?
            <div className="empty" role="status">{t(lang, 'demoNoMatch')}</div> : lookupResult && (
            <>
              <div className="sub-tabs" style={{ marginBottom: 10 }}>
                {[
                  { id: 'all', label: lang === 'zh' ? `全部 (${lookupResult.events.length})` : `All (${lookupResult.events.length})` },
                  { id: 'startup', label: lang === 'zh' ? '启动' : 'Startup' },
                  { id: 'fluency_window', label: lang === 'zh' ? '流畅度' : 'Fluency' },
                  { id: 'network', label: lang === 'zh' ? '网络' : 'Network' },
                  { id: 'stability', label: lang === 'zh' ? '崩溃/ANR' : 'Stability' },
                  { id: 'resource', label: lang === 'zh' ? '资源' : 'Resource' },
                ].map(f => (
                  <button key={f.id} className={timelineKindFilter === f.id ? 'active' : ''} onClick={() => setTimelineKindFilter(f.id)}>
                    {f.label}
                  </button>
                ))}
              </div>
              <div className="timeline" style={{ maxHeight: 300, overflowY: 'auto', paddingRight: 4 }}>
                {filteredTimelineEvents.slice(0, 40).map(ev => {
                  const badgeCls = ev.kind === 'crash' || ev.kind === 'anr' || ev.kind === 'abnormal_exit'
                    ? 'red'
                    : ev.kind === 'startup'
                      ? 'purple'
                      : ev.kind === 'fluency_window'
                        ? 'amber'
                        : ev.kind.startsWith('network_')
                          ? 'green'
                          : 'blue';
                  return (
                    <div key={ev.event_id} className="timeline-item">
                      <div style={{ display: 'flex', gap: 6, alignItems: 'center', flexWrap: 'wrap' }}>
                        <span className={`badge ${badgeCls}`}>{ev.kind}</span>
                        <span className="badge slate">v{ev.app_version}</span>
                        {ev.scene && <span className="mono kpi-meta">{ev.scene}</span>}
                        <span className="mono kpi-meta">{formatTime(ev.occurred_at_ms).slice(5, 19)}</span>
                      </div>
                      <div className="mono" style={{ marginTop: 3, fontSize: 12 }}>{ev.summary}</div>
                    </div>
                  );
                })}
                {filteredTimelineEvents.length === 0 && (
                  <div className="empty">{lang === 'zh' ? '该事件类型下无时间线记录。' : 'No events for this filter.'}</div>
                )}
              </div>
            </>
          )}
        </div>

        <div className="card">
          <div className="card-header">
            <div>
              <h2 className="card-title">{t(lang, 'rlogTitle')}</h2>
              <p className="card-sub">{lang === 'zh' ? '按需向目标设备下发有界环形日志拉取指令（TTL + 字节上限保护）' : 'Bounded on-demand diagnostic ring-buffer retrieval'}</p>
            </div>
            <span className="badge blue">{tasks.length} {lang === 'zh' ? '个任务' : 'tasks'}</span>
          </div>
          <form onSubmit={createTask} style={{ marginBottom: 12 }}>
            <div className="form-grid">
              <label className="field">{lang === 'zh' ? '目标哈希' : 'Target Hash'}
                <input value={lookupHash} onChange={e => setLookupHash(e.target.value)} required />
              </label>
              <label className="field">{lang === 'zh' ? '拉取原因 / 工单号' : 'Audit Reason'}
                <input value={taskReason} onChange={e => setTaskReason(e.target.value)} placeholder="INC-2048 捞取卡顿现场日志" required />
              </label>
            </div>
            <div style={{ marginTop: 10 }}>
              <button className="btn primary" type="submit">{lang === 'zh' ? '下发远程日志拉取任务' : 'Create Pull Task'}</button>
            </div>
          </form>
          <div className="table-wrap">
            <table>
              <thead><tr><th>Task ID</th><th>{lang === 'zh' ? '状态' : 'Status'}</th><th>{lang === 'zh' ? '原因' : 'Reason'}</th><th>{lang === 'zh' ? '操作' : 'Action'}</th></tr></thead>
              <tbody>
                {tasks.map(tk => (
                  <tr key={tk.task_id}>
                    <td className="mono">{tk.task_id}</td>
                    <td><span className={`badge ${tk.status === 'completed' ? 'green' : tk.status === 'pending' ? 'amber' : 'slate'}`}>{tk.status}</span></td>
                    <td>{tk.reason}</td>
                    <td>
                      {tk.status === 'completed'
                        ? <button className="btn" onClick={() => inspectTaskLog(tk)}>{lang === 'zh' ? '查看日志' : 'View'}</button>
                        : <span className="kpi-meta">{lang === 'zh' ? '等待 SDK 轮询' : 'Pending poll'}</span>}
                    </td>
                  </tr>
                ))}
                {tasks.length === 0 && <tr><td colSpan={4} className="empty">{lang === 'zh' ? '暂无远程日志任务。' : 'No remote log tasks.'}</td></tr>}
              </tbody>
            </table>
          </div>
          {viewedLog && (
            <div style={{ marginTop: 10 }}>
              <div style={{ display: 'flex', justifyContent: 'space-between', marginBottom: 6 }}>
                <strong className="mono">{viewedLog.task.task_id}</strong>
                <button className="btn" onClick={() => setViewedLog(null)}>{lang === 'zh' ? '关闭' : 'Close'}</button>
              </div>
              <pre className="stack-box">{viewedLog.content || '(empty)'}</pre>
            </div>
          )}
        </div>
      </div>
    </>
  );
}
