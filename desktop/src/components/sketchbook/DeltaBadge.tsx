import { formatCompactNumber, formatTabularValue } from './TabularNumber';

export interface DeltaBadgeProps {
  delta: number | null | undefined;
  prefix?: string;
  variant?: 'hatched' | 'pill' | 'inline';
  size?: 'sm' | 'md';
  compact?: boolean;
  className?: string;
}

export function DeltaBadge({
  delta,
  prefix = '',
  variant = 'hatched',
  size = 'sm',
  compact = false,
  className,
}: DeltaBadgeProps) {
  let direction: 'up' | 'down' | 'flat' = 'flat';
  let valueText = '—';

  if (delta !== null && delta !== undefined && Number.isFinite(delta)) {
    const rounded = Math.round(delta);
    if (rounded > 0) {
      direction = 'up';
      valueText = compact
        ? `+${formatCompactNumber(rounded)}`
        : formatTabularValue(rounded, 'signed');
    } else if (rounded < 0) {
      direction = 'down';
      valueText = compact
        ? `-${formatCompactNumber(Math.abs(rounded))}`
        : formatTabularValue(rounded, 'signed');
    } else {
      direction = 'flat';
      valueText = '0';
    }
  }

  const classes = [
    'sketch-delta',
    `sketch-delta--${variant}`,
    `sketch-delta--${direction}`,
    size === 'md' ? 'sketch-delta--md' : '',
    className ?? '',
  ]
    .filter(Boolean)
    .join(' ');

  return (
    <span className={classes} data-direction={direction}>
      {prefix ? <span>{prefix}</span> : null}
      <span>{valueText}</span>
    </span>
  );
}
