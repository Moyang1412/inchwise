import {
  useId,
  useMemo,
  useRef,
  useState,
  type KeyboardEvent as ReactKeyboardEvent,
  type MouseEvent as ReactMouseEvent,
} from 'react';
import {
  formatMonthDay,
  type FollowerTrendResult,
  type PublishedWorkItem,
} from '../../domain/followerTrends';
import {
  formatCompactNumber,
  getPlatformChartColor,
  normalizePlatformName,
} from '../sketchbook';

export interface FollowerGrowthChartProps {
  trend: FollowerTrendResult;
  mode: 'gain' | 'total';
  works: PublishedWorkItem[];
  highlightedPlatform: string | null;
  onSelectWork: (work: PublishedWorkItem) => void;
}

const SVG_WIDTH = 760;
const SVG_HEIGHT = 250;
const PLOT_TOP = 16;
const PLOT_BOTTOM = 186;
const BAR_TOP = 198;
const BAR_HEIGHT = 26;
const AXIS_BOTTOM = 244;

function computeNiceTicks(minVal: number, maxVal: number): number[] {
  const span = Math.max(10, maxVal - minVal);
  const rawStep = span / 3;
  const pow = Math.pow(10, Math.floor(Math.log10(rawStep)));
  const candidates = [1, 2, 2.5, 5, 10];
  let step = pow;
  for (const c of candidates) {
    if (c * pow >= rawStep) {
      step = c * pow;
      break;
    }
  }
  const start = Math.ceil(minVal / step) * step;
  const ticks: number[] = [];
  for (let v = start; v <= maxVal; v += step) {
    ticks.push(Math.round(v));
    if (ticks.length >= 4) break;
  }
  return ticks;
}

function buildSegmentedPath(
  coords: Array<{ x: number; y: number } | null>,
): string[] {
  const paths: string[] = [];
  let current: Array<{ x: number; y: number }> = [];
  for (const pt of coords) {
    if (pt) {
      current.push(pt);
    } else if (current.length > 0) {
      paths.push(
        current
          .map((p, idx) => `${idx === 0 ? 'M' : 'L'} ${p.x.toFixed(1)} ${p.y.toFixed(1)}`)
          .join(' '),
      );
      current = [];
    }
  }
  if (current.length > 0) {
    paths.push(
      current
        .map((p, idx) => `${idx === 0 ? 'M' : 'L'} ${p.x.toFixed(1)} ${p.y.toFixed(1)}`)
        .join(' '),
    );
  }
  return paths;
}

export function FollowerGrowthChart({
  trend,
  mode,
  works,
  highlightedPlatform,
  onSelectWork,
}: FollowerGrowthChartProps) {
  const patternId = useId();
  const containerRef = useRef<HTMLDivElement | null>(null);
  const svgRef = useRef<SVGSVGElement | null>(null);
  const [activeIndex, setActiveIndex] = useState<number | null>(null);
  const [containerWidth, setContainerWidth] = useState<number>(SVG_WIDTH);

  const dates = trend.displayedDates;
  const numDays = dates.length;
  const leftMargin = mode === 'total' ? 48 : 14;
  const rightMargin = mode === 'gain' ? 148 : 16;
  const plotWidth = Math.max(120, SVG_WIDTH - leftMargin - rightMargin);
  const plotMaxX = leftMargin + plotWidth;

  const xForIndex = (idx: number) => {
    if (numDays <= 1) return leftMargin + plotWidth / 2;
    return leftMargin + (idx / (numDays - 1)) * plotWidth;
  };

  // Compute series coordinates depending on mode
  const chartModel = useMemo(() => {
    if (mode === 'gain') {
      const seriesList = trend.platformSeries.map((s) => {
        const anchor =
          s.baselineFollowers ??
          s.points.find((v): v is number => v !== null) ??
          null;
        const gainPoints = s.points.map((v) =>
          v !== null && anchor !== null ? v - anchor : null,
        );
        return {
          platform: s.platform,
          color: getPlatformChartColor(s.platform),
          points: gainPoints,
          rawPoints: s.points,
          currentFollowers: s.currentFollowers,
          periodDelta: s.periodDelta ?? s.rangeGain?.value ?? null,
        };
      });

      const allVals: number[] = [0];
      for (const s of seriesList) {
        for (const v of s.points) {
          if (v !== null) allVals.push(v);
        }
      }
      const rawMin = Math.min(...allVals);
      const rawMax = Math.max(...allVals);
      const spread = Math.max(10, rawMax - rawMin);
      const pad = Math.max(2, spread * 0.12);
      const yMin = rawMin - pad;
      const yMax = rawMax + pad;
      const yForVal = (v: number) =>
        PLOT_BOTTOM - ((v - yMin) / (yMax - yMin)) * (PLOT_BOTTOM - PLOT_TOP);

      // Compute right-side end labels with collision push
      const rawLabels = seriesList
        .map((s) => {
          let lastIdx = -1;
          for (let i = s.points.length - 1; i >= 0; i--) {
            if (s.points[i] !== null) {
              lastIdx = i;
              break;
            }
          }
          if (lastIdx === -1) return null;
          const lastGain = s.points[lastIdx]!;
          const rawY = yForVal(lastGain);
          return {
            platform: s.platform,
            color: s.color,
            rawY,
            y: rawY,
            lastIdx,
            currentFollowers: s.currentFollowers,
            periodDelta: s.periodDelta,
          };
        })
        .filter((item): item is NonNullable<typeof item> => item !== null)
        .sort((a, b) => a.rawY - b.rawY);

      const minGap = 15;
      for (let i = 1; i < rawLabels.length; i++) {
        if (rawLabels[i].y - rawLabels[i - 1].y < minGap) {
          rawLabels[i].y = rawLabels[i - 1].y + minGap;
        }
      }
      if (rawLabels.length > 0 && rawLabels[rawLabels.length - 1].y > PLOT_BOTTOM) {
        const overflow = rawLabels[rawLabels.length - 1].y - PLOT_BOTTOM;
        for (const lbl of rawLabels) {
          lbl.y -= overflow;
        }
      }

      return {
        kind: 'gain' as const,
        seriesList,
        yForVal,
        zeroY: yForVal(0),
        endLabels: rawLabels,
      };
    }

    // Total mode
    const activeSeries = highlightedPlatform
      ? trend.platformSeries.find(
          (s) => s.platform === normalizePlatformName(highlightedPlatform),
        ) ?? null
      : null;

    const totalPoints = activeSeries ? activeSeries.points : trend.allTotals;
    const totalColor = activeSeries
      ? getPlatformChartColor(activeSeries.platform)
      : 'var(--sketch-ink)';
    const labelName = activeSeries ? activeSeries.platform : '全平台';
    const nonNull = totalPoints.filter((v): v is number => v !== null);
    const low = nonNull.length > 0 ? Math.min(...nonNull) : 0;
    const high = nonNull.length > 0 ? Math.max(...nonNull) : 100;
    const spread = Math.max(high - low, Math.max(10, Math.floor(high / 50)));
    const pad = Math.max(1, Math.floor(spread / 8));
    const yMin = Math.max(0, low - pad);
    const yMax = high + pad;
    const yForVal = (v: number) =>
      PLOT_BOTTOM - ((v - yMin) / Math.max(1, yMax - yMin)) * (PLOT_BOTTOM - PLOT_TOP);
    const ticks = computeNiceTicks(yMin, yMax);

    return {
      kind: 'total' as const,
      labelName,
      totalPoints,
      totalColor,
      yForVal,
      ticks,
      lateStartNote: activeSeries ? null : trend.lateStartNote,
    };
  }, [mode, trend, highlightedPlatform]);

  // Daily bars data
  const barModel = useMemo(() => {
    const activeSeries = highlightedPlatform
      ? trend.platformSeries.find(
          (s) => s.platform === normalizePlatformName(highlightedPlatform),
        ) ?? null
      : null;

    const bars = dates.map((_, idx) => {
      if (activeSeries) {
        return {
          delta: activeSeries.dailyDeltas[idx] ?? null,
          missing: activeSeries.dailyDeltas[idx] === null ? [activeSeries.platform] : [],
        };
      }
      if (mode === 'total') {
        const d = trend.allDailyDeltas[idx] ?? null;
        const missing =
          d === null
            ? trend.platformSeries
                .filter((s) => s.dailyDeltas[idx] === null)
                .map((s) => s.platform)
            : [];
        return { delta: d, missing };
      }
      // Gain mode: sum available platform dailyDeltas on that day
      let sum = 0;
      let hasAny = false;
      const missing: string[] = [];
      for (const s of trend.platformSeries) {
        const d = s.dailyDeltas[idx];
        if (d !== null) {
          sum += d;
          hasAny = true;
        } else {
          missing.push(s.platform);
        }
      }
      return { delta: hasAny ? sum : null, missing };
    });

    const maxAbs = Math.max(
      1,
      ...bars.map((b) => (b.delta !== null ? Math.abs(b.delta) : 0)),
    );
    const spacing = numDays > 1 ? plotWidth / (numDays - 1) : plotWidth;
    const barWidth = Math.max(1, Math.min(6, spacing * 0.7));

    return { bars, maxAbs, barWidth };
  }, [dates, highlightedPlatform, mode, numDays, plotWidth, trend]);

  // Published work dots inside displayed dates
  const workDots = useMemo(() => {
    const dateIdxMap = new Map<string, number>();
    dates.forEach((d, idx) => dateIdxMap.set(d, idx));

    const scopedIds = new Set(trend.filteredAccounts.map((a) => a.id));
    const dots: Array<{
      work: PublishedWorkItem;
      dayIdx: number;
      x: number;
      y: number;
      color: string;
    }> = [];

    for (const work of works) {
      if (!scopedIds.has(work.accountId) || !work.publishedDay) continue;
      const dayIdx = dateIdxMap.get(work.publishedDay);
      if (dayIdx === undefined) continue;

      let yVal: number | null = null;
      if (chartModel.kind === 'gain') {
        const s = chartModel.seriesList.find((item) => item.platform === work.platform);
        if (!s) continue;
        for (let i = dayIdx; i >= 0; i--) {
          if (s.points[i] !== null) {
            yVal = chartModel.yForVal(s.points[i]!);
            break;
          }
        }
        if (yVal === null) yVal = chartModel.zeroY;
      } else {
        for (let i = dayIdx; i >= 0; i--) {
          if (chartModel.totalPoints[i] !== null) {
            yVal = chartModel.yForVal(chartModel.totalPoints[i]!);
            break;
          }
        }
        if (yVal === null) yVal = (PLOT_TOP + PLOT_BOTTOM) / 2;
      }

      dots.push({
        work,
        dayIdx,
        x: xForIndex(dayIdx),
        y: yVal,
        color: getPlatformChartColor(work.platform),
      });
    }
    return dots;
  }, [chartModel, dates, trend.filteredAccounts, works]);

  const handlePointerMove = (e: ReactMouseEvent<SVGSVGElement>) => {
    if (numDays === 0 || !svgRef.current) return;
    const rect = svgRef.current.getBoundingClientRect();
    if (rect.width <= 0) return;
    setContainerWidth(rect.width);
    const scaleX = SVG_WIDTH / rect.width;
    const svgX = (e.clientX - rect.left) * scaleX;
    const ratio = numDays <= 1 ? 0 : (svgX - leftMargin) / plotWidth;
    const idx = Math.max(0, Math.min(numDays - 1, Math.round(ratio * (numDays - 1))));
    setActiveIndex(idx);
  };

  const handleKeyDown = (e: ReactKeyboardEvent<SVGSVGElement>) => {
    if (numDays === 0) return;
    if (e.key === 'ArrowLeft') {
      e.preventDefault();
      setActiveIndex((prev) =>
        prev === null ? numDays - 1 : Math.max(0, prev - 1),
      );
    } else if (e.key === 'ArrowRight') {
      e.preventDefault();
      setActiveIndex((prev) => (prev === null ? 0 : Math.min(numDays - 1, prev + 1)));
    } else if (e.key === 'Escape') {
      setActiveIndex(null);
    }
  };

  const hasAnyPlotData =
    chartModel.kind === 'gain'
      ? chartModel.seriesList.some((s) => s.points.some((p) => p !== null))
      : chartModel.totalPoints.some((p) => p !== null);

  if (!hasAnyPlotData) {
    return (
      <div
        className="sketch-card sketch-card--subtle"
        style={{ textAlign: 'center', padding: '24px' }}
        data-testid="today-chart-empty"
      >
        <p style={{ margin: 0, fontSize: '13px', color: 'var(--sketch-ink-muted)' }}>
          近 {trend.days} 天暂无可绘制的生效快照，刷新或手动录入数据后将自动生成趋势曲线。
        </p>
      </div>
    );
  }

  const activeDate = activeIndex !== null ? dates[activeIndex] : null;
  const activeDayWorks =
    activeDate !== null
      ? works.filter(
          (w) =>
            w.publishedDay === activeDate &&
            trend.filteredAccounts.some((a) => a.id === w.accountId),
        )
      : [];

  const activeSvgX = activeIndex !== null ? xForIndex(activeIndex) : 0;
  const activePixelX = (activeSvgX / SVG_WIDTH) * containerWidth;
  const tooltipWidth = 240;
  const tooltipLeft =
    activePixelX + 10 + tooltipWidth > containerWidth
      ? Math.max(0, activePixelX - 10 - tooltipWidth)
      : activePixelX + 10;

  const chartAriaSummary = `近 ${trend.days} 天粉丝${mode === 'gain' ? '增量' : '总量'}趋势图，涵盖 ${trend.platformSeries.map((s) => s.platform).join('、')}。使用左右方向键查看每日详情。`;

  const activeBar = activeIndex !== null ? barModel.bars[activeIndex] : null;

  return (
    <div
      ref={containerRef}
      className="sketch-chart-container"
      data-testid="today-growth-chart"
      onMouseLeave={() => setActiveIndex(null)}
    >
      <svg
        ref={svgRef}
        className="sketch-chart-svg"
        viewBox={`0 0 ${SVG_WIDTH} ${SVG_HEIGHT}`}
        tabIndex={0}
        role="img"
        aria-label={chartAriaSummary}
        onMouseMove={handlePointerMove}
        onKeyDown={handleKeyDown}
        data-testid="today-growth-chart-svg"
      >
        <defs>
          <pattern
            id={patternId}
            width="6"
            height="6"
            patternUnits="userSpaceOnUse"
            patternTransform="rotate(45)"
          >
            <line
              x1="0"
              y1="0"
              x2="0"
              y2="6"
              stroke="var(--sketch-ink)"
              strokeWidth="1"
              strokeOpacity="0.12"
            />
          </pattern>
        </defs>

        {chartModel.kind === 'gain' ? (
          <>
            {/* y=0 baseline */}
            <line
              x1={leftMargin}
              y1={chartModel.zeroY}
              x2={plotMaxX}
              y2={chartModel.zeroY}
              stroke="var(--sketch-ink-border)"
              strokeDasharray="3 3"
              strokeWidth="1"
            />

            {/* Platform lines (draw non-highlighted first, highlighted on top) */}
            {[...chartModel.seriesList]
              .sort((a, b) => {
                const normH = highlightedPlatform
                  ? normalizePlatformName(highlightedPlatform)
                  : null;
                if (a.platform === normH) return 1;
                if (b.platform === normH) return -1;
                return 0;
              })
              .map((s) => {
                const normH = highlightedPlatform
                  ? normalizePlatformName(highlightedPlatform)
                  : null;
                const dimmed = normH !== null && s.platform !== normH;
                const coords = s.points.map((v, idx) =>
                  v !== null ? { x: xForIndex(idx), y: chartModel.yForVal(v) } : null,
                );
                const segments = buildSegmentedPath(coords);

                let lastIdx = -1;
                for (let i = coords.length - 1; i >= 0; i--) {
                  if (coords[i]) {
                    lastIdx = i;
                    break;
                  }
                }
                const lastCoord = lastIdx >= 0 ? coords[lastIdx] : null;

                // Wash area for contiguous points
                const validCoords = coords.filter(
                  (c): c is { x: number; y: number } => c !== null,
                );
                const areaPath =
                  validCoords.length >= 2
                    ? `${validCoords.map((p, idx) => `${idx === 0 ? 'M' : 'L'} ${p.x.toFixed(1)} ${p.y.toFixed(1)}`).join(' ')} L ${validCoords[validCoords.length - 1].x.toFixed(1)} ${chartModel.zeroY.toFixed(1)} L ${validCoords[0].x.toFixed(1)} ${chartModel.zeroY.toFixed(1)} Z`
                    : null;

                return (
                  <g
                    key={s.platform}
                    opacity={dimmed ? 0.22 : 1}
                    data-platform-line={s.platform}
                  >
                    {areaPath ? (
                      <path d={areaPath} fill={s.color} fillOpacity={0.04} />
                    ) : null}
                    {segments.map((d, segIdx) => (
                      <path
                        key={segIdx}
                        d={d}
                        fill="none"
                        stroke={s.color}
                        strokeWidth="2"
                        strokeLinecap="round"
                        strokeLinejoin="round"
                      />
                    ))}
                    {lastCoord && lastIdx < numDays - 1 ? (
                      <line
                        x1={lastCoord.x}
                        y1={lastCoord.y}
                        x2={plotMaxX}
                        y2={lastCoord.y}
                        stroke={s.color}
                        strokeWidth="1.5"
                        strokeDasharray="2 4"
                      />
                    ) : null}
                    {lastCoord ? (
                      <circle cx={lastCoord.x} cy={lastCoord.y} r="3" fill={s.color} />
                    ) : null}
                  </g>
                );
              })}

            {/* Right-side collision-resolved labels */}
            {chartModel.endLabels.map((lbl) => {
              const normH = highlightedPlatform
                ? normalizePlatformName(highlightedPlatform)
                : null;
              const dimmed = normH !== null && lbl.platform !== normH;
              const deltaText =
                lbl.periodDelta !== null
                  ? lbl.periodDelta >= 0
                    ? `+${formatCompactNumber(lbl.periodDelta)}`
                    : `-${formatCompactNumber(Math.abs(lbl.periodDelta))}`
                  : '';
              return (
                <g key={lbl.platform} opacity={dimmed ? 0.22 : 1}>
                  <circle cx={plotMaxX + 10} cy={lbl.y} r="3.5" fill={lbl.color} />
                  <text
                    x={plotMaxX + 18}
                    y={lbl.y + 3.5}
                    fontSize="11"
                    fill="var(--sketch-ink)"
                    className="tabular-nums"
                  >
                    {lbl.platform} {formatCompactNumber(lbl.currentFollowers ?? 0)}{' '}
                    {deltaText}
                  </text>
                </g>
              );
            })}
          </>
        ) : (
          <>
            {/* Total mode Y ticks */}
            {chartModel.ticks.map((tick) => {
              const y = chartModel.yForVal(tick);
              return (
                <g key={tick}>
                  <line
                    x1={leftMargin}
                    y1={y}
                    x2={plotMaxX}
                    y2={y}
                    stroke="var(--sketch-ink-faint)"
                    strokeDasharray="3 3"
                    strokeWidth="1"
                  />
                  <text
                    x={leftMargin - 6}
                    y={y + 3.5}
                    textAnchor="end"
                    fontSize="10"
                    fill="var(--sketch-ink-muted)"
                    className="tabular-nums"
                  >
                    {formatCompactNumber(tick)}
                  </text>
                </g>
              );
            })}

            {(() => {
              const coords = chartModel.totalPoints.map((v, idx) =>
                v !== null ? { x: xForIndex(idx), y: chartModel.yForVal(v) } : null,
              );
              const segments = buildSegmentedPath(coords);
              const valid = coords.filter((c): c is { x: number; y: number } => c !== null);
              const hatchArea =
                valid.length >= 2
                  ? `${valid.map((p, idx) => `${idx === 0 ? 'M' : 'L'} ${p.x.toFixed(1)} ${p.y.toFixed(1)}`).join(' ')} L ${valid[valid.length - 1].x.toFixed(1)} ${PLOT_BOTTOM} L ${valid[0].x.toFixed(1)} ${PLOT_BOTTOM} Z`
                  : null;
              const lastCoord = valid[valid.length - 1] ?? null;

              return (
                <g>
                  {hatchArea ? <path d={hatchArea} fill={`url(#${patternId})`} /> : null}
                  {segments.map((d, i) => (
                    <path
                      key={i}
                      d={d}
                      fill="none"
                      stroke={chartModel.totalColor}
                      strokeWidth="2"
                      strokeLinecap="round"
                      strokeLinejoin="round"
                    />
                  ))}
                  {lastCoord ? (
                    <circle cx={lastCoord.x} cy={lastCoord.y} r="3.5" fill={chartModel.totalColor} />
                  ) : null}
                </g>
              );
            })()}

            {chartModel.lateStartNote ? (
              <text
                x={leftMargin + 12}
                y={(PLOT_TOP + PLOT_BOTTOM) / 2}
                fontSize="11"
                fill="var(--sketch-ink-muted)"
              >
                {chartModel.lateStartNote}
              </text>
            ) : null}
          </>
        )}

        {/* Daily delta bars (bottom 30px track) */}
        <line
          x1={leftMargin}
          y1={BAR_TOP + BAR_HEIGHT}
          x2={plotMaxX}
          y2={BAR_TOP + BAR_HEIGHT}
          stroke="var(--sketch-ink-faint)"
          strokeWidth="1"
        />
        {barModel.bars.map((bar, idx) => {
          if (bar.delta === null) return null;
          const x = xForIndex(idx) - barModel.barWidth / 2;
          const h = Math.max(1, (Math.abs(bar.delta) / barModel.maxAbs) * 24);
          const y = BAR_TOP + BAR_HEIGHT - h;
          const fill =
            bar.delta > 0
              ? 'var(--sketch-delta-up)'
              : bar.delta < 0
                ? 'var(--sketch-delta-down)'
                : 'var(--sketch-ink-muted)';
          const opacity = activeIndex !== null && activeIndex !== idx ? 0.35 : 0.85;
          return (
            <rect
              key={dates[idx]}
              x={x}
              y={y}
              width={barModel.barWidth}
              height={h}
              rx="1"
              fill={fill}
              opacity={opacity}
              data-testid={`chart-bar-${dates[idx]}`}
            />
          );
        })}

        {/* Published work dots */}
        {workDots.map((dot) => {
          const normH = highlightedPlatform
            ? normalizePlatformName(highlightedPlatform)
            : null;
          const dimmed = normH !== null && dot.work.platform !== normH;
          return (
            <g
              key={`${dot.work.accountId}-${dot.work.id}`}
              role="button"
              tabIndex={0}
              aria-label={`作品「${dot.work.title}」(${dot.work.platform} ${dot.work.publishedDay})，点击前往复盘`}
              data-testid={`work-dot-${dot.work.id}`}
              style={{ cursor: 'pointer' }}
              opacity={dimmed ? 0.22 : 1}
              onClick={(ev) => {
                ev.stopPropagation();
                onSelectWork(dot.work);
              }}
              onKeyDown={(ev) => {
                if (ev.key === 'Enter' || ev.key === ' ') {
                  ev.preventDefault();
                  ev.stopPropagation();
                  onSelectWork(dot.work);
                }
              }}
            >
              <circle
                cx={dot.x}
                cy={dot.y}
                r="18"
                fill="transparent"
              />
              <circle
                cx={dot.x}
                cy={dot.y}
                r="4"
                fill="var(--sketch-card-paper)"
                stroke={dot.color}
                strokeWidth="1.5"
              />
            </g>
          );
        })}

        {/* Hover/Focus Vertical Guide */}
        {activeIndex !== null ? (
          <line
            x1={activeSvgX}
            y1={PLOT_TOP}
            x2={activeSvgX}
            y2={BAR_TOP + BAR_HEIGHT}
            stroke="var(--sketch-ink-strong-border)"
            strokeWidth="1"
            strokeDasharray="2 2"
          />
        ) : null}

        {/* X Axis start / mid / end dates */}
        {numDays > 0 ? (
          <>
            <text
              x={leftMargin}
              y={AXIS_BOTTOM}
              fontSize="10"
              fill="var(--sketch-ink-muted)"
              textAnchor="start"
            >
              {formatMonthDay(dates[0])}
            </text>
            {numDays >= 5 ? (
              <text
                x={xForIndex(Math.floor((numDays - 1) / 2))}
                y={AXIS_BOTTOM}
                fontSize="10"
                fill="var(--sketch-ink-muted)"
                textAnchor="middle"
              >
                {formatMonthDay(dates[Math.floor((numDays - 1) / 2)])}
              </text>
            ) : null}
            <text
              x={plotMaxX}
              y={AXIS_BOTTOM}
              fontSize="10"
              fill="var(--sketch-ink-muted)"
              textAnchor="end"
            >
              {formatMonthDay(dates[numDays - 1])}
            </text>
          </>
        ) : null}
      </svg>

      {/* Live region for keyboard chart navigation */}
      <div className="visually-hidden" aria-live="polite" data-testid="chart-aria-live">
        {activeIndex !== null && activeDate
          ? `${formatMonthDay(activeDate)} 净变化 ${
              activeBar?.delta !== null && activeBar?.delta !== undefined
                ? activeBar.delta >= 0
                  ? `+${activeBar.delta}`
                  : `${activeBar.delta}`
                : '无数据'
            }`
          : ''}
      </div>

      {/* Boundary-aware floating Tooltip */}
      {activeIndex !== null && activeDate ? (
        <div
          className="sketch-chart-tooltip"
          style={{ left: `${tooltipLeft}px` }}
          data-testid="today-chart-tooltip"
        >
          <div style={{ display: 'flex', justifyContent: 'space-between', fontWeight: 600 }}>
            <span>{formatMonthDay(activeDate)}</span>
            <span className="tabular-nums">
              {activeBar?.delta !== null && activeBar?.delta !== undefined
                ? `净变化 ${activeBar.delta >= 0 ? `+${activeBar.delta}` : activeBar.delta}`
                : '暂无日增数据'}
            </span>
          </div>
          {activeBar && activeBar.missing.length > 0 ? (
            <div style={{ color: 'var(--sketch-warning-amber)' }}>
              当日缺数：{activeBar.missing.join('、')}
            </div>
          ) : null}
          {trend.platformSeries.map((s) => {
            const val = s.points[activeIndex];
            const d = s.dailyDeltas[activeIndex];
            return (
              <div
                key={s.platform}
                style={{ display: 'flex', justifyContent: 'space-between', gap: '8px' }}
              >
                <span style={{ color: 'var(--sketch-ink-muted)' }}>{s.platform}</span>
                <span className="tabular-nums">
                  {val !== null ? formatCompactNumber(val) : '—'}
                  {d !== null ? ` (${d >= 0 ? `+${d}` : d})` : ''}
                </span>
              </div>
            );
          })}
          {activeDayWorks.length > 0 ? (
            <div
              style={{
                borderTop: '1px dashed var(--sketch-ink-faint)',
                paddingTop: '4px',
                marginTop: '2px',
              }}
            >
              <div style={{ fontWeight: 600, marginBottom: '2px' }}>当日发布</div>
              {(activeDayWorks.length > 4
                ? activeDayWorks.slice(0, 3)
                : activeDayWorks
              ).map((w) => (
                <div
                  key={`${w.accountId}-${w.id}`}
                  style={{
                    whiteSpace: 'nowrap',
                    overflow: 'hidden',
                    textOverflow: 'ellipsis',
                    color: 'var(--sketch-ink-muted)',
                  }}
                >
                  [{w.platform}] {w.title}
                </div>
              ))}
              {activeDayWorks.length > 4 ? (
                <div style={{ color: 'var(--sketch-ink-muted)' }}>
                  等 {activeDayWorks.length} 条
                </div>
              ) : null}
            </div>
          ) : null}
        </div>
      ) : null}
    </div>
  );
}
