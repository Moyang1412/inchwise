import type { ButtonHTMLAttributes, ReactNode } from 'react';

export interface SketchButtonProps extends ButtonHTMLAttributes<HTMLButtonElement> {
  variant?: 'primaryInk' | 'quiet' | 'inline';
  size?: 'sm' | 'md';
  fullWidth?: boolean;
  children: ReactNode;
}

export function SketchButton({
  variant = 'quiet',
  size = 'md',
  fullWidth = false,
  type = 'button',
  className,
  children,
  ...rest
}: SketchButtonProps) {
  const classes = [
    'sketch-btn',
    `sketch-btn--${variant}`,
    size === 'sm' ? 'sketch-btn--sm' : '',
    fullWidth ? 'sketch-btn--full' : '',
    className ?? '',
  ]
    .filter(Boolean)
    .join(' ');

  return (
    <button type={type} className={classes} {...rest}>
      {children}
    </button>
  );
}
