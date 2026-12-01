import type { NavTab } from '../../state/preferences';

export interface NavGlyphTileProps {
  tab: NavTab;
  active?: boolean;
}

const ACCENT_MAP: Record<NavTab, string> = {
  today: 'var(--accent-today)',
  schedule: 'var(--accent-schedule)',
  review: 'var(--accent-review)',
  accounts: 'var(--accent-accounts)',
  benchmarks: 'var(--accent-benchmarks)',
  settings: 'var(--accent-settings)',
};

/**
 * Apple HIG macOS Sidebar SF-Symbols-grade vector glyph.
 * Quiet monochrome when resting; illuminates with its dedicated page accent
 * and subtle inner tint fill when selected.
 */
export function NavGlyphTile({ tab, active = false }: NavGlyphTileProps) {
  const fillOpacity = active ? 0.16 : 0;
  const activeColor = active ? ACCENT_MAP[tab] : undefined;

  const renderGlyph = () => {
    switch (tab) {
      case 'today':
        return (
          <>
            <circle
              cx="9"
              cy="9"
              r="6.5"
              fill="currentColor"
              fillOpacity={fillOpacity}
              stroke="currentColor"
              strokeWidth="1.45"
            />
            <circle
              cx="9"
              cy="9"
              r="1.8"
              fill={active ? 'var(--sketch-seed-vermilion)' : 'currentColor'}
            />
            <line x1="9" y1="4.4" x2="9" y2="5.4" stroke="currentColor" strokeWidth="1.45" />
            <line x1="9" y1="12.6" x2="9" y2="13.6" stroke="currentColor" strokeWidth="1.45" />
            <line x1="4.4" y1="9" x2="5.4" y2="9" stroke="currentColor" strokeWidth="1.45" />
            <line x1="12.6" y1="9" x2="13.6" y2="9" stroke="currentColor" strokeWidth="1.45" />
          </>
        );

      case 'schedule':
        return (
          <>
            <rect
              x="2.5"
              y="3.5"
              width="13"
              height="12"
              rx="2.6"
              fill="currentColor"
              fillOpacity={fillOpacity}
              stroke="currentColor"
              strokeWidth="1.45"
            />
            <line x1="2.5" y1="7.2" x2="15.5" y2="7.2" stroke="currentColor" strokeWidth="1.35" />
            <line x1="6.2" y1="2" x2="6.2" y2="4.4" stroke="currentColor" strokeWidth="1.45" />
            <line x1="11.8" y1="2" x2="11.8" y2="4.4" stroke="currentColor" strokeWidth="1.45" />
            <circle cx="6.5" cy="10.6" r="1.1" fill="currentColor" />
            <circle cx="11.5" cy="10.6" r="1.1" fill="currentColor" />
          </>
        );

      case 'review':
        return (
          <>
            <rect
              x="2.3"
              y="2.8"
              width="13.4"
              height="12.4"
              rx="2.6"
              fill="currentColor"
              fillOpacity={fillOpacity}
              stroke="currentColor"
              strokeWidth="1.45"
            />
            <polyline
              points="5.2,11.6 7.9,8.9 10.2,10.5 13.1,6.6"
              stroke="currentColor"
              strokeWidth="1.5"
            />
            <circle cx="13.1" cy="6.6" r="1.35" fill="currentColor" />
          </>
        );

      case 'accounts':
        return (
          <>
            <circle
              cx="9"
              cy="6.4"
              r="2.9"
              fill="currentColor"
              fillOpacity={fillOpacity}
              stroke="currentColor"
              strokeWidth="1.45"
            />
            <path
              d="M3.6 15.1C4.3 12.4 6.4 11.1 9 11.1C11.6 11.1 13.7 12.4 14.4 15.1"
              stroke="currentColor"
              strokeWidth="1.45"
            />
          </>
        );

      case 'benchmarks':
        return (
          <>
            <rect
              x="2.2"
              y="3.5"
              width="13.6"
              height="11"
              rx="2.6"
              fill="currentColor"
              fillOpacity={fillOpacity}
              stroke="currentColor"
              strokeWidth="1.45"
            />
            <polygon points="7.6,6.8 7.6,11.2 11.5,9" fill="currentColor" />
          </>
        );

      case 'settings':
        return (
          <>
            <line x1="3" y1="6.2" x2="15" y2="6.2" stroke="currentColor" strokeWidth="1.45" />
            <circle
              cx="7"
              cy="6.2"
              r="2"
              fill="var(--sketch-sidebar-paper)"
              stroke="currentColor"
              strokeWidth="1.45"
            />
            <line x1="3" y1="11.8" x2="15" y2="11.8" stroke="currentColor" strokeWidth="1.45" />
            <circle
              cx="11.2"
              cy="11.8"
              r="2"
              fill="var(--sketch-sidebar-paper)"
              stroke="currentColor"
              strokeWidth="1.45"
            />
          </>
        );
    }
  };

  return (
    <svg
      width="17"
      height="17"
      viewBox="0 0 18 18"
      fill="none"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      data-active={active ? 'true' : 'false'}
      data-nav-glyph={tab}
      className="sketch-nav-glyph"
      style={{ flexShrink: 0, color: activeColor }}
    >
      {renderGlyph()}
    </svg>
  );
}
