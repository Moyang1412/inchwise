import { useEffect, type CSSProperties } from 'react';

export interface ConfettiBurstProps {
  burstKey: number;
  onDone?: () => void;
}

const CONFETTI_COLORS = [
  'var(--sketch-seed-vermilion)',
  '#FF7A3D',
  '#F0528F',
  '#8C6BFF',
  '#2EC799',
];

const PIECES = Array.from({ length: 16 }, (_, idx) => {
  const angle = -135 + (idx / 15) * 90 + ((idx % 3) - 1) * 7;
  const rad = (angle * Math.PI) / 180;
  const dist = 36 + (idx % 4) * 14;
  return {
    id: idx,
    color: CONFETTI_COLORS[idx % CONFETTI_COLORS.length],
    tx: Math.round(Math.cos(rad) * dist),
    ty: Math.round(Math.sin(rad) * dist),
    rot: (idx % 2 === 0 ? 1 : -1) * (140 + (idx % 5) * 45),
    delay: idx * 14,
    shape: idx % 3,
  };
});

/**
 * Lightweight vector confetti burst matching macOS Motion+Celebrate.swift.
 * Strictly compositor-only and disabled under prefers-reduced-motion.
 */
export function ConfettiBurst({ burstKey, onDone }: ConfettiBurstProps) {
  useEffect(() => {
    if (burstKey <= 0 || !onDone) return;
    const t = window.setTimeout(onDone, 950);
    return () => window.clearTimeout(t);
  }, [burstKey, onDone]);

  if (burstKey <= 0) return null;

  return (
    <span key={burstKey} className="sketch-confetti-host" aria-hidden="true">
      {PIECES.map((p) => (
        <span
          key={p.id}
          className={`sketch-confetti-piece sketch-confetti-piece--${p.shape}`}
          style={
            {
              '--tx': `${p.tx}px`,
              '--ty': `${p.ty}px`,
              '--rot': `${p.rot}deg`,
              '--delay': `${p.delay}ms`,
              backgroundColor: p.color,
            } as CSSProperties
          }
        />
      ))}
    </span>
  );
}
