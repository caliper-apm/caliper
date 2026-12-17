import { useEffect, useState } from 'react';
import { api } from '../api.ts';
import { EChart } from '../components/EChart.tsx';
import { calendar, compareImpact, keyOf, ratio, wasteShare, type ActionGroup, type Outcomes } from '../impact.ts';
import type { Lang } from '../i18n.ts';
import type { GlobalFilters } from '../types.ts';

type Props = {
  lang: Lang;
  filters: GlobalFilters;
  refreshTick: number;
  versions: string[];
  waste: boolean;
  switchTab: (tab: 'impact' | 'waste') => void;
};
type Translate = (cn: string, en: string) => string;
const fmt = (n: number | null | undefined, unit = '', digits = 1) =>
  n == null ? '—' : n.toLocaleString('en-US', { maximumFractionDigits: digits }) + unit;
const size = (v?: number | null) =>
  v == null ? '—' : v < 1024 ? fmt(v, ' B') : v < 1048576 ? fmt(v / 1024, ' KiB') : fmt(v / 1048576, ' MiB', 2);
const pct = (v?: number | null) => fmt(v, '%');
const axis = { axisLabel: { color: '#86909c', fontSize: 11 }, splitLine: { lineStyle: { color: '#e5e6eb' } } };
const palette = ['#22b6a1', '#5887fa', '#f8ac4a', '#ef6973', '#ac8cec', '#8996ac'];
const tooltip = { trigger: 'axis', renderMode: 'richText', confine: true };
const grid = { top: 38, left: 8, right: 14, bottom: 6, containLabel: true };
const legend = { top: 0, itemWidth: 10, itemHeight: 9, textStyle: { color: '#4e5969', fontSize: 11 } };
const counts = (a: number, b: number) => fmt(a) + ' / ' + fmt(b);

export function ImpactPage({ filters, refreshTick, lang, versions, waste, switchTab }: Props) {
  const tr: Translate = (cn, en) => (lang === 'zh' ? cn : en);
  const [rows, setRows] = useState<ActionGroup[]>();
  const [error, setError] = useState('');
  const [choice, setChoice] = useState('');
  const [order, setOrder] = useState('affected');
  const [chosenBase, setBaseline] = useState<string>();
  const baseline = chosenBase ?? versions.find((v) => v !== filters.appVersion) ?? '';
  const [reference, setReference] = useState<ActionGroup[]>([]);
  const [baselineError, setBaselineError] = useState('');
  useEffect(() => {
    let active = true;
    setError('');
    setRows(undefined);
    api
      .impact(filters)
      .then((r) => {
        if (active) setRows(r.groups);
      })
      .catch((e) => {
        if (active) setError(String(e));
      });
    return () => {
      active = false;
    };
  }, [filters, refreshTick]);
  useEffect(() => {
    let active = true;
    setReference([]);
    setBaselineError('');
    if (baseline && filters.appVersion)
      api
        .impact({ ...filters, appVersion: baseline })
        .then((r) => {
          if (active) setReference(r.groups);
        })
        .catch((e) => {
          if (active) setBaselineError(String(e));
        });
    return () => {
      active = false;
    };
  }, [filters, baseline, refreshTick]);
  if (error)
    return (
      <div className="banner red" role="alert">
        {error}
      </div>
    );
  if (!rows) return <div className="empty">…</div>;
  const available = rows.filter((g) => !waste || g.total.transfers > 0);
  if (!available.length)
    return (
      <div className="card empty">
        {tr(
          '当前筛选没有匹配的操作。请检查 custom_scene 策略和入口，流量分析还需要 transfer 记录。',
          'No matching actions. Check custom_scene, entry filters and transfer instrumentation.',
        )}{' '}
        <a href="https://github.com/caliper-apm/caliper/blob/main/docs/impact.md" target="_blank" rel="noreferrer">
          {tr('接入指南', 'Integration guide')} ↗
        </a>
      </div>
    );
  const base = filters.appVersion ? reference : rows.filter((g) => g.version === baseline);
  const items = available.map((g) => ({ g, diff: compareImpact(g, base) }));
  const rank = waste ? 'waste' : order;
  const score = ({ g, diff }: (typeof items)[number]) =>
    rank === 'waste'
      ? g.total.measured
        ? g.total.waste
        : -Infinity
      : rank === 'wait'
        ? g.budget_ms && g.total.timed
          ? g.total.excess_ms
          : -Infinity
        : rank === 'extra'
          ? (diff?.extra ?? -Infinity)
          : g.affected;
  items.sort((a, b) => score(b) - score(a));
  const group = available.find((g) => keyOf(g) === choice) ?? items[0].g;
  const o = group.total;
  const title = (g: ActionGroup) =>
    `${filters.appId ? '' : g.app + ' · '}${g.name} · ${g.scene} · ${g.version} (${g.build}) · ${g.policy || '—'}${g.sample_rate_ppm ? ' · ' + fmt(g.sample_rate_ppm / 1e4, '%', 4) : ''}${g.budget_ms ? ' · ' + g.budget_ms + ' ms' : ''}`;
  const metrics = waste
    ? [
        [
          tr('测得下行量', 'Measured traffic'),
          size(o.measured ? o.wire : null),
          counts(o.measured, o.transfers) + ' ' + tr('次有字节数', 'measured'),
        ],
        [
          tr('明确浪费', 'Attributed waste'),
          size(o.measured ? o.waste : null),
          tr('占测得流量 ', 'Share of traffic ') + pct(wasteShare(o)),
        ],
        [
          tr('用途未知', 'Unknown use'),
          size(o.measured ? o.unknown_bytes : null),
          tr('未计入浪费', 'Excluded from waste'),
        ],
        [
          tr('每千次成功的流量', 'Traffic per 1k successes'),
          size(o.success >= 10 && o.measured === o.transfers ? (o.wire * 1000) / o.success : null),
          fmt(o.success) + ' ' + tr('次成功', 'successes'),
        ],
      ]
    : [
        [
          tr('已结束操作成功率', 'Terminal success'),
          pct(o.success_pct),
          counts(o.success, o.completed) + ' ' + tr('次成功', 'succeeded'),
        ],
        [
          tr('预算内成功率', 'On-time success'),
          pct(group.budget_ms ? ratio(o.on_time, o.timed) : null),
          group.budget_ms
            ? counts(o.on_time, o.timed) + ' ≤ ' + group.budget_ms + ' ms'
            : tr('未配置预算', 'Budget unset'),
        ],
        [
          tr('首次反馈均值', 'Mean first feedback'),
          fmt(o.feedback_n >= 10 ? o.feedback_ms / o.feedback_n : null, ' ms'),
          fmt(o.feedback_n) + ' ' + tr('次观测', 'observations'),
        ],
        [
          tr('累计超预算等待', 'Excess wait'),
          fmt(group.budget_ms && o.timed ? o.excess_ms / 1000 : null, ' s'),
          counts(group.affected, group.installs) + ' ' + tr('个安装受影响', 'installs affected'),
        ],
      ];
  return (
    <div className="impact-page">
      <header className="impact-head">
        <div>
          <h1>{waste ? tr('无效流量分析', 'Wasted traffic') : tr('业务体验与转化', 'Action outcomes')}</h1>
          <p className="card-sub">
            {group.app} · {filters.platform} ·{' '}
            {tr('按入口、构建、策略和预算隔离', 'By entry, build, policy and budget')}
          </p>
        </div>
        <select
          aria-label={tr('选择操作', 'Action')}
          value={keyOf(group)}
          onChange={(e) => setChoice(e.target.value)}
        >
          {items.map(({ g }) => (
            <option key={keyOf(g)} value={keyOf(g)}>
              {title(g)}
            </option>
          ))}
        </select>
        <button
          className="btn"
          disabled={!waste && !o.transfers}
          onClick={() => {
            setChoice(keyOf(group));
            switchTab(waste ? 'impact' : 'waste');
          }}
        >
          {waste ? tr('看操作结果', 'View outcomes') : tr('查无效流量', 'Inspect traffic')} →
        </button>
      </header>
      <div className="impact-kpis">
        {metrics.map(([name, value, n]) => (
          <div className="kpi-card" key={name}>
            <span className="kpi-label">{name}</span>
            <strong>{value}</strong>
            <span className="kpi-meta">{n}</span>
          </div>
        ))}
      </div>
      <Lead g={group} waste={waste} tr={tr} />
      <div className="impact-pair">
        {waste ? <WasteChart g={group} tr={tr} /> : <OutcomeChart g={group} tr={tr} />}
        <Trend g={group} filters={filters} tr={tr} waste={waste} />
      </div>
      {waste ? (
        <Resources key={'resources-' + keyOf(group)} g={group} tr={tr} />
      ) : (
        <div className="impact-note">
          {o.started > 0 && (
            <>
              {tr('开始后确认成功', 'Confirmed successes per start')}{' '}
              <b>
                {pct(ratio(o.confirmed, o.started))} ({counts(o.confirmed, o.started)})
              </b>{' '}
              ·{' '}
            </>
          )}
          {tr('已观测开始', 'Starts')} <b>{o.started}</b> · {tr('匹配结束', 'Matched')} <b>{o.matched}</b> ·{' '}
          {tr('缺少结束', 'Unmatched starts')} <b>{o.started - o.matched}</b> · {tr('仅有结束', 'Terminal only')}{' '}
          <b>{o.completed - o.matched}</b> · {tr('缺少耗时', 'Missing time')} <b>{o.completed - o.timed}</b>
          <div>
            {tr(
              '缺少结束可能来自跨日、采样或中断，不计为失败。预算内成功率的分母为有耗时的终态。少于 10 次不显示比率。',
              'Unmatched starts may cross a date boundary or reflect sampling or interruption. On-time rates use timed outcomes only. Rates require 10 observations.',
            )}
          </div>
        </div>
      )}
      <Segments key={'segments-' + keyOf(group)} g={group} tr={tr} />
      <div className="card">
        <div className="card-header">
          <div>
            <h2 className="card-title">{tr('优先优化哪些入口', 'Optimization priorities')}</h2>
            <p className="card-sub">
              {tr(
                '受影响安装按组去重，包含未成功或超预算。新增未成功按当前操作量与基线成功率差估算。',
                'Affected installs are distinct within each group. Excess unsuccessful actions use current volume × success-rate drop.',
              )}
            </p>
          </div>
          <div className="impact-tools">
            <label>
              {tr('对照版本', 'Baseline')}{' '}
              <select value={baseline} onChange={(e) => setBaseline(e.target.value)}>
                <option value="">—</option>
                {versions
                  .filter((v) => v !== filters.appVersion)
                  .map((v) => (
                    <option key={v}>{v}</option>
                  ))}
              </select>
            </label>
            {!waste && (
              <select
                aria-label={tr('排序依据', 'Order by')}
                value={order}
                onChange={(e) => setOrder(e.target.value)}
              >
                <option value="affected">{tr('受影响安装', 'Affected installs')}</option>
                <option value="wait">{tr('超预算等待', 'Excess wait')}</option>
                <option value="extra">{tr('新增未成功', 'Excess unsuccessful')}</option>
                <option value="waste">{tr('浪费字节', 'Wasted bytes')}</option>
              </select>
            )}
          </div>
        </div>
        {baselineError && <p role="alert">{baselineError}</p>}
        <div className="table-wrap impact-scroll">
          <table>
            <thead>
              <tr>
                {[
                  tr('操作与入口', 'Action and entry'),
                  tr('版本', 'Version'),
                  tr('受影响 / 安装', 'Affected / installs'),
                  tr('成功率', 'Success'),
                  tr('成功率变化', 'Success change'),
                  tr('新增未成功', 'Excess unsuccessful'),
                  tr('超预算', 'Excess wait'),
                  tr('无效流量', 'Waste'),
                ].map((l) => (
                  <th key={l}>{l}</th>
                ))}
              </tr>
            </thead>
            <tbody>
              {items.map(({ g, diff }) => (
                <tr key={keyOf(g)} className={group === g ? 'impact-selected' : ''}>
                  <td>
                    <button
                      title={title(g)}
                      className="power-link"
                      onClick={() => {
                        setChoice(keyOf(g));
                        document.querySelector('.impact-head')?.scrollIntoView({ block: 'start' });
                      }}
                    >
                      {g.name} · {g.scene}
                    </button>
                  </td>
                  <td>
                    {g.version} ({g.build})
                  </td>
                  <td>{counts(g.affected, g.installs)}</td>
                  <td>{pct(g.total.success_pct)}</td>
                  <td>{diff ? fmt(diff.pp, ' pp') + ' / ' + pct(diff.relative) : '—'}</td>
                  <td>
                    {diff && diff.extra > 0 ? '+' : ''}
                    {fmt(diff?.extra)}
                  </td>
                  <td>{fmt(g.budget_ms && g.total.timed ? g.total.excess_ms / 1000 : null, ' s')}</td>
                  <td>{size(g.total.measured ? g.total.waste : null)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
        <p className="card-sub">
          {tr(
            '对照须为同一应用、入口、操作、采样策略、采样率和预算，双方至少各 100 个安装，基线只能匹配一个构建。版本共享查询时间段，变化仅描述样本。',
            'Matches require the same app, action, entry, policy, sample rate and budget, at least 100 installs per version and one baseline build. Versions share the selected period. Observational only.',
          )}
        </p>
      </div>
      <Example key={'examples-' + keyOf(group)} g={group} tr={tr} />
    </div>
  );
}

function Lead({ g, waste, tr }: { g: ActionGroup; waste: boolean; tr: Translate }) {
  if (waste) {
    const first = Object.entries(g.resources ?? {}).sort((a, b) => b[1].waste - a[1].waste)[0];
    if (!first || !first[1].waste) return null;
    const [name, r] = first;
    const top = Object.entries(r.reasons)
      .filter(([k]) => k !== 'unknown' && k !== 'used')
      .sort((a, b) => b[1] - a[1])[0];
    if (!top) return null;
    return (
      <div className="impact-lead">
        <b>{name}</b> · {tr('占已识别浪费的', 'Share of identified waste')} {pct(ratio(r.waste, g.total.waste, 1))}{' '}
        · {reasons(tr)[top[0]]} <b>{size(top[1])}</b>
      </div>
    );
  }
  const timed = g.bands.slice(0, 5);
  const slow = timed.slice(3);
  const total = (a: Outcomes[], key: 'success' | 'completed') => a.reduce((sum, s) => sum + s[key], 0);
  const fast = timed.slice(0, 3);
  const a = ratio(total(fast, 'success'), total(fast, 'completed'));
  const b = ratio(total(slow, 'success'), total(slow, 'completed'));
  if (a == null || b == null) return null;
  return (
    <div className="impact-lead">
      {tr('2 秒内结束的操作成功率', 'Success within the ≤2 s group')} <b>{pct(a)}</b> ·{' '}
      {tr('超过 2 秒的操作成功率', 'Success in the >2 s group')} <b>{pct(b)}</b> ·{' '}
      {tr('后者相对前者', 'Longer vs shorter')} {fmt(b - a, ' pp')} / {pct(a > 0 ? (100 * (b - a)) / a : null)}
    </div>
  );
}

function OutcomeChart({ g, tr }: { g: ActionGroup; tr: Translate }) {
  const statuses = ['success', 'failure', 'timeout', 'cancelled'] as const;
  const names = [tr('成功', 'Success'), tr('失败', 'Failure'), tr('超时', 'Timeout'), tr('取消', 'Cancelled')];
  return (
    <div className="card">
      <h2 className="card-title">{tr('不同等待时长的结果', 'Outcomes by elapsed time')}</h2>
      <p className="card-sub">
        {tr(
          '按时长分段，柱下为各段成功率。失败也可能延长耗时。',
          'Each interval shows counts and success rate. Failure can also increase latency.',
        )}
      </p>
      <EChart
        height={222}
        option={{
          grid,
          legend,
          tooltip,
          color: palette,
          xAxis: { ...axis, type: 'category', data: ['≤300ms', '≤1s', '≤2s', '≤5s', '>5s', tr('未知', 'N/A')] },
          yAxis: { ...axis, type: 'value', minInterval: 1 },
          series: statuses.map((s, i) => ({
            type: 'bar',
            name: names[i],
            stack: 'status',
            barMaxWidth: 40,
            data: g.bands.map((o) => (o.completed ? o[s] : null)),
          })),
        }}
      />
      <div className="impact-bands">
        {g.bands.map((o, i) => (
          <span key={i} title={counts(o.success, o.completed)}>
            {pct(o.success_pct)}
          </span>
        ))}
      </div>
    </div>
  );
}

function Trend({
  g,
  tr,
  filters,
  waste,
}: {
  g: ActionGroup;
  tr: Translate;
  filters: GlobalFilters;
  waste: boolean;
}) {
  const days = calendar(g.days, filters.startDayUtc, filters.endDayUtc);
  const data = days.map((d) => g.days[d]);
  const lines = waste
    ? [tr('无效流量占比', 'Waste %')]
    : [tr('成功率', 'Success %'), ...(g.budget_ms ? [tr('按时成功率', 'On time %')] : [])];
  return (
    <div className="card">
      <h2 className="card-title">{tr('每日趋势', 'Daily trend')} · UTC</h2>
      <p className="card-sub">
        {tr(
          '缺测或样本不足处留空。悬停查看当日百分比。',
          'Gaps indicate missing or insufficient data. Hover for daily percentages.',
        )}
      </p>
      <EChart
        height={246}
        option={{
          grid,
          legend,
          tooltip,
          color: waste ? ['#f8ac4a'] : palette,
          xAxis: { ...axis, type: 'category', data: days.map((d) => d.slice(5)) },
          yAxis: { ...axis, type: 'value', max: 100, min: 0, axisLabel: { formatter: '{value}%', fontSize: 10 } },
          series: lines.map((name, i) => ({
            type: 'line',
            name,
            symbol: 'circle',
            symbolSize: 6,
            connectNulls: false,
            data: data.map((o) => {
              if (!o) return null;
              const v = waste ? wasteShare(o) : i ? ratio(o.on_time, o.timed) : o.success_pct;
              return v == null ? null : +v.toFixed(2);
            }),
          })),
        }}
      />
    </div>
  );
}

const reasons = (tr: Translate): Record<string, string> => ({
  unused_prefetch: tr('预取未用', 'Unused prefetch'),
  after_exit: tr('退出后下载', 'After exit'),
  duplicate: tr('重复下载', 'Duplicate'),
  failed_retry: tr('重试前失败', 'Failed attempt'),
  used: tr('已使用', 'Used'),
  unknown: tr('用途未知', 'Unknown use'),
});

function WasteChart({ g, tr }: { g: ActionGroup; tr: Translate }) {
  const labels = reasons(tr);
  const buckets = Object.keys(labels)
    .map((k) => ({
      name: labels[k],
      value: Object.values(g.resources ?? {}).reduce((a, r) => a + (r.reasons[k] ?? 0), 0),
    }))
    .filter((x) => x.value > 0);
  return (
    <div className="card">
      <h2 className="card-title">{tr('下载的内容用到了吗？', 'Was the download used?')}</h2>
      <p className="card-sub">
        {tr(
          '每次传输只归入一种用途。重试次数单列。',
          'One disposition per transfer. Retry counts are independent.',
        )}
      </p>
      {buckets.length ? (
        <EChart
          height={242}
          option={{
            tooltip: { trigger: 'item', renderMode: 'richText', confine: true, formatter: '{b} · {c} B ({d}%)' },
            legend: { ...legend, type: 'scroll' },
            series: [
              {
                type: 'pie',
                radius: ['40%', '66%'],
                center: ['56%', '57%'],
                avoidLabelOverlap: true,
                label: { formatter: '{d}%', color: '#4e5969', fontSize: 11 },
                data: buckets.map((b) => ({
                  ...b,
                  itemStyle: {
                    color: {
                      [labels.used]: palette[0],
                      [labels.unknown]: palette[5],
                      [labels.unused_prefetch]: palette[2],
                      [labels.after_exit]: palette[3],
                      [labels.duplicate]: palette[1],
                      [labels.failed_retry]: palette[4],
                    }[b.name],
                  },
                })),
              },
            ],
          }}
        />
      ) : (
        <div className="empty">{tr('没有测得非零字节', 'No measured nonzero bytes')}</div>
      )}
    </div>
  );
}
function Resources({ g, tr }: { g: ActionGroup; tr: Translate }) {
  const [selected, setSelected] = useState('');
  const entries = Object.entries(g.resources ?? {}).sort((a, b) => b[1].waste - a[1].waste);
  if (!entries.length) return null;
  const [name, resource] = entries.find(([n]) => n === selected) ?? entries[0];
  const labels = reasons(tr);
  return (
    <div className="card">
      <h2 className="card-title">{tr('哪类资源值得先处理', 'Resources to investigate')}</h2>
      <p className="card-sub">
        {tr(
          '点击资源查看原因。只计已测响应体字节，不按请求总数外推费用。缓存命中仅统计结果已知的请求。',
          'Select a resource. Measured response bodies only. Cache denominator excludes unknowns. No billing estimates.',
        )}
      </p>
      <div className="table-wrap">
        <table>
          <thead>
            <tr>
              {[
                tr('资源', 'Resource'),
                tr('有字节数 / 传输', 'Measured / all'),
                tr('下载量', 'Traffic'),
                tr('明确浪费', 'Waste'),
                tr('重试次数', 'Retries'),
                tr('重试已测流量', 'Retry traffic'),
                tr('命中 / 已知', 'Hits / known'),
              ].map((l) => (
                <th key={l}>{l}</th>
              ))}
            </tr>
          </thead>
          <tbody>
            {entries.map(([n, r]) => (
              <tr key={n} className={n === name ? 'impact-selected' : ''}>
                <td>
                  <button className="power-link" onClick={() => setSelected(n)}>
                    {n}
                  </button>
                </td>
                <td>{counts(r.measured, r.count)}</td>
                <td>{size(r.measured ? r.wire : null)}</td>
                <td>
                  {size(r.measured ? r.waste : null)}
                  <div className="impact-track">
                    <div style={{ width: pct(ratio(r.waste, r.wire, 1) ?? 0) }} />
                  </div>
                </td>
                <td>{r.retries}</td>
                <td>{size(r.retries && r.measured === r.count ? r.retry_bytes : null)}</td>
                <td>{r.cache_known ? counts(r.hits, r.cache_known) : '—'}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      <div className="impact-reasons">
        <b>{name}</b>
        {Object.entries(resource.reasons).map(([k, v]) => (
          <span key={k}>
            {labels[k]} <b>{size(v)}</b>
          </span>
        ))}
        {!resource.measured && tr('缺少字节数', 'No byte coverage')}
      </div>
    </div>
  );
}

function Segments({ g, tr }: { g: ActionGroup; tr: Translate }) {
  const tests = Object.entries(g.experiments ?? {});
  const [tab, setTab] = useState(tests.length ? 'ab' : 'device');
  const [experiment, setExperiment] = useState(tests[0]?.[0] ?? '');
  const [base, setBase] = useState('');
  const options = [
    ['device', tr('设备档位', 'Device tier')],
    ['network', tr('网络质量', 'Network quality')],
  ];
  if (tests.length) options.unshift(['ab', tr('同版本实验', 'Same-build experiment')]);
  const groups = tab === 'device' ? g.devices : tab === 'network' ? g.networks : g.experiments?.[experiment];
  const entries = Object.entries(groups ?? {}).sort(([a], [b]) => a.localeCompare(b));
  const [control, ref] = entries.find(([n]) => n === base) ?? entries[0] ?? [];
  const names: Record<string, string> = {
    low: tr('低端', 'Low'),
    mid: tr('中端', 'Mid'),
    high: tr('高端', 'High'),
    normal: tr('正常', 'Normal'),
    weak: tr('弱网', 'Weak'),
    offline: tr('离线', 'Offline'),
    unknown: tr('未分类', 'Unclassified'),
  };
  const label = (k: string) => (tab === 'ab' ? k : (names[k] ?? k));
  return (
    <div className="card">
      <div className="card-header">
        <div>
          <h2 className="card-title">{tr('哪些用户体验更差', 'Which cohorts struggle?')}</h2>
          <p className="card-sub">
            {tr(
              '同一构建内按接入方标记比较。观察差异不代表因果，未随机分组时尤其需要谨慎。',
              'Host-provided labels in one build. Differences are observational, especially without random assignment.',
            )}
          </p>
        </div>
        <div className="impact-tools">
          {options.map(([k, l]) => (
            <button
              key={k}
              type="button"
              className="btn"
              aria-pressed={tab === k}
              onClick={() => {
                setTab(k);
                setBase('');
              }}
            >
              {l}
            </button>
          ))}
        </div>
      </div>
      <div className="impact-tools">
        {tab === 'ab' && (
          <label>
            {tr('实验', 'Experiment')}{' '}
            <select
              value={experiment}
              onChange={(e) => {
                setExperiment(e.target.value);
                setBase('');
              }}
            >
              {tests.map(([k]) => (
                <option key={k}>{k}</option>
              ))}
            </select>
          </label>
        )}
        <label>
          {tr('参照组', 'Reference')}{' '}
          <select value={control} onChange={(e) => setBase(e.target.value)}>
            {entries.map(([k]) => (
              <option key={k} value={k}>
                {label(k)}
              </option>
            ))}
          </select>
        </label>
      </div>
      <div className="table-wrap">
        <table>
          <thead>
            <tr>
              {[
                tr('组别', 'Cohort'),
                ...(tab === 'ab' ? [tr('转化安装 / 曝光', 'Converted / exposed')] : []),
                tr('成功 / 结束', 'Success / terminal'),
                tr('成功率', 'Success'),
                tr('百分点 / 相对变化', 'Delta / relative'),
                tr('预算内成功', 'On time'),
                tr('取消 / 超时', 'Cancelled / timeout'),
                tr('每次结束下载量', 'Bytes / terminal'),
                tr('浪费占比', 'Waste share'),
              ].map((l) => (
                <th key={l}>{l}</th>
              ))}
            </tr>
          </thead>
          <tbody>
            {entries.map(([n, o]) => {
              const d = ref.success_pct != null && o.success_pct != null ? o.success_pct - ref.success_pct : null;
              return (
                <tr key={n}>
                  <td>{label(n)}</td>
                  {tab === 'ab' && (
                    <td>
                      {o.exposed_installs
                        ? counts(o.converted_installs ?? 0, o.exposed_installs) +
                          ' · ' +
                          pct(ratio(o.converted_installs ?? 0, o.exposed_installs))
                        : '—'}
                    </td>
                  )}
                  <td>{counts(o.success, o.completed)}</td>
                  <td>
                    {pct(o.success_pct)}
                    <div className="impact-track good">
                      <div style={{ width: pct(o.success_pct ?? 0) }} />
                    </div>
                  </td>
                  <td>
                    {control === n || d == null
                      ? '—'
                      : fmt(d, ' pp') + ' / ' + pct(ref.success_pct ? (100 * d) / ref.success_pct : null)}
                  </td>
                  <td>{pct(g.budget_ms ? ratio(o.on_time, o.timed) : null)}</td>
                  <td>{counts(o.cancelled, o.timeout)}</td>
                  <td>
                    {size(
                      o.completed >= 10 && o.measured > 0 && o.measured === o.transfers
                        ? o.wire / o.completed
                        : null,
                    )}
                  </td>
                  <td>{pct(wasteShare(o))}</td>
                </tr>
              );
            })}
          </tbody>
        </table>
      </div>
      {tab === 'ab' && (
        <p className="card-sub">
          {tr(
            '曝光安装按记录到的操作开始去重，至少一次匹配成功计为转化。差值按终态成功率计算。排除跨组安装数',
            'Conversion counts installations with a recorded start and at least one matched success. Deltas use terminal success rates. Cross-arm installs excluded from conversion',
          )}{' '}
          · {ref?.crossovers ?? 0}
        </p>
      )}
      {entries.length < 2 && (
        <p className="card-sub">
          {tr('当前只有一个组，暂不能比较。', 'A second cohort is needed for comparison.')}
        </p>
      )}
    </div>
  );
}

function Example({ g, tr }: { g: ActionGroup; tr: Translate }) {
  const [index, setIndex] = useState(0);
  const list = g.examples ?? [];
  const row = list[index] ?? list[0];
  if (!row) return null;
  const labels = reasons(tr);
  const sum = row.stages?.reduce((v, s) => v + s.duration_ms, 0) ?? 0;
  return (
    <div className="card">
      <div className="card-header">
        <div>
          <h2 className="card-title">{tr('单次操作时间线', 'Action timeline')}</h2>
          <p className="card-sub">
            {tr(
              '优先展示耗时较长的未成功操作，最多三条。阶段按报告顺序展示。',
              'Up to three examples, prioritizing slow unsuccessful actions. Stages in reported order.',
            )}
          </p>
        </div>
        <select
          aria-label={tr('选择操作样本', 'Action sample')}
          value={index}
          onChange={(e) => setIndex(Number(e.target.value))}
        >
          {list.map((r, i) => (
            <option key={i} value={i}>
              {r.status} · {fmt(r.duration_ms, ' ms')} · {new Date(r.at).toISOString().replace('T', ' ')}
            </option>
          ))}
        </select>
      </div>
      <div className="impact-flow">
        <strong>{g.scene}</strong> → {g.name} · {tr('首次反馈', 'First feedback')} {fmt(row.feedback_ms, ' ms')} →{' '}
        <b>{row.status}</b>
        {[row.error, row.tier, row.network, row.variant].filter(Boolean).map((v, i) => (
          <code key={i}>{v}</code>
        ))}
      </div>
      {row.stages?.map((s, i) => (
        <div className="impact-stage" key={i}>
          <span>{s.name}</span>
          <div className="impact-track">
            <div
              style={{
                background: palette[i % palette.length],
                width: sum ? `${(s.duration_ms / sum) * 100}%` : '0%',
              }}
            />
          </div>
          <b>{fmt(s.duration_ms, ' ms')}</b>
        </div>
      ))}
      {row.transfers?.map((t, i) => (
        <div key={i} className="impact-transfer">
          <code>{t.resource}</code> · {labels[t.disposition]} {t.retry && tr(' · 重试', ' · Retry')}
          <b>{size(t.wire_bytes)}</b>
        </div>
      ))}
    </div>
  );
}
