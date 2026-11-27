import type { FollowerInsightItem } from '../../domain/followerTrends';
import { SketchCard } from '../sketchbook';

export interface FollowerInsightsCardProps {
  insights: FollowerInsightItem[];
}

const TONE_COLORS: Record<FollowerInsightItem['tone'], string> = {
  green: 'var(--sketch-positive-green)',
  amber: 'var(--sketch-warning-amber)',
  blue: 'var(--sketch-link-blue)',
  purple: 'var(--sketch-purple-text)',
};

export function FollowerInsightsCard({ insights }: FollowerInsightsCardProps) {
  if (insights.length === 0) {
    return null;
  }

  return (
    <SketchCard variant="raised" data-testid="follower-insights-card">
      <div style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}>
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <h2 style={{ margin: 0, fontSize: '14px', fontWeight: 600 }}>近 7 天数据解读</h2>
          <span style={{ fontSize: '11px', color: 'var(--sketch-ink-muted)' }}>
            本地实时计算 · 不消耗额度
          </span>
        </div>
        <ul
          style={{
            listStyle: 'none',
            margin: 0,
            padding: 0,
            display: 'flex',
            flexDirection: 'column',
            gap: '8px',
          }}
        >
          {insights.map((item) => (
            <li
              key={item.id}
              style={{
                display: 'flex',
                alignItems: 'baseline',
                gap: '8px',
                fontSize: '13px',
                lineHeight: 1.5,
              }}
            >
              <span
                className="sketch-badge"
                style={{
                  borderColor: TONE_COLORS[item.tone],
                  color: TONE_COLORS[item.tone],
                  flexShrink: 0,
                }}
              >
                {item.tag}
              </span>
              <span style={{ color: 'var(--sketch-ink-muted)' }}>
                {item.prefix}
                <strong style={{ color: 'var(--sketch-ink)', fontWeight: 600 }}>
                  {item.highlight}
                </strong>
                {item.suffix}
              </span>
            </li>
          ))}
        </ul>
      </div>
    </SketchCard>
  );
}
