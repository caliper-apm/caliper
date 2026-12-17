import { useEffect, useState } from 'react';
import { SignalCheck } from './SignalCheck.tsx';
import { api } from '../api.ts';
import { t, type Lang } from '../i18n.ts';
import { receivedEvents } from '../onboarding.ts';
import type { Platform } from '../types.ts';

type Props = {
  app: string;
  platform: Platform;
  lang: Lang;
  dev: boolean;
  onDev: () => void;
  onReceipt: () => void;
  refresh: number;
  onPolicy: () => void;
  onInspect?: () => void;
};

export function FirstEvent({ app, platform, lang, dev, onDev, onReceipt, onInspect, refresh, onPolicy }: Props) {
  const [count, setCount] = useState(0);
  const [rate, setRate] = useState<number>();
  const [received, setReceived] = useState(false);
  const [error, setError] = useState(false);
  useEffect(() => {
    if (!dev) return;
    let active = true;
    let timer: number;
    async function poll() {
      try {
        const [data, policy] = await Promise.all([api.releases(platform, 'dev', app), api.policy(app, platform, 'dev')]);
        if (!active) return;
        const total = receivedEvents(data.releases ?? [], app, platform);
        setError(false);
        setRate(policy.rate_ppm / 10000);
        setCount(total);
        if (total > 0) {
          if (!received) { setReceived(true); onReceipt(); }
          return;
        }
      } catch {
        if (active) setError(true);
      }
      if (active) timer = window.setTimeout(poll, 2500);
    }
    void poll();
    return () => { active = false; window.clearTimeout(timer); };
  }, [app, platform, dev, onReceipt, refresh, received]);

  const guide = lang === 'zh' ? 'first-event.zh-CN.md' : 'first-event.md';
  return (
    <section className="first-event card" aria-live="polite">
      <div>
        <h2 className="card-title">{!dev ? t(lang, 'setupOpenDev') : error ? t(lang, 'setupLookupError') :
          count > 0 ? <span className="receipt-ok">✓ {t(lang, 'setupConnected')} · {count}</span> : t(lang, 'setupWaiting')}</h2>
        <div className="setup-meta">{app} · {platform} · dev
          {dev && !error && rate !== undefined && <> · {t(lang, 'setupSamples')} {rate}%</>}
        </div>
        {dev && count === 0 && <div>{t(lang, 'setupHelp')}</div>}
      </div>
      <div className="filter-group">
        {dev && count > 0 && !error && onInspect && (
          <button className="btn primary" onClick={onInspect}>{t(lang, 'setupInspect')} →</button>
        )}
        {!dev && <button className="btn" onClick={onDev}>{t(lang, 'setupOpenDev')}</button>}
        <a href={'https://github.com/caliper-apm/caliper/blob/main/docs/' + guide} target="_blank" rel="noreferrer">{t(lang, 'setupGuide')} ↗</a>
      </div>
      {dev && <SignalCheck app={app} platform={platform} lang={lang} refresh={refresh} onPolicy={onPolicy} />}
    </section>
  );
}
