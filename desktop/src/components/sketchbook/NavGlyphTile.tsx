import type { NavTab } from '../../state/preferences';

export interface NavGlyphTileProps {
  tab: NavTab;
  active?: boolean;
}

const TILE_INK = 'var(--sketch-ink)';
const TILE_BORDER = 'color-mix(in srgb, var(--sketch-ink) 78%, transparent)';
const TILE_FAINT = 'color-mix(in srgb, var(--sketch-ink) 45%, transparent)';

// 9 golden-angle points matching BrandGlyphs.swift:80-83 for "today" (svgY = 22 - swiftY)
const GOLDEN_POINTS: ReadonlyArray<{ cx: number; cy: number; r: number }> = [
  { cx: 11, cy: 11, r: 1.7 },
  ...Array.from({ length: 8 }, (_, idx) => {
    const n = idx + 1;
    const angle = (n * 137.508 * Math.PI) / 180;
    const radius = 2.05 * Math.sqrt(n);
    return {
      cx: Number((11 + radius * Math.cos(angle)).toFixed(2)),
      cy: Number((11 - radius * Math.sin(angle)).toFixed(2)),
      r: Number((0.8 + 0.13 * n).toFixed(2)),
    };
  }),
];

export function NavGlyphTile({ tab, active = false }: NavGlyphTileProps) {
  const renderGlyph = () => {
    switch (tab) {
      case 'today':
        return (
          <>
            {GOLDEN_POINTS.map((pt, idx) => (
              <circle
                key={idx}
                cx={pt.cx}
                cy={pt.cy}
                r={pt.r}
                fill={TILE_INK}
                stroke="none"
              />
            ))}
          </>
        );

      case 'schedule':
        return (
          <>
            <rect
              x="5.5"
              y="6"
              width="11"
              height="10.5"
              rx="2.2"
              stroke={TILE_INK}
              strokeWidth="1.35"
            />
            <line x1="5.5" y1="9.6" x2="16.5" y2="9.6" stroke={TILE_FAINT} strokeWidth="1.2" />
            <line x1="8.6" y1="4.8" x2="8.6" y2="6.8" stroke={TILE_INK} strokeWidth="1.35" />
            <line x1="13.4" y1="4.8" x2="13.4" y2="6.8" stroke={TILE_INK} strokeWidth="1.35" />
            <circle cx="13.1" cy="13.3" r="1.5" fill="#FFC24A" stroke="none" />
          </>
        );

      case 'review':
        return (
          <>
            <line x1="5.5" y1="16.4" x2="16.5" y2="16.4" stroke={TILE_FAINT} strokeWidth="1.2" />
            <polyline
              points="5.5,14 9,11 11.8,12.6 15.6,7.6"
              stroke={TILE_INK}
              strokeWidth="1.45"
            />
            <circle cx="15.6" cy="7.6" r="1.75" fill="#2FC79A" stroke="none" />
          </>
        );

      case 'accounts':
        return (
          <>
            <circle cx="10" cy="8.4" r="2.6" stroke={TILE_INK} strokeWidth="1.35" />
            <path d="M 5.6,16.4 A 4.4,4.4 0 0 1 14.4,16.4" stroke={TILE_INK} strokeWidth="1.35" />
            <circle cx="15.7" cy="6.8" r="1.5" fill="#7A7F9E" stroke="none" />
          </>
        );

      case 'benchmarks':
        return (
          <>
            <rect
              x="4.8"
              y="6.2"
              width="12.4"
              height="9.6"
              rx="2.2"
              stroke={TILE_INK}
              strokeWidth="1.35"
            />
            <polygon points="9.6,9 9.6,13 13,11" fill={TILE_INK} stroke="none" />
            <circle cx="16.6" cy="6.2" r="1.55" fill="#FF6B8A" stroke="none" />
          </>
        );

      case 'settings':
        return (
          <>
            <line x1="5.2" y1="8.2" x2="16.8" y2="8.2" stroke={TILE_FAINT} strokeWidth="1.3" />
            <circle cx="9.2" cy="8.2" r="1.8" fill="var(--sketch-card-paper)" stroke={TILE_INK} strokeWidth="1.35" />
            <line x1="5.2" y1="13.8" x2="16.8" y2="13.8" stroke={TILE_FAINT} strokeWidth="1.3" />
            <circle cx="13.6" cy="13.8" r="1.8" fill="var(--sketch-brand-blue)" stroke="none" />
          </>
        );
    }
  };

  return (
    <svg
      width="22"
      height="22"
      viewBox="0 0 22 22"
      fill="none"
      strokeLinecap="round"
      strokeLinejoin="round"
      aria-hidden="true"
      data-active={active ? 'true' : 'false'}
      style={{ flexShrink: 0 }}
    >
      <rect
        x="0.75"
        y="0.75"
        width="20.5"
        height="20.5"
        rx="5.4"
        fill="var(--sketch-card-paper)"
        stroke={active ? TILE_INK : TILE_BORDER}
        strokeWidth="1.25"
      />
      {renderGlyph()}
    </svg>
  );
}
