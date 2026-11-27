import type { ReactNode } from 'react';

export interface PageBackdropProps {
  children: ReactNode;
  className?: string;
}

export function PageBackdrop({ children, className }: PageBackdropProps) {
  return (
    <div
      className={className ? `sketch-backdrop ${className}` : 'sketch-backdrop'}
      data-sketch-backdrop="true"
    >
      <div className="sketch-backdrop-grid" aria-hidden="true" data-testid="backdrop-grid" />
      <div className="sketch-backdrop-dots" aria-hidden="true" data-testid="backdrop-dots" />
      <div className="sketch-backdrop-content">{children}</div>
    </div>
  );
}
