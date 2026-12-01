import { fireEvent, render, screen } from '@testing-library/react';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import {
  ALL_SUPPORTED_PLATFORMS,
  DeltaBadge,
  KeySetupPrompt,
  LineArtEmptyState,
  NavGlyphTile,
  PageBackdrop,
  PlatformLogo,
  SketchCard,
  TabularNumber,
  normalizePlatformName,
} from '../index';
import { NavigationProvider } from '../../../state/navigation';
import {
  applyDeltaScheme,
  getThemeOverride,
  setThemeOverride,
} from '../../../styles/theme';

describe('Sketchbook design system primitives (FI-11a)', () => {
  beforeEach(() => {
    document.documentElement.removeAttribute('data-theme');
    document.documentElement.removeAttribute('data-delta-scheme');
  });

  it('supports data-theme and data-delta-scheme overrides cleanly', () => {
    expect(getThemeOverride()).toBe('system');
    setThemeOverride('dark');
    expect(document.documentElement.getAttribute('data-theme')).toBe('dark');
    expect(getThemeOverride()).toBe('dark');
    setThemeOverride('system');
    expect(document.documentElement.hasAttribute('data-theme')).toBe(false);

    applyDeltaScheme('green-up');
    expect(document.documentElement.getAttribute('data-delta-scheme')).toBe('green-up');
  });

  it('renders PageBackdrop with grid and dot layers', () => {
    render(
      <PageBackdrop>
        <span>内容区域</span>
      </PageBackdrop>,
    );
    expect(screen.getByTestId('backdrop-grid')).toHaveAttribute('aria-hidden', 'true');
    expect(screen.getByTestId('backdrop-dots')).toHaveAttribute('aria-hidden', 'true');
    expect(screen.getByText('内容区域')).toBeInTheDocument();
  });

  it('formats TabularNumber across integer, compact, signed, currencyUsd and null fallback', () => {
    const { rerender } = render(<TabularNumber value={12345} format="integer" />);
    expect(screen.getByText('12,345')).toHaveClass('tabular-nums');

    rerender(<TabularNumber value={12500} format="compact" />);
    expect(screen.getByText('1.3万')).toBeInTheDocument();

    rerender(<TabularNumber value={100000} format="compact" />);
    expect(screen.getByText('10万')).toBeInTheDocument();

    rerender(<TabularNumber value={1234567} format="compact" />);
    expect(screen.getByText('123万')).toBeInTheDocument();

    rerender(<TabularNumber value={560} format="signed" />);
    expect(screen.getByText('+560')).toBeInTheDocument();

    rerender(<TabularNumber value={-42} format="signed" />);
    expect(screen.getByText('-42')).toBeInTheDocument();

    rerender(<TabularNumber value={0.002} format="currencyUsd" decimals={3} />);
    expect(screen.getByText('$0.002')).toBeInTheDocument();

    rerender(<TabularNumber value={null} />);
    expect(screen.getByText('—')).toBeInTheDocument();
  });

  it('renders DeltaBadge direction and variants', () => {
    const { rerender } = render(<DeltaBadge delta={120} prefix="今日 " variant="hatched" />);
    const badge = screen.getByText('+120').closest('.sketch-delta');
    expect(badge).toHaveAttribute('data-direction', 'up');
    expect(badge).toHaveClass('sketch-delta--hatched');

    rerender(<DeltaBadge delta={-15} variant="pill" />);
    expect(screen.getByText('-15').closest('.sketch-delta')).toHaveAttribute(
      'data-direction',
      'down',
    );

    rerender(<DeltaBadge delta={0} variant="inline" />);
    expect(screen.getByText('0').closest('.sketch-delta')).toHaveAttribute(
      'data-direction',
      'flat',
    );
  });

  it('renders all 5 LineArtEmptyState illustrations and handles actions', () => {
    const onAction = vi.fn();
    const arts = ['review', 'works', 'day', 'fetching', 'allDone'] as const;

    for (const art of arts) {
      const { container, unmount } = render(
        <LineArtEmptyState
          art={art}
          title={`标题-${art}`}
          subtitle={`副标题-${art}`}
          action={{ label: '执行操作', onClick: onAction, prominent: true }}
        />,
      );
      const svg = container.querySelector('svg');
      expect(svg).toHaveAttribute('viewBox', '0 0 140 100');
      expect(screen.getByText(`标题-${art}`)).toBeInTheDocument();
      fireEvent.click(screen.getByRole('button', { name: '执行操作' }));
      unmount();
    }
    expect(onAction).toHaveBeenCalledTimes(5);
  });

  it('renders all 8 PlatformLogo variants, normalizes aliases, and falls back for unknown platforms', () => {
    expect(normalizePlatformName('bilibili')).toBe('B站');
    expect(normalizePlatformName('xhs')).toBe('小红书');
    expect(normalizePlatformName('twitter')).toBe('X');
    expect(normalizePlatformName('channels')).toBe('视频号');
    expect(normalizePlatformName('yt')).toBe('YouTube');
    expect(normalizePlatformName('ig')).toBe('Instagram');

    for (const platform of ALL_SUPPORTED_PLATFORMS) {
      const { unmount } = render(<PlatformLogo platform={platform} size={22} />);
      expect(screen.getByRole('img', { name: platform })).toBeInTheDocument();
      unmount();
    }

    const { rerender } = render(<PlatformLogo platform="tiktok" size={22} />);
    expect(screen.getByText('TK')).toBeInTheDocument();

    rerender(<PlatformLogo platform="tiktok" size={14} />);
    expect(screen.queryByText('TK')).not.toBeInTheDocument();

    rerender(<PlatformLogo platform="快手" size={18} />);
    expect(screen.getByRole('img', { name: '快手' })).toBeInTheDocument();
    expect(screen.getByText('快')).toBeInTheDocument();
  });

  it('supports SketchCard interactive selection and KeySetupPrompt callback', () => {
    const onCardClick = vi.fn();
    const onConfigure = vi.fn();

    render(
      <NavigationProvider>
        <SketchCard selected hatched onClick={onCardClick}>
          选中卡片
        </SketchCard>
        <KeySetupPrompt kind="gateway" variant="inline" onConfigure={onConfigure} />
      </NavigationProvider>,
    );

    const card = screen.getByRole('button', { name: '选中卡片' });
    expect(card.tagName).toBe('BUTTON');
    expect(card).toHaveClass('sketch-card');
    expect(card).toHaveAttribute('data-selected', 'true');
    expect(card).toHaveClass('sketch-card--hatched');
    fireEvent.click(card);
    expect(onCardClick).toHaveBeenCalledTimes(1);

    const promptBtn = screen.getByTestId('goto-configure-key');
    expect(promptBtn).toHaveTextContent('去配置密钥…');
    fireEvent.click(promptBtn);
    expect(onConfigure).toHaveBeenCalledTimes(1);
  });

  it('renders borderless Apple HIG SF-Symbols NavGlyphTile glyphs and keeps TikTok border inside 0..100 viewBox', () => {
    for (const tab of ['today', 'schedule', 'review', 'accounts', 'benchmarks', 'settings'] as const) {
      const { container, unmount } = render(<NavGlyphTile tab={tab} active />);
      const svg = container.querySelector('svg');
      expect(svg).toHaveAttribute('viewBox', '0 0 18 18');
      expect(svg).toHaveAttribute('data-active', 'true');
      expect(svg).toHaveAttribute('data-nav-glyph', tab);
      // No heavy boxed outer tile frame (x="0.75" width="20.5")
      expect(container.querySelector('rect[width="20.5"]')).toBeNull();
      unmount();
    }

    const { container: logoContainer } = render(<PlatformLogo platform="TikTok" size={22} />);
    const rimRect = logoContainer.querySelectorAll('rect')[1];
    const x = Number(rimRect.getAttribute('x'));
    const y = Number(rimRect.getAttribute('y'));
    const width = Number(rimRect.getAttribute('width'));
    const height = Number(rimRect.getAttribute('height'));
    const strokeWidth = Number(rimRect.getAttribute('stroke-width'));
    expect(x - strokeWidth / 2).toBeGreaterThanOrEqual(0);
    expect(y - strokeWidth / 2).toBeGreaterThanOrEqual(0);
    expect(x + width + strokeWidth / 2).toBeLessThanOrEqual(100);
    expect(y + height + strokeWidth / 2).toBeLessThanOrEqual(100);
  });
});
