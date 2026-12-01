import type { FollowerInsightItem } from '../../domain/followerTrends';

export interface FollowerInsightsCardProps {
  insights: FollowerInsightItem[];
}

export function FollowerInsightsCard({ insights }: FollowerInsightsCardProps) {
  if (insights.length === 0) {
    return null;
  }

  const lead = insights[0];

  return (
    <details
      className="sketch-disclosure"
      data-testid="follower-insights-card"
    >
      <summary className="sketch-disclosure-summary">
        <span style={{ display: 'inline-flex', alignItems: 'baseline', gap: '8px', minWidth: 0, flex: 1 }}>
          <strong style={{ fontSize: '12.5px', fontWeight: 600, flexShrink: 0 }}>
            近 7 天数据解读
          </strong>
          <span
            style={{
              fontSize: '12px',
              color: 'var(--sketch-ink-muted)',
              overflow: 'hidden',
              textOverflow: 'ellipsis',
              whiteSpace: 'nowrap',
            }}
          >
            {lead.prefix}
            <strong style={{ color: 'var(--sketch-ink)', fontWeight: 600 }}>
              {lead.highlight}
            </strong>
            {lead.suffix}
          </span>
        </span>
        <span style={{ fontSize: '11px', color: 'var(--sketch-ink-muted)', flexShrink: 0 }}>
          共 {insights.length} 条
        </span>
      </summary>

      <div className="sketch-disclosure-body">
        <ul
          style={{
            listStyle: 'none',
            margin: 0,
            padding: 0,
            display: 'flex',
            flexDirection: 'column',
            gap: '6px',
          }}
        >
          {insights.map((item) => (
            <li
              key={item.id}
              style={{
                display: 'flex',
                alignItems: 'baseline',
                gap: '8px',
                fontSize: '12.5px',
                lineHeight: 1.5,
              }}
            >
              <span
                className="sketch-badge sketch-badge--muted"
                style={{ flexShrink: 0 }}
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
    </details>
  );
}
