import type {
  AccountDto,
  AccountSnapshotDto,
  LocalEnvironmentReportDto,
  WorkspaceSnapshotDto,
} from '../api';
import type { NavigationTarget } from '../state/navigation';
import {
  ALL_SUPPORTED_PLATFORMS,
  formatCompactNumber,
  normalizePlatformName,
} from '../components/sketchbook';

export interface PublishedWorkItem {
  id: string;
  accountId: string;
  brand: string;
  platform: string;
  accountName: string;
  title: string;
  url: string | null;
  publishedAt: string | null;
  publishedDay: string | null;
  fetchedAt: string | null;
  views: number | null;
  likes: number | null;
  comments: number | null;
  shares: number | null;
  collects: number | null;
  coverUrl: string | null;
  pageIndex: number | null;
}

export interface LaggingAccountInfo {
  account: AccountDto;
  latestDate: string;
}

export interface AccountTrendSummary {
  account: AccountDto;
  latestFollowers: number | null;
  latestDate: string | null;
  latestCapturedAt: string | null;
  todayDelta: number | null;
  periodDelta: number | null;
  isLagging: boolean;
  sparkline30: Array<number | null>;
  dailyDeltas30: Array<number | null>;
}

export interface PlatformTrendSeries {
  platform: string;
  accounts: AccountTrendSummary[];
  currentFollowers: number | null;
  latestDate: string | null;
  latestCapturedAt: string | null;
  baselineFollowers: number | null;
  points: Array<number | null>;
  dailyDeltas: Array<number | null>;
  periodDelta: number | null;
  rangeGain: { value: number; fromDay: string } | null;
  todayDelta: number | null;
}

export interface ContinuousDayMeta {
  exact: boolean;
  carriedPlatforms: string[];
  anchoredPlatforms: string[];
}

export interface FollowerTrendResult {
  days: 7 | 30 | 90;
  today: string;
  displayedDates: string[];
  availableBrands: string[];
  allPlatformsInBrand: string[];
  visiblePlatforms: string[];
  filteredAccounts: AccountDto[];
  currentFollowers: number | null;
  baselineTotal: number | null;
  allTotals: Array<number | null>;
  allDailyDeltas: Array<number | null>;
  continuousTotals: Array<number | null>;
  continuousDailyDeltas: Array<number | null>;
  continuousDayMeta: ContinuousDayMeta[];
  continuousPeriodDelta: number | null;
  continuousRangeGain: { value: number; fromDay: string } | null;
  continuousTodayDelta: number | null;
  periodDelta: number | null;
  rangeGain: { value: number; fromDay: string } | null;
  todayDelta: number | null;
  platformSeries: PlatformTrendSeries[];
  laggingAccounts: LaggingAccountInfo[];
  lateStartNote: string | null;
}

export interface FollowerMilestone {
  current: number;
  previous: number;
  target: number;
  step: number;
  remaining: number;
  progress: number;
  etaDays: number | null;
  streak: number;
  crossedOn: string | null;
}

export interface FollowerInsightItem {
  id: 'growth' | 'publishDay' | 'views' | 'engagement';
  tag: string;
  tone: 'green' | 'amber' | 'blue' | 'purple';
  prefix: string;
  highlight: string;
  suffix: string;
}

export interface SystemHealthSignal {
  id: 'followers' | 'gateway' | 'sidecar' | 'pending';
  label: string;
  level: 'ok' | 'attention' | 'off';
  detail: string;
  tooltip: string;
  target: NavigationTarget;
}

// ── Date Helpers ──────────────────────────────────────────────────────

export function getLocalTodayDay(now: Date = new Date()): string {
  const y = now.getFullYear();
  const m = String(now.getMonth() + 1).padStart(2, '0');
  const d = String(now.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

export function addDaysToCivilDay(day: string, offsetDays: number): string {
  const parts = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day);
  if (!parts) return day;
  const dt = new Date(
    Date.UTC(Number(parts[1]), Number(parts[2]) - 1, Number(parts[3]) + offsetDays),
  );
  const y = dt.getUTCFullYear();
  const m = String(dt.getUTCMonth() + 1).padStart(2, '0');
  const d = String(dt.getUTCDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

export function formatMonthDay(day: string): string {
  const parts = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day);
  if (!parts) return day;
  return `${Number(parts[2])}月${Number(parts[3])}日`;
}

export function formatHeaderDate(now: Date = new Date()): string {
  const weekdays = ['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六'];
  const month = now.getMonth() + 1;
  const day = now.getDate();
  const weekday = weekdays[now.getDay()] ?? '';
  return `${month}月${day}日 ${weekday}`;
}

export function formatUpdateTimeLabel(
  capturedAt: string | null,
  todayDay: string,
): string {
  if (!capturedAt) return '暂无更新';
  const parsed = new Date(capturedAt);
  if (Number.isNaN(parsed.getTime())) {
    const dayPart = capturedAt.slice(0, 10);
    return /^\d{4}-\d{2}-\d{2}$/.test(dayPart) ? `${formatMonthDay(dayPart)} 更新` : '暂无更新';
  }
  const capturedDay = getLocalTodayDay(parsed);
  const hh = String(parsed.getHours()).padStart(2, '0');
  const mm = String(parsed.getMinutes()).padStart(2, '0');
  if (capturedDay === todayDay) {
    return `今天 ${hh}:${mm} 更新`;
  }
  const yesterday = addDaysToCivilDay(todayDay, -1);
  if (capturedDay === yesterday) {
    return `昨天 ${hh}:${mm} 更新`;
  }
  return `${formatMonthDay(capturedDay)} 更新`;
}

export function formatHeroFollowers(value: number | null): string {
  if (value === null || !Number.isFinite(value)) return '—';
  if (value >= 10_000) {
    return `${(value / 10_000).toFixed(2)} 万`;
  }
  return new Intl.NumberFormat('zh-CN').format(Math.round(value));
}

// ── Works Aggregation ─────────────────────────────────────────────────

export function buildPublishedWorks(snapshot: WorkspaceSnapshotDto | null): PublishedWorkItem[] {
  if (!snapshot) return [];
  const accountMap = new Map<string, AccountDto>();
  for (const acc of snapshot.accounts) {
    accountMap.set(acc.id, acc);
  }

  const seen = new Set<string>();
  const items: PublishedWorkItem[] = [];

  for (const [accountId, works] of Object.entries(snapshot.followerWorks ?? {})) {
    const acc = accountMap.get(accountId);
    if (!acc) continue;
    const platform = normalizePlatformName(acc.platform);
    for (const work of works ?? []) {
      const dedupKey = `${accountId}::${work.id}`;
      if (seen.has(dedupKey)) continue;
      seen.add(dedupKey);
      const dayMatch = work.publishedAt ? /^(\d{4}-\d{2}-\d{2})/.exec(work.publishedAt) : null;
      items.push({
        id: work.id,
        accountId,
        brand: acc.brand,
        platform,
        accountName: acc.displayName,
        title: work.title,
        url: work.url,
        publishedAt: work.publishedAt,
        publishedDay: dayMatch ? dayMatch[1] : null,
        fetchedAt: work.fetchedAt,
        views: work.views,
        likes: work.likes,
        comments: work.comments,
        shares: work.shares,
        collects: work.collects,
        coverUrl: work.coverUrl,
        pageIndex: work.pageIndex,
      });
    }
  }

  items.sort((a, b) => {
    const pubA = a.publishedAt ?? '';
    const pubB = b.publishedAt ?? '';
    if (pubA && !pubB) return -1;
    if (!pubA && pubB) return 1;
    if (pubA !== pubB) return pubB.localeCompare(pubA);

    const fetchA = a.fetchedAt ?? '';
    const fetchB = b.fetchedAt ?? '';
    if (fetchA !== fetchB) return fetchB.localeCompare(fetchA);

    if (a.accountId !== b.accountId) return a.accountId.localeCompare(b.accountId);
    const pageA = a.pageIndex ?? Number.MAX_SAFE_INTEGER;
    const pageB = b.pageIndex ?? Number.MAX_SAFE_INTEGER;
    if (pageA !== pageB) return pageA - pageB;
    return a.id.localeCompare(b.id);
  });

  return items;
}

// ── Trend Aggregation ─────────────────────────────────────────────────

function orderPlatforms(platforms: Iterable<string>): string[] {
  const rank = new Map<string, number>();
  ALL_SUPPORTED_PLATFORMS.forEach((p, idx) => rank.set(p, idx));
  return Array.from(new Set(platforms)).sort((a, b) => {
    const ra = rank.get(a);
    const rb = rank.get(b);
    if (ra !== undefined && rb !== undefined) return ra - rb;
    if (ra !== undefined) return -1;
    if (rb !== undefined) return 1;
    return a.localeCompare(b);
  });
}

function compareSnapshotsDesc(a: AccountSnapshotDto, b: AccountSnapshotDto): number {
  if (a.capturedAt !== b.capturedAt) {
    return a.capturedAt < b.capturedAt ? 1 : -1;
  }
  if (a.id !== b.id) {
    return a.id < b.id ? 1 : -1;
  }
  return 0;
}

function computeRangeGain(
  points: Array<number | null>,
  dates: string[],
): { value: number; fromDay: string } | null {
  let firstIdx = -1;
  let lastIdx = -1;
  for (let i = 0; i < points.length; i++) {
    if (points[i] !== null) {
      if (firstIdx === -1) firstIdx = i;
      lastIdx = i;
    }
  }
  if (firstIdx === -1 || lastIdx <= firstIdx) return null;
  const firstVal = points[firstIdx];
  const lastVal = points[lastIdx];
  if (firstVal === null || lastVal === null) return null;
  return {
    value: lastVal - firstVal,
    fromDay: dates[firstIdx],
  };
}

export interface ComputeFollowerTrendOptions {
  days: 7 | 30 | 90;
  brand?: string | null;
  platform?: string | null;
  hiddenPlatforms?: string[];
  today?: string;
}

export function computeFollowerTrend(
  snapshot: WorkspaceSnapshotDto | null,
  options: ComputeFollowerTrendOptions,
): FollowerTrendResult {
  const today = options.today ?? getLocalTodayDay();
  const days = options.days;

  // Build days + 1 calendar days: index 0 is baseline, 1..days are displayed
  const fullDates: string[] = [];
  for (let offset = -days; offset <= 0; offset++) {
    fullDates.push(addDaysToCivilDay(today, offset));
  }
  const displayedDates = fullDates.slice(1);

  // Also 30-day window for peek sparklines
  const sparkDatesFull: string[] = [];
  for (let offset = -30; offset <= 0; offset++) {
    sparkDatesFull.push(addDaysToCivilDay(today, offset));
  }

  const enabledAccounts = (snapshot?.accounts ?? []).filter((a) => a.enabled);
  const availableBrands: string[] = [];
  const brandSeen = new Set<string>();
  for (const acc of enabledAccounts) {
    const b = acc.brand.trim();
    if (b && !brandSeen.has(b)) {
      brandSeen.add(b);
      availableBrands.push(b);
    }
  }

  const activeBrand =
    options.brand && availableBrands.includes(options.brand) ? options.brand : null;
  const brandAccounts = activeBrand
    ? enabledAccounts.filter((a) => a.brand.trim() === activeBrand)
    : enabledAccounts;

  const allPlatformsInBrand = orderPlatforms(
    brandAccounts.map((a) => normalizePlatformName(a.platform)),
  );
  const hiddenSet = new Set(
    (options.hiddenPlatforms ?? []).map((p) => normalizePlatformName(p)),
  );
  const visiblePlatforms = allPlatformsInBrand.filter((p) => !hiddenSet.has(p));

  const normalizedFilterPlatform = options.platform
    ? normalizePlatformName(options.platform)
    : null;
  const activePlatformFilter =
    normalizedFilterPlatform && visiblePlatforms.includes(normalizedFilterPlatform)
      ? normalizedFilterPlatform
      : null;

  const filteredAccounts = brandAccounts.filter((acc) => {
    const p = normalizePlatformName(acc.platform);
    if (hiddenSet.has(p)) return false;
    if (activePlatformFilter && p !== activePlatformFilter) return false;
    return true;
  });

  // Group active snapshots (date <= today) per account and per day
  const snapshotsByAccount = new Map<string, Map<string, AccountSnapshotDto>>();
  const latestByAccount = new Map<string, AccountSnapshotDto>();

  for (const snap of snapshot?.accountSnapshots ?? []) {
    if (snap.status !== 'active' || snap.date > today) continue;
    let byDay = snapshotsByAccount.get(snap.accountId);
    if (!byDay) {
      byDay = new Map();
      snapshotsByAccount.set(snap.accountId, byDay);
    }
    const existing = byDay.get(snap.date);
    if (!existing || compareSnapshotsDesc(snap, existing) < 0) {
      byDay.set(snap.date, snap);
    }
    const curLatest = latestByAccount.get(snap.accountId);
    if (
      !curLatest ||
      snap.date > curLatest.date ||
      (snap.date === curLatest.date && compareSnapshotsDesc(snap, curLatest) < 0)
    ) {
      latestByAccount.set(snap.accountId, snap);
    }
  }

  // Max latest date across filtered accounts (for lagging detection)
  let maxLatestDate: string | null = null;
  for (const acc of filteredAccounts) {
    const latest = latestByAccount.get(acc.id);
    if (latest && (!maxLatestDate || latest.date > maxLatestDate)) {
      maxLatestDate = latest.date;
    }
  }

  const laggingAccounts: LaggingAccountInfo[] = [];
  let currentFollowersSum = 0;
  let hasAnyFollowers = false;

  for (const acc of filteredAccounts) {
    const latest = latestByAccount.get(acc.id);
    if (latest) {
      hasAnyFollowers = true;
      currentFollowersSum += latest.followers;
      if (maxLatestDate && latest.date < maxLatestDate) {
        laggingAccounts.push({ account: acc, latestDate: latest.date });
      }
    }
  }

  const currentFollowers = hasAnyFollowers ? currentFollowersSum : null;

  // Build platform series
  const platformsToRender = orderPlatforms(
    filteredAccounts.map((a) => normalizePlatformName(a.platform)),
  );

  const platformSeries: PlatformTrendSeries[] = platformsToRender.map((platform) => {
    const accs = filteredAccounts.filter(
      (a) => normalizePlatformName(a.platform) === platform,
    );

    let platLatestFollowersSum = 0;
    let platHasFollowers = false;
    let platLatestDate: string | null = null;
    let platLatestCapturedAt: string | null = null;

    const accountSummaries: AccountTrendSummary[] = accs.map((acc) => {
      const byDay = snapshotsByAccount.get(acc.id);
      const latest = latestByAccount.get(acc.id) ?? null;
      if (latest) {
        platHasFollowers = true;
        platLatestFollowersSum += latest.followers;
        if (!platLatestDate || latest.date > platLatestDate) {
          platLatestDate = latest.date;
        }
        if (!platLatestCapturedAt || latest.capturedAt > platLatestCapturedAt) {
          platLatestCapturedAt = latest.capturedAt;
        }
      }
      const accSeriesFull = fullDates.map((d) => byDay?.get(d)?.followers ?? null);
      const accDisplayed = accSeriesFull.slice(1);
      const accBaseline = accSeriesFull[0];
      const accLast = accDisplayed[accDisplayed.length - 1] ?? null;
      const accPrev = accSeriesFull[accSeriesFull.length - 2] ?? null;
      const todayDelta =
        accLast !== null && accPrev !== null ? accLast - accPrev : null;
      const periodDelta =
        accLast !== null && accBaseline !== null ? accLast - accBaseline : null;

      const sparkFull = sparkDatesFull.map((d) => byDay?.get(d)?.followers ?? null);
      const sparkline30 = sparkFull.slice(1);
      const dailyDeltas30 = sparkline30.map((val, idx) => {
        const prev = sparkFull[idx];
        return val !== null && prev !== null ? val - prev : null;
      });

      return {
        account: acc,
        latestFollowers: latest?.followers ?? null,
        latestDate: latest?.date ?? null,
        latestCapturedAt: latest?.capturedAt ?? null,
        todayDelta,
        periodDelta,
        isLagging: Boolean(latest && maxLatestDate && latest.date < maxLatestDate),
        sparkline30,
        dailyDeltas30,
      };
    });

    accountSummaries.sort((a, b) => (b.latestFollowers ?? -1) - (a.latestFollowers ?? -1));

    const fullPoints = fullDates.map((d) => {
      if (accs.length === 0) return null;
      let sum = 0;
      for (const acc of accs) {
        const snap = snapshotsByAccount.get(acc.id)?.get(d);
        if (!snap) return null;
        sum += snap.followers;
      }
      return sum;
    });

    const points = fullPoints.slice(1);
    const baselineFollowers = fullPoints[0];
    const dailyDeltas = points.map((val, idx) => {
      const prev = fullPoints[idx];
      return val !== null && prev !== null ? val - prev : null;
    });

    const lastPoint = points[points.length - 1] ?? null;
    const periodDelta =
      lastPoint !== null && baselineFollowers !== null
        ? lastPoint - baselineFollowers
        : null;
    const rangeGain =
      periodDelta === null ? computeRangeGain(points, displayedDates) : null;
    const todayDelta = dailyDeltas[dailyDeltas.length - 1] ?? null;

    return {
      platform,
      accounts: accountSummaries,
      currentFollowers: platHasFollowers ? platLatestFollowersSum : null,
      latestDate: platLatestDate,
      latestCapturedAt: platLatestCapturedAt,
      baselineFollowers,
      points,
      dailyDeltas,
      periodDelta,
      rangeGain,
      todayDelta,
    };
  });

  // All-platforms total series: non-null ONLY when ALL filtered accounts have data on day d
  const fullAllTotals = fullDates.map((d) => {
    if (filteredAccounts.length === 0) return null;
    let sum = 0;
    for (const acc of filteredAccounts) {
      const snap = snapshotsByAccount.get(acc.id)?.get(d);
      if (!snap) return null;
      sum += snap.followers;
    }
    return sum;
  });

  const allTotals = fullAllTotals.slice(1);
  const baselineTotal = fullAllTotals[0];
  const allDailyDeltas = allTotals.map((val, idx) => {
    const prev = fullAllTotals[idx];
    return val !== null && prev !== null ? val - prev : null;
  });

  const lastTotal = allTotals[allTotals.length - 1] ?? null;
  const periodDelta =
    lastTotal !== null && baselineTotal !== null ? lastTotal - baselineTotal : null;
  const rangeGain =
    periodDelta === null ? computeRangeGain(allTotals, displayedDates) : null;
  const todayDelta = allDailyDeltas[allDailyDeltas.length - 1] ?? null;

  // Continuous all-platforms total series:
  // 1) Carry-forward last known snapshot when an account hasn't refreshed on day d yet
  // 2) Baseline-anchor newly-bound accounts before their first snapshot to avoid fake vertical jumps
  // Only populates days within [earliestSnapshotDate .. maxLatestDate] where at least one account has history <= d.
  const sortedHistoryByAccount = new Map<string, Array<{ date: string; followers: number }>>();
  for (const acc of filteredAccounts) {
    const byDay = snapshotsByAccount.get(acc.id);
    if (!byDay || byDay.size === 0) continue;
    const entries = Array.from(byDay.values())
      .map((s) => ({ date: s.date, followers: s.followers }))
      .sort((a, b) => a.date.localeCompare(b.date));
    sortedHistoryByAccount.set(acc.id, entries);
  }

  const accountsWithHistory = filteredAccounts.filter(
    (acc) => (sortedHistoryByAccount.get(acc.id)?.length ?? 0) > 0,
  );

  const fullContinuousEntries = fullDates.map((d): {
    total: number | null;
    hasAnyExactOnDay: boolean;
    meta: ContinuousDayMeta;
  } => {
    if (accountsWithHistory.length === 0 || !maxLatestDate || d > maxLatestDate) {
      return {
        total: null,
        hasAnyExactOnDay: false,
        meta: { exact: false, carriedPlatforms: [], anchoredPlatforms: [] },
      };
    }

    let anyAccountExistedByDay = false;
    for (const acc of accountsWithHistory) {
      const hist = sortedHistoryByAccount.get(acc.id)!;
      if (hist[0].date <= d) {
        anyAccountExistedByDay = true;
        break;
      }
    }
    if (!anyAccountExistedByDay) {
      return {
        total: null,
        hasAnyExactOnDay: false,
        meta: { exact: false, carriedPlatforms: [], anchoredPlatforms: [] },
      };
    }

    let sum = 0;
    let hasAnyExactOnDay = false;
    const carriedSet = new Set<string>();
    const anchoredSet = new Set<string>();

    for (const acc of accountsWithHistory) {
      const plat = normalizePlatformName(acc.platform);
      const exactSnap = snapshotsByAccount.get(acc.id)?.get(d);
      if (exactSnap) {
        sum += exactSnap.followers;
        hasAnyExactOnDay = true;
        continue;
      }
      const hist = sortedHistoryByAccount.get(acc.id)!;
      if (hist[0].date > d) {
        // Newly-bound account: anchor pre-history to first known count so delta = 0 (no fake cliff)
        sum += hist[0].followers;
        anchoredSet.add(plat);
      } else {
        // Carry forward the most recent snapshot <= d
        let latestBefore = hist[0];
        for (let i = hist.length - 1; i >= 0; i--) {
          if (hist[i].date <= d) {
            latestBefore = hist[i];
            break;
          }
        }
        sum += latestBefore.followers;
        carriedSet.add(plat);
      }
    }

    const carriedPlatforms = orderPlatforms(Array.from(carriedSet));
    const anchoredPlatforms = orderPlatforms(Array.from(anchoredSet));
    return {
      total: sum,
      hasAnyExactOnDay,
      meta: {
        exact: carriedPlatforms.length === 0 && anchoredPlatforms.length === 0,
        carriedPlatforms,
        anchoredPlatforms,
      },
    };
  });

  const fullContinuousTotals = fullContinuousEntries.map((e) => e.total);
  const continuousTotals = fullContinuousTotals.slice(1);
  const continuousBaseline = fullContinuousTotals[0];
  const continuousDayMeta = fullContinuousEntries.slice(1).map((e) => e.meta);
  const continuousDailyDeltas = continuousTotals.map((val, idx) => {
    const prev = fullContinuousTotals[idx];
    const hasExactToday = fullContinuousEntries[idx + 1].hasAnyExactOnDay;
    if (val === null || prev === null) return null;
    if (!hasExactToday && val === prev) return null;
    return val - prev;
  });

  const lastContinuousTotal = continuousTotals[continuousTotals.length - 1] ?? null;
  const continuousPeriodDelta =
    lastContinuousTotal !== null && continuousBaseline !== null
      ? lastContinuousTotal - continuousBaseline
      : null;
  const continuousRangeGain =
    continuousPeriodDelta === null
      ? computeRangeGain(continuousTotals, displayedDates)
      : null;
  const continuousTodayDelta =
    continuousDailyDeltas[continuousDailyDeltas.length - 1] ?? null;

  // Late start note
  let lateStartNote: string | null = null;
  const firstNonNullIdx = allTotals.findIndex((v) => v !== null);
  if (firstNonNullIdx > 0) {
    const missingPlatforms: string[] = [];
    for (const series of platformSeries) {
      const valOnCheckDay = series.points[firstNonNullIdx - 1];
      if (valOnCheckDay === null) {
        missingPlatforms.push(series.platform);
      }
    }
    if (missingPlatforms.length > 0) {
      lateStartNote = `${formatMonthDay(displayedDates[firstNonNullIdx])}前${missingPlatforms.join('、')}没有数据，全平台从这天画起`;
    }
  }

  return {
    days,
    today,
    displayedDates,
    availableBrands,
    allPlatformsInBrand,
    visiblePlatforms,
    filteredAccounts,
    currentFollowers,
    baselineTotal,
    allTotals,
    allDailyDeltas,
    continuousTotals,
    continuousDailyDeltas,
    continuousDayMeta,
    continuousPeriodDelta,
    continuousRangeGain,
    continuousTodayDelta,
    periodDelta,
    rangeGain,
    todayDelta,
    platformSeries,
    laggingAccounts,
    lateStartNote,
  };
}

// ── Milestone (always fed a 90-day trend) ─────────────────────────────

export function milestoneStepForCount(count: number): number {
  if (count < 1_000) return 100;
  if (count < 10_000) return 1_000;
  if (count < 1_000_000) return 10_000;
  if (count < 10_000_000) return 100_000;
  return 1_000_000;
}

export function computeFollowerMilestone(
  trend90: FollowerTrendResult,
): FollowerMilestone | null {
  const current = trend90.currentFollowers;
  if (current === null || current <= 0) {
    return null;
  }
  const step = milestoneStepForCount(current);
  const previous = Math.floor(current / step) * step;
  const target = previous + step;
  const remaining = Math.max(0, target - current);
  const progress = Math.max(0, Math.min(1, (current - previous) / step));

  // Use a single consistent series across ETA, streak, and crossedOn:
  // prefer strict allTotals/allDailyDeltas when recent 7 days have >= 2 strict deltas;
  // otherwise use continuousTotals/continuousDailyDeltas so partial lagging accounts stay consistent.
  const strictRecent7 = trend90.allDailyDeltas
    .slice(-7)
    .filter((d): d is number => d !== null);
  const useStrict = strictRecent7.length >= 2;
  const totals = useStrict ? trend90.allTotals : trend90.continuousTotals;
  const deltas = useStrict ? trend90.allDailyDeltas : trend90.continuousDailyDeltas;

  // ETA based on last 7 days' non-null dailyDeltas
  const recent7 = deltas
    .slice(-7)
    .filter((d): d is number => d !== null);
  let etaDays: number | null = null;
  if (recent7.length > 0) {
    const avg = recent7.reduce((acc, v) => acc + v, 0) / recent7.length;
    if (avg > 0) {
      const estimated = Math.ceil(remaining / avg);
      if (estimated <= 365) {
        etaDays = estimated;
      }
    }
  }

  // Consecutive positive-gain streak walking backward (skip only trailing days without a total count)
  let streak = 0;
  let idx = deltas.length - 1;
  if (totals.length === deltas.length) {
    while (idx >= 0 && totals[idx] === null) {
      idx -= 1;
    }
  } else {
    while (idx >= 0 && deltas[idx] === null) {
      idx -= 1;
    }
  }
  while (idx >= 0) {
    const d = deltas[idx];
    if (d === null || d <= 0) break;
    streak += 1;
    idx -= 1;
  }

  // Check if previous milestone was crossed within the last 3 displayed days (same series as ETA/streak)
  let crossedOn: string | null = null;
  if (previous > 0) {
    const startCheck = Math.max(1, totals.length - 3);
    for (let i = totals.length - 1; i >= startCheck; i--) {
      const nowVal = totals[i];
      const beforeVal = totals[i - 1];
      if (
        nowVal !== null &&
        beforeVal !== null &&
        beforeVal < previous &&
        nowVal >= previous
      ) {
        crossedOn = trend90.displayedDates[i];
        break;
      }
    }
  }

  return {
    current,
    previous,
    target,
    step,
    remaining,
    progress,
    etaDays,
    streak,
    crossedOn,
  };
}

// ── 4-Dimension Local Insights (7-day window) ─────────────────────────

export function computeFollowerInsights(
  trend7: FollowerTrendResult,
  works: PublishedWorkItem[],
): FollowerInsightItem[] {
  const insights: FollowerInsightItem[] = [];

  // 1. Growth leader
  const gains = trend7.platformSeries
    .map((s) => ({
      platform: s.platform,
      gain: s.periodDelta ?? s.rangeGain?.value ?? null,
    }))
    .filter((g): g is { platform: string; gain: number } => g.gain !== null && g.gain > 0)
    .sort((a, b) => b.gain - a.gain);

  const net7Gain = trend7.periodDelta ?? trend7.rangeGain?.value ?? null;
  if (gains.length > 0 && net7Gain !== null && net7Gain > 0) {
    const top = gains[0];
    const pct = Math.min(100, Math.round((top.gain / net7Gain) * 100));
    insights.push({
      id: 'growth',
      tag: '涨粉',
      tone: 'green',
      prefix: '近 7 天涨粉最多的是 ',
      highlight: `${top.platform} +${formatCompactNumber(top.gain)}`,
      suffix: `，占全平台 +${formatCompactNumber(net7Gain)} 的 ${pct}%。`,
    });
  }

  // Filter works to trend7 scope
  const activeAccountIds = new Set(trend7.filteredAccounts.map((a) => a.id));
  const scopedWorks = works.filter((w) => activeAccountIds.has(w.accountId));

  // 2. Publish day vs prior average
  const dateIndex = new Map<string, number>();
  trend7.displayedDates.forEach((d, idx) => dateIndex.set(d, idx));

  const latestInWindow = scopedWorks.find(
    (w) => w.publishedDay !== null && dateIndex.has(w.publishedDay),
  );
  if (latestInWindow && latestInWindow.publishedDay) {
    const idx = dateIndex.get(latestInWindow.publishedDay)!;
    const dayDelta = trend7.allDailyDeltas[idx];
    const otherDeltas = trend7.allDailyDeltas.filter(
      (d, i): d is number => d !== null && i !== idx,
    );
    if (dayDelta !== null && otherDeltas.length > 0) {
      const avgOther = Math.round(
        otherDeltas.reduce((acc, v) => acc + v, 0) / otherDeltas.length,
      );
      if (dayDelta > avgOther) {
        const formatSigned = (n: number) => (n >= 0 ? `+${n}` : `${n}`);
        insights.push({
          id: 'publishDay',
          tag: '发布日',
          tone: 'amber',
          prefix: `最新作品发布日（${formatMonthDay(latestInWindow.publishedDay)}）全平台净增 `,
          highlight: formatSigned(dayDelta),
          suffix: `，高于其余日均 ${formatSigned(avgOther)}。`,
        });
      }
    }
  }

  // 3. Cross-platform views comparison on recent works
  const worksWithViewsByPlatform = new Map<string, number>();
  for (const w of scopedWorks) {
    if (w.views !== null && w.views > 0 && !worksWithViewsByPlatform.has(w.platform)) {
      worksWithViewsByPlatform.set(w.platform, w.views);
    }
  }
  if (worksWithViewsByPlatform.size >= 2) {
    const sortedViews = Array.from(worksWithViewsByPlatform.entries()).sort(
      (a, b) => b[1] - a[1],
    );
    const totalViews = sortedViews.reduce((acc, [, v]) => acc + v, 0);
    const [topPlat, topViews] = sortedViews[0];
    if (totalViews > 0) {
      const pct = Math.round((topViews / totalViews) * 100);
      insights.push({
        id: 'views',
        tag: '播放',
        tone: 'blue',
        prefix: '近期有公开播放的平台中，最高为 ',
        highlight: `${topPlat}（${formatCompactNumber(topViews)}）`,
        suffix: `，占可比平台播放的 ${pct}%。`,
      });
    }
  }

  // 4. Engagement rate comparison across >= 2 platforms
  const engagementByPlatform = new Map<string, number>();
  for (const w of scopedWorks) {
    if (w.views !== null && w.views > 0 && !engagementByPlatform.has(w.platform)) {
      const interactions =
        (w.likes ?? 0) + (w.comments ?? 0) + (w.shares ?? 0) + (w.collects ?? 0);
      if (interactions > 0) {
        engagementByPlatform.set(w.platform, interactions / w.views);
      }
    }
  }
  if (engagementByPlatform.size >= 2) {
    const sortedEng = Array.from(engagementByPlatform.entries()).sort(
      (a, b) => b[1] - a[1],
    );
    const [topPlat, topRate] = sortedEng[0];
    const [lowPlat, lowRate] = sortedEng[sortedEng.length - 1];
    if (lowRate > 0 && topRate / lowRate >= 1.2) {
      insights.push({
        id: 'engagement',
        tag: '互动',
        tone: 'purple',
        prefix: `近期作品互动率最高为 ${topPlat}（${(topRate * 100).toFixed(1)}%），是 ${lowPlat} 的 `,
        highlight: `${(topRate / lowRate).toFixed(1)} 倍`,
        suffix: '。',
      });
    }
  }

  return insights;
}

// ── SystemHealthBar 4 Signals ─────────────────────────────────────────

export function computeSystemHealth(
  snapshot: WorkspaceSnapshotDto | null,
  envReport: LocalEnvironmentReportDto | null,
  todayDay: string = getLocalTodayDay(),
): SystemHealthSignal[] {
  const accounts = (snapshot?.accounts ?? []).filter((a) => a.enabled);
  const activeSnapshots = (snapshot?.accountSnapshots ?? []).filter(
    (s) => s.status === 'active' && s.date <= todayDay,
  );

  // 1. Followers freshness
  let updatedTodayCount = 0;
  let mostRecentHistoricalDate: string | null = null;
  for (const acc of accounts) {
    const accSnaps = activeSnapshots.filter((s) => s.accountId === acc.id);
    if (accSnaps.some((s) => s.date === todayDay)) {
      updatedTodayCount += 1;
    }
    for (const s of accSnaps) {
      if (!mostRecentHistoricalDate || s.date > mostRecentHistoricalDate) {
        mostRecentHistoricalDate = s.date;
      }
    }
  }

  let followersSignal: SystemHealthSignal;
  if (accounts.length > 0 && updatedTodayCount === accounts.length) {
    followersSignal = {
      id: 'followers',
      label: '粉丝数据',
      level: 'ok',
      detail: '今天已更新',
      tooltip: `全部 ${accounts.length} 个启用账号均已更新今日数据`,
      target: { tab: 'accounts' },
    };
  } else if (updatedTodayCount > 0) {
    followersSignal = {
      id: 'followers',
      label: '粉丝数据',
      level: 'attention',
      detail: `今天 ${updatedTodayCount}/${accounts.length} 个账号已更新`,
      tooltip: '部分启用账号今日尚未采集或录入粉丝数据，点击前往账号页处理',
      target: { tab: 'accounts' },
    };
  } else if (mostRecentHistoricalDate) {
    followersSignal = {
      id: 'followers',
      label: '粉丝数据',
      level: 'attention',
      detail: `最近 ${formatMonthDay(mostRecentHistoricalDate)}`,
      tooltip: `最近一条生效快照为 ${mostRecentHistoricalDate}，今日尚未更新`,
      target: { tab: 'accounts' },
    };
  } else {
    followersSignal = {
      id: 'followers',
      label: '粉丝数据',
      level: 'off',
      detail: '还没有数据',
      tooltip: '尚未录入或拉取任何生效粉丝快照',
      target: { tab: 'accounts' },
    };
  }

  // 2. Gateway credentials
  const creds = snapshot?.credentialsStatus;
  let gatewaySignal: SystemHealthSignal;
  if (creds?.monid.configured || creds?.tikhub.configured) {
    const activeSources = [
      creds.monid.configured ? 'Monid' : null,
      creds.tikhub.configured ? 'TikHub' : null,
    ].filter(Boolean);
    gatewaySignal = {
      id: 'gateway',
      label: '数据网关',
      level: 'ok',
      detail: activeSources.length === 2 ? '双源已配置' : `${activeSources[0]} 已配置`,
      tooltip: '数据网关密钥已就绪，点击前往数据源设置',
      target: { tab: 'settings', settingsSection: 'connections' },
    };
  } else if (
    creds?.monid.source === 'keychainUnreadable' ||
    creds?.tikhub.source === 'keychainUnreadable'
  ) {
    gatewaySignal = {
      id: 'gateway',
      label: '数据网关',
      level: 'attention',
      detail: '钥匙串不可读',
      tooltip: '系统钥匙串凭据不可读，建议迁移至本机安全存储',
      target: { tab: 'settings', settingsSection: 'connections' },
    };
  } else if (creds?.isIsolatedRoot) {
    gatewaySignal = {
      id: 'gateway',
      label: '数据网关',
      level: 'off',
      detail: '独立工作区',
      tooltip: '当前处于隔离工作区且未配置网关密钥，点击前往配置',
      target: { tab: 'settings', settingsSection: 'connections' },
    };
  } else {
    gatewaySignal = {
      id: 'gateway',
      label: '数据网关',
      level: 'attention',
      detail: '未配置',
      tooltip: '尚未配置 Monid 或 TikHub 密钥，点击前往配置',
      target: { tab: 'settings', settingsSection: 'connections' },
    };
  }

  // 3. Sidecar environment readiness
  let sidecarSignal: SystemHealthSignal;
  if (envReport) {
    const nodeTool = envReport.tools.find((t) => t.id === 'node');
    const browserTool = envReport.tools.find(
      (t) => t.id === 'chrome' || t.id === 'edge',
    );
    if (nodeTool?.status === 'ready' && browserTool?.status === 'ready') {
      sidecarSignal = {
        id: 'sidecar',
        label: '浏览器助手',
        level: 'ok',
        detail: '运行环境就绪',
        tooltip: 'Node.js 与 Chrome/Edge 已就绪，可用于浏览器助手扫码同步',
        target: { tab: 'accounts', accountsFocus: 'sidecar' },
      };
    } else {
      sidecarSignal = {
        id: 'sidecar',
        label: '浏览器助手',
        level: 'attention',
        detail: '待安装依赖',
        tooltip: 'Node.js >= 22.5 或 Chrome/Edge 未就绪，点击查看安装命令',
        target: { tab: 'settings', settingsSection: 'connections' },
      };
    }
  } else {
    sidecarSignal = {
      id: 'sidecar',
      label: '浏览器助手',
      level: 'off',
      detail: '未检测环境',
      tooltip: '前往设置页可检测 Node.js / Chrome / Edge 环境',
      target: { tab: 'settings', settingsSection: 'connections' },
    };
  }

  // 4. Pending snapshots
  const pendingCount = (snapshot?.accountSnapshots ?? []).filter(
    (s) => s.status === 'pending',
  ).length;
  const pendingSignal: SystemHealthSignal =
    pendingCount > 0
      ? {
          id: 'pending',
          label: '待审队列',
          level: 'attention',
          detail: `${pendingCount} 条待审`,
          tooltip: `当前有 ${pendingCount} 条待审核快照，点击前往账号页审核`,
          target: { tab: 'accounts', accountsFocus: 'pending' },
        }
      : {
          id: 'pending',
          label: '待审队列',
          level: 'ok',
          detail: '没有待审',
          tooltip: '当前没有待审核的冲突或投递快照',
          target: { tab: 'accounts', accountsFocus: 'pending' },
        };

  return [followersSignal, gatewaySignal, sidecarSignal, pendingSignal];
}
