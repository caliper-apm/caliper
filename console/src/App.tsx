import { PowerPage } from './pages/PowerPage.tsx';
import { demoVersions, exampleTarget, readDemoVersion, readExperience, scenarioTarget, type Experience, type Scenario } from './demoScope.ts';
import { PerformanceExamples } from './components/PerformanceExamples.tsx';
import { firstApp } from './onboarding.ts';
import { FirstEvent } from './components/FirstEvent.tsx';
import { useCallback, useEffect, useMemo, useState } from 'react';
import { api, IS_DEMO_MODE } from './api.ts';
import { detectInitialLang, SUPPORTED_LANGS, t, type Lang } from './i18n.ts';
import { OverviewPage } from './pages/OverviewPage.tsx';
import { StabilityPage } from './pages/StabilityPage.tsx';
import { FluencyPage } from './pages/FluencyPage.tsx';
import { ResourcesNetworkPage } from './pages/ResourcesNetworkPage.tsx';
import { DiagnosticsPage } from './pages/DiagnosticsPage.tsx';
import { OperationsPage } from './pages/OperationsPage.tsx';
import type {
  AdapterFilter,
  DimensionsResponse,
  EnvName,
  GlobalFilters,
  HealthResponse,
  Platform,
  ReleaseRecord,
} from './types.ts';

import { ImpactPage } from './pages/ImpactPage.tsx';

type Tab = 'impact' | 'waste' | 'overview' | 'stability' | 'fluency' | 'resources' | 'power' | 'diagnostics' | 'operations';

const VALID_TABS: Tab[] = ['impact', 'waste', 'overview', 'stability', 'fluency', 'resources', 'power', 'diagnostics', 'operations'];
const DEFAULT_SCENES = ['home_feed', 'media_gallery', 'streaming_reader'];

function readInitialQuery() {
  const sp = new URLSearchParams(window.location.search);
  const rawTab = sp.get('tab') as Tab | null;
  const rawPlatform = sp.get('platform');
  const setup = IS_DEMO_MODE ? '' : firstApp(sp.get('setup'));
  const rawEnv = IS_DEMO_MODE ? 'prod' : sp.get('env') ?? (setup ? 'dev' : 'prod');
  const platform: Platform = rawPlatform === 'ios' ? 'ios' : 'android';
  const target = !setup && rawEnv === 'prod' ? scenarioTarget(sp.get('tour'), platform) : null;
  const rawAdapter = target?.adapter ?? sp.get('adapter');
  const rawTheme = sp.get('theme');
  const rawRange = target ? 14 : Number(sp.get('range') ?? '14');
  return {
    setup,
    example: readExperience(sp.get('tour')) ?? readExperience(sp.get('focus')) ?? 'memory',
    exampleVersion: readDemoVersion(sp.get('sample') ?? sp.get('version')),
    focus: readExperience(sp.get('focus')),
    tab: target?.tab ?? (rawTab && VALID_TABS.includes(rawTab) ? rawTab : ('overview' as Tab)),
    issue: target?.issue ?? (rawTab === 'stability' ? sp.get('issue') : null),
    platform,
    env: (rawEnv === 'staging' || rawEnv === 'dev' ? rawEnv : 'prod') as EnvName,
    appVersion: target?.version ?? sp.get('version') ?? '',
    adapter: (rawAdapter === 'native' || rawAdapter === 'react-native' || rawAdapter === 'flutter' ? rawAdapter : '') as AdapterFilter,
    scene: target ? '' : sp.get('scene') ?? '',
    deviceModel: target ? '' : sp.get('device') ?? '',
    osVersion: target ? '' : sp.get('os') ?? '',
    lang: detectInitialLang(sp.get('lang')),
    theme: (rawTheme === 'dark' || rawTheme === 'light'
      ? rawTheme
      : (window.localStorage.getItem('caliper-theme') === 'dark'
        ? 'dark'
        : (window.localStorage.getItem('caliper-theme') === 'light'
          ? 'light'
          : (IS_DEMO_MODE ? 'dark' : 'light')))) as 'light' | 'dark',
    rangeDays: (rawRange === 0 || rawRange === 7 || rawRange === 14 ? rawRange : 14) as 0 | 7 | 14,
  };
}

function computeDateWindow(rangeDays: 0 | 7 | 14, latestDay?: string): { startDayUtc?: string; endDayUtc?: string } {
  if (rangeDays === 0 || !latestDay) return {};
  const end = new Date(`${latestDay}T00:00:00Z`);
  if (Number.isNaN(end.getTime())) return {};
  const start = new Date(end.getTime() - (rangeDays - 1) * 86400_000);
  return {
    startDayUtc: start.toISOString().slice(0, 10),
    endDayUtc: latestDay,
  };
}

export function App() {
  const init = useMemo(() => readInitialQuery(), []);
  const [example, setExample] = useState<Experience>(init.example);
  const [exampleVersion, setExampleVersion] = useState(init.exampleVersion);
  const [focus, setFocus] = useState(init.focus);
  const [lang, setLang] = useState<Lang>(init.lang);
  const [theme, setTheme] = useState<'light' | 'dark'>(init.theme);
  const [tab, setTab] = useState<Tab>(init.tab);
  const [platform, setPlatform] = useState<Platform>(init.platform);
  const [env, setEnv] = useState<EnvName>(init.env);
  const [appVersion, setAppVersion] = useState(init.appVersion);
  const [adapter, setAdapter] = useState<AdapterFilter>(init.adapter);
  const [scene, setScene] = useState(init.scene);
  const [deviceModel, setDeviceModel] = useState(init.deviceModel);
  const [osVersion, setOsVersion] = useState(init.osVersion);
  const [rangeDays, setRangeDays] = useState<0 | 7 | 14>(init.rangeDays);
  const [filtersOpen, setFiltersOpen] = useState(false);
  const [latestDay, setLatestDay] = useState<string | undefined>(undefined);

  const [releases, setReleases] = useState<ReleaseRecord[]>([]);
  const [dims, setDims] = useState<DimensionsResponse>({ devices: [], os_versions: [], scenes: DEFAULT_SCENES });
  const [health, setHealth] = useState<HealthResponse | null>(null);
  const [refreshTick, setRefreshTick] = useState(0);
  const [focusIssueFP, setFocusIssueFP] = useState<string | null>(init.issue);
  const [focusTraceTarget, setFocusTraceTarget] = useState<{ targetType: 'session_id' | 'user_hash' | 'install_hash'; hash: string } | null>(null);
  const [copiedLink, setCopiedLink] = useState(false);
  const [exporting, setExporting] = useState(false);

  useEffect(() => {
    document.documentElement.dataset.theme = theme;
    window.localStorage.setItem('caliper-theme', theme);
  }, [theme]);

  useEffect(() => {
    document.documentElement.lang = lang;
    window.localStorage.setItem('caliper-lang', lang);
  }, [lang]);

  function openIssueDetail(fingerprint: string) {
    setFocusIssueFP(fingerprint);
    setTab('stability');
  }

  function traceUserSession(targetType: 'session_id' | 'user_hash' | 'install_hash', hash: string) {
    setFocusTraceTarget({ targetType, hash });
    setTab('diagnostics');
  }

  useEffect(() => {
    if (tab !== 'stability') setFocusIssueFP(null);
  }, [tab]);

  function drillToScene(targetScene: string) {
    setScene(targetScene);
    setTab('fluency');
  }

  useEffect(() => {
    let active = true;
    api.health().then(h => { if (active) setHealth(h); }).catch(() => {});
    Promise.all([
      api.releases(platform, env, init.setup || undefined),
      api.dimensions(platform, env, init.setup || undefined).catch(() => ({ devices: [], os_versions: [], scenes: DEFAULT_SCENES })),
    ])
      .then(([res, dimRes]) => {
        if (!active) return;
        const list = res.releases ?? [];
        setReleases(list);
        setAppVersion(current => current && list.some(r => r.app_version === current) ? current : '');
        setDims({
          devices: dimRes.devices ?? [],
          os_versions: dimRes.os_versions ?? [],
          scenes: (dimRes.scenes?.length ?? 0) > 0 ? dimRes.scenes : DEFAULT_SCENES,
        });
        const maxMS = list.reduce((m, r) => Math.max(m, r.last_seen_ms || 0), 0);
        setLatestDay(maxMS > 0 ? new Date(maxMS).toISOString().slice(0, 10) : undefined);
      })
      .catch(() => { if (active) setReleases([]); });
    return () => { active = false; };
  }, [platform, env, refreshTick]);

  const versions = useMemo(() => Array.from(new Set(releases.map(r => r.app_version))).sort(), [releases]);

  const filters: GlobalFilters = useMemo(() => {
    const { startDayUtc, endDayUtc } = computeDateWindow(rangeDays, latestDay);
    return { appId: init.setup || undefined, platform, env, appVersion, adapter, scene, deviceModel, osVersion, rangeDays, startDayUtc, endDayUtc };
  }, [platform, env, appVersion, adapter, scene, deviceModel, osVersion, rangeDays, latestDay]);

  const navGroups: Array<{ label: string; items: Array<{ id: Tab; label: string; icon: string }> }> = [
    {
      label: t(lang, 'grpOverview'),
      items: [{ id: 'overview', label: t(lang, 'navOverview'), icon: '◈' },
        { id: 'impact', label: lang === 'zh' ? '业务体验与转化' : 'Action outcomes', icon: '◎' },
        { id: 'waste', label: lang === 'zh' ? '无效流量分析' : 'Wasted traffic', icon: '⇣' }],
    },
    {
      label: t(lang, 'grpStability'),
      items: [{ id: 'stability', label: t(lang, 'navStability'), icon: '△' }],
    },
    {
      label: t(lang, 'grpPerformance'),
      items: [{ id: 'fluency', label: t(lang, 'navFluency'), icon: '◷' }],
    },
    {
      label: t(lang, 'grpNetRes'),
      items: [{ id: 'resources', label: t(lang, 'navNetRes'), icon: '⇄' }, { id: 'power', label: t(lang, 'navPower'), icon: 'ϟ' }],
    },
    {
      label: t(lang, 'grpDiagGov'),
      items: [
        { id: 'diagnostics', label: t(lang, 'navDiagnostics'), icon: '✦' },
        { id: 'operations', label: t(lang, 'navOperations'), icon: '⚙' },
      ],
    },
  ];

  const hasActiveSubFilters = Boolean(appVersion || adapter || scene || deviceModel || osVersion || rangeDays !== 14 || env !== (init.setup ? 'dev' : 'prod'));

  const refreshAfterReceipt = useCallback(() => setRefreshTick(n => n + 1), []);

  function resetFilters() {
    setFocus(undefined);
    setEnv(init.setup ? 'dev' : 'prod');
    setAppVersion('');
    setAdapter('');
    setScene('');
    setDeviceModel('');
    setOsVersion('');
    setRangeDays(14);
    setFocusIssueFP(null);
  }

  const replay = !init.setup && env === 'prod' && (IS_DEMO_MODE || (
    releases.length > 0 && releases.every(r => r.app_id === 'dev.caliper.demo') &&
    demoVersions.every(v => versions.includes(v))
  ));
  const showPaths = replay && tab === 'overview' && !hasActiveSubFilters;

  const activeFocus = replay && focus && tab === exampleTarget(focus).tab && appVersion === exampleVersion && !adapter &&
    scene === exampleTarget(focus).scene && rangeDays === 14 && !deviceModel && !osVersion ? focus : undefined;

  useEffect(() => {
    const sp = new URLSearchParams();
    if (init.setup) sp.set('setup', init.setup);
    sp.set('tab', tab);
    if (showPaths) {
      sp.set('tour', example);
      if (exampleVersion !== '1.1.0') sp.set('sample', exampleVersion);
    }
    if (activeFocus) sp.set('focus', activeFocus);
    if (tab === 'stability' && focusIssueFP) sp.set('issue', focusIssueFP);
    sp.set('platform', platform);
    if (env !== 'prod' || init.setup) sp.set('env', env);
    if (appVersion) sp.set('version', appVersion);
    if (adapter) sp.set('adapter', adapter);
    if (scene) sp.set('scene', scene);
    if (deviceModel) sp.set('device', deviceModel);
    if (osVersion) sp.set('os', osVersion);
    if (rangeDays !== 14) sp.set('range', String(rangeDays));
    sp.set('lang', lang);
    if (theme === 'dark') sp.set('theme', 'dark');
    const qs = sp.toString();
    const basePath = window.location.pathname || '/';
    window.history.replaceState(null, '', qs ? `${basePath}?${qs}` : basePath);
  }, [tab, platform, env, appVersion, adapter, scene, deviceModel, osVersion, rangeDays, lang, theme, focusIssueFP, showPaths, example, exampleVersion, activeFocus]);

  function inspectExample() {
    setFocus(example);
    setAppVersion(exampleVersion);
    setScene(exampleTarget(example).scene);
    setFiltersOpen(false);
    setTab(exampleTarget(example).tab);
    window.scrollTo(0, 0);
  }

  function launchScenario(scenario?: Scenario) {
    const target = scenarioTarget(scenario ?? null, platform);
    resetFilters();
    setFiltersOpen(false);
    setTab(target?.tab ?? 'overview');
    setAdapter(target?.adapter ?? '');
    setAppVersion(target?.version ?? '');
    setFocusIssueFP(target?.issue ?? null);
    window.scrollTo(0, 0);
  }

  function copyShareLink() {
    navigator.clipboard?.writeText(window.location.href).then(() => {
      setCopiedLink(true);
      setTimeout(() => setCopiedLink(false), 1800);
    }).catch(() => {});
  }

  async function exportDiagnosticSnapshot() {
    setExporting(true);
    try {
      const [overview, trends, journeys, sourceHealth, power] = await Promise.all([
        api.overview(filters),
        api.timeseries(filters),
        api.customJourneys(filters),
        api.sourceHealth(filters),
        api.power(filters),
      ]);
      const bundle = {
        exported_at: new Date().toISOString(),
        filters,
        source_health: sourceHealth,
        power,
        overview,
        daily_trends: trends.points,
        custom_journeys: journeys.journeys,
      };
      const blob = new Blob([JSON.stringify(bundle, null, 2)], { type: 'application/json' });
      const url = URL.createObjectURL(blob);
      const a = document.createElement('a');
      a.href = url;
      a.download = `caliper-report-${filters.platform}-${filters.appVersion || 'all'}-${new Date().toISOString().slice(0, 10)}.json`;
      a.click();
      URL.revokeObjectURL(url);
    } finally {
      setExporting(false);
    }
  }

  return (
    <div className="app-frame">
      <header className="global-header">
        <div className="header-left">
          <div className="brand-lockup">
            <div className="brand-mark">C</div>
            <div>
              <div className="brand-name">Caliper APM</div>
            </div>
          </div>
          <span className="brand-divider" />
          <div className="app-pill">
            <strong>{init.setup || releases[0]?.app_id || '—'}</strong>
            <span style={{ color: '#86909c' }}>{t(lang, 'appSub')}</span>
          </div>
          <div className="platform-pills" role="group" aria-label="Platform">
            <button
              className={platform === 'android' ? 'active' : ''}
              onClick={() => { setPlatform('android'); setFocusIssueFP(null); setDeviceModel(''); setOsVersion(''); }}
            >
              Android
            </button>
            <button
              className={platform === 'ios' ? 'active' : ''}
              onClick={() => { setPlatform('ios'); setFocusIssueFP(null); setDeviceModel(''); setOsVersion(''); }}
            >
              iOS
            </button>
          </div>
        </div>

        <div className="header-right">
          <div className="header-stat">
            <span className="health-dot" />
            <span>
              {health
                ? `${health.storage.total_events.toLocaleString('en-US')} ${t(lang, 'liveEventsUnit')}`
                : 'Connecting…'}
            </span>
          </div>
          <span className="brand-divider" />
          <button
            className="lang-btn"
            title={theme === 'dark' ? 'Switch to Light Mode' : 'Switch to Dark Mode'}
            onClick={() => setTheme(th => (th === 'dark' ? 'light' : 'dark'))}
          >
            {theme === 'dark' ? '☀' : '☾'}
          </button>
          <select
            className="lang-select"
            aria-label="Language"
            value={lang}
            onChange={e => setLang(e.target.value as Lang)}
          >
            {SUPPORTED_LANGS.map(item => (
              <option key={item.code} value={item.code}>{item.label}</option>
            ))}
          </select>
        </div>
      </header>

      {IS_DEMO_MODE && (
        <div className="demo-banner" role="status">
          <div className="demo-banner-left">
            <span className="demo-banner-badge">{t(lang, 'demoBannerBadge')}</span>
            {showPaths ? <span>{t(lang, 'demoBannerText')}</span> :
              <button className="demo-back" onClick={() => launchScenario()}>← {t(lang, 'allExamples')}</button>}
          </div>
          <a
            className="demo-banner-cta"
            href={`https://github.com/caliper-apm/caliper/blob/main/docs/first-event${lang === 'zh' ? '.zh-CN' : ''}.md`}
            target="_blank"
            rel="noopener noreferrer"
          >
            {t(lang, 'demoBannerCta')}
          </a>
        </div>
      )}

      <div className="workspace-body">
        <aside className="sidebar">
          {navGroups.map(group => (
            <div key={group.label}>
              <div className="nav-group-label">{group.label}</div>
              <nav className="nav-list" aria-label={group.label}>
                {group.items.map(item => (
                  <button
                    key={item.id}
                    className={`nav-item ${tab === item.id ? 'active' : ''}`}
                    onClick={() => { setFocusIssueFP(null); setFocus(undefined); setTab(item.id); }}
                  >
                    <span className="nav-icon" aria-hidden="true">{item.icon}</span>
                    <span>{item.label}</span>
                  </button>
                ))}
              </nav>
            </div>
          ))}

          <div className="sidebar-engine">
            <div style={{ fontWeight: 600, color: 'var(--text)' }}>Zero-Lie Engine</div>
            <div className="mono">{health?.storage.engine ?? 'caliper-server'}</div>
            <div style={{ color: 'var(--muted)' }}>
              {releases.length} {t(lang, 'releasesRealData')}
            </div>
          </div>
        </aside>

        <div className="main-col">
          <button className="compact-filters" type="button" aria-expanded={filtersOpen}
            aria-controls="global-filters" onClick={() => setFiltersOpen(open => !open)}>
            <span>{t(lang, 'filters')} {hasActiveSubFilters && '•'}</span>
            <span>{env} · {t(lang, rangeDays === 7 ? 'range7d' : rangeDays === 14 ? 'range14d' : 'rangeAll')} {filtersOpen ? '▴' : '▾'}</span>
          </button>
          <div className="filter-bar" id="global-filters">
            <div className="filter-group">
              <div className="segmented" role="group" aria-label={t(lang, 'filterRange')}>
                <button className={rangeDays === 7 ? 'active' : ''} onClick={() => setRangeDays(7)}>{t(lang, 'range7d')}</button>
                <button className={rangeDays === 14 ? 'active' : ''} onClick={() => setRangeDays(14)}>{t(lang, 'range14d')}</button>
                <button className={rangeDays === 0 ? 'active' : ''} onClick={() => setRangeDays(0)}>{t(lang, 'rangeAll')}</button>
              </div>

              <label className="filter-chip">
                <span>{t(lang, 'filterEnv')}</span>
                <select disabled={IS_DEMO_MODE} value={env} onChange={e => setEnv(e.target.value as EnvName)}>
                  <option value="prod">prod</option>
                  <option value="staging">staging</option>
                  <option value="dev">dev</option>
                </select>
              </label>

              <label className="filter-chip">
                <span>{t(lang, 'filterVersion')}</span>
                <select value={appVersion} onChange={e => setAppVersion(e.target.value)}>
                  <option value="">{t(lang, 'allVersions')}</option>
                  {versions.map(v => <option key={v} value={v}>v{v}</option>)}
                </select>
              </label>

              <label className="filter-chip">
                <span>{t(lang, 'filterDevice')}</span>
                <select value={deviceModel} onChange={e => setDeviceModel(e.target.value)}>
                  <option value="">{t(lang, 'allDevices')}</option>
                  {dims.devices.map(d => <option key={d} value={d}>{d}</option>)}
                </select>
              </label>

              <label className="filter-chip">
                <span>{t(lang, 'filterOS')}</span>
                <select value={osVersion} onChange={e => setOsVersion(e.target.value)}>
                  <option value="">{t(lang, 'allOS')}</option>
                  {dims.os_versions.map(o => <option key={o} value={o}>{o}</option>)}
                </select>
              </label>

              <label className="filter-chip">
                <span>{t(lang, 'filterAdapter')}</span>
                <select value={adapter} onChange={e => setAdapter(e.target.value as AdapterFilter)}>
                  <option value="">{t(lang, 'adapterAll')}</option>
                  <option value="native">{t(lang, 'adapterNative')}</option>
                  <option value="react-native">{t(lang, 'adapterRN')}</option>
                  <option value="flutter">{t(lang, 'adapterFlutter')}</option>
                </select>
              </label>

              <label className="filter-chip">
                <span>{t(lang, 'filterScene')}</span>
                <select value={scene} onChange={e => setScene(e.target.value)}>
                  <option value="">{t(lang, 'allScenes')}</option>
                  {dims.scenes.map(s => <option key={s} value={s}>{s}</option>)}
                </select>
              </label>
            </div>

            <div className="filter-group">
              {hasActiveSubFilters && (
                <button className="btn ghost" onClick={resetFilters}>{t(lang, 'reset')}</button>
              )}
              <button className="btn" onClick={copyShareLink}>
                {copiedLink ? t(lang, 'copiedLink') : t(lang, 'shareView')}
              </button>
              <button className="btn" disabled={exporting} onClick={exportDiagnosticSnapshot}>
                {exporting ? '…' : t(lang, 'exportJson')}
              </button>
              <button className="btn" onClick={() => setRefreshTick(n => n + 1)}>{t(lang, 'refresh')}</button>
            </div>
          </div>

          <main className="content">
            {showPaths && <div className="impact-invite">
              <strong>{lang === 'zh' ? '视频预取拖慢了首帧吗？' : 'Does prefetch delay playback?'}</strong>
              {(['impact', 'waste'] as const).map(k => <button type="button" key={k} onClick={() => {
                setFocus(undefined); setAppVersion('1.1.0'); setTab(k);
              }}>{k === 'impact' ? (lang === 'zh' ? '比较按时播放率' : 'Compare on-time playback') : (lang === 'zh' ? '查找未播放的下载' : 'Find unused downloads')} ↗</button>)}
            </div>}
            {showPaths && <PerformanceExamples key={platform + example} filters={filters} lang={lang} refreshTick={refreshTick}
              example={example} version={exampleVersion} onVersion={setExampleVersion}
              onExample={key => {
                if (key !== example) setExampleVersion('1.1.0');
                setExample(key);
              }}
              onInspect={inspectExample} onScenario={launchScenario} />}
            {replay && !showPaths && !IS_DEMO_MODE && <button className="demo-back" onClick={() => launchScenario()}>← {t(lang, 'allExamples')}</button>}
            {init.setup && <FirstEvent key={'receipt-' + platform + env} app={init.setup} platform={platform} lang={lang}
              dev={env === 'dev'} onDev={resetFilters} onReceipt={refreshAfterReceipt} refresh={refreshTick}
              onPolicy={() => {
                setTab('operations');
                requestAnimationFrame(() => document.getElementById('sampling-policy')?.scrollIntoView({ block: 'center' }));
              }}
              onInspect={tab === 'fluency' && !hasActiveSubFilters ? undefined : () => {
                resetFilters();
                setTab('fluency');
              }} />}
            {tab === 'overview' && (
              <OverviewPage key={platform + env}
                filters={filters}
                releases={releases}
                refreshTick={refreshTick}
                lang={lang}
                onOpenIssue={openIssueDetail}
                onDrillScene={drillToScene}
              />
            )}
            {tab === 'stability' && (
              <StabilityPage key={JSON.stringify(filters)}
                filters={filters}
                releases={releases}
                refreshTick={refreshTick}
                lang={lang}
                initialFingerprint={focusIssueFP}
                onClearInitialFingerprint={() => setFocusIssueFP(null)}
                onTraceUser={traceUserSession}
                onMutated={() => setRefreshTick(n => n + 1)}
              />
            )}
            {tab === 'fluency' && (
              <FluencyPage key={JSON.stringify(filters)} focus={activeFocus} filters={filters} refreshTick={refreshTick} lang={lang} />
            )}
            {(tab === 'impact' || tab === 'waste') && <ImpactPage key={JSON.stringify(filters)} filters={filters} lang={lang}
              versions={versions} refreshTick={refreshTick} waste={tab === 'waste'} switchTab={setTab} />}
            {tab === 'power' && <PowerPage background={activeFocus === 'power' || activeFocus === 'mcp'} key={JSON.stringify(filters)} filters={filters} lang={lang} refreshTick={refreshTick} />}
            {tab === 'resources' && (
              <ResourcesNetworkPage
                filters={filters}
                refreshTick={refreshTick}
                lang={lang}
                onTraceUser={traceUserSession}
              />
            )}
            {tab === 'diagnostics' && (
              <DiagnosticsPage focus={activeFocus}
                filters={filters}
                releases={releases}
                refreshTick={refreshTick}
                lang={lang}
                initialTarget={focusTraceTarget}
                onClearInitialTarget={() => setFocusTraceTarget(null)}
                onMutated={() => setRefreshTick(n => n + 1)}
              />
            )}
            {tab === 'operations' && (
              <OperationsPage
                filters={filters}
                releases={releases}
                refreshTick={refreshTick}
                lang={lang}
                onMutated={() => setRefreshTick(n => n + 1)}
              />
            )}
          </main>
        </div>
      </div>
    </div>
  );
}
