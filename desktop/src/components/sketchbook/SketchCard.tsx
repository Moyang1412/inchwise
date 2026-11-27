import type { HTMLAttributes, ReactNode } from 'react';

export interface SketchCardProps extends HTMLAttributes<HTMLElement> {
  variant?: 'raised' | 'subtle' | 'plain';
  radius?: 'sm' | 'md' | 'lg' | 'sheet';
  selected?: boolean;
  interactive?: boolean;
  hatched?: boolean;
  children: ReactNode;
}

export function SketchCard({
  variant = 'raised',
  radius = 'lg',
  selected = false,
  interactive = false,
  hatched = false,
  className,
  onClick,
  children,
  ...rest
}: SketchCardProps) {
  const isClickable = interactive || typeof onClick === 'function';
  const classes = [
    'sketch-card',
    `sketch-card--${variant}`,
    `sketch-card--radius-${radius}`,
    selected ? 'sketch-card--selected' : '',
    isClickable ? 'sketch-card--interactive' : '',
    hatched ? 'sketch-card--hatched' : '',
    className ?? '',
  ]
    .filter(Boolean)
    .join(' ');

  if (onClick) {
    return (
      <button
        type="button"
        className={classes}
        onClick={onClick}
        data-card="true"
        data-selected={selected ? 'true' : 'false'}
        {...(rest as HTMLAttributes<HTMLButtonElement>)}
      >
        {children}
      </button>
    );
  }

  return (
    <div
      className={classes}
      data-card="true"
      data-selected={selected ? 'true' : 'false'}
      {...(rest as HTMLAttributes<HTMLDivElement>)}
    >
      {children}
    </div>
  );
}
