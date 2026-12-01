export interface BrandMarkProps {
  size?: number;
}

const GOLDEN_ANGLE = Math.PI * (3 - Math.sqrt(5)); // ≈ 137.508°

// Exact A5 极简细环 (Minimalist Wireframe Phyllotaxis) ported from macos/Assets/icon-source/draw-icon.swift
// Uses the compact 13-ring tiny/badge geometry (k=0 warm vermilion heart seed, k=1..12 ink wireframe rings)
const BRAND_RINGS: ReadonlyArray<{
  k: number;
  cx: number;
  cy: number;
  r: number;
  sw: number;
}> = Array.from({ length: 13 }, (_, k) => {
  const count = 13;
  const t = k / (count - 1);
  // Scaled cleanly into a 24x24 viewBox (center = 12, 12; body inset = 2.2)
  const maxR = 6.2;
  const minD = 1.65;
  const maxD = 3.05;
  const dist = maxR * Math.sqrt(t);
  const angle = k * GOLDEN_ANGLE - Math.PI / 2;
  const diameter = minD + (maxD - minD) * Math.pow(t, 0.82);
  const rad = diameter / 2;
  const sw = 0.42 + t * 0.46;
  return {
    k,
    cx: Number((12 + dist * Math.cos(angle)).toFixed(2)),
    cy: Number((12 + dist * Math.sin(angle)).toFixed(2)),
    r: Number((k === 0 ? rad * 1.15 : rad).toFixed(2)),
    sw: Number(sw.toFixed(2)),
  };
});

/**
 * Authentic 积微 Inchwise brand mark (A5 极简细环):
 * architectural squircle drafting tile with 12 golden-angle ink wireframe rings
 * expanding around a single warm vermilion heart seed.
 */
export function BrandMark({ size = 22 }: BrandMarkProps) {
  return (
    <svg
      width={size}
      height={size}
      viewBox="0 0 24 24"
      fill="none"
      aria-hidden="true"
      className="sketch-brand-mark"
      style={{ flexShrink: 0 }}
    >
      <rect
        x="1"
        y="1"
        width="22"
        height="22"
        rx="5.6"
        fill="var(--sketch-card-paper)"
        stroke="var(--sketch-ink-border)"
        strokeWidth="1.1"
      />
      {BRAND_RINGS.map((ring) =>
        ring.k === 0 ? (
          <circle
            key={ring.k}
            cx={ring.cx}
            cy={ring.cy}
            r={ring.r}
            fill="var(--sketch-seed-vermilion)"
          />
        ) : (
          <circle
            key={ring.k}
            cx={ring.cx}
            cy={ring.cy}
            r={ring.r}
            fill="var(--sketch-card-paper)"
            stroke="var(--sketch-ink)"
            strokeWidth={ring.sw}
          />
        ),
      )}
    </svg>
  );
}
