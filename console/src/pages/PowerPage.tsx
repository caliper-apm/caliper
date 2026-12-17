import { useEffect, useState } from 'react';
import { api } from '../api.ts';
import { EChart } from '../components/EChart.tsx';
import { t, type Lang } from '../i18n.ts';
import type { GlobalFilters } from '../types.ts';
import { backgroundSignals, displayedRate, minPowerSamples, reportMean, powerDays, powerGroups, powerSummary, type PowerBucket } from '../power.ts';

interface Props {
  filters: GlobalFilters;
  lang: Lang;
  refreshTick: number;
  background?: boolean;
}
type Metric = 'drain' | 'hot' | 'cpu' | 'network';
const fmt = (n?: number | null, unit = '', digits = 1) =>
  n == null || !Number.isFinite(n) ? '—' : n.toLocaleString('en-US', {maximumFractionDigits: digits}) + unit;
const states = ['foreground', 'background', 'unknown'] as const;

export function PowerPage({ filters, lang, refreshTick, background }: Props) {
  const zh = lang === 'zh';
  const tr = (cn: string, en: string) => zh ? cn : en;
  const [data, setData] = useState<PowerBucket[]>();
  const [error, setError] = useState('');
  const [state, setState] = useState<string>(background ? 'background' : 'all');
  const [metric, setMetric] = useState<Metric>('drain');
  const [detail, setDetail] = useState('');
  useEffect(() => {
    let active = true;
    setError('');
    setData(undefined);
    setDetail('');
    api.power(filters).then(r => { if (active) setData(r.buckets ?? []); })
      .catch(e => { if (active) setError(String(e)); });
    return () => { active = false; };
  }, [filters, refreshTick]);
  if (error) return <div className="banner red" role="alert">{error}</div>;
  if (!data) return <div className="empty">…</div>;
  const names = { foreground: tr('前台', 'Foreground'), background: tr('后台', 'Background'), unknown: tr('未分类', 'Unclassified'), system_report: 'MetricKit' };
  const windows = data.filter(b => b.state !== 'system_report');
  const reports = data.filter(b => b.state === 'system_report');
  const available = states.filter(s => windows.some(b => b.state === s));
  const scopes: string[] = ['all', ...available];
  if (reports.length) scopes.push('system_report');
  const selected = scopes.includes(state) ? state : 'all';
  const rows = selected === 'all' ? windows : windows.filter(b => b.state === selected);
  const sum = powerSummary(rows);
  const groups = powerGroups(rows, r => JSON.stringify([r.scene, r.app_version, r.state, r.policy_id]))
    .sort((a, b) => (b.cpu ?? -1) - (a.cpu ?? -1) || b.hot - a.hot);
  const versions = powerGroups(rows, r => JSON.stringify([r.app_version, r.state, r.policy_id]));
  const item = groups.find(g => g.name === detail);
  const flagged = groups.filter(g => g.rows[0].state === 'background')
    .map(g => ({ group: g, signals: backgroundSignals(g) })).filter(g => g.signals.length > 0);
  const signalNames = { cpu: 'CPU', network: tr('网络', 'Network'), wake: 'WakeLock', location: tr('定位', 'Location') };
  const metricNames = {
    drain: tr('设备掉电速度', 'Device discharge'), hot: tr('高热样本', 'Hot samples'),
    cpu: tr('进程 CPU', 'Process CPU'), network: tr('网络活动', 'Network activity'),
  };
  const units = { drain: ' pp/h', hot: '', cpu: '%', network: ' KiB/min' };
  const days = powerDays(rows, filters.startDayUtc, filters.endDayUtc);
  const series = available.filter(s => selected === 'all' || selected === s).map(s => {
    const daily = new Map(powerGroups(rows.filter(r => r.state === s), r => r.day_utc).map(d => [d.name, d]));
    const color = { foreground: '#4080ff', background: '#0fc6c2', unknown: '#ff9a2e' }[s];
    return {
      name: names[s], type: 'line', connectNulls: false, symbolSize: 6, itemStyle: {color},
      areaStyle: {opacity: 0.05}, data: days.map(day => {
        const d = daily.get(day);
        if (!d || (metric === 'hot' && d.thermal === 0 && d.temperature == null && !d.hot)) return null;
        const n = metric === 'hot' ? d.hot : displayedRate(d, metric);
        return n == null ? null : Number(n.toFixed(2));
      }),
    };
  });
  const sampleHeat = (obs: typeof sum) => obs.thermal === 0 && obs.temperature == null && !obs.hot ? '—' : fmt(obs.hot);
  const display = (group: typeof sum, key: Parameters<typeof displayedRate>[1], unit = '', digits = 2) =>
    group[key] != null && displayedRate(group, key) == null
      ? tr('样本不足','Low sample') : fmt(displayedRate(group, key), unit, digits);
  const metrics = [
    [metricNames.drain, display(sum, 'drain', ' pp/h'), tr('有效窗口', 'Eligible windows') + ' ' + sum.used + ' / ' + sum.samples],
    [metricNames.hot, sampleHeat(sum), filters.platform === 'android' ? tr('平均电池温度', 'Mean battery temp') + ' ' + fmt(sum.temperature, ' °C') : tr('系统热状态样本', 'System thermal samples') + ' ' + sum.thermal],
    [metricNames.cpu, display(sum, 'cpu', '%'), tr('按单核计算 · 时间加权', 'Single core · time weighted')],
    [metricNames.network, display(sum, 'network', ' KiB/min', 1), filters.platform === 'android' ? tr('应用 UID 流量', 'App UID traffic') : tr('应用上报字节', 'App-reported bytes')],
  ];
  const table = (byVersion: boolean) => <div className="table-wrap"><table>
    <thead><tr>
      <th>{byVersion ? tr('版本', 'Version') : tr('场景', 'Scene')}</th><th>{tr('状态', 'State')}</th>
      <th>{tr('有效 / 样本', 'Eligible / all')}</th><th>{tr('掉电 pp/h', 'Loss pp/h')}</th>
      <th>{metricNames.hot}</th><th>CPU</th><th>KiB/min</th>
      {filters.platform === 'android' && <th>WakeLock s/min</th>}<th>{tr('定位 s/min', 'Location s/min')}</th>
    </tr></thead>
    <tbody>{(byVersion ? versions : groups).map(g => {
      const r = g.rows[0];
      const title = byVersion ? r.app_version : r.scene;
      return <tr key={g.name}>
        <td>{byVersion ? <strong>{title}</strong> : <button className="power-link" onClick={() => setDetail(g.name)}>{title} ↗</button>}
          <div className="kpi-meta">{!byVersion && r.app_version + ' · '}{r.policy_id || '—'}</div></td>
        <td>{names[r.state]}</td><td>{g.used} / {g.samples}</td>
        <td><strong>{display(g,'drain')}</strong></td><td>{sampleHeat(g)}</td>
        <td>{display(g,'cpu','%')}{g.cpu != null && displayedRate(g,'cpu') != null && <div className="metric-track"><i style={{width: `${Math.min(100,g.cpu)}%`}} /></div>}</td>
        <td>{display(g,'network','',1)}</td>
        {filters.platform === 'android' && <td>{display(g,'wake')}</td>}<td>{display(g,'location')}</td>
      </tr>;
    })}</tbody>
  </table></div>;
  return <section className="power-page">
    <div className="card">
      <div className="card-header">
        <h1 className="card-title">{t(lang,'navPower')}</h1>
        {!!windows.length && <div className="sub-tabs">
          {scopes.map(s => <button key={s} className={selected === s ? 'active' : ''} aria-pressed={selected === s}
            onClick={() => { setState(s); setDetail(''); }}>{s === 'all' ? tr('全部', 'All') : names[s as keyof typeof names]}</button>)}
        </div>}
      </div>
      {selected !== 'system_report' && windows.length > 0 && <p className="card-sub">{tr('掉电速度是整机每小时减少的电量百分点，仅统计至少 5 分钟、使用电池且电量未上升的配对窗口。请结合进程活动排查，不能视作应用独占耗电。', 'Device battery loss in percentage points per hour. Uses paired battery-only windows of at least five minutes without a level increase. Other apps also affect discharge.')}</p>}
      {sum.legacy > 0 && <p className="power-notice">{tr('包含旧版温控快照，仅用于观察热状态，不能推算掉电速度。', 'Legacy thermal snapshots provide context only and have no discharge rate.')}</p>}
      {!data.length && <p className="empty">{tr('当前范围没有观测。请启用 power_window 策略并接入探针，或调整筛选条件。','No observations. Enable power_window and install the monitor or adjust filters.')}</p>}
    </div>
    {rows.length > 0 && <>
      <div className="power-metrics">{metrics.map(([label,value,sub],i) => {
        const key = (Object.keys(metricNames) as Metric[])[i];
        return <button key={key} className="kpi-card" aria-pressed={metric === key} onClick={() => setMetric(key)}>
          <span className="kpi-label">{label}</span><span className="kpi-value">{value}</span><span className="kpi-meta">{sub}</span>
        </button>;
      })}</div>
      <div className="card">
        <div className="card-header"><h2 className="card-title">{metricNames[metric]} · {tr('每日趋势','Daily trend')}</h2>
          <span className="kpi-meta">{tr('外接电源', 'Plugged in')} {sum.external} · {tr('电源切换', 'Mixed')} {sum.mixed}</span>
        </div>
        {series.some(s => s.data.some(v => v != null)) ? <EChart height={218} option={{
          tooltip:{trigger:'axis'}, legend:{top:0}, grid:{left:73,right:20,top:36,bottom:30},
          xAxis:{type:'category', data:days.map(d=>d.slice(5))},
          yAxis:{type:'value',min:0,axisLabel:{formatter:'{value}'+units[metric]},splitLine:{lineStyle:{opacity:0.18}}},series,
        }}/> : <p className="empty">{tr('当天有效样本不足，或未采集此指标。', 'Daily readings are missing or below the sample threshold.')}</p>}
      </div>
      {flagged.length > 0 && <div className="card power-flags">
        <h2 className="card-title">{tr('后台活动偏高，优先检查这些场景', 'Elevated background activity')}</h2>
        <p className="card-sub">{tr('仅列出累计观测 ≥5 分钟且达到排查阈值的指标。每项至少 10 个窗口，按版本与策略拆分。阈值供排查参考，不能据此判定耗电原因。', 'Each signal needs at least ten windows and five observed minutes per scene, version and policy. These thresholds guide investigation and do not establish causation.')}</p>
        {flagged.map(({group, signals}) => <div key={group.name}>
          <button className="power-link" onClick={() => setDetail(group.name)}>{group.rows[0].scene} · {group.rows[0].app_version} · {group.rows[0].policy_id} ↗</button>
          {signals.map(s => <span className="kpi-meta" key={s.key}>{signalNames[s.key]} <b>{fmt(s.value, s.unit, 2)}</b> ≥ {s.threshold}{s.unit} · {fmt(s.minutes, ' min')}</span>)}
        </div>)}
      </div>}
      <div className="card"><h2 className="card-title">{tr('哪些场景持续消耗资源？','Which scenes are using resources?')}</h2>
        <p className="card-sub">{tr('点击场景查看覆盖时长和热状态。后台沿用上一个场景标签。速率需至少 10 个有效窗口。未采集的指标标为 —。', 'Select a scene for coverage and thermal details. Background uses the last scene label. Rates need 10 valid windows. A dash indicates no measurement.')}</p>{table(false)}</div>
      <div className="card"><h2 className="card-title">{tr('分版本观察','By version')}</h2>
        <p className="card-sub">{tr('按状态与策略分别列出。对比前请固定场景、机型和系统，样本构成也会影响结果。','Separate rows per state and policy. Match scene, device, OS and sample mix before comparing.')}</p>{table(true)}</div>
    </>}
    {reports.length > 0 && (selected === 'all' || selected === 'system_report') &&
      <MetricKitPanel rows={reports} filters={filters} lang={lang} />}
    {item && <div className="drawer-backdrop" onClick={() => setDetail('')}>
      <div className="drawer" role="dialog" aria-label={item.rows[0].scene} onClick={e=>e.stopPropagation()}>
        <div className="card-header"><h2 className="card-title">{item.rows[0].scene} · {item.rows[0].app_version} · {names[item.rows[0].state]}</h2>
          <button className="btn" onClick={()=>setDetail('')}>{tr('关闭','Close')}</button></div>
        <dl className="signal-rows">
          {[
            [tr('平均剩余电量','Mean battery level'),fmt(item.battery,'%')],
            ...(filters.platform === 'android' ? [[tr('平均电池温度','Mean battery temperature'),fmt(item.temperature,' °C')]] : []),
            [tr('采集策略','Policy'),item.rows[0].policy_id],
            [tr('有效掉电观测','Eligible discharge duration'),fmt(item.raw.drain_ms / 60000,' min')],
            [tr('进程 CPU 覆盖','Process CPU coverage'),fmt(item.raw.cpu_covered_ms / 60000,' min')],
            [tr('网络观测覆盖','Network coverage'),fmt(item.raw.network_covered_ms / 60000,' min')],
            ...(filters.platform === 'android' ? [[tr('整机电荷消耗速率','Device charge loss rate'),display(item,'charge',' mAh/h')]] : []),
            [tr('进程 CPU 时间','Process CPU time'),fmt(item.raw.cpu_time_ms / 1000,' s')],
            [tr('内存占用均值','Mean memory footprint'),fmt(item.footprint,' MiB')],
            [tr('网络传输量','Network bytes'),fmt(item.raw.network_bytes / 1024,' KiB')],
            ...(filters.platform === 'android' ? [[tr('持有唤醒锁','Wake lock held'),fmt(item.raw.wake_lock_ms / 1000,' s')]] : []),
            [tr('定位活动','Location active'),fmt(item.raw.location_ms / 1000,' s')],
            ...Object.entries(item.raw).filter(([key]) => key.startsWith('thermal_')).map(([key,n])=>[key.slice(8),fmt(n)]),
          ].map(([k,v])=><div key={k}><dt>{k}</dt><dd>{v}</dd></div>)}
        </dl>
        <p className="card-sub">{filters.platform === 'android'
          ? tr('高热样本包括系统严重热状态或电池温度 ≥42°C。', 'Hot samples include severe system heat or battery temperature ≥42°C.')
          : tr('iOS 按系统 serious 和 critical 状态统计高热样本。', 'On iOS, hot samples count serious and critical thermal states.')}
          {tr('按采样次数计数，不能推断持续时长。每项指标按自身有读数的时间计算。', ' Counts do not indicate duration. Each metric uses its own measured intervals.')}</p>
      </div>
    </div>}
  </section>;
}

function MetricKitPanel({rows, filters, lang}: Pick<Props,'lang' | 'filters'> & {rows: PowerBucket[]}) {
  const tr = (cn: string, en: string) => lang === 'zh' ? cn : en;
  const columns = [
    ['foreground_ms', tr('前台', 'Foreground'), 60000, 'min'],
    ['background_ms', tr('后台', 'Background'), 60000, 'min'],
    ['background_location_ms', tr('后台定位', 'BG location'), 60000, 'min'],
    ['background_audio_ms', tr('后台音频', 'BG audio'), 60000, 'min'],
    ['cpu_ms', 'CPU', 1000, 's'], ['gpu_ms', 'GPU', 1000, 's'],
    ['wifi_bytes', 'Wi-Fi', 1048576, 'MiB'], ['cellular_bytes', tr('蜂窝网络', 'Cellular'), 1048576, 'MiB'],
  ] as const;
  const [column, setColumn] = useState(1);
  const [key, label, divisor, unit] = columns[column];
  const groups = powerGroups(rows, b => JSON.stringify([b.app_version, b.policy_id]));
  const mean = (g: typeof groups[number], k: string, d: number) =>
    g.raw['mx_' + k + '_n'] >= minPowerSamples ? reportMean(g.raw, k, d) : null;
  const chartValues = groups.map(g => {
    const value = mean(g, key, divisor);
    return value == null ? null : Number(value.toFixed(2));
  });
  return <div className="card metrickit">
    <div className="card-header">
      <h2 className="card-title">MetricKit · {tr('每份系统报告的平均值', 'Mean per system report')}</h2>
      <select aria-label="MetricKit" value={column} onChange={e => setColumn(Number(e.target.value))}>
        {columns.map(([k, name], i) => <option key={k} value={i}>{name}</option>)}
      </select>
    </div>
    <p className="card-sub">{tr('按报告结束日期统计，覆盖整个应用。只纳入单一版本的报告。后台定位与音频时间可能重叠。各指标只统计有读数的报告，每组至少需要 10 份有效报告，和场景窗口分开统计。', 'App-wide reports by end date, restricted to a single build per report. Location and audio may overlap. Each mean uses reports with that metric, with a minimum of 10 reports per group, separately from scene windows.')}</p>
    {chartValues.some(v => v != null) ? <EChart height={220} option={{
      tooltip:{trigger:'axis'}, grid:{left:72,right:20,top:22,bottom:52},
      xAxis:{type:'category',data:groups.map(g=>g.rows[0].app_version+'\n'+g.rows[0].policy_id)},
      yAxis:{type:'value',min:0,axisLabel:{formatter:'{value} '+unit},splitLine:{lineStyle:{opacity:0.18}}},
      series:[{name:label+' ('+unit+')',type:'bar',barMaxWidth:66,data:chartValues,
        label:{show:true,position:'top',color:'#8694a8'},itemStyle:{color:'#4080ff',borderRadius:[4,4,0,0]}}],
    }}/> : <p className="empty">{label} —</p>}
    <div className="table-wrap"><table>
      <thead><tr><th>{tr('版本', 'Version')}</th><th>{tr('报告数', 'Reports')}</th>
        <th>{tr('平均周期', 'Period')} h</th>
        {columns.map(([k,name,,u]) => <th key={k}>{name} {u}</th>)}</tr></thead>
      <tbody>{groups.map(g => <tr key={g.name}>
        <td>{g.rows[0].app_version}<div className="kpi-meta">{g.rows[0].policy_id}</div></td>
        <td>{fmt(g.raw.reports)}</td><td>{fmt(g.raw.report_ms / g.raw.reports / 3600000)}</td>
        {columns.map(([k,,d]) => <td key={k}>{fmt(mean(g,k,d),'',2)}
          {g.raw['mx_'+k+'_n'] > 0 && <div className="kpi-meta">n={g.raw['mx_'+k+'_n']}</div>}</td>)}
      </tr>)}</tbody>
    </table></div>
  </div>;
}
