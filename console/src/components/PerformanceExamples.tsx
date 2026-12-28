import { useEffect, useState } from 'react';
import { powerSummary } from '../power.ts';
import { api } from '../api.ts';
import { demoVersions, experiences, scenarios, type Experience, type RolloutStage, type Scenario } from '../demoScope.ts';
import { difference, feed, measurement, refreshJourney, type Evidence } from '../performanceExample.ts';
import { formatQuantile, formatValue } from '../format.ts';
import { t, type Lang } from '../i18n.ts';
import type { GlobalFilters } from '../types.ts';

type Version = typeof demoVersions[number];
interface Props {
  filters: GlobalFilters;
  lang: Lang;
  refreshTick: number;
  example: Experience;
  version: Version;
  onExample: (key: Experience, version?: Version) => void;
  onVersion: (version: Version) => void;
  onInspect: () => void;
  onScenario: (key: Scenario, stage?: RolloutStage) => void;
  onImpact: (target: 'impact' | 'waste') => void;
}

const labels = {
  memory: { question: 'memoryQuestion', metric: 'retained', action: 'memoryAction' },
  cpu: { question: 'cpuQuestion', metric: 'cpuMetric', action: 'cpuAction' },
  business: { question: 'businessQuestion', metric: 'businessMetric', action: 'businessAction' },
  power: { question: 'powerQuestion', metric: 'powerMetric', action: 'powerAction' },
  mcp: { question: 'mcpQuestion', metric: 'mcpMetric', action: 'mcpAction' },
  load: { question: 'loadQuestion', metric: 'fullTime', action: 'loadAction' },
  scroll: { question: 'scrollQuestion', metric: 'feedJank', action: 'scrollAction' },
  refresh: { question: 'refreshQuestion', metric: 'refreshTime', action: 'refreshAction' },
} as const;
const other = { crash: 'inspectCrash', flutter: 'inspectFrames', release: 'verifyFix' } as const;
const roles = ['roleBaseline', 'roleRegression', 'roleFix'] as const;
const stageNames = { network_fetch: 'requestStage', json_decode: 'decodeStage', image_prefetch: 'imageStage', list_diff: 'listStage' } as const;

async function getEvidence(example: Experience, filters: GlobalFilters): Promise<Evidence> {
  if (example === 'memory') {
    const { snapshots } = await api.heapSnapshots(filters);
    const heap = snapshots?.find(h => h.scene === feed);
    const name = filters.platform === 'ios' ? 'UIImageDiskCache' : 'BitmapImageCache';
    return { kind: example, row: heap?.dominators?.find(d => d.class_name === name) };
  }
  if (example === 'business') return { kind: example, row: await api.network(filters) };
  if (example === 'cpu') {
    const [resources, profiles] = await Promise.all([api.resources(filters), api.cpuProfiles(filters, 'native')]);
    const profile = profiles.profiles?.find(p => p.scene === feed);
    return { kind: example, row: resources.scenes?.find(r => r.scene === feed),
      flame: profile && await api.flamegraph(profile.profile_id) };
  }
  if (example === 'power') {
    const background = (await api.power(filters)).buckets?.filter(b => b.state === 'background');
    return { kind: example, row: background?.length ? powerSummary(background) : undefined };
  }
  if (example === 'mcp') {
    const report = await api.exampleMcp(filters);
    const totals = report.power_by_state?.background;
    return { kind: example, row: totals ? powerSummary([{ totals }]) : undefined, report };
  }
  if (example === 'load') {
    const { screens } = await api.screenLoads(filters);
    return { kind: example, row: screens?.find(s => s.screen_name === feed) };
  }
  if (example === 'scroll') {
    const { scenes } = await api.fluency(filters);
    const matches = scenes?.filter(s => s.scene === feed) ?? [];
    return { kind: example, row: matches.length === 1 ? matches[0] : undefined };
  }
  const { journeys } = await api.customJourneys(filters);
  return { kind: example, row: journeys?.find(j => j.journey_name === refreshJourney) };
}

function SourceFrame({ line }: { line: string }) {
  const frame = line.replace(/^com\.caliper\.demo\.feed\./, '');
  const source = frame.match(/^(.+?)\s*\(([^()]+:\d+)\)$/);
  return <code title={line}>{source ? <>{source[1]}<small>{source[2]}</small></> : frame}</code>;
}

function Clue({ evidence, lang }: { evidence: Evidence; lang: Lang }) {
  if (!evidence.row) return <p>{t(lang, 'noEvidence')}</p>;
  if (evidence.kind === 'memory') {
    const row = evidence.row;
    return <>
      <div className="signal-head"><strong>{row.class_name}</strong><span>{row.instance_count} · {t(lang,'objects')}</span></div>
      <div className="signal-stack mono">{row.retainer_path?.join(' → ') || t(lang,'noEvidence')}</div>
      <p className="signal-note">{t(lang,'memoryNote')}</p>
    </>;
  }
  if (evidence.kind === 'business') {
    const { total_calls, failure_breakdown: f } = evidence.row;
    return <>
      <dl className="signal-rows">
        <div className="longest"><dt>{t(lang,'bizFail')}</dt><dd>{f?.business ?? '—'} / {total_calls.toLocaleString()}</dd></div>
        <div><dt>{t(lang,'parseFail')}</dt><dd>{f?.parse ?? '—'}</dd></div>
        <div><dt>HTTP</dt><dd>{f?.http ?? '—'}</dd></div>
      </dl>
      <p className="signal-note">{t(lang,'businessNote')}</p>
    </>;
  }
  if (evidence.kind === 'cpu') {
    const leaves: import('../types.ts').FlameNode[] = [];
    function walk(node: import('../types.ts').FlameNode) {
      if (node.self_samples > 0) leaves.push(node);
      node.children?.forEach(walk);
    }
    if (evidence.flame) walk(evidence.flame.root);
    return <>
      <dl className="signal-rows cpu-samples">
        {leaves.sort((a,b) => b.self_samples-a.self_samples).slice(0, 3).map((n,i) =>
          <div key={i} className={i === 0 ? 'longest' : ''}><dt className="mono"><SourceFrame line={n.name} /></dt>
            <dd>{n.self_samples} / {evidence.flame?.total_samples}</dd></div>)}
        {!leaves.length && <div><dt>{t(lang, 'noEvidence')}</dt></div>}
      </dl>
      <p className="signal-note">{t(lang,'cpuNote')}</p>
    </>;
  }
  if (evidence.kind === 'power' || evidence.kind === 'mcp') {
    const r = evidence.row;
    return <>
      <dl className="signal-rows">
        <div><dt>CPU</dt><dd>{formatValue(r.cpu, '%')}</dd></div>
        <div><dt>{t(lang,'heatSignals')}</dt><dd>{r.raw.heat_n ? r.hot : '—'} / {r.raw.heat_n ?? '—'}</dd></div>
        <div><dt>{t(lang,'requestStage')}</dt><dd>{formatValue(r.network,'KiB/min')}</dd></div>
      </dl>
      <p className="signal-note">{t(lang, evidence.kind === 'power' ? 'powerNote' : 'mcpNote')}
        {' '}{lang === 'zh' ? '掉电有效窗口' : 'Eligible discharge windows'} {r.used} / {r.samples}</p>
      {evidence.kind === 'mcp' && <details className="mcp-tool">
        <summary>caliper_resource_report · JSON</summary>
        <pre>{JSON.stringify({power_by_state: {background: r.raw}, power_scope: evidence.report.power_scope}, null, 2)}</pre>
      </details>}
    </>;
  }
  if (evidence.kind === 'scroll') {
    const { sample_stall_stacks: stacks, total_frames, jank_frames, frame_p90_ms, valid_windows, total_windows } = evidence.row;
    const sample = stacks?.[0];
    const decoding = sample?.some(line => /ImageDecoder\.(decodeSync|decodeFrame)\(/.test(line));
    return <>
      <div className="signal-head">{t(lang, 'frameCount')} <span>{jank_frames.toLocaleString()} / {total_frames.toLocaleString()}</span></div>
      {sample?.length ? <div className="signal-stack mono">
        {sample.map((line, index) => <div key={index}>
          <span>#{index}</span><SourceFrame line={line} />
        </div>)}
      </div> : <>
        <dl className="signal-rows">
          <div><dt>{t(lang, 'frameP90')}</dt><dd>{formatQuantile(frame_p90_ms, 'ms').main}</dd></div>
          <div><dt>{t(lang, 'frameWindows')}</dt><dd>{valid_windows} / {total_windows}</dd></div>
        </dl>
        <p className="signal-note">{t(lang, 'noStack')}</p>
      </>}
      {decoding && <p className="signal-note">{t(lang, 'scrollHint')}</p>}
    </>;
  }
  if (evidence.kind === 'load') {
    const row = evidence.row;
    return <>
      <dl className="signal-rows">
        <div><dt>{t(lang, 'firstDisplay')} · TTID P90</dt><dd>{formatQuantile(row.ttid_p90_ms, 'ms').main}</dd></div>
        <div><dt>{t(lang, 'fullDisplay')} · TTFD P90</dt><dd>{formatQuantile(row.ttfd_p90_ms, 'ms').main}</dd></div>
        <div><dt>{t(lang, 'fullCoverage')}</dt><dd>{row.ttfd_count} / {row.success_count}</dd></div>
      </dl>
      <p className="signal-note">{t(lang, 'loadHint')}</p>
    </>;
  }
  const stages = evidence.row.stages ?? [];
  const max = Math.max(0, ...stages.map(stage => stage.p90_ms.missing_reason ? 0 : stage.p90_ms.value ?? 0));
  const longest = stages.filter(stage => max > 0 && !stage.p90_ms.missing_reason && max === stage.p90_ms.value);
  return <>
    <dl className="signal-rows">
      {stages.map(stage => <div key={stage.name} className={longest.includes(stage) ? 'longest' : ''}>
        <dt>{Object.hasOwn(stageNames, stage.name) ? t(lang, stageNames[stage.name as keyof typeof stageNames]) : stage.name} · P90</dt>
        <dd>{formatQuantile(stage.p90_ms, 'ms').main}</dd>
      </div>)}
      {!stages.length && <div><dt>{t(lang, 'noEvidence')}</dt></div>}
    </dl>
    {longest.length === 1 && longest[0].name === 'json_decode' && <p className="signal-note">{t(lang, 'decodeHint')}</p>}
  </>;
}

export function PerformanceExamples({ filters, lang, refreshTick, example, version, onExample, onVersion, onInspect, onScenario, onImpact }: Props) {
  const [open, setOpen] = useState(false);
  const [data, setData] = useState<Evidence[]>([]);
  const [error, setError] = useState('');
  useEffect(() => {
    let active = true;
    setError('');
    setData([]);
    Promise.all(demoVersions.map(appVersion => getEvidence(example, { ...filters, appVersion })))
      .then(rows => { if (active) setData(rows); })
      .catch(err => { if (active) setError(String(err)); });
    return () => { active = false; };
  }, [filters, example, refreshTick]);

  const selected = data[demoVersions.indexOf(version)];
  const unit = example === 'memory' ? 'MiB' : example === 'power' ? 'pp/h' :
    example === 'load' || example === 'refresh' ? 'ms' : '%';
  const values = data.map(measurement);
  const scale = Math.max(0, ...values.filter((value): value is number => value != null)) || 1;
  const delta = data.length ? difference(data[1], data[2]) : null;
  const relative = delta != null && values[1] ? 100 * delta / values[1] : null;
  const change = delta == null ? t(lang, 'noEvidence') :
    unit === '%' ? `${delta > 0 ? '+' : ''}${delta.toFixed(2)} ${t(lang, 'points')}` :
    `${delta > 0 ? '+' : ''}${formatValue(delta, unit)}`;
  const scope = example === 'refresh' ? refreshJourney : example === 'business' ? 'network_summary' :
    example === 'mcp' ? 'caliper_resource_report' : example === 'power' ? 'background' : feed;
  const stack = selected?.kind === 'scroll' && !!selected.row?.sample_stall_stacks?.length;
  const guided = example === 'scroll' || example === 'cpu';
  return <section className="performance-demo card" aria-label={t(lang, 'perfHeading')}>
    <header className="performance-header">
      <div>
        <div className="example-context">
          <strong>{filters.platform === 'ios' ? 'iOS' : 'Android'}</strong>
          <span className="mono">{scope}</span>
          <span>{t(lang, 'sampleData')}</span>
        </div>
        <h1>{t(lang, labels[example].question)}</h1>
      </div>
      <button type="button" className="btn case-picker" aria-expanded={open} aria-controls="example-tabs"
        onClick={() => setOpen(!open)}>
        {t(lang, 'moreExamples')}
        <svg width="14" height="14" viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" strokeWidth="1.6"><path d="m3 6 5 5 5-5"/></svg>
      </button>
    </header>
    <div id="example-tabs" hidden={!open} className="example-tabs" role="group" aria-label={t(lang, 'allExamples')}>
      {experiences.map(key => <button key={key} type="button" data-example={key}
        aria-pressed={example === key} onClick={() => { setOpen(false); if (key !== example) onExample(key); }}>
        <svg viewBox="0 0 24 24" width="19" height="19" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true">
          {key === 'memory' ? <path d="M3 6h18v12H3zM7 10v4m5-4v4m5-4v4M7 3v3m5-3v3m5-3v3M7 18v3m5-3v3m5-3v3"/> :
            key === 'cpu' ? <path d="M5 5h14v14H5zM9 9h6v6H9zM9 2v3m6-3v3M9 19v3m6-3v3M2 9h3m-3 6h3m14-6h3m-3 6h3"/> :
            key === 'power' ? <path d="M3 6h16v12H3zM22 10v4M12 9l-3 3h4l-3 3"/> :
            key === 'business' ? <path d="M3 4h18v16H3zM3 9h18M8 14h2m4 0h2"/> :
            key === 'mcp' ? <path d="M7 7l-5 5 5 5m10-10 5 5-5 5M14 4l-4 16"/> :
            key === 'load' ? <path d="M5 5h14v15H5zM5 10h14M9 14h6m-6 3h3"/> :
            key === 'scroll' ? <path d="M2 12h5l3-9 4 18 3-9h5"/> : <path d="M20 11a8 8 0 1 0-2 6M20 5v6h-6"/>}
        </svg>
        {t(lang, labels[key].question)}
      </button>)}
      {scenarios.map(key => <button type="button" className={`demo-path ${key}`} key={key}
        onClick={() => onScenario(key)}>{t(lang, other[key])} ↗</button>)}
      <button type="button" onClick={() => onImpact('impact')}>{t(lang, 'navImpact')} ↗</button>
      <button type="button" onClick={() => onImpact('waste')}>{t(lang, 'navWaste')} ↗</button>
    </div>
    {error ? <div className="banner red" role="alert">{error}</div> :
      <div className="example-evidence" aria-live="polite" aria-busy={!selected}>
        <div>
          <div className="example-caption">
            <h2>{t(lang, labels[example].metric)}</h2>
            <span className="version-prompt">{t(lang, 'selectBuild')}</span>
          </div>
          <div className="version-bars" role="group" aria-label={t(lang, 'selectBuild')}>
            {demoVersions.map((v, i) => <button type="button" aria-pressed={v === version} key={v} onClick={() => onVersion(v)}>
              <span className="build-name">{t(lang, roles[i])}<small>{v}</small></span>
              <span className="metric-track" aria-hidden="true">{values[i] != null && <i style={{ width: `${100 * values[i] / scale}%` }} />}</span>
              <strong>{formatValue(values[i], unit)}</strong>
            </button>)}
          </div>
          {selected && <div className="build-delta">
            <span>1.1.0 → 1.2.0</span>
            <span className={`example-delta ${delta == null || delta === 0 ? '' : delta < 0 ? 'better' : 'worse'}`}>
              {change}{unit === '%' && relative != null && ` (${relative > 0 ? '+' : ''}${relative.toFixed(1)}%)`}
            </span>
          </div>}
        </div>
        <div>
          <div className="example-caption">
            <h2>{stack ? t(lang, 'sameWindow') : t(lang, 'clues')}</h2>
            <span className="sample-version">{version}</span>
          </div>
          {selected ? <Clue evidence={selected} lang={lang} /> : '…'}
        </div>
      </div>}
    {example === 'mcp' && <aside className="mcp-recipe">
      <p>{lang === 'zh' ? `给已连接 Caliper MCP 的助手发送「对比 ${filters.platform} 三个版本的后台 CPU，检查掉电样本是否充分，说明哪些结论还需要真机验证。」` :
        `Ask a connected assistant to compare ${filters.platform} background CPU across releases, check battery sample coverage and identify what still needs a device test.`}</p>
      <a href="https://github.com/caliper-apm/caliper/blob/main/docs/power.md#mcp" target="_blank" rel="noreferrer">
        {lang === 'zh' ? '复现 MCP 查询' : 'Reproduce MCP calls'} ↗</a>
    </aside>}
    <footer className="example-footer">
      {selected?.kind === 'scroll' && selected.row?.algorithm && <span className="mono sample-algorithm">{selected.row.algorithm}</span>}
      {example === 'cpu' && <button type="button" className="btn ghost back-jank" onClick={() => onExample('scroll')}>
        ← {t(lang, 'backToJank')}
      </button>}
      <div className="case-actions">
        <button className={guided ? 'btn' : 'btn primary'} type="button" disabled={!selected?.row} onClick={onInspect}>
          {t(lang, stack ? 'frameStack' : labels[example].action)} ↗
        </button>
        {example === 'cpu' ? <button type="button" className="btn primary" onClick={() => onExample('scroll', '1.2.0')}>
          {t(lang, 'reviewFix')} →
        </button> : example === 'scroll' && (version === '1.2.0' ?
          <button type="button" className="btn primary" onClick={() => onScenario('release', 'fixed')}>
            {t(lang, 'verifyFix')} →
          </button> :
          <button type="button" className="btn primary" onClick={() => onExample('cpu', version)}>
            {t(lang, 'inspectCpu')} →
          </button>)}
      </div>
    </footer>
  </section>;
}
