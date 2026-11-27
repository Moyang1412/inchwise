import { useMemo, useState, type RefObject } from 'react';
import { openExternalUrl, type WorkGrowthSampleDto } from '../../api';
import {
  formatCompactNumber,
  LineArtEmptyState,
  PlatformLogo,
  SketchButton,
  SketchCard,
} from '../sketchbook';
import { formatUpdateTimeLabel } from '../../domain/followerTrends';
import {
  buildReviewChecklist,
  computeWorkComparison,
  computeWorkGrowthComparison,
  findPreviousCallout,
  type ReviewWorkItem,
} from '../../domain/workReview';
import { ReviewCommentsSection } from './ReviewCommentsSection';
import { ReviewGrowthChart } from './ReviewGrowthChart';
import { ReviewNoteEditors, type ReviewSaveStatus } from './ReviewNoteEditors';
import { ReviewVideoStage } from './ReviewVideoStage';

export interface ReviewDetailPanelProps {
  work: ReviewWorkItem | null;
  allWorks: ReviewWorkItem[];
  todayDay: string;
  aiConfigured: boolean;
  growthSamplesByWorkId: Record<string, WorkGrowthSampleDto[]>;
  draftShortcomings: string;
  draftImprovements: string;
  draftLocalVideoPath: string | null;
  onChangeShortcomings: (val: string) => void;
  onChangeImprovements: (val: string) => void;
  onAttachVideoPath: (path: string) => void;
  onUnlinkVideoPath: () => void;
  onBlurFlush: () => void;
  saveStatus: ReviewSaveStatus;
  saveError: string | null;
  onJumpToWorkId: (workId: string) => void;
  shortcomingsRef: RefObject<HTMLTextAreaElement | null>;
  improvementsRef: RefObject<HTMLTextAreaElement | null>;
}

function formatRate(numerator: number | null, denom: number | null): string | null {
  if (numerator === null || denom === null || denom <= 0) return null;
  return `${((numerator / denom) * 100).toFixed(1)}%`;
}

export function ReviewDetailPanel({
  work,
  allWorks,
  todayDay,
  aiConfigured,
  growthSamplesByWorkId,
  draftShortcomings,
  draftImprovements,
  draftLocalVideoPath,
  onChangeShortcomings,
  onChangeImprovements,
  onAttachVideoPath,
  onUnlinkVideoPath,
  onBlurFlush,
  saveStatus,
  saveError,
  onJumpToWorkId,
  shortcomingsRef,
  improvementsRef,
}: ReviewDetailPanelProps) {
  const [hoveredPeerId, setHoveredPeerId] = useState<string | null>(null);

  const comparison = useMemo(
    () => (work ? computeWorkComparison(work, allWorks) : null),
    [work, allWorks],
  );

  const growth = useMemo(
    () =>
      work
        ? computeWorkGrowthComparison(work, growthSamplesByWorkId, allWorks)
        : null,
    [work, growthSamplesByWorkId, allWorks],
  );

  const previousCallout = useMemo(
    () => (work ? findPreviousCallout(work, allWorks) : null),
    [work, allWorks],
  );

  if (!work || !comparison || !growth) {
    return (
      <section className="wb-detail-panel" aria-label="作品复盘详情">
        <SketchCard variant="raised">
          <LineArtEmptyState
            art="review"
            title="选一条视频开始复盘"
            subtitle="在左侧选一条视频，核对中位数表现、同龄增长并记下复盘结论。"
          />
        </SketchCard>
      </section>
    );
  }

  const checklist = buildReviewChecklist(
    draftLocalVideoPath,
    draftShortcomings,
    draftImprovements,
  );

  const handleOpenExternal = () => {
    if (!work.url) return;
    void openExternalUrl(work.url).catch(() => {});
  };

  const handleStep3Focus = () => {
    if (!draftShortcomings.trim()) {
      shortcomingsRef.current?.focus();
    } else {
      improvementsRef.current?.focus();
    }
  };

  const handleFillAiImprovement = (snippet: string) => {
    const next = draftImprovements.trim()
      ? `${snippet}\n${draftImprovements}`
      : snippet;
    onChangeImprovements(next);
    requestAnimationFrame(() => improvementsRef.current?.focus());
  };

  // PeerStripView SVG coordinates
  const stripWidth = 520;
  const stripHeight = 46;
  const stripPad = 18;
  const minPeerVal = Math.max(
    1,
    ...(comparison.peerDots.length > 0
      ? [Math.min(...comparison.peerDots.map((d) => d.value))]
      : [1]),
  );
  const maxPeerVal = Math.max(
    minPeerVal + 1,
    ...(comparison.peerDots.length > 0
      ? comparison.peerDots.map((d) => d.value)
      : [10]),
  );
  const logMin = Math.log10(minPeerVal);
  const logMax = Math.log10(maxPeerVal);
  const logSpan = Math.max(0.1, logMax - logMin);
  const toStripX = (val: number) => {
    const lv = Math.log10(Math.max(1, val));
    return stripPad + ((lv - logMin) / logSpan) * (stripWidth - stripPad * 2);
  };

  const hoveredPeer =
    hoveredPeerId !== null
      ? comparison.peerDots.find((d) => d.workId === hoveredPeerId) ?? null
      : null;

  const viewsDelta =
    work.views !== null &&
    work.previousValues &&
    typeof work.previousValues.views === 'number'
      ? work.views - work.previousValues.views
      : null;

  const denomForRates = work.basis === '播放' ? work.views : work.likes;

  const metricTiles: Array<{
    key: string;
    label: string;
    value: string;
    deltaText?: string | null;
    subText?: string | null;
  }> = [];

  if (work.views !== null || work.basis === '播放') {
    metricTiles.push({
      key: 'views',
      label: '播放',
      value: work.views !== null ? formatCompactNumber(work.views) : '—',
      deltaText:
        viewsDelta !== null && viewsDelta !== 0
          ? `${viewsDelta > 0 ? '+' : ''}${formatCompactNumber(viewsDelta)}`
          : null,
      subText:
        work.basis === '播放' && comparison.basisMedian !== null
          ? `平常 ${formatCompactNumber(comparison.basisMedian)}`
          : null,
    });
  }
  if (work.likes !== null) {
    const rate = work.basis === '播放' ? formatRate(work.likes, denomForRates) : null;
    const medRate =
      comparison.medianRates.likeRate !== null
        ? `平常 ${(comparison.medianRates.likeRate * 100).toFixed(1)}%`
        : null;
    metricTiles.push({
      key: 'likes',
      label: '赞',
      value: formatCompactNumber(work.likes),
      subText:
        work.basis === '赞' && comparison.basisMedian !== null
          ? `平常 ${formatCompactNumber(comparison.basisMedian)}`
          : rate
            ? [`赞播比 ${rate}`, medRate].filter(Boolean).join(' · ')
            : null,
    });
  }
  if (work.comments !== null) {
    const rate = formatRate(work.comments, denomForRates);
    const medRate =
      comparison.medianRates.commentRate !== null
        ? `平常 ${(comparison.medianRates.commentRate * 100).toFixed(1)}%`
        : null;
    metricTiles.push({
      key: 'comments',
      label: '评论',
      value: formatCompactNumber(work.comments),
      subText: rate ? [`评论率 ${rate}`, medRate].filter(Boolean).join(' · ') : null,
    });
  }
  if (work.shares !== null) {
    const rate = formatRate(work.shares, denomForRates);
    const medRate =
      comparison.medianRates.shareRate !== null
        ? `平常 ${(comparison.medianRates.shareRate * 100).toFixed(1)}%`
        : null;
    metricTiles.push({
      key: 'shares',
      label: '分享',
      value: formatCompactNumber(work.shares),
      subText: rate ? [`分享率 ${rate}`, medRate].filter(Boolean).join(' · ') : null,
    });
  }
  if (work.collects !== null) {
    const rate = formatRate(work.collects, denomForRates);
    const medRate =
      comparison.medianRates.collectRate !== null
        ? `平常 ${(comparison.medianRates.collectRate * 100).toFixed(1)}%`
        : null;
    metricTiles.push({
      key: 'collects',
      label: '收藏',
      value: formatCompactNumber(work.collects),
      subText: rate ? [`收藏率 ${rate}`, medRate].filter(Boolean).join(' · ') : null,
    });
  }

  return (
    <section className="wb-detail-panel" aria-label="作品复盘详情" data-testid="review-detail-panel">
      <SketchCard variant="raised">
        <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          <div className="wb-toolbar-row" style={{ alignItems: 'flex-start' }}>
            <h2
              className="wb-line-clamp-2"
              style={{
                margin: 0,
                fontSize: 'var(--text-page-title)',
                fontWeight: 700,
                lineHeight: 1.35,
                flex: '1 1 280px',
              }}
              data-testid="review-detail-title"
            >
              {work.title}
            </h2>
            {work.url && /^https?:\/\//i.test(work.url) ? (
              <SketchButton
                variant="quiet"
                size="sm"
                onClick={handleOpenExternal}
                data-testid="review-open-external-btn"
              >
                在平台打开 ↗
              </SketchButton>
            ) : null}
          </div>

          <div className="wb-meta-line">
            <PlatformLogo platform={work.platform} size={15} />
            <span>{work.platform}</span>
            <span>· {work.brand}</span>
            <span>· {work.accountName}</span>
            {work.publishedAt ? (
              <span className="tabular-nums">· {work.publishedAt.slice(0, 16).replace('T', ' ')} 发布</span>
            ) : null}
            {work.fetchedAt ? (
              <span>· 数据 {formatUpdateTimeLabel(work.fetchedAt, todayDay)}</span>
            ) : null}
          </div>

          {work.caption ? (
            <p
              className="wb-line-clamp-2"
              style={{ margin: 0, fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)' }}
              data-testid="review-detail-caption"
            >
              {work.caption}
            </p>
          ) : null}

          <div className="wb-checklist-row" data-testid="review-checklist">
            <span className="wb-check-step" data-status={checklist.step1Compare}>
              <span>✓</span>
              <span>1. 对照数据</span>
            </span>
            <button
              type="button"
              className="wb-check-step"
              data-status={checklist.step2Watch}
              onClick={() =>
                document.querySelector<HTMLButtonElement>('[data-testid="review-video-select-btn"]')?.click()
              }
            >
              <span>{checklist.step2Watch === 'done' ? '✓' : '2'}</span>
              <span>2. 回看成片（可选）</span>
            </button>
            <button
              type="button"
              className="wb-check-step"
              data-status={checklist.step3Notes}
              onClick={handleStep3Focus}
            >
              <span>
                {checklist.step3Notes === 'done'
                  ? '✓'
                  : checklist.step3Notes === 'partial'
                    ? '◐'
                    : '3'}
              </span>
              <span>3. 写下不足和改法</span>
            </button>
          </div>
        </div>
      </SketchCard>

      <SketchCard variant="raised" data-testid="review-verdict-card">
        <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
          <div className="wb-toolbar-row">
            <span
              className={`sketch-badge ${
                comparison.versus?.tone === 1
                  ? 'sketch-badge--ok'
                  : comparison.versus?.tone === -1
                    ? 'sketch-badge--warn'
                    : 'sketch-badge--muted'
              }`}
              data-testid="review-verdict-badge"
            >
              {comparison.verdictBadge}
            </span>
            <span
              className="tabular-nums"
              style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}
            >
              {hoveredPeer
                ? `${hoveredPeer.title} · ${work.basis} ${formatCompactNumber(hoveredPeer.value)}`
                : comparison.peerDots.length > 0
                  ? `同账号 ${comparison.totalWithOwn} 条可比作品（点击圆点切换）`
                  : ''}
            </span>
          </div>

          <div style={{ fontSize: 'var(--text-body)', fontWeight: 700 }} data-testid="review-verdict-headline">
            {comparison.verdictHeadline}
          </div>
          <div style={{ fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)' }}>
            {comparison.verdictAdvice}
          </div>

          {comparison.peerDots.length >= 2 ? (
            <svg
              className="wb-peer-strip"
              viewBox={`0 0 ${stripWidth} ${stripHeight}`}
              role="img"
              aria-label="同账号作品分布对比条"
              data-testid="review-peer-strip"
            >
              <line
                x1={stripPad}
                y1={24}
                x2={stripWidth - stripPad}
                y2={24}
                stroke="var(--sketch-ink-border)"
                strokeWidth="1.5"
              />
              {comparison.basisMedian !== null ? (
                <g>
                  <line
                    x1={toStripX(comparison.basisMedian)}
                    y1={8}
                    x2={toStripX(comparison.basisMedian)}
                    y2={38}
                    stroke="var(--sketch-ink-strong-border)"
                    strokeDasharray="3 2"
                    strokeWidth="1.5"
                  />
                  <text
                    x={toStripX(comparison.basisMedian)}
                    y={44}
                    textAnchor="middle"
                    fontSize="9.5"
                    fill="var(--sketch-ink-muted)"
                  >
                    平常 {formatCompactNumber(comparison.basisMedian)}
                  </text>
                </g>
              ) : null}

              {comparison.peerDots.map((dot) => {
                const cx = toStripX(dot.value);
                return (
                  <circle
                    key={dot.workId}
                    cx={cx}
                    cy={24}
                    r={dot.isCurrent ? 6.5 : 4.5}
                    fill={dot.isCurrent ? 'var(--sketch-primary-fill)' : 'var(--sketch-paper)'}
                    stroke="var(--sketch-ink)"
                    strokeWidth={dot.isCurrent ? 2 : 1.5}
                    style={{ cursor: dot.isCurrent ? 'default' : 'pointer' }}
                    onMouseEnter={() => setHoveredPeerId(dot.workId)}
                    onMouseLeave={() => setHoveredPeerId(null)}
                    onClick={() => {
                      if (!dot.isCurrent) onJumpToWorkId(dot.workId);
                    }}
                    data-testid={`review-peer-dot-${dot.rawWorkId}`}
                  >
                    <title>{`${dot.title} (${formatCompactNumber(dot.value)})`}</title>
                  </circle>
                );
              })}
            </svg>
          ) : null}
        </div>
      </SketchCard>

      {metricTiles.length > 0 ? (
        <div className="wb-metric-grid" data-testid="review-metric-grid">
          {metricTiles.map((tile) => (
            <div key={tile.key} className="wb-metric-tile">
              <span className="wb-metric-label">{tile.label}</span>
              <span className="wb-metric-value tabular-nums">
                {tile.value}
                {tile.deltaText ? (
                  <span
                    style={{
                      fontSize: 'var(--text-caption)',
                      marginLeft: 6,
                      color: 'var(--sketch-positive-green)',
                    }}
                  >
                    {tile.deltaText}
                  </span>
                ) : null}
              </span>
              {tile.subText ? (
                <span className="wb-metric-sub tabular-nums">{tile.subText}</span>
              ) : null}
            </div>
          ))}
        </div>
      ) : null}

      <ReviewGrowthChart growth={growth} />

      <ReviewVideoStage
        localVideoPath={draftLocalVideoPath}
        onAttachPath={onAttachVideoPath}
        onUnlinkVideo={onUnlinkVideoPath}
      />

      <ReviewCommentsSection
        work={work}
        aiConfigured={aiConfigured}
        onFillImprovement={handleFillAiImprovement}
      />

      <ReviewNoteEditors
        shortcomings={draftShortcomings}
        improvements={draftImprovements}
        onChangeShortcomings={onChangeShortcomings}
        onChangeImprovements={onChangeImprovements}
        onBlurFlush={onBlurFlush}
        saveStatus={saveStatus}
        saveError={saveError}
        previousCallout={previousCallout}
        onJumpToCallout={onJumpToWorkId}
        shortcomingsRef={shortcomingsRef}
        improvementsRef={improvementsRef}
      />
    </section>
  );
}
