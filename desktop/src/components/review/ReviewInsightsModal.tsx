import { useEffect, useMemo, useRef, useState } from 'react';
import {
  getBrandCommentInsights,
  type BrandCommentInsightsDto,
  type WorkspaceSnapshotDto,
} from '../../api';
import { SketchButton, SketchCard } from '../sketchbook';
import { addDaysToCivilDay, getLocalTodayDay } from '../../domain/followerTrends';
import {
  computeReviewPatterns,
  computeWeeklyReport,
  formatWeeklyReportMarkdown,
  getDefaultReportWeekStart,
  getMondayOfWeek,
  type ReviewWorkItem,
} from '../../domain/workReview';

export type InsightsModalTab = 'patterns' | 'weekly';

export interface ReviewInsightsModalProps {
  open: boolean;
  initialTab: InsightsModalTab;
  onClose: () => void;
  snapshot: WorkspaceSnapshotDto | null;
  works: ReviewWorkItem[];
  availableBrands: string[];
  initialBrand: string | null;
}

export function ReviewInsightsModal({
  open,
  initialTab,
  onClose,
  snapshot,
  works,
  availableBrands,
  initialBrand,
}: ReviewInsightsModalProps) {
  const dialogRef = useRef<HTMLDialogElement | null>(null);
  const [tab, setTab] = useState<InsightsModalTab>(initialTab);
  const [brandFilter, setBrandFilter] = useState<string | null>(initialBrand);
  const [brandInsights, setBrandInsights] = useState<BrandCommentInsightsDto | null>(null);
  const [loadingInsights, setLoadingInsights] = useState(false);

  const todayDay = getLocalTodayDay();
  const currentMonday = getMondayOfWeek(todayDay);
  const [weekStart, setWeekStart] = useState<string>(() =>
    getDefaultReportWeekStart(todayDay),
  );
  const [copied, setCopied] = useState(false);

  useEffect(() => {
    if (open) {
      setTab(initialTab);
      setBrandFilter(initialBrand);
      setWeekStart(getDefaultReportWeekStart(todayDay));
      setCopied(false);
    }
  }, [open, initialTab, initialBrand, todayDay]);

  useEffect(() => {
    const dialog = dialogRef.current;
    if (!dialog) return;
    if (open) {
      if (!dialog.open) {
        if (typeof dialog.showModal === 'function') {
          dialog.showModal();
        } else {
          dialog.setAttribute('open', '');
        }
      }
    } else if (dialog.open) {
      if (typeof dialog.close === 'function') {
        dialog.close();
      } else {
        dialog.removeAttribute('open');
      }
    }
  }, [open]);

  useEffect(() => {
    if (!open || tab !== 'patterns') return;
    let active = true;
    setLoadingInsights(true);
    void getBrandCommentInsights(brandFilter)
      .then((res) => {
        if (active) setBrandInsights(res);
      })
      .catch(() => {
        if (active) setBrandInsights(null);
      })
      .finally(() => {
        if (active) setLoadingInsights(false);
      });
    return () => {
      active = false;
    };
  }, [open, tab, brandFilter]);

  const patterns = useMemo(
    () => computeReviewPatterns(works, brandFilter),
    [works, brandFilter],
  );

  const weeklyReport = useMemo(
    () => computeWeeklyReport(snapshot, works, weekStart, brandFilter),
    [snapshot, works, weekStart, brandFilter],
  );

  const weeklyMarkdown = useMemo(
    () => formatWeeklyReportMarkdown(weeklyReport, brandFilter),
    [weeklyReport, brandFilter],
  );

  const handleCopyMarkdown = async () => {
    try {
      await navigator.clipboard?.writeText(weeklyMarkdown);
      setCopied(true);
      window.setTimeout(() => setCopied(false), 1500);
    } catch {
      // Ignore clipboard failures in restricted environments
    }
  };

  const handleDownloadMarkdown = () => {
    const blob = new Blob([weeklyMarkdown], { type: 'text/markdown;charset=utf-8' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `inchwise-weekly-${weeklyReport.weekStart}.md`;
    a.click();
    window.setTimeout(() => URL.revokeObjectURL(url), 500);
  };

  return (
    <dialog
      ref={dialogRef}
      className="sketch-dialog"
      role="dialog"
      aria-modal="true"
      onCancel={(e) => {
        e.preventDefault();
        onClose();
      }}
      data-testid="review-insights-dialog"
    >
      <div className="sketch-dialog-header">
        <div>
          <h2 className="sketch-dialog-title">
            {tab === 'patterns' ? '内容规律与观众问题' : '创作周报'}
          </h2>
          <p className="sketch-dialog-subtitle">
            {tab === 'patterns'
              ? '汇总发布满 7 天作品的表现规律与评论高频提问'
              : `${weeklyReport.weekStart} ~ ${weeklyReport.weekEnd}`}
          </p>
        </div>
        <div className="wb-inline-actions">
          <div className="sketch-segmented-group" role="tablist">
            <button
              type="button"
              role="tab"
              aria-selected={tab === 'patterns'}
              aria-pressed={tab === 'patterns'}
              className="sketch-segmented-btn"
              onClick={() => setTab('patterns')}
              data-testid="insights-tab-patterns"
            >
              看规律
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={tab === 'weekly'}
              aria-pressed={tab === 'weekly'}
              className="sketch-segmented-btn"
              onClick={() => setTab('weekly')}
              data-testid="insights-tab-weekly"
            >
              周报
            </button>
          </div>
          <SketchButton variant="quiet" size="sm" onClick={onClose}>
            关闭
          </SketchButton>
        </div>
      </div>

      <div className="sketch-dialog-body sketch-scrollable">
        {availableBrands.length >= 2 ? (
          <div className="wb-toolbar-row">
            <label className="sketch-field-label" htmlFor="insights-brand-select">
              品牌范围
            </label>
            <select
              id="insights-brand-select"
              className="sketch-select"
              value={brandFilter ?? ''}
              onChange={(e) => setBrandFilter(e.target.value || null)}
            >
              <option value="">全部账号</option>
              {availableBrands.map((b) => (
                <option key={b} value={b}>
                  {b}
                </option>
              ))}
            </select>
          </div>
        ) : null}

        {tab === 'patterns' ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }} data-testid="review-patterns-body">
            {!patterns.enoughSamples ? (
              <SketchCard variant="subtle">
                <p style={{ margin: 0, fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)' }}>
                  发布满 7 天的作品目前只有 {patterns.sampleCount} 条（至少需要 8 条才能归纳规律）。
                </p>
              </SketchCard>
            ) : (
              patterns.dimensions.map((dim) => (
                <SketchCard key={dim.title} variant="subtle">
                  <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                    <strong>{dim.title}</strong>
                    <span style={{ fontSize: 'var(--text-secondary)' }}>{dim.summary}</span>
                  </div>
                </SketchCard>
              ))
            )}

            {patterns.commonShortcomings.length > 0 ? (
              <SketchCard variant="subtle">
                <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                  <strong>复盘高频自检问题</strong>
                  <div className="sketch-chip-row">
                    {patterns.commonShortcomings.map((item) => (
                      <span key={item.label} className="sketch-chip tabular-nums">
                        {item.label} ({item.count})
                      </span>
                    ))}
                  </div>
                </div>
              </SketchCard>
            ) : null}

            <SketchCard variant="subtle" data-testid="review-brand-comment-insights">
              <div style={{ display: 'flex', flexDirection: 'column', gap: 6 }}>
                <strong>观众在问</strong>
                {loadingInsights ? (
                  <span style={{ fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)' }}>
                    正在汇总评论区提问…
                  </span>
                ) : !brandInsights ? (
                  <span style={{ fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)' }}>
                    暂无跨作品评论洞察数据，先在单条作品拉取或导入评论后再看。
                  </span>
                ) : (
                  <>
                    <span style={{ fontSize: 'var(--text-secondary)' }}>
                      覆盖 {brandInsights.works} 条作品 · {brandInsights.insights.summary}
                    </span>
                    {brandInsights.insights.questions.length > 0 ? (
                      <ul style={{ margin: 0, paddingLeft: 18, fontSize: 'var(--text-secondary)' }}>
                        {brandInsights.insights.questions.slice(0, 6).map((q, idx) => (
                          <li key={idx}>
                            {q.text}（{q.likes} 赞）
                          </li>
                        ))}
                      </ul>
                    ) : null}
                  </>
                )}
              </div>
            </SketchCard>
          </div>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }} data-testid="review-weekly-body">
            <div className="wb-toolbar-row">
              <div className="wb-inline-actions">
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => setWeekStart((w) => addDaysToCivilDay(w, -7))}
                  data-testid="weekly-prev-btn"
                >
                  ← 上一周
                </SketchButton>
                <SketchButton
                  variant="quiet"
                  size="sm"
                  disabled={weekStart >= currentMonday}
                  onClick={() => setWeekStart((w) => addDaysToCivilDay(w, 7))}
                  data-testid="weekly-next-btn"
                >
                  下一周 →
                </SketchButton>
              </div>
              <div className="wb-inline-actions">
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => void handleCopyMarkdown()}
                  data-testid="weekly-copy-md-btn"
                >
                  {copied ? '已复制 ✓' : '复制 Markdown'}
                </SketchButton>
                <SketchButton
                  variant="primaryInk"
                  size="sm"
                  onClick={handleDownloadMarkdown}
                  data-testid="weekly-export-md-btn"
                >
                  导出 .md
                </SketchButton>
              </div>
            </div>

            <div className="wb-metric-grid">
              <div className="wb-metric-tile">
                <span className="wb-metric-label">本周净增粉丝</span>
                <span className="wb-metric-value tabular-nums">
                  {weeklyReport.followerDelta !== null
                    ? weeklyReport.followerDelta >= 0
                      ? `+${weeklyReport.followerDelta}`
                      : String(weeklyReport.followerDelta)
                    : '—'}
                </span>
              </div>
              <div className="wb-metric-tile">
                <span className="wb-metric-label">本周发布</span>
                <span className="wb-metric-value tabular-nums">
                  {weeklyReport.publishedCount} 条
                </span>
              </div>
              <div className="wb-metric-tile">
                <span className="wb-metric-label">已复盘</span>
                <span className="wb-metric-value tabular-nums">
                  {weeklyReport.reviewedCount} 条
                </span>
              </div>
            </div>

            <pre
              className="sketch-mono"
              style={{
                margin: 0,
                padding: 12,
                borderRadius: 'var(--radius-md)',
                border: '1px solid var(--sketch-ink-faint)',
                backgroundColor: 'var(--sketch-subtle-paper)',
                whiteSpace: 'pre-wrap',
                fontSize: 'var(--text-caption)',
                lineHeight: 1.55,
              }}
              data-testid="weekly-markdown-preview"
            >
              {weeklyMarkdown}
            </pre>
          </div>
        )}
      </div>
    </dialog>
  );
}
