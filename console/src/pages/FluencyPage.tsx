import { useEffect, useMemo, useRef, useState } from 'react';
import type { ECBasicOption } from 'echarts/types/dist/shared';
import { api } from '../api.ts';
import type { Experience } from '../demoScope.ts';
import { feed, refreshJourney } from '../performanceExample.ts';
import { EChart } from '../components/EChart.tsx';
import { formatQuantile, formatValue, groupStackSamples, missingLabel } from '../format.ts';
import { t, type Lang } from '../i18n.ts';
import type { CustomJourneyReport, DailyTrendPoint, FluencySceneReport, GlobalFilters, ScreenLoadReport, StartupReport } from '../types.ts';

interface Props {
  focus?: Experience;
  onInspectCpu?: () => void;
  filters: GlobalFilters;
  refreshTick: number;
  lang: Lang;
}

const STAGE_PALETTE = ['#165dff', '#0fc6c2', '#722ed1', '#ff7d00', '#00b42a', '#f53f3f'];

export function FluencyPage({ filters, refreshTick, lang, focus, onInspectCpu }: Props) {
  const [startup, setStartup] = useState<StartupReport | null>(null);
  const [launchTab, setLaunchTab] = useState<'cold' | 'warm' | 'hot'>('cold');
  const [scenes, setScenes] = useState<FluencySceneReport[]>([]);
  const [screenLoads, setScreenLoads] = useState<ScreenLoadReport[]>([]);
  const [journeys, setJourneys] = useState<CustomJourneyReport[]>([]);
  const [trends, setTrends] = useState<DailyTrendPoint[]>([]);
  const [stallDrawer, setStallDrawer] = useState<FluencySceneReport | null>(null);
  const [journeyDrawer, setJourneyDrawer] = useState<CustomJourneyReport | null>(null);
  const [error, setError] = useState('');

  useEffect(() => {
    let active = true;
    setError('');
    Promise.all([
      api.startup(filters),
      api.fluency(filters),
      api.screenLoads(filters),
      api.customJourneys(filters),
      api.timeseries(filters),
    ])
      .then(([st, fl, sl, jrn, ts]) => {
        if (!active) return;
        setStartup(st);
        setScenes(fl.scenes ?? []);
        setScreenLoads(sl.screens ?? []);
        setJourneys(jrn.journeys ?? []);
        setTrends(ts.points ?? []);
      })
      .catch(err => { if (active) setError(String(err)); });
    return () => { active = false; };
  }, [JSON.stringify(filters), refreshTick]);

  // A shared example link should open the matching sample only once. Never
  // reopen a dismissed drawer on refresh or show another scene as a fallback.
  const inspected = useRef(false);
  useEffect(() => {
    if (inspected.current || !focus) return;
    if (focus === 'scroll') {
      const row = scenes.find(s => s.scene === feed);
      if (!row?.sample_stall_stacks?.length) return;
      setStallDrawer(row);
    } else if (focus === 'refresh') {
      const row = journeys.find(j => j.journey_name === refreshJourney);
      if (!row) return;
      setJourneyDrawer(row);
    }
    inspected.current = true;
  }, [focus, scenes, journeys]);

  const nat = startup?.native_init_p90_ms.value ?? 0;
  const rt = startup?.runtime_init_p90_ms.value ?? 0;
  const ff = startup?.first_frame_p90_ms.value ?? 0;
  const stageTotal = Math.max(nat + rt + ff, 1);

  const startupHistOption: ECBasicOption = useMemo(() => {
    const rawBuckets =
      launchTab === 'warm'
        ? (startup?.warm?.total_buckets ?? [])
        : launchTab === 'hot'
          ? (startup?.hot?.total_buckets ?? [])
          : (startup?.total_buckets ?? []);
    const buckets = rawBuckets.filter(b => b.count > 0 || (b.upper !== null && b.upper <= (launchTab === 'cold' ? 5000 : 1500)));
    const warnMS = launchTab === 'cold' ? 750 : launchTab === 'warm' ? 400 : 150;
    const critMS = launchTab === 'cold' ? 1500 : launchTab === 'warm' ? 750 : 300;
    return {
      tooltip: { trigger: 'axis', axisPointer: { type: 'shadow' } },
      grid: { top: 24, right: 16, bottom: 42, left: 48 },
      xAxis: {
        type: 'category',
        data: buckets.map(b => b.label),
        axisLabel: { interval: 0, color: '#86909c', fontSize: 10, rotate: 28 },
      },
      yAxis: { type: 'value', name: lang === 'zh' ? '启动次数' : 'Starts', splitLine: { lineStyle: { color: '#f2f3f5' } } },
      series: [
        {
          name: lang === 'zh' ? '样本数' : 'Samples',
          type: 'bar',
          barMaxWidth: 26,
          data: buckets.map(b => ({
            value: b.count,
            itemStyle: {
              color: b.lower >= critMS ? '#f53f3f' : b.lower >= warnMS ? '#ff7d00' : '#165dff',
              borderRadius: [3, 3, 0, 0],
            },
          })),
        },
      ],
    };
  }, [startup, launchTab, lang]);

  const startupTrendOption: ECBasicOption = useMemo(() => ({
    tooltip: { trigger: 'axis', axisPointer: { type: 'cross' } },
    legend: { top: 0, right: 10, textStyle: { fontSize: 11 } },
    grid: { top: 30, right: 20, bottom: 26, left: 48 },
    xAxis: { type: 'category', data: trends.map(p => p.day_utc.slice(5)), axisLabel: { color: '#86909c', fontSize: 11 } },
    yAxis: { type: 'value', name: 'ms', splitLine: { lineStyle: { color: '#f2f3f5' } } },
    series: [
      { name: 'P99', type: 'line', smooth: 0.28, connectNulls: false, data: trends.map(p => p.startup_p99_ms !== null ? Math.round(p.startup_p99_ms) : null), itemStyle: { color: '#ff7d00' }, lineStyle: { width: 1.8, type: 'dashed' } },
      { name: 'P90', type: 'line', smooth: 0.28, connectNulls: false, data: trends.map(p => p.startup_p90_ms !== null ? Math.round(p.startup_p90_ms) : null), itemStyle: { color: '#165dff' }, areaStyle: { color: 'rgba(22,93,255,0.08)' } },
      { name: 'P50', type: 'line', smooth: 0.28, connectNulls: false, data: trends.map(p => p.startup_p50_ms !== null ? Math.round(p.startup_p50_ms) : null), itemStyle: { color: '#0fc6c2' } },
    ],
  }), [trends]);

  const fluencyRankOption: ECBasicOption = useMemo(() => {
    const sorted = [...scenes].sort((a, b) => (a.jank_rate_pct ?? -1) - (b.jank_rate_pct ?? -1));
    return {
      tooltip: { trigger: 'axis', axisPointer: { type: 'shadow' } },
      grid: { top: 14, right: 38, bottom: 24, left: 120 },
      xAxis: { type: 'value', name: '%', splitLine: { lineStyle: { color: '#f2f3f5' } } },
      yAxis: { type: 'category', data: sorted.map(s => s.scene), axisLabel: { color: '#4e5969', fontSize: 11 } },
      series: [
        {
          name: lang === 'zh' ? '卡顿率 (%)' : 'Jank Rate (%)',
          type: 'bar',
          barMaxWidth: 20,
          data: sorted.map(s => ({
            value: s.jank_rate_pct !== null ? Number(s.jank_rate_pct.toFixed(2)) : 0,
            itemStyle: {
              color: s.severity === 'critical' ? '#f53f3f' : s.severity === 'degraded' ? '#ff7d00' : '#00b42a',
              borderRadius: [0, 3, 3, 0],
            },
          })),
          label: { show: true, position: 'right', formatter: '{c}%', fontSize: 11, color: '#4e5969' },
        },
      ],
    };
  }, [scenes, lang]);

  const screenLoadChartOption: ECBasicOption = useMemo(() => ({
    tooltip: { trigger: 'axis', axisPointer: { type: 'shadow' } },
    legend: { top: 0, right: 10, textStyle: { fontSize: 11, color: '#86909c' } },
    grid: { top: 32, right: 18, bottom: 26, left: 52 },
    xAxis: {
      type: 'category',
      data: screenLoads.map(s => s.screen_name),
      axisLabel: { color: '#86909c', fontSize: 11 },
    },
    yAxis: {
      type: 'value',
      name: 'ms',
      nameTextStyle: { color: '#86909c' },
      axisLabel: { color: '#86909c' },
      splitLine: { lineStyle: { color: 'rgba(134, 144, 156, 0.18)' } },
    },
    series: [
      {
        name: 'TTID P50',
        type: 'bar',
        barMaxWidth: 26,
        data: screenLoads.map(s => (s.ttid_p50_ms.value != null ? Math.round(s.ttid_p50_ms.value) : null)),
        itemStyle: { color: '#0fc6c2', borderRadius: [3, 3, 0, 0] },
      },
      {
        name: 'TTID P90',
        type: 'bar',
        barMaxWidth: 26,
        data: screenLoads.map(s => (s.ttid_p90_ms.value != null ? Math.round(s.ttid_p90_ms.value) : null)),
        itemStyle: { color: '#165dff', borderRadius: [3, 3, 0, 0] },
      },
      {
        name: 'TTFD P90',
        type: 'bar',
        barMaxWidth: 26,
        data: screenLoads.map(s => (s.ttfd_p90_ms.value != null ? Math.round(s.ttfd_p90_ms.value) : null)),
        itemStyle: { color: '#722ed1', borderRadius: [3, 3, 0, 0] },
      },
    ],
  }), [screenLoads]);

  const journeyHistOption: ECBasicOption = useMemo(() => {
    const buckets = (journeyDrawer?.duration_buckets ?? []).filter(b => b.count > 0 || (b.upper !== null && b.upper <= 3000));
    return {
      tooltip: { trigger: 'axis', axisPointer: { type: 'shadow' } },
      grid: { top: 20, right: 16, bottom: 40, left: 44 },
      xAxis: { type: 'category', data: buckets.map(b => b.label), axisLabel: { color: '#86909c', fontSize: 10, rotate: 28 } },
      yAxis: { type: 'value', splitLine: { lineStyle: { color: '#f2f3f5' } } },
      series: [
        {
          type: 'bar',
          barMaxWidth: 22,
          data: buckets.map(b => ({
            value: b.count,
            itemStyle: {
              color: b.lower >= 1500 ? '#f53f3f' : b.lower >= 750 ? '#ff7d00' : '#165dff',
              borderRadius: [3, 3, 0, 0],
            },
          })),
        },
      ],
    };
  }, [journeyDrawer]);

  const flutter = scenes.filter(s => s.algorithm === 'flutter_frame_timings' &&
    (s.ui_jank_rate_pct != null || s.raster_jank_rate_pct != null));
  const maxRate = Math.ceil(Math.max(1, ...flutter.flatMap(s => [s.ui_jank_rate_pct ?? 0, s.raster_jank_rate_pct ?? 0])));

  return (
    <>
      {error && <div className="banner red"><span>{error}</span></div>}

      {flutter.length > 0 && (
        <section className="card flutter-frames">
          <h2 className="card-title">{t(lang, 'frameTitle')}</h2>
          <p className="card-sub">{t(lang, 'frameHint')}</p>
          <div className="flutter-grid">
            {flutter.map(row => (
              <div className="frame-report" key={row.scene}>
                <div className="frame-heading">
                  <strong>{row.scene}</strong>
                  <span className="mono">n={row.total_frames.toLocaleString('en-US')}</span>
                </div>
                {(['UI', 'Raster'] as const).map(stage => {
                  const rate = stage === 'UI' ? row.ui_jank_rate_pct : row.raster_jank_rate_pct;
                  return (
                    <div className="frame-rate" key={stage}>
                      <span>{stage}</span>
                      <div aria-hidden="true">{rate != null && <i style={{ width: `${100 * rate / maxRate}%`,
                        background: stage === 'UI' ? 'var(--primary)' : 'var(--cyan)' }} />}</div>
                      <b>{formatValue(rate, '%')}</b>
                    </div>
                  );
                })}
                <div className="frame-heading">
                  <span>{t(lang, 'kpiJankRate')} · {formatValue(row.jank_rate_pct, '%')}</span>
                  {!!row.sample_stall_stacks?.length && <button className="btn" onClick={() => setStallDrawer(row)}>
                    {t(lang, 'frameStack')} →
                  </button>}
                </div>
              </div>
            ))}
          </div>
        </section>
      )}

      <div className="card">
        <div className="card-header">
          <div>
            <h2 className="card-title">{t(lang, 'startupStages')}</h2>
            <p className="card-sub">
              {lang === 'zh' ? '单时间锚点守恒校验 (Native Init + Runtime + First Content Frame ≤ Total)' : 'Single-anchor stage conservation (Native + Runtime + First Frame ≤ Total)'}
            </p>
          </div>
          <span className="badge blue">
            {startup?.success_count.toLocaleString('en-US') ?? 0} {lang === 'zh' ? '次成功启动' : 'starts'} · {lang === 'zh' ? '分阶段覆盖' : 'staged'} {formatValue(startup?.staged_coverage_pct, '%')}
          </span>
        </div>

        <div className="kpi-grid-5" style={{ marginBottom: 14 }}>
          <div className="kpi-card">
            <div className="kpi-label">Total P50</div>
            <div className="kpi-value">{formatQuantile(startup?.total_p50_ms, 'ms').main}</div>
            <div className="kpi-meta">{formatQuantile(startup?.total_p50_ms, 'ms').sub}</div>
          </div>
          <div className="kpi-card">
            <div className="kpi-label">Total P90</div>
            <div className="kpi-value">{formatQuantile(startup?.total_p90_ms, 'ms').main}</div>
            <div className="kpi-meta">
              P95 {formatQuantile(startup?.total_p95_ms, 'ms').main} · P99 {formatQuantile(startup?.total_p99_ms, 'ms').main}
            </div>
          </div>
          <div className="kpi-card">
            <div className="kpi-label">Native Init P90</div>
            <div className="kpi-value">{formatQuantile(startup?.native_init_p90_ms, 'ms').main}</div>
            <div className="kpi-meta">{lang === 'zh' ? '进程与原生底座初始化' : 'Native shell init'}</div>
          </div>
          <div className="kpi-card">
            <div className="kpi-label">Runtime / Bridge P90</div>
            <div className="kpi-value">{formatQuantile(startup?.runtime_init_p90_ms, 'ms').main}</div>
            <div className="kpi-meta">{lang === 'zh' ? '可选 RN / Flutter 引擎启动' : 'Optional RN / Flutter runtime'}</div>
          </div>
          <div className="kpi-card">
            <div className="kpi-label">First Content Frame P90</div>
            <div className="kpi-value">{formatQuantile(startup?.first_frame_p90_ms, 'ms').main}</div>
            <div className="kpi-meta">{lang === 'zh' ? '首帧业务内容渲染' : 'First content paint'}</div>
          </div>
        </div>

        <div className="bar-track" style={{ height: 18 }}>
          <div className="bar-seg" style={{ width: `${(nat / stageTotal) * 100}%`, background: '#165dff' }} title={`Native Init: ${nat}ms`} />
          <div className="bar-seg" style={{ width: `${(rt / stageTotal) * 100}%`, background: '#722ed1' }} title={`Runtime: ${rt}ms`} />
          <div className="bar-seg" style={{ width: `${(ff / stageTotal) * 100}%`, background: '#00b42a' }} title={`First Frame: ${ff}ms`} />
        </div>
        <div className="legend">
          <span className="legend-item"><span className="swatch" style={{ background: '#165dff' }} />Native Init ({Math.round(nat)} ms)</span>
          <span className="legend-item"><span className="swatch" style={{ background: '#722ed1' }} />Runtime / Bridge ({Math.round(rt)} ms)</span>
          <span className="legend-item"><span className="swatch" style={{ background: '#00b42a' }} />First Content Frame ({Math.round(ff)} ms)</span>
        </div>

        {(startup?.warm || startup?.hot) && (
          <div style={{ marginTop: 14, paddingTop: 12, borderTop: '1px solid var(--border)' }}>
            <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: 8, flexWrap: 'wrap', gap: 6 }}>
              <strong style={{ fontSize: 12.5 }}>{t(lang, 'launchWarmHotTitle')}</strong>
              <span className="kpi-meta">
                {lang === 'zh' ? '严格与冷启动分桶隔离（绝不混入冷启 P50/P90/P95/P99 与发布门禁）' : 'Strictly isolated from cold-start distributions and release gates'}
              </span>
            </div>
            <div className="grid-2">
              {(['warm', 'hot'] as const).map(kind => {
                const rep = kind === 'warm' ? startup?.warm : startup?.hot;
                if (!rep) return null;
                return (
                  <div key={kind} className="kpi-card" style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', gap: 12 }}>
                    <div>
                      <div className="kpi-label" style={{ textTransform: 'uppercase' }}>{kind} Launch</div>
                      <div className="kpi-value" style={{ fontSize: 18 }}>
                        P50 {formatQuantile(rep.total_p50_ms, 'ms').main} · P90 {formatQuantile(rep.total_p90_ms, 'ms').main}
                      </div>
                      <div className="kpi-meta">
                        P95 {formatQuantile(rep.total_p95_ms, 'ms').main} · P99 {formatQuantile(rep.total_p99_ms, 'ms').main}
                      </div>
                    </div>
                    <span className={`badge ${kind === 'warm' ? 'amber' : 'green'}`}>
                      n={rep.success_count.toLocaleString('en-US')}
                    </span>
                  </div>
                );
              })}
            </div>
          </div>
        )}
      </div>

      <div className="grid-2">
        <div className="card">
          <div className="card-header">
            <div>
              <h2 className="card-title">
                {launchTab === 'cold'
                  ? t(lang, 'startupDist')
                  : launchTab === 'warm'
                    ? (lang === 'zh' ? '温启动 19 桶耗时分布直方图' : 'Warm Launch 19-Bucket Histogram')
                    : (lang === 'zh' ? '热启动 19 桶耗时分布直方图' : 'Hot Launch 19-Bucket Histogram')}
              </h2>
              <p className="card-sub">{lang === 'zh' ? '固定边界可合并直方图（冷 / 温 / 热严格隔离展示）' : 'Fixed-bound mergeable histogram (Cold / Warm / Hot strictly isolated)'}</p>
            </div>
            {(startup?.warm || startup?.hot) && (
              <div className="sub-tabs">
                <button type="button" className={launchTab === 'cold' ? 'active' : ''} onClick={() => setLaunchTab('cold')}>
                  Cold ({startup?.success_count ?? 0})
                </button>
                {startup?.warm && (
                  <button type="button" className={launchTab === 'warm' ? 'active' : ''} onClick={() => setLaunchTab('warm')}>
                    Warm ({startup.warm.success_count})
                  </button>
                )}
                {startup?.hot && (
                  <button type="button" className={launchTab === 'hot' ? 'active' : ''} onClick={() => setLaunchTab('hot')}>
                    Hot ({startup.hot.success_count})
                  </button>
                )}
              </div>
            )}
          </div>
          <EChart option={startupHistOption} height={240} />
        </div>

        <div className="card">
          <div className="card-header">
            <div>
              <h2 className="card-title">{lang === 'zh' ? '冷启动每日走势 (P50 / P90 / P99)' : 'Daily Cold Start Trend (P50 / P90 / P99)'}</h2>
              <p className="card-sub">{lang === 'zh' ? '基于 DDSketch (±2%) 按日无损合并计算分位数，绝不平均日 P90' : 'Exact daily mergeable DDSketch (±2%) quantiles'}</p>
            </div>
          </div>
          <EChart option={startupTrendOption} height={240} />
        </div>
      </div>

      <div className="grid-3-2" data-focus={focus === 'scroll' || undefined}>
        <div className="card">
          <div className="card-header">
            <div>
              <h2 className="card-title">{lang === 'zh' ? '分场景流畅度明细（按算法严格隔离）' : 'Per-Scene Fluency Breakdown (Algorithm-Isolated)'}</h2>
              <p className="card-sub">{lang === 'zh' ? '只统计有帧的窗口。有采样时，可查看同一时间窗口的卡顿栈。' : 'Windows without frames are excluded. Open the stack when a sample is available.'}</p>
            </div>
          </div>
          <div className="table-wrap">
            <table>
              <thead>
                <tr>
                  <th>{lang === 'zh' ? '场景' : 'Scene'}</th>
                  <th>{lang === 'zh' ? '算法' : 'Algorithm'}</th>
                  <th>{lang === 'zh' ? '有效 / 零帧窗口' : 'Valid / Zero'}</th>
                  <th>{lang === 'zh' ? '卡顿率' : 'Jank Rate'}</th>
                  <th>Frame P90</th>
                  <th>{lang === 'zh' ? '卡顿栈' : 'Stall Stacks'}</th>
                </tr>
              </thead>
              <tbody>
                {scenes.map(s => (
                  <tr key={`${s.scene}-${s.algorithm}`}>
                    <td><strong>{s.scene}</strong></td>
                    <td className="mono">{s.algorithm}</td>
                    <td className="mono">{s.valid_windows} / <span style={{ color: 'var(--amber)' }}>{s.zero_frame_windows}</span></td>
                    <td>
                      <span className={`badge ${s.severity === 'critical' ? 'red' : s.severity === 'degraded' ? 'amber' : s.severity === 'healthy' ? 'green' : 'slate'}`}>
                        {s.jank_rate_pct !== null ? `${s.jank_rate_pct.toFixed(2)}%` : missingLabel(s.missing_reason)}
                      </span>
                      {(s.ui_jank_rate_pct != null || s.raster_jank_rate_pct != null) && (
                        <div className="mono kpi-meta" style={{ marginTop: 3 }}>
                          UI {formatValue(s.ui_jank_rate_pct, '%')} · Raster {formatValue(s.raster_jank_rate_pct, '%')}
                        </div>
                      )}
                    </td>
                    <td className="mono">{formatQuantile(s.frame_p90_ms, 'ms').main}</td>
                    <td>
                      {(s.sample_stall_stacks?.length ?? 0) > 0 ? (
                        <button className="btn" onClick={() => setStallDrawer(s)}>
                          {lang === 'zh' ? `查看 (${s.sample_stall_stacks?.length})` : `Inspect (${s.sample_stall_stacks?.length})`}
                        </button>
                      ) : <span className="kpi-meta">—</span>}
                    </td>
                  </tr>
                ))}
                {scenes.length === 0 && <tr><td colSpan={6} className="empty">—</td></tr>}
              </tbody>
            </table>
          </div>
        </div>

        <div className="card">
          <div className="card-header">
            <div>
              <h2 className="card-title">{t(lang, 'fluencyChart')}</h2>
              <p className="card-sub">{lang === 'zh' ? '绿色 <3% 健康 · 橙色 3–10% 劣化 · 红色 ≥10% 严重' : 'Healthy <3% · Degraded 3-10% · Critical ≥10%'}</p>
            </div>
          </div>
          {scenes.length > 0 ? <EChart option={fluencyRankOption} height={240} /> : <div className="empty">—</div>}
        </div>
      </div>

      <div className="card" data-focus={focus === 'load' || undefined}>
        <div className="card-header">
          <div>
            <h2 className="card-title">{t(lang, 'screenLoadTitle')}</h2>
            <p className="card-sub">
              {lang === 'zh'
                ? '首次显示（TTID）与内容完整显示（TTFD）分开统计。完整显示由应用标记，样本少于 10 条时不展示分位数。'
                : 'Time to first display and app-reported full display. Percentiles require at least 10 samples.'}
            </p>
          </div>
          <span className="badge blue">{screenLoads.length} {lang === 'zh' ? '个页面' : 'screens'}</span>
        </div>
        {screenLoads.length > 0 ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 14 }}>
            <EChart option={screenLoadChartOption} height={210} />
            <div className="table-wrap">
              <table>
                <thead>
                  <tr>
                    <th>{lang === 'zh' ? '页面' : 'Screen'}</th>
                    <th>{lang === 'zh' ? '加载次数' : 'Loads'}</th>
                    <th>{lang === 'zh' ? '成功率' : 'Success %'}</th>
                    <th>TTID P50 / P90 / P95</th>
                    <th>{lang === 'zh' ? 'TTFD 覆盖' : 'TTFD Cov.'}</th>
                    <th>TTFD P90</th>
                  </tr>
                </thead>
                <tbody>
                  {screenLoads.map(s => {
                    const ttid50 = formatQuantile(s.ttid_p50_ms, 'ms');
                    const ttid90 = formatQuantile(s.ttid_p90_ms, 'ms');
                    const ttid95 = formatQuantile(s.ttid_p95_ms, 'ms');
                    const ttfd90 = formatQuantile(s.ttfd_p90_ms, 'ms');
                    return (
                      <tr key={s.screen_name}>
                        <td className="mono"><strong>{s.screen_name}</strong></td>
                        <td className="mono">
                          {s.total_count.toLocaleString('en-US')}
                          {(s.aborted_count > 0 || s.timeout_count > 0) && (
                            <div className="kpi-meta">{s.aborted_count} aborted · {s.timeout_count} timeout</div>
                          )}
                        </td>
                        <td>
                          <span className={`badge ${(s.success_rate_pct ?? 100) < 92 ? 'red' : (s.success_rate_pct ?? 100) < 97 ? 'amber' : 'green'}`}>
                            {formatValue(s.success_rate_pct, '%', s.missing_reason)}
                          </span>
                        </td>
                        <td className="mono">
                          {ttid50.main} / <strong>{ttid90.main}</strong>
                          <div className="kpi-meta">P95 {ttid95.main}</div>
                        </td>
                        <td className="mono">
                          {formatValue(s.ttfd_coverage_pct, '%')}
                          <div className="kpi-meta">{s.ttfd_count}/{s.success_count}</div>
                        </td>
                        <td className="mono">
                          <strong>{ttfd90.main}</strong>
                          {ttfd90.sub && <div className="kpi-meta">{ttfd90.sub}</div>}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          </div>
        ) : (
          <div className="empty">{lang === 'zh' ? '当前筛选范围内暂无 screen_load 页面加载样本。' : 'No screen_load observations in current scope.'}</div>
        )}
      </div>

      <div className="card" data-focus={focus === 'refresh' || undefined}>
        <div className="card-header">
          <div>
            <h2 className="card-title">{lang === 'zh' ? '关键操作耗时与阶段明细' : 'Journey duration by stage'}</h2>
            <p className="card-sub">
              {lang === 'zh'
                ? '点击操作查看耗时分布。各阶段的 P90 独立计算，不能相加得到总耗时 P90。'
                : 'Select a journey for its distribution. Stage P90s are independent and do not add up to the overall P90.'}
            </p>
          </div>
          <span className="badge purple">{journeys.length} {lang === 'zh' ? '条核心链路' : 'journeys'}</span>
        </div>
        <div className="table-wrap">
          <table>
            <thead>
              <tr>
                <th>{lang === 'zh' ? '业务链路名' : 'Journey Name'}</th>
                <th>{lang === 'zh' ? '样本数' : 'Samples'}</th>
                <th>{lang === 'zh' ? '成功率' : 'Success'}</th>
                <th>P50 / P90 / P99</th>
                <th>{lang === 'zh' ? '各阶段 P90' : 'Stage P90s'}</th>
              </tr>
            </thead>
            <tbody>
              {journeys.map(j => {
                const stages = j.stages ?? [];
                const maxStage = Math.max(1, ...stages.map(st => st.p90_ms.missing_reason ? 0 : st.p90_ms.value ?? 0));
                return (
                  <tr key={j.journey_name} className="clickable" onClick={() => setJourneyDrawer(j)}>
                    <td className="mono">
                      <strong>{j.journey_name}</strong>
                      <span className="kpi-meta" style={{ marginLeft: 6 }}>↗</span>
                    </td>
                    <td className="mono">{j.total_count.toLocaleString('en-US')}</td>
                    <td>
                      <span className={`badge ${(j.success_rate_pct ?? 100) < 97 ? 'red' : (j.success_rate_pct ?? 100) < 99 ? 'amber' : 'green'}`}>
                        {formatValue(j.success_rate_pct, '%', j.missing_reason)}
                      </span>
                    </td>
                    <td className="mono">
                      {formatQuantile(j.duration_p50_ms, 'ms').main} / <strong>{formatQuantile(j.duration_p90_ms, 'ms').main}</strong>
                      <div className="kpi-meta">P99 {formatQuantile(j.duration_p99_ms, 'ms').main}</div>
                    </td>
                    <td>
                      {stages.length > 0 ? (
                        <div className="journey-stages">
                          {stages.map(({ name, p90_ms: q }, idx) => (
                            <div key={name}>
                              <span className="mono">{name}</span>
                              <span className="metric-track" aria-hidden="true">
                                {!q.missing_reason && q.value != null && <i style={{
                                  width: `${100 * q.value / maxStage}%`,
                                  background: STAGE_PALETTE[idx % STAGE_PALETTE.length],
                                }} />}
                              </span>
                              <strong>{formatQuantile(q, 'ms').main}</strong>
                            </div>
                          ))}
                        </div>
                      ) : <span className="kpi-meta">—</span>}
                    </td>
                  </tr>
                );
              })}
              {journeys.length === 0 && <tr><td colSpan={5} className="empty">{lang === 'zh' ? '暂无自定义业务链路样本。' : 'No custom journeys recorded.'}</td></tr>}
            </tbody>
          </table>
        </div>
      </div>

      {stallDrawer && (
        <div className="drawer-backdrop" onClick={() => setStallDrawer(null)}>
          <div className="drawer" role="dialog" aria-label={t(lang, 'sameWindow')} onClick={e => e.stopPropagation()}
            onKeyDown={e => { if (e.key === 'Escape') setStallDrawer(null); }}>
            <div className="card-header" style={{ marginBottom: 0 }}>
              <div>
                <h2 className="card-title">{lang === 'zh' ? '同一时间窗口的卡顿栈' : 'Same-Window Stall Stacks'} · {stallDrawer.scene}</h2>
                <div className="mono kpi-meta">
                  {filters.platform === 'ios' ? 'iOS' : 'Android'} · {filters.appVersion && `${filters.appVersion} · `}{stallDrawer.algorithm}
                </div>
              </div>
              <button className="btn" autoFocus onClick={() => setStallDrawer(null)}>{lang === 'zh' ? '关闭' : 'Close'}</button>
            </div>
            <div className="stall-metrics">
              <div className="kpi-card">
                <div className="kpi-label">{lang === 'zh' ? '场景卡顿帧占比' : 'Scene jank rate'}</div>
                <div className="kpi-value">{formatValue(stallDrawer.jank_rate_pct, '%', stallDrawer.missing_reason)}</div>
              </div>
              <div className="kpi-card">
                <div className="kpi-label">{lang === 'zh' ? '帧耗时 P90' : 'Frame time P90'}</div>
                <div className="kpi-value">{formatQuantile(stallDrawer.frame_p90_ms, 'ms').main}</div>
              </div>
            </div>
            <div className="card-sub">{lang === 'zh'
              ? `${stallDrawer.stall_window_count} 个卡顿窗口，以下仅展示返回的 ${stallDrawer.sample_stall_stacks?.length} 份采样。相同堆栈已合并。`
              : `${stallDrawer.stall_window_count} stall windows. Showing ${stallDrawer.sample_stall_stacks?.length} returned samples, grouped by identical stacks.`}</div>
            {groupStackSamples(stallDrawer.sample_stall_stacks).map(({ frames, count }, i) => (
              <div key={i}>
                <div className="kpi-meta" style={{ marginBottom: 6 }}>
                  {lang === 'zh' ? `堆栈 ${i + 1} · ${count} 份采样` : `Stack ${i + 1} · ${count} ${count === 1 ? 'sample' : 'samples'}`}
                </div>
                <div className="stack-box">
                  {frames.map((line, j) => (
                    <div key={j} className="stall-frame"><span>#{j}</span><span className="stack-inapp">{line}</span></div>
                  ))}
                </div>
              </div>
            ))}
            {onInspectCpu && stallDrawer.scene === feed && <div className="case-actions">
              <button type="button" className="btn primary" onClick={onInspectCpu}>{t(lang, 'inspectCpu')} →</button>
            </div>}
          </div>
        </div>
      )}

      {journeyDrawer && (
        <div className="drawer-backdrop" onClick={() => setJourneyDrawer(null)}>
          <div className="drawer" onClick={e => e.stopPropagation()}>
            <div className="card-header" style={{ marginBottom: 0 }}>
              <div>
                <h2 className="card-title">{lang === 'zh' ? '业务链路耗时分布与阶段拆解' : 'Journey Distribution & Stages'}</h2>
                <div className="mono kpi-meta">{journeyDrawer.journey_name} · {journeyDrawer.total_count} samples</div>
              </div>
              <button className="btn" onClick={() => setJourneyDrawer(null)}>{lang === 'zh' ? '关闭' : 'Close'}</button>
            </div>

            <div className="kpi-grid-5">
              <div className="kpi-card"><div className="kpi-label">P50</div><div className="kpi-value">{formatQuantile(journeyDrawer.duration_p50_ms, 'ms').main}</div></div>
              <div className="kpi-card"><div className="kpi-label">P90</div><div className="kpi-value">{formatQuantile(journeyDrawer.duration_p90_ms, 'ms').main}</div></div>
              <div className="kpi-card"><div className="kpi-label">{lang === 'zh' ? '成功率' : 'Success'}</div><div className="kpi-value">{formatValue(journeyDrawer.success_rate_pct, '%')}</div></div>
              <div className="kpi-card"><div className="kpi-label">{lang === 'zh' ? '失败 / 超时' : 'Fail / Timeout'}</div><div className="kpi-value">{journeyDrawer.failure_count} / {journeyDrawer.timeout_count}</div></div>
            </div>

            <div>
              <div className="kpi-label" style={{ marginBottom: 4 }}>{lang === 'zh' ? '19 桶耗时直方图分布' : '19-Bucket Duration Distribution'}</div>
              <EChart option={journeyHistOption} height={210} />
            </div>

            {(journeyDrawer.stages?.length ?? 0) > 0 && (
              <div className="table-wrap">
                <table>
                  <thead><tr><th>{lang === 'zh' ? '阶段' : 'Stage'}</th><th>{lang === 'zh' ? '样本数' : 'Samples'}</th><th>P50</th><th>P90</th></tr></thead>
                  <tbody>
                    {journeyDrawer.stages!.map((st, idx) => (
                      <tr key={st.name}>
                        <td className="mono">
                          <span className="swatch" style={{ background: STAGE_PALETTE[idx % STAGE_PALETTE.length], display: 'inline-block', marginRight: 6 }} />
                          <strong>{st.name}</strong>
                        </td>
                        <td className="mono">{st.sample_count}</td>
                        <td className="mono">{formatQuantile(st.p50_ms, 'ms').main}</td>
                        <td className="mono"><strong>{formatQuantile(st.p90_ms, 'ms').main}</strong></td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}

            {journeyDrawer.error_codes && Object.keys(journeyDrawer.error_codes).length > 0 && (
              <div>
                <div className="kpi-label" style={{ marginBottom: 6 }}>{lang === 'zh' ? '错误码分布' : 'Error Codes'}</div>
                <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
                  {Object.entries(journeyDrawer.error_codes).map(([code, cnt]) => (
                    <span key={code} className="badge red mono">{code}: {cnt}</span>
                  ))}
                </div>
              </div>
            )}
          </div>
        </div>
      )}
    </>
  );
}
