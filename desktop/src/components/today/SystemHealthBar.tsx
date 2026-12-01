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
  const visibleSignals = showAll ? signals : attentionSignals;

  // Match native macOS SystemHealthBar.showsOnlyAttention: completely quiet when all-clear
  if (visibleSignals.length === 0) {
    return null;
  }

  return (
    <div className="sketch-health-bar" data-testid="system-health-bar">
      {visibleSignals.map((sig) => (
        <button
          key={sig.id}
          type="button"
          className="sketch-health-item"
          data-level={sig.level}
          data-testid={`health-pill-${sig.id}`}
          title={sig.tooltip}
          aria-label={`${sig.label}：${sig.detail}。${sig.tooltip}`}
          onClick={() => onNavigate(sig.target)}
        >
          <span className="sketch-health-dot" aria-hidden="true" />
          <span className="sketch-health-label">{sig.label}</span>
          <span className="sketch-health-detail">{sig.detail}</span>
        </button>
      ))}
      {signals.length > attentionSignals.length ? (
        <button
          type="button"
          className="sketch-health-toggle"
          onClick={() => setShowAll((prev) => !prev)}
          data-testid="health-toggle-all"
        >
          {showAll ? '收起' : '更多'}
        </button>
      ) : null}
    </div>
  );
}
