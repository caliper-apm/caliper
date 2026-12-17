import { useEffect, useMemo, useState, type FormEvent } from 'react';
import type { ECBasicOption } from 'echarts/types/dist/shared';
import { api } from '../api.ts';
import { EChart } from '../components/EChart.tsx';
import { formatTime } from '../format.ts';
import { t, type Lang } from '../i18n.ts';
import type {
  DailyTrendPoint,
  DiagnosticArtifactRecord,
  GlobalFilters,
  IssueStatus,
  IssueSummary,
  ReleaseRecord,
  SessionLookupResponse,
  SessionTimelineEvent,
} from '../types.ts';

interface Props {
  filters: GlobalFilters;
  releases: ReleaseRecord[];
  refreshTick: number;
  lang: Lang;
  initialFingerprint?: string | null;
  onClearInitialFingerprint?: () => void;
  onTraceUser?: (targetType: 'session_id' | 'user_hash' | 'install_hash', hash: string) => void;
  onMutated?: () => void;
}

function statusBadgeClass(st?: IssueStatus): string {
  if (st === 'resolved') return 'green';
  if (st === 'in_progress') return 'blue';
  if (st === 'ignored') return 'slate';
  return 'amber';
}

function statusLabel(st: IssueStatus | undefined, lang: Lang): string {
  const s = st ?? 'open';
  if (lang === 'en') return s;
  switch (s) {
    case 'in_progress': return '处理中';
    case 'resolved': return '已修复';
    case 'ignored': return '已忽略';
    default: return '待处理';
  }
}

function breakdownBarOption(data: Record<string, number> | undefined, color: string, lang: Lang): ECBasicOption {
  const entries = Object.entries(data ?? {}).sort((a, b) => a[1] - b[1]);
  return {
    tooltip: { trigger: 'axis', axisPointer: { type: 'shadow' } },
    grid: { top: 10, right: 32, bottom: 20, left: 112 },
    xAxis: { type: 'value', splitLine: { lineStyle: { color: '#f2f3f5' } } },
    yAxis: { type: 'category', data: entries.map(([k]) => k), axisLabel: { color: '#4e5969', fontSize: 11 } },
    series: [
      {
        name: lang === 'zh' ? '事件数' : 'Events',
        type: 'bar',
        barMaxWidth: 16,
        data: entries.map(([, v]) => v),
        itemStyle: { color, borderRadius: [0, 3, 3, 0] },
        label: { show: true, position: 'right', fontSize: 11, color: '#4e5969' },
      },
    ],
  };
}

function formatRelDelta(evMs: number, anchorMs: number | null): string {
  if (anchorMs == null) return '';
  const diff = evMs - anchorMs;
  if (diff === 0) return '0ms (FAULT)';
  const sign = diff > 0 ? '+' : '-';
  const abs = Math.abs(diff);
  if (abs < 1000) return `${sign}${abs}ms`;
  return `${sign}${(abs / 1000).toFixed(2)}s`;
}

function timelineKindGroup(kind: string): 'fault' | 'launch' | 'span' | 'network' | 'perf' | 'artifact' | 'other' {
  if (kind === 'crash' || kind === 'anr' || kind === 'abnormal_exit') return 'fault';
  if (kind === 'startup' || kind === 'screen_load') return 'launch';
  if (kind === 'span') return 'span';
  if (kind.startsWith('network_')) return 'network';
  if (kind === 'fluency_window' || kind === 'resource_window' || kind === 'js_longtask_window') return 'perf';
  if (kind === 'diagnostic_artifact') return 'artifact';
  return 'other';
}

function timelineBadgeClass(kind: string): string {
  switch (timelineKindGroup(kind)) {
    case 'fault': return 'red';
    case 'launch': return 'purple';
    case 'network': return 'green';
    case 'perf': return 'amber';
    default: return 'blue';
  }
}

function sessionMixChartOption(events: SessionTimelineEvent[], lang: Lang): ECBasicOption {
  const counts: Record<string, number> = {};
  for (const ev of events) {
    counts[ev.kind] = (counts[ev.kind] ?? 0) + 1;
  }
  const colorByKind: Record<string, string> = {
    crash: '#f53f3f',
    anr: '#f53f3f',
    abnormal_exit: '#722ed1',
    startup: '#722ed1',
    screen_load: '#165dff',
    span: '#0fc6c2',
    network_transport: '#00b42a',
    network_summary: '#00b42a',
    fluency_window: '#ff7d00',
    resource_window: '#86909c',
    js_longtask_window: '#ff7d00',
    diagnostic_artifact: '#4080ff',
  };
  const entries = Object.entries(counts).sort((a, b) => a[1] - b[1]);
  return {
    tooltip: { trigger: 'axis', axisPointer: { type: 'shadow' } },
    grid: { top: 8, right: 32, bottom: 18, left: 130 },
    xAxis: { type: 'value', minInterval: 1, splitLine: { lineStyle: { color: '#f2f3f5' } } },
    yAxis: { type: 'category', data: entries.map(([k]) => k), axisLabel: { color: '#86909c', fontSize: 11 } },
    series: [
      {
        name: lang === 'zh' ? '事件数' : 'Events',
        type: 'bar',
        barMaxWidth: 14,
        data: entries.map(([k, v]) => ({ value: v, itemStyle: { color: colorByKind[k] ?? '#165dff', borderRadius: [0, 3, 3, 0] } })),
        label: { show: true, position: 'right', fontSize: 11, color: '#86909c' },
      },
    ],
  };
}

interface LayoutNode {
  class?: string;
  id?: string;
  bounds?: number[];
  masked?: boolean;
  children?: LayoutNode[];
}

function LayoutTreeNodeView({ node, depth = 0 }: { node: LayoutNode; depth?: number }) {
  const [expanded, setExpanded] = useState(true);
  const children = Array.isArray(node.children) ? node.children : [];
  const hasChildren = children.length > 0;
  return (
    <div className="layout-tree-node">
      <div className="layout-tree-row">
        {hasChildren ? (
          <button
            type="button"
            className="layout-tree-toggle"
            onClick={() => setExpanded(prev => !prev)}
            aria-label={expanded ? 'Collapse node' : 'Expand node'}
          >
            {expanded ? '▾' : '▸'}
          </button>
        ) : (
          <span className="kpi-meta mono" style={{ width: 16, textAlign: 'center' }}>·</span>
        )}
        <strong className="mono">{node.class || 'View'}</strong>
        {node.id && <span className="badge blue mono">#{node.id}</span>}
        {Array.isArray(node.bounds) && node.bounds.length === 4 && (
          <span className="mono kpi-meta">
            [{node.bounds[0]}, {node.bounds[1]} → {node.bounds[2]}×{node.bounds[3]}]
          </span>
        )}
        {node.masked && <span className="badge green">MASKED</span>}
        {hasChildren && !expanded && <span className="kpi-meta">({children.length} children)</span>}
      </div>
      {hasChildren && expanded && (
        <div className="layout-tree-children">
          {children.map((child, idx) => (
            <LayoutTreeNodeView key={`${depth}-${idx}-${child.id ?? child.class ?? 'node'}`} node={child} depth={depth + 1} />
          ))}
        </div>
      )}
    </div>
  );
}

export function StabilityPage({
  filters,
  releases,
  refreshTick,
  lang,
  initialFingerprint,
  onClearInitialFingerprint,
  onTraceUser,
  onMutated,
}: Props) {
  const [issues, setIssues] = useState<IssueSummary[]>([]);
  const [trends, setTrends] = useState<DailyTrendPoint[]>([]);
  const [kindFilter, setKindFilter] = useState<'all' | 'crash' | 'anr' | 'abnormal_exit'>('all');
  const [statusFilter, setStatusFilter] = useState<'all' | IssueStatus>('all');
  const [search, setSearch] = useState('');
  const [selected, setSelected] = useState<IssueSummary | null>(null);
  const [drawerTab, setDrawerTab] = useState<'stack' | 'timeline' | 'impact' | 'crumbs' | 'releases'>('stack');
  const [triageStatus, setTriageStatus] = useState<IssueStatus>('open');
  const [triageAssignee, setTriageAssignee] = useState('');
  const [triageResolvedVer, setTriageResolvedVer] = useState('');
  const [triageNote, setTriageNote] = useState('');
  const [triageMsg, setTriageMsg] = useState('');
  const [timelineReason, setTimelineReason] = useState('');
  const [timelineApiKey, setTimelineApiKey] = useState('');
  const [timelineRes, setTimelineRes] = useState<SessionLookupResponse | null>(null);
  const [timelineArtifacts, setTimelineArtifacts] = useState<DiagnosticArtifactRecord[]>([]);
  const [timelineLoading, setTimelineLoading] = useState(false);
  const [timelineError, setTimelineError] = useState('');
  const [timelineKindFilter, setTimelineKindFilter] = useState<'all' | 'fault' | 'launch' | 'span' | 'network' | 'perf' | 'artifact'>('all');
  const [timelineOrder, setTimelineOrder] = useState<'asc' | 'desc'>('asc');
  const [previewArt, setPreviewArt] = useState<DiagnosticArtifactRecord | null>(null);
  const [previewLoading, setPreviewLoading] = useState(false);
  const [previewError, setPreviewError] = useState('');
  const [previewImageUrl, setPreviewImageUrl] = useState<string | null>(null);
  const [previewLayoutDoc, setPreviewLayoutDoc] = useState<Record<string, unknown> | null>(null);
  const [previewRawText, setPreviewRawText] = useState<string | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    return () => {
      if (previewImageUrl) URL.revokeObjectURL(previewImageUrl);
    };
  }, [previewImageUrl]);

  function clearArtifactPreview() {
    setPreviewArt(null);
    setPreviewLoading(false);
    setPreviewError('');
    setPreviewImageUrl(null);
    setPreviewLayoutDoc(null);
    setPreviewRawText(null);
  }

  async function previewArtifact(art: DiagnosticArtifactRecord) {
    const reason = timelineReason.trim() || `ISSUE-${(selected?.fingerprint ?? art.event_id).slice(0, 18)}`;
    if (reason.length < 4) {
      setPreviewError(lang === 'zh' ? '请先在上方填写至少 4 字符的审计原因。' : 'Enter an audit reason (min 4 chars) above first.');
      return;
    }
    setPreviewArt(art);
    setPreviewLoading(true);
    setPreviewError('');
    setPreviewImageUrl(null);
    setPreviewLayoutDoc(null);
    setPreviewRawText(null);
    try {
      const res = await api.diagnosticArtifactBlob(art.event_id, reason, timelineApiKey || undefined);
      if (res.contentType.startsWith('image/')) {
        setPreviewImageUrl(URL.createObjectURL(res.blob));
      } else if (res.text) {
        try {
          const parsed = JSON.parse(res.text) as Record<string, unknown>;
          setPreviewLayoutDoc(parsed);
        } catch {
          setPreviewRawText(res.text);
        }
      } else {
        setPreviewRawText(`Binary payload (${res.contentType}, ${res.blob.size} bytes)`);
      }
      onMutated?.();
    } catch (err) {
      setPreviewError(String(err));
    } finally {
      setPreviewLoading(false);
    }
  }

  useEffect(() => {
    let active = true;
    setError('');
    Promise.all([api.issues(filters), api.timeseries(filters)])
      .then(([issRes, tsRes]) => {
        if (!active) return;
        const list = issRes.issues ?? [];
        setIssues(list);
        setTrends(tsRes.points ?? []);
        if (initialFingerprint) {
          const hit = list.find(i => i.fingerprint === initialFingerprint);
          if (hit) {
            openDetail(hit);
          } else onClearInitialFingerprint?.();
        }
      })
      .catch(err => { if (active) setError(String(err)); });
    return () => { active = false; };
  }, [JSON.stringify(filters), refreshTick, initialFingerprint]);

  const counts = useMemo(() => {
    let crash = 0, anr = 0, exit = 0, installs = 0, openCount = 0;
    // Totals cover all events. The drill-down list can be capped at 50 fingerprints.
    for (const day of trends) {
      crash += day.crash_events;
      anr += day.anr_events;
      exit += day.abnormal_exit_events;
    }
    for (const i of issues) {
      installs += i.affected_installs;
      if ((i.status ?? 'open') === 'open' || i.status === 'in_progress') openCount++;
    }
    return { crash, anr, exit, installs, openCount };
  }, [issues, trends]);

  const filteredIssues = useMemo(() => {
    const q = search.trim().toLowerCase();
    return issues.filter(i => {
      if (kindFilter !== 'all' && i.kind !== kindFilter) return false;
      if (statusFilter !== 'all' && (i.status ?? 'open') !== statusFilter) return false;
      if (q && !i.title.toLowerCase().includes(q) && !i.fingerprint.toLowerCase().includes(q) && !(i.assignee ?? '').toLowerCase().includes(q)) return false;
      return true;
    });
  }, [issues, kindFilter, statusFilter, search]);

  const stackedTrendOption: ECBasicOption = useMemo(() => ({
    tooltip: { trigger: 'axis', axisPointer: { type: 'shadow' } },
    legend: { top: 2, right: 10, textStyle: { fontSize: 11 } },
    grid: { top: 34, right: 20, bottom: 26, left: 48 },
    xAxis: { type: 'category', data: trends.map(p => p.day_utc.slice(5)), axisLabel: { color: '#86909c', fontSize: 11 } },
    yAxis: { type: 'value', name: lang === 'zh' ? '事件数' : 'Events', splitLine: { lineStyle: { color: '#f2f3f5' } } },
    series: [
      { name: 'Crash', type: 'bar', stack: 's', barMaxWidth: 26, data: trends.map(p => p.crash_events), itemStyle: { color: '#f53f3f' } },
      { name: 'ANR / Watchdog', type: 'bar', stack: 's', barMaxWidth: 26, data: trends.map(p => p.anr_events), itemStyle: { color: '#ff7d00' } },
      { name: 'Abnormal Exit (OOM/LMK)', type: 'bar', stack: 's', barMaxWidth: 26, data: trends.map(p => p.abnormal_exit_events), itemStyle: { color: '#722ed1', borderRadius: [3, 3, 0, 0] } },
    ],
  }), [trends, lang]);

  function hydrateTriageForm(item: IssueSummary) {
    setTriageStatus(item.status ?? 'open');
    setTriageAssignee(item.assignee ?? '');
    setTriageResolvedVer(item.resolved_in_version ?? '');
    setTriageNote(item.note ?? '');
    setTriageMsg('');
  }

  async function loadIssueTimeline(item: IssueSummary, reasonOverride?: string) {
    const reason = (reasonOverride ?? timelineReason).trim() || `ISSUE-${item.fingerprint.slice(0, 18)}`;
    if (reason.length < 4) {
      setTimelineError(lang === 'zh' ? '审计原因至少 4 个字符（例如工单号）。' : 'Audit reason must be at least 4 characters.');
      return;
    }
    const sid = item.sample_session_id;
    const uhash = item.sample_user_hash;
    const ihash = item.sample_install_hash;
    if (!sid && !uhash && !ihash) {
      setTimelineRes(null);
      setTimelineArtifacts([]);
      setTimelineError('');
      return;
    }
    setTimelineLoading(true);
    setTimelineError('');
    try {
      const [tlRes, artRes] = await Promise.all([
        sid
          ? api.sessionTimeline(sid, { reason, platform: filters.platform, limit: 200 }, timelineApiKey || undefined)
          : api.lookupSession({
              userHash: uhash || undefined,
              installHash: !uhash ? ihash : undefined,
              reason,
              platform: filters.platform,
            }, timelineApiKey || undefined),
        item.sample_event_id
          ? api.diagnosticArtifacts(filters, item.sample_event_id).catch(() => ({ artifacts: [] as DiagnosticArtifactRecord[] }))
          : Promise.resolve({ artifacts: [] as DiagnosticArtifactRecord[] }),
      ]);
      setTimelineRes(tlRes);
      setTimelineArtifacts(artRes.artifacts ?? []);
    } catch (err) {
      setTimelineError(String(err));
    } finally {
      setTimelineLoading(false);
    }
  }

  function openDetail(item: IssueSummary) {
    setSelected(item);
    setDrawerTab('stack');
    hydrateTriageForm(item);
    const defaultReason = `ISSUE-${item.fingerprint.slice(0, 18)}`;
    setTimelineReason(defaultReason);
    setTimelineRes(null);
    setTimelineArtifacts([]);
    setTimelineError('');
    setTimelineKindFilter('all');
    clearArtifactPreview();
    api.issueDetail(item.fingerprint, filters)
      .then(full => {
        setSelected(current => current?.fingerprint === full.fingerprint ? full : current);
      })
      .catch(() => {});
  }

  function switchToTimelineTab(item: IssueSummary) {
    setDrawerTab('timeline');
    if (!timelineRes && !timelineLoading) {
      void loadIssueTimeline(item);
    }
  }

  async function saveTriage(e: FormEvent) {
    e.preventDefault();
    if (!selected) return;
    setError('');
    setTriageMsg('');
    try {
      const saved = await api.updateIssueState(selected.fingerprint, {
        status: triageStatus,
        assignee: triageAssignee,
        resolved_in_version: triageResolvedVer,
        note: triageNote,
        app_id: releases[0]?.app_id || 'dev.caliper.demo',
        platform: filters.platform,
      });
      const updated: IssueSummary = {
        ...selected,
        status: saved.status,
        assignee: saved.assignee,
        resolved_in_version: saved.resolved_in_version,
        note: saved.note,
        state_updated_at_ms: saved.updated_at_ms,
      };
      setSelected(updated);
      setIssues(prev => prev.map(i => (i.fingerprint === updated.fingerprint ? { ...i, ...updated } : i)));
      setTriageMsg(lang === 'zh' ? '流转状态已保存并写入审计日志' : 'Issue triage state saved & audited');
      onMutated?.();
    } catch (err) {
      setError(String(err));
    }
  }

  const deviceChartOption = useMemo(
    () => breakdownBarOption(selected?.device_breakdown, '#165dff', lang),
    [selected?.device_breakdown, lang],
  );
  const osChartOption = useMemo(
    () => breakdownBarOption(selected?.os_breakdown, '#722ed1', lang),
    [selected?.os_breakdown, lang],
  );
  const releaseChartOption = useMemo(
    () => breakdownBarOption(selected?.release_breakdown, '#ff7d00', lang),
    [selected?.release_breakdown, lang],
  );
  const timelineEventsSorted = useMemo(() => {
    const raw = timelineRes?.events ?? [];
    const filtered = timelineKindFilter === 'all'
      ? raw
      : raw.filter(ev => timelineKindGroup(ev.kind) === timelineKindFilter);
    return [...filtered].sort((a, b) =>
      timelineOrder === 'asc'
        ? a.occurred_at_ms - b.occurred_at_ms || a.event_id.localeCompare(b.event_id)
        : b.occurred_at_ms - a.occurred_at_ms || a.event_id.localeCompare(b.event_id),
    );
  }, [timelineRes?.events, timelineKindFilter, timelineOrder]);
  const timelineFaultAnchorMs = useMemo(() => {
    const evs = timelineRes?.events ?? [];
    if (selected?.sample_event_id) {
      const exact = evs.find(e => e.event_id === selected.sample_event_id);
      if (exact) return exact.occurred_at_ms;
    }
    const fault = evs.find(e => timelineKindGroup(e.kind) === 'fault');
    return fault ? fault.occurred_at_ms : null;
  }, [timelineRes?.events, selected?.sample_event_id]);
  const timelineMixOption = useMemo(
    () => sessionMixChartOption(timelineRes?.events ?? [], lang),
    [timelineRes?.events, lang],
  );

  if (error) return <div className="banner red" role="alert">{error}</div>;

  return (
    <>

      <div className="kpi-grid-5">
        <div className="kpi-card">
          <div className="kpi-head"><span className="kpi-label">Crash</span><span className="badge red">Events</span></div>
          <div className="kpi-value">{counts.crash.toLocaleString('en-US')}</div>
          <div className="kpi-meta">{lang === 'zh' ? '原生崩溃 & JS 未捕获异常' : 'Native & JS crashes'}</div>
        </div>
        <div className="kpi-card">
          <div className="kpi-head"><span className="kpi-label">ANR / Watchdog</span><span className="badge amber">Main Thread</span></div>
          <div className="kpi-value">{counts.anr.toLocaleString('en-US')}</div>
          <div className="kpi-meta">{lang === 'zh' ? '主线程阻塞超时' : 'Main thread stalls'}</div>
        </div>
        <div className="kpi-card">
          <div className="kpi-head"><span className="kpi-label">Abnormal Exit</span><span className="badge purple">OOM / LMK</span></div>
          <div className="kpi-value">{counts.exit.toLocaleString('en-US')}</div>
          <div className="kpi-meta">{lang === 'zh' ? '系统强杀与异常退出标记' : 'ApplicationExitInfo / Watchdog'}</div>
        </div>
        <div className="kpi-card">
          <div className="kpi-head"><span className="kpi-label">{lang === 'zh' ? '各问题影响安装数之和' : 'Install impacts'}</span><span className="badge slate">Σ</span></div>
          <div className="kpi-value">{counts.installs.toLocaleString('en-US')}</div>
          <div className="kpi-meta">{issues.length} {lang === 'zh' ? '类问题，跨问题可重复' : 'issues · summed per issue'}</div>
        </div>
        <div className="kpi-card">
          <div className="kpi-head"><span className="kpi-label">{lang === 'zh' ? '待跟进问题' : 'Active Issues'}</span><span className="badge blue">Triage</span></div>
          <div className="kpi-value">{counts.openCount}</div>
          <div className="kpi-meta">{lang === 'zh' ? '待处理 / 处理中聚类' : 'Open or in-progress clusters'}</div>
        </div>
      </div>

      <div className="card">
        <div className="card-header">
          <div>
            <h2 className="card-title">{t(lang, 'stabilityTrend')}</h2>
            <p className="card-sub">{lang === 'zh' ? '按日堆叠展示崩溃、ANR 与异常退出波动趋势' : 'Daily stacked counts of Crash, ANR, and Abnormal Exit events'}</p>
          </div>
        </div>
        {trends.length > 0 ? <EChart option={stackedTrendOption} height={240} /> : <div className="empty">—</div>}
      </div>

      <div className="card">
        <div className="card-header" style={{ flexWrap: 'wrap', gap: 10 }}>
          <div>
            <h2 className="card-title">{t(lang, 'stabilityList')}</h2>
            <p className="card-sub">{lang === 'zh' ? '支持状态流转、机型/系统分布与构建绑定自动符号化还原源码行' : 'Lifecycle triage, device/OS impact, and build-bound auto-symbolication'}</p>
          </div>
          <div className="filter-group" style={{ flexWrap: 'wrap' }}>
            <div className="sub-tabs">
              {(['all', 'crash', 'anr', 'abnormal_exit'] as const).map(k => (
                <button key={k} className={kindFilter === k ? 'active' : ''} onClick={() => setKindFilter(k)}>
                  {k === 'all' ? (lang === 'zh' ? '全部类型' : 'All Kinds') : k.toUpperCase()}
                </button>
              ))}
            </div>
            <div className="sub-tabs">
              {(['all', 'open', 'in_progress', 'resolved', 'ignored'] as const).map(s => (
                <button key={s} className={statusFilter === s ? 'active' : ''} onClick={() => setStatusFilter(s)}>
                  {s === 'all' ? (lang === 'zh' ? '全部状态' : 'All Status') : statusLabel(s, lang)}
                </button>
              ))}
            </div>
            <input
              placeholder={lang === 'zh' ? '搜索异常标题、指纹或负责人…' : 'Filter title, fingerprint, assignee…'}
              value={search}
              onChange={e => setSearch(e.target.value)}
              style={{ width: 210 }}
            />
          </div>
        </div>

        {filteredIssues.length === 0 ? (
          <div className="empty">{lang === 'zh' ? '当前筛选条件下暂无异常事件。' : 'No matching stability issues.'}</div>
        ) : (
          <div className="table-wrap">
            <table>
              <thead>
                <tr>
                  <th>{lang === 'zh' ? '类型' : 'Kind'}</th>
                  <th>{lang === 'zh' ? '状态 / 负责人' : 'Status / Owner'}</th>
                  <th>{lang === 'zh' ? '问题摘要与指纹' : 'Issue & Fingerprint'}</th>
                  <th>{lang === 'zh' ? '发生次数' : 'Events'}</th>
                  <th>{lang === 'zh' ? '受影响安装' : 'Installs'}</th>
                  <th>{lang === 'zh' ? '涉及版本' : 'Releases'}</th>
                  <th>{lang === 'zh' ? '最近上报' : 'Last Seen'}</th>
                </tr>
              </thead>
              <tbody>
                {filteredIssues.map(item => (
                  <tr key={item.fingerprint} className="clickable" onClick={() => openDetail(item)}>
                    <td>
                      <span className={`badge ${item.kind === 'crash' ? 'red' : item.kind === 'anr' ? 'amber' : 'purple'}`}>
                        {item.kind}
                      </span>
                    </td>
                    <td>
                      <span className={`badge ${statusBadgeClass(item.status)}`}>{statusLabel(item.status, lang)}</span>
                      {item.assignee && <div className="mono kpi-meta">@{item.assignee}</div>}
                    </td>
                    <td>
                      <strong>{item.title}</strong>
                      <div className="mono kpi-meta">{item.fingerprint}</div>
                    </td>
                    <td className="mono"><strong>{item.event_count.toLocaleString('en-US')}</strong></td>
                    <td className="mono">{item.affected_installs.toLocaleString('en-US')}</td>
                    <td>
                      {item.releases.slice(0, 3).map(r => (
                        <span key={r} className="badge slate" style={{ marginRight: 4 }}>{r}</span>
                      ))}
                    </td>
                    <td className="mono">{formatTime(item.last_seen_ms)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>

      {selected && (
        <div className="drawer-backdrop" onClick={() => { setSelected(null); onClearInitialFingerprint?.(); clearArtifactPreview(); }}>
          <div className="drawer" onClick={e => e.stopPropagation()}>
            <div className="card-header" style={{ marginBottom: 0 }}>
              <div>
                <div style={{ display: 'flex', gap: 6, marginBottom: 6, flexWrap: 'wrap' }}>
                  <span className={`badge ${selected.kind === 'crash' ? 'red' : selected.kind === 'anr' ? 'amber' : 'purple'}`}>{selected.kind}</span>
                  <span className={`badge ${statusBadgeClass(selected.status)}`}>{statusLabel(selected.status, lang)}</span>
                  {selected.symbol_status && (
                    <span className={`badge ${selected.symbol_status === 'symbolicated' ? 'green' : selected.symbol_status === 'partial' ? 'blue' : 'slate'}`}>
                      {selected.symbol_status} ({selected.resolved_frames ?? 0})
                    </span>
                  )}
                  {selected.sample_session_id && (
                    <span className="badge blue mono">session:{selected.sample_session_id.slice(0, 8)}</span>
                  )}
                </div>
                <h2 className="card-title">{selected.title}</h2>
                <div className="mono kpi-meta">{selected.fingerprint}</div>
              </div>
              <div className="filter-group">
                {(selected.sample_session_id || selected.sample_user_hash || selected.sample_install_hash) && (
                  <button
                    className="btn primary"
                    onClick={() => switchToTimelineTab(selected)}
                  >
                    {t(lang, 'tabSessionTimeline')}
                  </button>
                )}
                {onTraceUser && (selected.sample_session_id || selected.sample_user_hash || selected.sample_install_hash) && (
                  <button
                    className="btn"
                    onClick={() => {
                      const targetType = selected.sample_session_id
                        ? 'session_id'
                        : selected.sample_user_hash
                          ? 'user_hash'
                          : 'install_hash';
                      const targetHash = selected.sample_session_id || selected.sample_user_hash || selected.sample_install_hash || '';
                      setSelected(null); onClearInitialFingerprint?.();
                      clearArtifactPreview();
                      onTraceUser(targetType, targetHash);
                    }}
                  >
                    {lang === 'zh' ? '深度诊断追查 ↗' : 'Deep Lookup ↗'}
                  </button>
                )}
                <button className="btn" onClick={() => { setSelected(null); onClearInitialFingerprint?.(); clearArtifactPreview(); }}>{lang === 'zh' ? '关闭' : 'Close'}</button>
              </div>
            </div>

            <details className="triage-details">
              <summary>{lang === 'zh' ? '指派与处置' : 'Assign & triage'}</summary>
              <form onSubmit={saveTriage} className="drawer-subtle-box">
                <div className="form-grid">
                  <label className="field">{lang === 'zh' ? '流转状态' : 'Triage Status'}
                    <select value={triageStatus} onChange={e => setTriageStatus(e.target.value as IssueStatus)}>
                      <option value="open">{statusLabel('open', lang)}</option>
                      <option value="in_progress">{statusLabel('in_progress', lang)}</option>
                      <option value="resolved">{statusLabel('resolved', lang)}</option>
                      <option value="ignored">{statusLabel('ignored', lang)}</option>
                    </select>
                  </label>
                  <label className="field">{lang === 'zh' ? '指派负责人' : 'Assignee'}
                    <input value={triageAssignee} onChange={e => setTriageAssignee(e.target.value)} placeholder="e.g. mobile-oncall" />
                  </label>
                  <label className="field">{lang === 'zh' ? '修复版本' : 'Resolved In'}
                    <input value={triageResolvedVer} onChange={e => setTriageResolvedVer(e.target.value)} placeholder="e.g. 1.2.0" />
                  </label>
                  <label className="field">{lang === 'zh' ? '排查备注' : 'Note'}
                    <input value={triageNote} onChange={e => setTriageNote(e.target.value)} placeholder={lang === 'zh' ? '根因或修复 PR 链接' : 'Root cause or PR link'} />
                  </label>
                </div>
                <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 8 }}>
                  <span className="kpi-meta" style={{ color: triageMsg ? 'var(--green)' : 'var(--muted)' }}>
                    {triageMsg || (lang === 'zh' ? '状态变更会自动记录至不可篡改审计日志' : 'Triage updates are recorded in the immutable audit trail')}
                  </span>
                  <button className="btn primary" type="submit">{lang === 'zh' ? '保存处置状态' : 'Save Triage'}</button>
                </div>
              </form>
            </details>

            <div className="kpi-grid-5">
              <div className="kpi-card"><div className="kpi-label">{lang === 'zh' ? '发生次数' : 'Events'}</div><div className="kpi-value">{selected.event_count}</div></div>
              <div className="kpi-card"><div className="kpi-label">{lang === 'zh' ? '受影响安装' : 'Installs'}</div><div className="kpi-value">{selected.affected_installs}</div></div>
              <div className="kpi-card"><div className="kpi-label">{lang === 'zh' ? '首次发现' : 'First Seen'}</div><div className="mono" style={{ marginTop: 6 }}>{formatTime(selected.first_seen_ms)}</div></div>
            </div>

            <div className="sub-tabs">
              <button className={drawerTab === 'stack' ? 'active' : ''} onClick={() => setDrawerTab('stack')}>
                {lang === 'zh' ? '符号化源码堆栈' : 'Symbolicated Stack'}
              </button>
              <button className={drawerTab === 'timeline' ? 'active' : ''} onClick={() => switchToTimelineTab(selected)}>
                {t(lang, 'tabSessionTimeline')}{timelineRes ? ` (${timelineRes.events.length})` : ''}
              </button>
              <button className={drawerTab === 'impact' ? 'active' : ''} onClick={() => setDrawerTab('impact')}>
                {lang === 'zh' ? '机型 / 系统 / 版本分布' : 'Device / OS / Release Impact'}
              </button>
              <button className={drawerTab === 'crumbs' ? 'active' : ''} onClick={() => setDrawerTab('crumbs')}>
                {lang === 'zh' ? `面包屑轨迹 (${selected.sample_breadcrumbs?.length ?? 0})` : `Breadcrumbs (${selected.sample_breadcrumbs?.length ?? 0})`}
              </button>
              <button className={drawerTab === 'releases' ? 'active' : ''} onClick={() => setDrawerTab('releases')}>
                {lang === 'zh' ? `涉及版本 (${selected.releases.length})` : `Releases (${selected.releases.length})`}
              </button>
            </div>

            {drawerTab === 'stack' && (
              <div>
                {selected.matched_symbols && selected.matched_symbols.length > 0 && (
                  <div className="kpi-meta" style={{ marginBottom: 8 }}>
                    {lang === 'zh' ? '已自动匹配符号包：' : 'Matched symbols: '}
                    <span className="mono">{selected.matched_symbols.join(', ')}</span>
                  </div>
                )}
                <div className="stack-box">
                  {(selected.sample_frames ?? []).length === 0
                    ? (selected.exit_reason ? `Exit reason: ${selected.exit_reason}` : 'No stack frames captured.')
                    : selected.sample_frames!.map((f, idx) => (
                        <div key={idx}>
                          <span style={{ color: '#6b7280' }}>#{String(idx).padStart(2, '0')} </span>
                          <span className={f.in_app ? 'stack-inapp' : ''}>{f.symbol}</span>
                          {f.file && <span className="stack-file"> ({f.file}{f.line ? `:${f.line}` : ''})</span>}
                        </div>
                      ))}
                </div>
              </div>
            )}

            {drawerTab === 'timeline' && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
                <form
                  className="drawer-subtle-box"
                  onSubmit={e => {
                    e.preventDefault();
                    void loadIssueTimeline(selected);
                  }}
                >
                  <div className="form-grid">
                    <label className="field">
                      {lang === 'zh' ? '追查目标' : 'Target'}
                      <input
                        readOnly
                        className="mono"
                        value={
                          selected.sample_session_id
                            ? `session_id=${selected.sample_session_id}`
                            : selected.sample_user_hash
                              ? `user_hash=${selected.sample_user_hash}`
                              : selected.sample_install_hash
                                ? `install_hash=${selected.sample_install_hash}`
                                : '—'
                        }
                      />
                    </label>
                    <label className="field">
                      {lang === 'zh' ? '审计原因 / 工单号 (必填)' : 'Audit Reason / Ticket'}
                      <input
                        value={timelineReason}
                        onChange={e => setTimelineReason(e.target.value)}
                        placeholder={t(lang, 'timelineAuditPlaceholder')}
                        minLength={4}
                        required
                      />
                    </label>
                    <label className="field">
                      {lang === 'zh' ? 'API Key (RBAC 可选)' : 'API Key (RBAC optional)'}
                      <input
                        type="password"
                        value={timelineApiKey}
                        onChange={e => setTimelineApiKey(e.target.value)}
                        placeholder="X-Caliper-Key"
                      />
                    </label>
                  </div>
                  <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginTop: 8, gap: 8, flexWrap: 'wrap' }}>
                    <span className="kpi-meta">
                      {timelineRes
                        ? `${lang === 'zh' ? '强审计查询完成' : 'Audited'}: ${timelineRes.target_type}=${timelineRes.target_hash} · ${timelineRes.events.length} ${t(lang, 'liveEventsUnit')} (${timelineRes.actor})`
                        : (lang === 'zh' ? '每次会话时间线拉取都会写入不可篡改审计日志' : 'Every session timeline lookup is recorded in the immutable audit log')}
                    </span>
                    <button className="btn primary" type="submit" disabled={timelineLoading}>
                      {timelineLoading ? (lang === 'zh' ? '加载中…' : 'Loading…') : (lang === 'zh' ? '加载时间线' : 'Load Timeline')}
                    </button>
                  </div>
                </form>

                {timelineError && <div className="banner red"><span>{timelineError}</span></div>}

                {timelineRes && timelineRes.events.length > 0 && (
                  <>
                    <div className="drawer-subtle-box">
                      <div className="kpi-label" style={{ marginBottom: 4 }}>
                        {lang === 'zh' ? '会话事件构成分布 (Event Mix)' : 'Session Event Composition'}
                      </div>
                      <EChart option={timelineMixOption} height={Math.max(120, Math.min(220, Object.keys(timelineRes.events.reduce<Record<string, number>>((acc, e) => { acc[e.kind] = 1; return acc; }, {})).length * 26 + 34))} />
                    </div>

                    <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
                      <div className="sub-tabs" style={{ flexWrap: 'wrap' }}>
                        {([
                          { id: 'all', label: `${lang === 'zh' ? '全部' : 'All'} (${timelineRes.events.length})` },
                          { id: 'fault', label: lang === 'zh' ? '故障' : 'Fault' },
                          { id: 'launch', label: lang === 'zh' ? '启动/页面' : 'Launch/Screen' },
                          { id: 'span', label: 'Span' },
                          { id: 'network', label: lang === 'zh' ? '网络' : 'Network' },
                          { id: 'perf', label: lang === 'zh' ? '流畅度/资源' : 'Fluency/Res' },
                          { id: 'artifact', label: lang === 'zh' ? '产物' : 'Artifacts' },
                        ] as const).map(chip => (
                          <button
                            key={chip.id}
                            className={timelineKindFilter === chip.id ? 'active' : ''}
                            onClick={() => setTimelineKindFilter(chip.id)}
                          >
                            {chip.label}
                          </button>
                        ))}
                      </div>
                      <button
                        className="btn"
                        type="button"
                        onClick={() => setTimelineOrder(o => (o === 'asc' ? 'desc' : 'asc'))}
                      >
                        {timelineOrder === 'asc'
                          ? (lang === 'zh' ? '正序（起→止）↑' : 'Chronological ↑')
                          : (lang === 'zh' ? '倒序（最新在前）↓' : 'Newest First ↓')}
                      </button>
                    </div>

                    <div className="timeline">
                      {timelineEventsSorted.map(ev => {
                        const isFault = ev.event_id === selected.sample_event_id || timelineKindGroup(ev.kind) === 'fault';
                        const rel = formatRelDelta(ev.occurred_at_ms, timelineFaultAnchorMs);
                        return (
                          <div key={ev.event_id} className={`timeline-item${isFault ? ' is-fault' : ''}`}>
                            <div className="timeline-card">
                              <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
                                <div style={{ display: 'flex', gap: 6, alignItems: 'center', flexWrap: 'wrap' }}>
                                  <span className={`badge ${timelineBadgeClass(ev.kind)}`}>{ev.kind}</span>
                                  {ev.scene && <span className="badge slate mono">{ev.scene}</span>}
                                  <span className="badge slate">v{ev.app_version}</span>
                                </div>
                                <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
                                  {rel && <span className="timeline-rel-delta">{rel}</span>}
                                  <span className="mono kpi-meta">{formatTime(ev.occurred_at_ms).slice(5, 19)}</span>
                                </div>
                              </div>
                              <div className="mono" style={{ marginTop: 5, fontSize: 12, wordBreak: 'break-word' }}>{ev.summary}</div>
                              {ev.breadcrumbs && ev.breadcrumbs.length > 0 && (
                                <div className="timeline-crumbs">
                                  <div className="kpi-meta" style={{ fontWeight: 600 }}>
                                    {lang === 'zh' ? `附带面包屑 (${ev.breadcrumbs.length})` : `Attached Breadcrumbs (${ev.breadcrumbs.length})`}
                                  </div>
                                  {ev.breadcrumbs.map((b, idx) => (
                                    <div key={idx} style={{ display: 'flex', gap: 6, alignItems: 'baseline', fontSize: 11.5, flexWrap: 'wrap' }}>
                                      <span className="badge blue">{b.category}</span>
                                      <span className="mono kpi-meta">{formatTime(b.timestamp_ms).slice(11, 19)}</span>
                                      <span>{b.message}</span>
                                    </div>
                                  ))}
                                </div>
                              )}
                            </div>
                          </div>
                        );
                      })}
                      {timelineEventsSorted.length === 0 && (
                        <div className="empty">{lang === 'zh' ? '该筛选条件下无事件。' : 'No events match this kind filter.'}</div>
                      )}
                    </div>
                  </>
                )}

                {timelineRes && timelineRes.events.length === 0 && !timelineLoading && (
                  <div className="empty">{t(lang, 'timelineEmpty')}</div>
                )}

                {timelineArtifacts.length > 0 && (
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                    <div className="kpi-label">{t(lang, 'timelineArtifacts')} ({timelineArtifacts.length})</div>
                    <div className="artifact-grid">
                      {timelineArtifacts.map(art => {
                        const isUploaded = art.upload_status === 'uploaded';
                        const isActivePreview = previewArt?.event_id === art.event_id;
                        return (
                          <div key={art.event_id} className="artifact-card" style={isActivePreview ? { borderColor: 'var(--primary)' } : undefined}>
                            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 6, flexWrap: 'wrap' }}>
                              <strong className="mono">{art.artifact_type}</strong>
                              <div style={{ display: 'flex', gap: 4 }}>
                                <span className="badge green">{art.masked ? 'MASKED · Zero-PII' : 'UNMASKED'}</span>
                                <span className={`badge ${isUploaded ? 'blue' : 'slate'}`}>{art.upload_status}</span>
                              </div>
                            </div>
                            <div className="mono kpi-meta">
                              {art.content_type} · {(art.size_bytes / 1024).toFixed(1)} KiB
                              {art.width_px && art.height_px ? ` · ${art.width_px}×${art.height_px}` : ''}
                            </div>
                            <div className="mono kpi-meta">sha256: {art.sha256.slice(0, 16)}…</div>
                            {isUploaded && art.masked && (
                              <div style={{ marginTop: 4 }}>
                                <button
                                  type="button"
                                  className={`btn${isActivePreview ? ' primary' : ''}`}
                                  disabled={previewLoading && isActivePreview}
                                  onClick={() => void previewArtifact(art)}
                                >
                                  {previewLoading && isActivePreview
                                    ? (lang === 'zh' ? '加载打码产物…' : 'Loading…')
                                    : t(lang, 'previewArtifactBtn')}
                                </button>
                              </div>
                            )}
                          </div>
                        );
                      })}
                    </div>

                    {previewError && <div className="banner red"><span>{previewError}</span></div>}

                    {previewArt && !previewError && (
                      <div className="artifact-preview-box">
                        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 8, flexWrap: 'wrap' }}>
                          <div style={{ display: 'flex', gap: 6, alignItems: 'center', flexWrap: 'wrap' }}>
                            <strong className="mono">{previewArt.artifact_type}</strong>
                            <span className="badge green">MASKED · Zero-PII</span>
                            <span className="badge amber">Audited · artifact_view</span>
                          </div>
                          <button type="button" className="btn" onClick={clearArtifactPreview}>
                            {lang === 'zh' ? '关闭预览' : 'Close Preview'}
                          </button>
                        </div>

                        {previewLoading && (
                          <div className="empty">{lang === 'zh' ? '正在通过强审计接口拉取打码产物…' : 'Fetching audited masked artifact…'}</div>
                        )}

                        {previewImageUrl && (
                          <div className="artifact-preview-img-wrap">
                            <img
                              className="artifact-preview-img"
                              src={previewImageUrl}
                              alt={`Masked ${previewArt.artifact_type} wireframe`}
                            />
                          </div>
                        )}

                        {previewLayoutDoc && (
                          <div style={{ display: 'flex', flexDirection: 'column', gap: 8 }}>
                            <div style={{ display: 'flex', gap: 6, flexWrap: 'wrap', alignItems: 'center' }}>
                              {typeof previewLayoutDoc.schema === 'string' && (
                                <span className="badge slate mono">{previewLayoutDoc.schema}</span>
                              )}
                              {typeof previewLayoutDoc.pii_mode === 'string' && (
                                <span className="badge green mono">{previewLayoutDoc.pii_mode}</span>
                              )}
                              {typeof previewLayoutDoc.screen === 'string' && (
                                <span className="badge blue mono">screen:{previewLayoutDoc.screen}</span>
                              )}
                            </div>
                            {previewLayoutDoc.root && typeof previewLayoutDoc.root === 'object' ? (
                              <LayoutTreeNodeView node={previewLayoutDoc.root as LayoutNode} />
                            ) : (
                              <pre className="stack-box" style={{ maxHeight: 260, overflow: 'auto' }}>
                                {JSON.stringify(previewLayoutDoc, null, 2)}
                              </pre>
                            )}
                          </div>
                        )}

                        {previewRawText && (
                          <pre className="stack-box" style={{ maxHeight: 240, overflow: 'auto' }}>{previewRawText}</pre>
                        )}

                        <div className="mono kpi-meta">
                          event_id={previewArt.event_id} · {previewArt.content_type} · sha256={previewArt.sha256.slice(0, 24)}…
                        </div>
                      </div>
                    )}
                  </div>
                )}
              </div>
            )}

            {drawerTab === 'impact' && (
              <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
                <div>
                  <div className="kpi-label" style={{ marginBottom: 4 }}>{lang === 'zh' ? '受影响机型分布 (Device Models)' : 'Affected Device Models'}</div>
                  {Object.keys(selected.device_breakdown ?? {}).length > 0
                    ? <EChart option={deviceChartOption} height={150} />
                    : <div className="empty">—</div>}
                </div>
                <div>
                  <div className="kpi-label" style={{ marginBottom: 4 }}>{lang === 'zh' ? '受影响系统版本分布 (OS Versions)' : 'Affected OS Versions'}</div>
                  {Object.keys(selected.os_breakdown ?? {}).length > 0
                    ? <EChart option={osChartOption} height={150} />
                    : <div className="empty">—</div>}
                </div>
                <div>
                  <div className="kpi-label" style={{ marginBottom: 4 }}>{lang === 'zh' ? '受影响应用版本分布 (App Releases)' : 'Affected App Releases'}</div>
                  {Object.keys(selected.release_breakdown ?? {}).length > 0
                    ? <EChart option={releaseChartOption} height={150} />
                    : <div className="empty">—</div>}
                </div>
              </div>
            )}

            {drawerTab === 'crumbs' && (
              <div className="timeline">
                {(selected.sample_breadcrumbs ?? []).length === 0 ? (
                  <div className="empty">{lang === 'zh' ? '该事件未上报面包屑。' : 'No breadcrumbs captured.'}</div>
                ) : selected.sample_breadcrumbs!.map((b, i) => (
                  <div key={i} className="timeline-item">
                    <div style={{ display: 'flex', gap: 8, alignItems: 'center' }}>
                      <span className="badge blue">{b.category}</span>
                      <span className="mono kpi-meta">{formatTime(b.timestamp_ms)}</span>
                    </div>
                    <div style={{ marginTop: 3 }}>{b.message}</div>
                  </div>
                ))}
              </div>
            )}

            {drawerTab === 'releases' && (
              <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                {selected.releases.map(r => (
                  <span key={r} className="badge blue" style={{ padding: '4px 10px' }}>{r}</span>
                ))}
              </div>
            )}
          </div>
        </div>
      )}
    </>
  );
}
