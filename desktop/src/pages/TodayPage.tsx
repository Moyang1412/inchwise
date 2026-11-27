import { useEffect, useMemo, useRef, useState } from 'react';
import {
  checkLocalEnvironment,
  refreshAllAccounts,
  subscribeRefreshProgress,
  type GatewayRefreshProgressEvent,
  type LocalEnvironmentReportDto,
} from '../api';
import {
  buildPublishedWorks,
  computeFollowerInsights,
  computeFollowerMilestone,
  computeFollowerTrend,
  computeSystemHealth,
  formatHeaderDate,
  formatHeroFollowers,
  formatMonthDay,
  getLocalTodayDay,
} from '../domain/followerTrends';
import {
  FollowerGrowthChart,
  FollowerInsightsCard,
  FollowerMilestoneBar,
  PlatformCardGrid,
  RecentWorksGrid,
  SystemHealthBar,
} from '../components/today';
import {
  DeltaBadge,
  KeySetupPrompt,
  LineArtEmptyState,
  SketchButton,
  SketchCard,
  formatCompactNumber,
  normalizePlatformName,
} from '../components/sketchbook';
import { useNavigation } from '../state/navigation';
import { useUiPreferences } from '../state/preferences';
import { useWorkspace } from '../state/workspace';

const API_SUPPORTED_PLATFORMS = new Set([
  'B站',
  '小红书',
  '抖音',
  '视频号',
  'YouTube',
  'TikTok',
]);

let cachedEnvReport: LocalEnvironmentReportDto | null = null;

export function resetTodayEnvCacheForTest(): void {
  cachedEnvReport = null;
}

export function TodayPage() {
  const { snapshot, loading, isTauri, refreshSnapshot } = useWorkspace();
  const { navigateTo } = useNavigation();
  const { preferences, updatePreferences, toggleHiddenPlatform } = useUiPreferences();

  const [todayDay, setTodayDay] = useState<string>(() => getLocalTodayDay());
  const [headerDateText, setHeaderDateText] = useState<string>(() => formatHeaderDate());
  const [envReport, setEnvReport] = useState<LocalEnvironmentReportDto | null>(cachedEnvReport);
  const [hoveredPlatform, setHoveredPlatform] = useState<string | null>(null);
  const [pinnedPlatform, setPinnedPlatform] = useState<string | null>(null);

  const [refreshing, setRefreshing] = useState(false);
  const [refreshProgress, setRefreshProgress] = useState<GatewayRefreshProgressEvent | null>(
    null,
  );
  const [refreshSummary, setRefreshSummary] = useState<string | null>(null);
  const [refreshErrors, setRefreshErrors] = useState<string[]>([]);
  const mountedRef = useRef(true);

  useEffect(() => {
    mountedRef.current = true;
    const syncDate = () => {
      const nextDay = getLocalTodayDay();
      setTodayDay((prev) => (prev === nextDay ? prev : nextDay));
      setHeaderDateText(formatHeaderDate());
    };
    window.addEventListener('focus', syncDate);
    const timer = window.setInterval(syncDate, 60_000);
    return () => {
      mountedRef.current = false;
      window.removeEventListener('focus', syncDate);
      window.clearInterval(timer);
    };
  }, []);

  useEffect(() => {
    if (cachedEnvReport) return;
    let cancelled = false;
    void checkLocalEnvironment()
      .then((report) => {
        cachedEnvReport = report;
        if (!cancelled && mountedRef.current) {
          setEnvReport(report);
        }
      })
      .catch(() => {
        // Non-blocking in Today view
      });
    return () => {
      cancelled = true;
    };
  }, []);

  const creds = snapshot?.credentialsStatus;
  const gatewayConfigured = Boolean(creds?.monid.configured || creds?.tikhub.configured);
  const accounts = snapshot?.accounts ?? [];
  const bindings = snapshot?.platformBindings ?? {};

  const eligibleBoundAccounts = useMemo(
    () =>
      accounts.filter((a) => {
        const plat = normalizePlatformName(a.platform);
        return a.enabled && Boolean(bindings[a.id]) && API_SUPPORTED_PLATFORMS.has(plat);
      }),
    [accounts, bindings],
  );

  const works = useMemo(() => buildPublishedWorks(snapshot), [snapshot]);

  const trend = useMemo(
    () =>
      computeFollowerTrend(snapshot, {
        days: preferences.todayPeriodDays,
        brand: preferences.todayChartBrand,
        platform: preferences.todayChartPlatform,
        hiddenPlatforms: preferences.hiddenPlatforms,
        today: todayDay,
      }),
    [
      snapshot,
      preferences.todayPeriodDays,
      preferences.todayChartBrand,
      preferences.todayChartPlatform,
      preferences.hiddenPlatforms,
      todayDay,
    ],
  );

  const trend90 = useMemo(
    () =>
      computeFollowerTrend(snapshot, {
        days: 90,
        brand: preferences.todayChartBrand,
        platform: preferences.todayChartPlatform,
        hiddenPlatforms: preferences.hiddenPlatforms,
        today: todayDay,
      }),
    [
      snapshot,
      preferences.todayChartBrand,
      preferences.todayChartPlatform,
      preferences.hiddenPlatforms,
      todayDay,
    ],
  );

  const trend7 = useMemo(
    () =>
      computeFollowerTrend(snapshot, {
        days: 7,
        brand: preferences.todayChartBrand,
        platform: preferences.todayChartPlatform,
        hiddenPlatforms: preferences.hiddenPlatforms,
        today: todayDay,
      }),
    [
      snapshot,
      preferences.todayChartBrand,
      preferences.todayChartPlatform,
      preferences.hiddenPlatforms,
      todayDay,
    ],
  );

  // Auto-reset persisted filters if brands < 2 or selected platform is no longer visible
  useEffect(() => {
    if (!snapshot) return;
    if (preferences.todayChartBrand && trend.availableBrands.length < 2) {
      updatePreferences({ todayChartBrand: null });
    } else if (
      preferences.todayChartBrand &&
      !trend.availableBrands.includes(preferences.todayChartBrand)
    ) {
      updatePreferences({ todayChartBrand: null });
    }
    if (
      preferences.todayChartPlatform &&
      !trend.visiblePlatforms.includes(normalizePlatformName(preferences.todayChartPlatform))
    ) {
      updatePreferences({ todayChartPlatform: null });
    }
  }, [
    snapshot,
    preferences.todayChartBrand,
    preferences.todayChartPlatform,
    trend.availableBrands,
    trend.visiblePlatforms,
    updatePreferences,
  ]);

  const milestone = useMemo(() => computeFollowerMilestone(trend90), [trend90]);
  const insights = useMemo(() => computeFollowerInsights(trend7, works), [trend7, works]);
  const healthSignals = useMemo(
    () => computeSystemHealth(snapshot, envReport, todayDay),
    [snapshot, envReport, todayDay],
  );

  // Single-line trend insight
  const singleLineInsight = useMemo(() => {
    const parts: string[] = [];

    let bestAcc: { platform: string; name: string; gain: number } | null = null;
    for (const s of trend.platformSeries) {
      for (const acc of s.accounts) {
        if (acc.periodDelta !== null && acc.periodDelta > 0) {
          if (!bestAcc || acc.periodDelta > bestAcc.gain) {
            bestAcc = {
              platform: s.platform,
              name: acc.account.displayName,
              gain: acc.periodDelta,
            };
          }
        }
      }
    }
    if (bestAcc) {
      parts.push(
        `涨得最多：${bestAcc.platform} · ${bestAcc.name} +${formatCompactNumber(bestAcc.gain)}`,
      );
    }

    const scopedIds = new Set(trend.filteredAccounts.map((a) => a.id));
    const dateSet = new Set(trend.displayedDates);
    let bestWork: { title: string; views: number } | null = null;
    for (const w of works) {
      if (
        scopedIds.has(w.accountId) &&
        w.publishedDay &&
        dateSet.has(w.publishedDay) &&
        w.views !== null &&
        w.views > 0
      ) {
        if (!bestWork || w.views > bestWork.views) {
          bestWork = { title: w.title, views: w.views };
        }
      }
    }
    if (bestWork) {
      const shortTitle =
        bestWork.title.length > 16 ? `${bestWork.title.slice(0, 16)}…` : bestWork.title;
      parts.push(`播放最高：「${shortTitle}」${formatCompactNumber(bestWork.views)}`);
    }

    if (parts.length > 0) {
      return parts.join('　·　');
    }
    const hasAnySeries = trend.platformSeries.some(
      (s) => s.periodDelta !== null || s.rangeGain !== null,
    );
    return hasAnySeries
      ? '这段时间粉丝没有明显变化'
      : '再记录一天，就能看到每个平台涨了多少';
  }, [trend, works]);

  const handleRefreshAll = async () => {
    if (refreshing || !gatewayConfigured || eligibleBoundAccounts.length === 0) return;
    setRefreshing(true);
    setRefreshSummary(null);
    setRefreshErrors([]);
    setRefreshProgress(null);

    let unlisten: (() => void) | undefined;
    try {
      unlisten = await subscribeRefreshProgress((ev) => {
        if (mountedRef.current) {
          setRefreshProgress(ev);
        }
      });
      const res = await refreshAllAccounts();
      if (!mountedRef.current) return;
      const errEntries = Object.entries(res.errors ?? {}).map(
        ([accId, msg]) => `${accId}: ${msg}`,
      );
      setRefreshErrors(errEntries);
      setRefreshSummary(
        errEntries.length > 0
          ? `已更新 ${res.updatedCount} 个账号，${errEntries.length} 个账号刷新异常`
          : `已同步 ${res.updatedCount} 个账号的最新粉丝与作品`,
      );
      await refreshSnapshot();
    } catch (err) {
      if (mountedRef.current) {
        setRefreshErrors([err instanceof Error ? err.message : String(err)]);
      }
    } finally {
      unlisten?.();
      if (mountedRef.current) {
        setRefreshing(false);
        setRefreshProgress(null);
      }
    }
  };

  const heroPeriodDelta = trend.periodDelta ?? trend.rangeGain?.value ?? null;
  const heroPeriodPrefix =
    trend.periodDelta !== null
      ? `近 ${preferences.todayPeriodDays} 天 `
      : trend.rangeGain
        ? `自 ${formatMonthDay(trend.rangeGain.fromDay)} `
        : `近 ${preferences.todayPeriodDays} 天 `;

  const highlightedPlatform =
    hoveredPlatform ?? pinnedPlatform ?? preferences.todayChartPlatform ?? null;

  return (
    <section
      aria-labelledby="today-page-title"
      style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}
    >
      {/* Header & DateLine + SystemHealthBar */}
      <header className="sketch-page-header">
        <div>
          <h1 id="today-page-title" className="sketch-page-title">
            今天
          </h1>
          <div
            style={{
              display: 'flex',
              flexWrap: 'wrap',
              alignItems: 'center',
              gap: '10px',
              marginTop: '4px',
            }}
          >
            <span
              style={{ fontSize: '13px', fontWeight: 500, color: 'var(--sketch-ink-muted)' }}
              data-testid="today-date-label"
            >
              {headerDateText}
            </span>
            <SystemHealthBar signals={healthSignals} onNavigate={navigateTo} />
          </div>
          <p className="sketch-page-subtitle" data-testid="runtime-status">
            {isTauri
              ? `Tauri 原生宿主已连接 · state.json v2 (rev ${snapshot?.revision ?? 0})`
              : '当前处于独立 Web 预览环境（内存模拟工作区），未连接 Tauri 原生宿主。'}
          </p>
        </div>

        <div style={{ display: 'flex', gap: '8px', alignItems: 'center', flexWrap: 'wrap' }}>
          <SketchButton
            variant="primaryInk"
            size="sm"
            onClick={() => void handleRefreshAll()}
            disabled={
              refreshing || !gatewayConfigured || eligibleBoundAccounts.length === 0
            }
            title={
              !gatewayConfigured
                ? '请先配置 Monid 或 TikHub 密钥'
                : eligibleBoundAccounts.length === 0
                  ? '暂无已绑定且启用网关同步的账号'
                  : '同步全部已绑定账号的粉丝与近期作品'
            }
            data-testid="today-refresh-all-btn"
          >
            {refreshing ? '刷新中…' : '一键刷新'}
          </SketchButton>
          <SketchButton
            variant="quiet"
            size="sm"
            onClick={() => void refreshSnapshot()}
            disabled={loading || refreshing}
          >
            {loading ? '同步中…' : '重载快照'}
          </SketchButton>
        </div>
      </header>

      {/* Gateway key prompt if unconfigured */}
      {!gatewayConfigured ? <KeySetupPrompt kind="gateway" variant="banner" /> : null}

      {/* Refresh Progress & Partial Errors */}
      {refreshProgress ? (
        <div
          className="sketch-banner sketch-banner--info"
          role="status"
          data-testid="today-refresh-progress"
        >
          <div className="sketch-banner-body">
            <p className="sketch-banner-title">正在同步：{refreshProgress.message}</p>
            <p className="sketch-banner-desc">
              进度 {refreshProgress.done} / {refreshProgress.total}
            </p>
          </div>
        </div>
      ) : null}

      {refreshSummary ? (
        <div
          className={`sketch-feedback ${
            refreshErrors.length > 0 ? 'sketch-feedback--error' : 'sketch-feedback--ok'
          }`}
          role="status"
          data-testid="today-refresh-summary"
        >
          <div>{refreshSummary}</div>
          {refreshErrors.map((errText, idx) => (
            <div key={idx} style={{ fontSize: '11px', marginTop: '4px' }}>
              · {errText}
            </div>
          ))}
        </div>
      ) : null}

      {accounts.length === 0 ? (
        <SketchCard variant="raised" data-testid="today-empty-slot">
          <LineArtEmptyState
            art="day"
            title="今天还没有监控账号"
            subtitle="在「账号」页添加品牌与平台账号，或配置 Monid / TikHub 密钥自动采集每日粉丝与作品表现。"
            action={{
              label: '前往账号页',
              onClick: () => navigateTo({ tab: 'accounts' }),
              prominent: true,
            }}
          />
        </SketchCard>
      ) : (
        <>
        <div
          style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}
          data-testid="today-follower-dashboard"
        >
          {/* FollowerDashboard Card */}
          <SketchCard
            variant="raised"
            style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}
          >
            {/* Hero Totals & Filters */}
            <div className="sketch-today-hero">
              <div style={{ display: 'flex', flexDirection: 'column', gap: '6px' }}>
                <div
                  style={{
                    display: 'flex',
                    alignItems: 'center',
                    gap: '8px',
                    flexWrap: 'wrap',
                    fontSize: '12px',
                    color: 'var(--sketch-ink-muted)',
                  }}
                >
                  <span>全平台总粉丝</span>
                  {trend.laggingAccounts.length > 0 ? (
                    <span
                      style={{ color: 'var(--sketch-warning-amber)' }}
                      title={trend.laggingAccounts
                        .map(
                          (item) =>
                            `${item.account.brand}·${item.account.displayName}（${item.latestDate}）`,
                        )
                        .join('、')}
                      data-testid="lagging-accounts-hint"
                    >
                      · {trend.laggingAccounts.length} 个账号还是{' '}
                      {formatMonthDay(trend.laggingAccounts[0].latestDate)} 的数
                    </span>
                  ) : null}
                </div>

                <div
                  style={{
                    display: 'flex',
                    alignItems: 'baseline',
                    flexWrap: 'wrap',
                    gap: '10px',
                  }}
                >
                  <span
                    className="sketch-follower-total tabular-nums"
                    data-testid="today-hero-total"
                  >
                    {formatHeroFollowers(trend.currentFollowers)}
                  </span>
                  <DeltaBadge
                    delta={heroPeriodDelta}
                    prefix={heroPeriodPrefix}
                    variant="hatched"
                    size="md"
                  />
                  {trend.todayDelta !== null ? (
                    <DeltaBadge
                      delta={trend.todayDelta}
                      prefix="今天 "
                      variant="pill"
                      size="md"
                    />
                  ) : null}
                </div>

                <FollowerMilestoneBar milestone={milestone} />
              </div>

              {/* Filter & Chart Controls */}
              <div
                style={{
                  display: 'flex',
                  flexWrap: 'wrap',
                  alignItems: 'center',
                  gap: '8px',
                }}
              >
                {trend.availableBrands.length >= 2 ? (
                  <select
                    className="sketch-select"
                    aria-label="筛选品牌"
                    value={preferences.todayChartBrand ?? ''}
                    onChange={(e) =>
                      updatePreferences({
                        todayChartBrand: e.target.value || null,
                      })
                    }
                    data-testid="today-brand-filter"
                  >
                    <option value="">全部账号</option>
                    {trend.availableBrands.map((brand) => (
                      <option key={brand} value={brand}>
                        {brand}
                      </option>
                    ))}
                  </select>
                ) : null}

                {trend.visiblePlatforms.length >= 2 ? (
                  <select
                    className="sketch-select"
                    aria-label="筛选平台"
                    value={preferences.todayChartPlatform ?? ''}
                    onChange={(e) => {
                      const val = e.target.value || null;
                      setPinnedPlatform(val);
                      updatePreferences({ todayChartPlatform: val });
                    }}
                    data-testid="today-platform-filter"
                  >
                    <option value="">全平台</option>
                    {trend.visiblePlatforms.map((plat) => (
                      <option key={plat} value={plat}>
                        {plat}
                      </option>
                    ))}
                  </select>
                ) : null}

                <div
                  className="sketch-segmented-group"
                  role="group"
                  aria-label="图表模式"
                >
                  <button
                    type="button"
                    className="sketch-segmented-btn"
                    aria-pressed={preferences.todayChartMode === 'gain'}
                    onClick={() => updatePreferences({ todayChartMode: 'gain' })}
                    data-testid="chart-mode-gain"
                  >
                    增量
                  </button>
                  <button
                    type="button"
                    className="sketch-segmented-btn"
                    aria-pressed={preferences.todayChartMode === 'total'}
                    onClick={() => updatePreferences({ todayChartMode: 'total' })}
                    data-testid="chart-mode-total"
                  >
                    总量
                  </button>
                </div>

                <div
                  className="sketch-segmented-group"
                  role="group"
                  aria-label="时间窗口"
                >
                  {([7, 30, 90] as const).map((days) => (
                    <button
                      key={days}
                      type="button"
                      className="sketch-segmented-btn"
                      aria-pressed={preferences.todayPeriodDays === days}
                      onClick={() => updatePreferences({ todayPeriodDays: days })}
                      data-testid={`chart-period-${days}`}
                    >
                      {days} 天
                    </button>
                  ))}
                </div>
              </div>
            </div>

            {/* Single-line trend insight */}
            <div
              style={{
                fontSize: '12px',
                color: 'var(--sketch-ink-muted)',
                padding: '6px 10px',
                borderRadius: '6px',
                backgroundColor: 'var(--sketch-subtle-paper)',
              }}
              data-testid="today-single-line-insight"
            >
              {singleLineInsight}
            </div>

            {/* SVG Growth Chart */}
            <FollowerGrowthChart
              trend={trend}
              mode={preferences.todayChartMode}
              works={works}
              highlightedPlatform={highlightedPlatform}
              onSelectWork={(work) =>
                navigateTo({
                  tab: 'review',
                  selectedAccountId: work.accountId,
                  selectedWorkId: work.id,
                })
              }
            />
          </SketchCard>

          {/* Platform Card Grid + Peek Popover + Hidden Summary */}
          <PlatformCardGrid
            seriesList={trend.platformSeries}
            hiddenPlatforms={preferences.hiddenPlatforms}
            todayDay={todayDay}
            periodDays={preferences.todayPeriodDays}
            works={works}
            bindings={bindings}
            pinnedPlatform={pinnedPlatform}
            onPinPlatform={setPinnedPlatform}
            onHoverPlatform={setHoveredPlatform}
            onHidePlatform={(platform) => toggleHiddenPlatform(platform)}
            onShowAllHidden={() => updatePreferences({ hiddenPlatforms: [] })}
            onNavigate={navigateTo}
            onAfterRefresh={refreshSnapshot}
          />
        </div>

          {/* 7-day Insights Card */}
          <FollowerInsightsCard insights={insights} />

          {/* Recent Works Section */}
          <RecentWorksGrid
            works={works}
            todayDay={todayDay}
            hasBoundAccounts={eligibleBoundAccounts.length > 0}
            refreshing={refreshing}
            onRefresh={() => void handleRefreshAll()}
            onNavigate={navigateTo}
          />
        </>
      )}
    </section>
  );
}
