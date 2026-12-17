import { useEffect, useState } from 'react';
import { api } from '../api.ts';
import type { Lang } from '../i18n.ts';
import { signalPolicy } from '../onboarding.ts';
import type { GlobalFilters, Platform } from '../types.ts';

async function inspect(appId: string, platform: Platform) {
  const f: GlobalFilters = { appId, platform, env: 'dev', appVersion: '', adapter: '', scene: '',
    deviceModel: '', osVersion: '', rangeDays: 0 };
  const [policy, frames, loads, journeys, network] = await Promise.all([
    api.policy(appId, platform, 'dev'), api.fluency(f), api.screenLoads(f), api.customJourneys(f), api.network(f),
  ]);
  const scenes = frames.scenes ?? [];
  return {
    policy,
    frames: scenes.reduce((n, r) => n + r.total_frames, 0),
    stacks: scenes.reduce((n, r) => n + r.stall_window_count, 0),
    jank: scenes.reduce((n, r) => n + r.jank_frames, 0),
    loads: (loads.screens ?? []).reduce((n, r) => n + r.ttfd_count, 0),
    journeys: (journeys.journeys ?? []).reduce((n, r) => n + r.total_count, 0),
    calls: network.total_calls,
    transport: (network.operations ?? []).reduce((n, r) => n + r.sample_count, 0),
  };
}

type Props = { app: string; platform: Platform; lang: Lang; refresh: number; onPolicy: () => void };

export function SignalCheck({ app, platform, lang, refresh, onPolicy }: Props) {
  const zh = lang === 'zh';
  const [open, setOpen] = useState(false);
  const [attempt, retry] = useState(0);
  const [data, setData] = useState<Awaited<ReturnType<typeof inspect>>>();
  const [error, setError] = useState(false);
  useEffect(() => {
    if (!open) return;
    let live = true;
    setData(undefined);
    setError(false);
    inspect(app, platform).then(value => { if (live) setData(value); })
      .catch(() => { if (live) setError(true); });
    return () => { live = false; };
  }, [open, app, platform, refresh, attempt]);

  function signal(kind: string, name: string, n: number, hint: string) {
    if (!data) return null;
    const status = signalPolicy(data.policy.enabled_collectors ?? [], data.policy.rate_ppm, kind);
    const label = status === 'disabled' ? (zh ? '策略关闭' : 'Disabled') :
      status === 'paused' ? (zh ? '采样率为零' : 'Sampling paused') :
      n > 0 ? (zh ? '已收到' : 'Received') : (zh ? '未观察到' : 'Not observed');
    return <li data-kind={kind}>
      <strong>{name}</strong>
      <span className={status !== 'allowed' ? 'check-off' : n > 0 ? 'receipt-ok' : ''}>{label}</span>
      <span>{zh ? '累计' : 'Total'} {n.toLocaleString()}</span>
      <span>{status === 'disabled' ? (zh ? '检查策略中的 ' : 'Check policy for ') + kind :
        status === 'paused' ? (zh ? '检查采样率' : 'Check the sampling rate') : hint}</span>
    </li>;
  }

  return <details className="signal-check" onToggle={e => setOpen(e.currentTarget.open)}>
    <summary>{zh ? '接入自检' : 'Integration check'}</summary>
    <div className="filter-group">
      <button className="btn" onClick={() => retry(n => n + 1)}>{zh ? '重新检查' : 'Check again'}</button>
      <button className="btn" onClick={onPolicy}>{zh ? '查看采样策略' : 'View policy'} →</button>
    </div>
    {error ? <p role="alert">{zh ? '查询失败，请检查连接和读取权限。' : 'Check connectivity and read permissions.'}</p> :
      !data ? <p>{zh ? '正在查询…' : 'Checking…'}</p> : <>
        <p>{data.policy.policy_id} · {data.policy.rate_ppm / 10000}% · {data.policy.max_events_24h} {zh ? '条 / 设备 / 24 小时' : 'events / device / 24h'}</p>
        <ul>
          {signal('fluency_window', zh ? '渲染帧' : 'Frames', data.frames,
            data.frames ? (zh ? '卡顿帧 ' : 'Janky frames ') + data.jank : zh ? '滚动页面后切至后台' : 'Scroll, then background the app')}
          {signal('fluency_window', zh ? '带栈窗口' : 'Windows with stacks', data.stacks,
            zh ? '仅显示同一窗口内采到的栈，掉帧不一定有栈' : 'A dropped frame may have no same-window stack')}
          {signal('screen_load', zh ? '完全展示' : 'Full display', data.loads,
            zh ? '首帧后调用 reportFullyDrawn()' : 'Call reportFullyDrawn() after the first frame')}
          {signal('custom_scene', zh ? '业务旅程' : 'Journeys', data.journeys,
            zh ? '记录一次有结束结果的旅程' : 'Record a journey with a terminal outcome')}
          {signal('network_summary', zh ? '逻辑请求' : 'Logical requests', data.calls,
            zh ? '记录业务结果并刷新汇总' : 'Record the outcome and flush the summary')}
          {signal('network_transport', zh ? '传输样本' : 'Transport samples', data.transport,
            platform === 'ios' ? 'URLSessionTaskMetrics' : 'OkHttp EventListener')}
        </ul>
        <div className="setup-meta">{zh ?
          '统计该应用和平台在 dev 的所有版本。当前策略在设备续租后生效。未观察到数据时，请核对设备采样、配额和上传回执。' :
          'All dev builds for this app and platform. Devices adopt the policy on lease renewal. For missing data, check sampling, quota and upload receipts.'}</div>
      </>}
  </details>;
}
