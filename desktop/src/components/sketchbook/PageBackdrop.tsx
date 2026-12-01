import type { ReactNode } from 'react';
import type { NavTab } from '../../state/preferences';

export interface PageBackdropProps {
  children: ReactNode;
  className?: string;
  tab?: NavTab;
  layout?: 'flow' | 'split';
}

export function PageBackdrop({
  children,
  className,
  tab = 'today',
  layout = 'flow',
}: PageBackdropProps) {
  return (
    <div
      className={className ? `sketch-backdrop ${className}` : 'sketch-backdrop'}
      data-sketch-backdrop="true"
      data-page-tab={tab}
      data-layout={layout}
    >
      <div className="sketch-backdrop-grid" aria-hidden="true" data-testid="backdrop-grid" />
      <div className="sketch-backdrop-dots" aria-hidden="true" data-testid="backdrop-dots" />
      <div className="sketch-backdrop-content" data-layout={layout}>
        {children}
      </div>
    </div>
  );
}
