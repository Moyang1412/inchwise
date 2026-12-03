import { useCallback, useEffect, useMemo, useRef, useState } from 'react';

export interface UseVirtualListOptions {
  count: number;
  estimateItemHeight: number;
  getItemHeight?: (index: number) => number;
  overscan?: number;
  enabled?: boolean;
  fallbackViewportHeight?: number;
}

export interface UseVirtualListResult {
  containerRef: React.RefObject<HTMLDivElement | null>;
  enabled: boolean;
  startIndex: number;
  endIndex: number;
  paddingTop: number;
  paddingBottom: number;
  totalHeight: number;
  handleScroll: () => void;
  scrollToIndex: (index: number, block?: 'nearest' | 'center') => void;
}

function findIndexForOffset(offsets: Float64Array, count: number, offset: number): number {
  let lo = 0;
  let hi = Math.max(0, count - 1);
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (offsets[mid + 1] <= offset) {
      lo = mid + 1;
    } else if (offsets[mid] > offset) {
      hi = mid - 1;
    } else {
      return mid;
    }
  }
  return Math.max(0, Math.min(count - 1, lo));
}

export function useVirtualList({
  count,
  estimateItemHeight,
  getItemHeight,
  overscan = 8,
  enabled = true,
  fallbackViewportHeight = 640,
}: UseVirtualListOptions): UseVirtualListResult {
  const containerRef = useRef<HTMLDivElement | null>(null);
  const [scrollTop, setScrollTop] = useState(0);
  const [viewportHeight, setViewportHeight] = useState(fallbackViewportHeight);
  const scrollTopRef = useRef(0);
  const viewportHeightRef = useRef(fallbackViewportHeight);

  const offsets = useMemo(() => {
    const arr = new Float64Array(count + 1);
    if (!enabled || count === 0) return arr;
    let acc = 0;
    for (let i = 0; i < count; i++) {
      arr[i] = acc;
      const h = getItemHeight ? getItemHeight(i) : estimateItemHeight;
      acc += Math.max(1, h);
    }
    arr[count] = acc;
    return arr;
  }, [count, enabled, estimateItemHeight, getItemHeight]);

  useEffect(() => {
    const el = containerRef.current;
    if (!enabled || !el) return;
    const syncSize = () => {
      const measured = el.clientHeight;
      const nextHeight = measured > 0 ? measured : fallbackViewportHeight;
      viewportHeightRef.current = nextHeight;
      setViewportHeight(nextHeight);
    };
    syncSize();
    if (typeof ResizeObserver !== 'undefined') {
      const observer = new ResizeObserver(syncSize);
      observer.observe(el);
      return () => observer.disconnect();
    }
    window.addEventListener('resize', syncSize);
    return () => window.removeEventListener('resize', syncSize);
  }, [enabled, fallbackViewportHeight]);

  const handleScroll = useCallback(() => {
    const el = containerRef.current;
    if (!el || !enabled) return;
    scrollTopRef.current = el.scrollTop;
    setScrollTop(el.scrollTop);
  }, [enabled]);

  const totalHeight = enabled && count > 0 ? offsets[count] : 0;

  let startIndex = 0;
  let endIndex = Math.max(-1, count - 1);
  let paddingTop = 0;
  let paddingBottom = 0;

  if (enabled && count > 0) {
    const effectiveHeight = viewportHeight > 0 ? viewportHeight : fallbackViewportHeight;
    const rawStart = findIndexForOffset(offsets, count, Math.max(0, scrollTop));
    const rawEnd = findIndexForOffset(offsets, count, Math.max(0, scrollTop + effectiveHeight));
    startIndex = Math.max(0, rawStart - overscan);
    endIndex = Math.min(count - 1, rawEnd + overscan);
    paddingTop = offsets[startIndex];
    paddingBottom = Math.max(0, totalHeight - offsets[endIndex + 1]);
  }

  const scrollToIndex = useCallback(
    (index: number, block: 'nearest' | 'center' = 'nearest') => {
      if (!enabled || index < 0 || index >= count) return;
      const el = containerRef.current;
      const top = offsets[index];
      const bottom = offsets[index + 1];
      const viewH =
        (el && el.clientHeight > 0 ? el.clientHeight : viewportHeightRef.current) ||
        fallbackViewportHeight;
      const currentTop = el ? el.scrollTop : scrollTopRef.current;
      let nextTop = currentTop;

      if (block === 'center') {
        nextTop = Math.max(0, top - Math.max(0, (viewH - (bottom - top)) / 2));
      } else {
        if (top < currentTop) {
          nextTop = top;
        } else if (bottom > currentTop + viewH) {
          nextTop = Math.max(0, bottom - viewH);
        }
      }

      if (nextTop !== currentTop) {
        if (el) {
          el.scrollTop = nextTop;
        }
        scrollTopRef.current = nextTop;
        setScrollTop(nextTop);
      }
    },
    [count, enabled, fallbackViewportHeight, offsets],
  );

  return {
    containerRef,
    enabled: Boolean(enabled && count > 0),
    startIndex,
    endIndex,
    paddingTop,
    paddingBottom,
    totalHeight,
    handleScroll,
    scrollToIndex,
  };
}
