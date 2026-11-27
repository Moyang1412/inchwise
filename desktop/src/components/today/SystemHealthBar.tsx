import { useState } from 'react';
import type { SystemHealthSignal } from '../../domain/followerTrends';
import type { NavigationTarget } from '../../state/navigation';

export interface SystemHealthBarProps {
  signals: SystemHealthSignal[];
  onNavigate: (target: NavigationTarget) => void;
}

export function SystemHealthBar({ signals, onNavigate }: SystemHealthBarProps) {
  const [showAll, setShowAll] = useState(false);

  const attentionSignals = signals.filter((s) => s.level === 'attention');
  const visibleSignals =
    showAll || attentionSignals.length === 0 ? signals : attentionSignals;

  return (
    <div className="sketch-health-bar" data-testid="system-health-bar">
      {visibleSignals.map((sig) => (
        <button
          key={sig.id}
          type="button"
          className="sketch-health-pill"
          data-level={sig.level}
          data-testid={`health-pill-${sig.id}`}
          title={sig.tooltip}
          aria-label={`${sig.label}：${sig.detail}。${sig.tooltip}`}
          onClick={() => onNavigate(sig.target)}
        >
          <span className="sketch-health-dot" aria-hidden="true" />
          <span>{sig.label}</span>
          <span style={{ color: 'var(--sketch-ink-muted)' }}>{sig.detail}</span>
        </button>
      ))}
      {attentionSignals.length > 0 && attentionSignals.length < signals.length ? (
        <button
          type="button"
          className="sketch-btn sketch-btn--inline sketch-btn--sm"
          onClick={() => setShowAll((prev) => !prev)}
          data-testid="health-toggle-all"
        >
          {showAll ? '只看提醒' : '全部状态'}
        </button>
      ) : null}
    </div>
  );
}
