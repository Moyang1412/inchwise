import { useCallback, useEffect, useRef, useState } from 'react';

const STORAGE_PREFIX = 'inchwise.ui.paneWidth.';

export function readSavedPaneWidth(
  paneKey: string,
  defaultWidth: number,
  minWidth: number,
  maxWidth: number,
): number {
  try {
    const raw = window.localStorage.getItem(`${STORAGE_PREFIX}${paneKey}`);
    if (!raw) return defaultWidth;
    const num = Number(JSON.parse(raw));
    if (Number.isFinite(num)) {
      return Math.round(Math.min(maxWidth, Math.max(minWidth, num)));
    }
  } catch {
    // ignore storage errors
  }
  return defaultWidth;
}

export function writeSavedPaneWidth(paneKey: string, width: number): void {
  try {
    window.localStorage.setItem(
      `${STORAGE_PREFIX}${paneKey}`,
      JSON.stringify(Math.round(width)),
    );
  } catch {
    // ignore storage errors
  }
}

export function useResizablePaneWidth(
  paneKey: string,
  defaultWidth: number,
  minWidth = 240,
  maxWidth = 440,
) {
  const [width, setWidth] = useState<number>(() =>
    readSavedPaneWidth(paneKey, defaultWidth, minWidth, maxWidth),
  );

  const updateWidth = useCallback(
    (next: number) => {
      const clamped = Math.round(Math.min(maxWidth, Math.max(minWidth, next)));
      setWidth(clamped);
      writeSavedPaneWidth(paneKey, clamped);
    },
    [paneKey, minWidth, maxWidth],
  );

  const resetWidth = useCallback(() => {
    setWidth(defaultWidth);
    writeSavedPaneWidth(paneKey, defaultWidth);
  }, [paneKey, defaultWidth]);

  return { width, updateWidth, resetWidth, minWidth, maxWidth, defaultWidth };
}

export interface SplitPaneResizerProps {
  width: number;
  minWidth: number;
  maxWidth: number;
  defaultWidth: number;
  side?: 'right' | 'left';
  invertDelta?: boolean;
  ariaLabel?: string;
  onChange: (nextWidth: number) => void;
  onReset?: () => void;
}

export function SplitPaneResizer({
  width,
  minWidth,
  maxWidth,
  defaultWidth,
  side = 'right',
  invertDelta = false,
  ariaLabel = '拖动调整分栏宽度',
  onChange,
  onReset,
}: SplitPaneResizerProps) {
  const draggingRef = useRef<{
    startX: number;
    startWidth: number;
    pointerId: number;
    target: HTMLDivElement | null;
  } | null>(null);
  const [isDragging, setIsDragging] = useState(false);

  useEffect(() => {
    if (!isDragging) return;
    const onPointerMove = (e: PointerEvent) => {
      const drag = draggingRef.current;
      if (!drag) return;
      const rawDelta = e.clientX - drag.startX;
      const delta = invertDelta ? -rawDelta : rawDelta;
      const next = Math.round(
        Math.min(maxWidth, Math.max(minWidth, drag.startWidth + delta)),
      );
      onChange(next);
    };
    const cleanupDragStyles = () => {
      const drag = draggingRef.current;
      if (drag?.target) {
        try {
          if (drag.target.hasPointerCapture?.(drag.pointerId)) {
            drag.target.releasePointerCapture(drag.pointerId);
          }
        } catch {
          // ignore if pointer capture was already released
        }
      }
      draggingRef.current = null;
      document.body.style.cursor = '';
      document.body.style.userSelect = '';
    };
    const stopDrag = () => {
      cleanupDragStyles();
      setIsDragging(false);
    };
    window.addEventListener('pointermove', onPointerMove);
    window.addEventListener('pointerup', stopDrag);
    window.addEventListener('pointercancel', stopDrag);
    window.addEventListener('blur', stopDrag);
    return () => {
      window.removeEventListener('pointermove', onPointerMove);
      window.removeEventListener('pointerup', stopDrag);
      window.removeEventListener('pointercancel', stopDrag);
      window.removeEventListener('blur', stopDrag);
      cleanupDragStyles();
    };
  }, [isDragging, invertDelta, maxWidth, minWidth, onChange]);

  return (
    <div
      role="separator"
      aria-orientation="vertical"
      aria-label={ariaLabel}
      aria-valuemin={minWidth}
      aria-valuemax={maxWidth}
      aria-valuenow={width}
      tabIndex={0}
      className={
        side === 'left'
          ? 'sketch-pane-resizer sketch-pane-resizer--left'
          : 'sketch-pane-resizer'
      }
      data-dragging={isDragging ? 'true' : 'false'}
      title="拖动调整宽度，双击恢复默认"
      onPointerDown={(e) => {
        if (e.button !== 0) return;
        e.preventDefault();
        try {
          e.currentTarget.setPointerCapture?.(e.pointerId);
        } catch {
          // ignore unsupported pointer capture in jsdom/non-pointer environments
        }
        draggingRef.current = {
          startX: e.clientX,
          startWidth: width,
          pointerId: e.pointerId,
          target: e.currentTarget,
        };
        setIsDragging(true);
        document.body.style.cursor = 'col-resize';
        document.body.style.userSelect = 'none';
      }}
      onDoubleClick={(e) => {
        e.preventDefault();
        if (onReset) onReset();
        else onChange(defaultWidth);
      }}
      onKeyDown={(e) => {
        const step = e.shiftKey ? 24 : 10;
        if (e.key === 'ArrowLeft') {
          e.preventDefault();
          onChange(
            Math.min(
              maxWidth,
              Math.max(minWidth, width + (invertDelta ? step : -step)),
            ),
          );
        } else if (e.key === 'ArrowRight') {
          e.preventDefault();
          onChange(
            Math.min(
              maxWidth,
              Math.max(minWidth, width + (invertDelta ? -step : step)),
            ),
          );
        } else if (e.key === 'Home') {
          e.preventDefault();
          onChange(defaultWidth);
        }
      }}
    />
  );
}
