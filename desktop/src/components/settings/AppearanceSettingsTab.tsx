import { useEffect, useState } from 'react';
import { subscribeSystemThemeChanged } from '../../api';
import { useUiPreferences } from '../../state/preferences';
import {
  applyBackendSystemTheme,
  resolveSystemTheme,
  subscribeSystemTheme,
  type ThemeOverride,
} from '../../styles/theme';
import { DeltaBadge, SketchCard } from '../sketchbook';

export function AppearanceSettingsTab() {
  const { preferences, updatePreferences } = useUiPreferences();
  const [systemTheme, setSystemTheme] = useState<'light' | 'dark'>(() =>
    resolveSystemTheme(),
  );

  useEffect(() => {
    const stopMedia = subscribeSystemTheme((next) => {
      setSystemTheme(next);
    });
    let cancelled = false;
    let stopBackend: (() => void) | undefined;
    void subscribeSystemThemeChanged((payload) => {
      applyBackendSystemTheme(payload.theme);
      setSystemTheme(payload.theme);
    }).then((unlisten) => {
      if (cancelled) {
        unlisten();
      } else {
        stopBackend = unlisten;
      }
    });
    return () => {
      cancelled = true;
      stopMedia();
      stopBackend?.();
    };
  }, []);

  const themeOptions: ReadonlyArray<{ id: ThemeOverride; label: string }> = [
    {
      id: 'system',
      label: `跟随系统（当前为 ${systemTheme === 'dark' ? 'Dark' : 'Light'}）`,
    },
    { id: 'light', label: '素描白纸 (Light)' },
    { id: 'dark', label: '哑光粉笔板 (Dark)' },
  ];

  return (
    <SketchCard
      variant="raised"
      style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}
      data-testid="settings-appearance-card"
    >
      <h2 style={{ margin: 0, fontSize: '15px', fontWeight: 600 }}>外观与涨跌色</h2>

      <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
        <span style={{ fontWeight: 500 }}>主题模式（localStorage 隔离持久化）</span>
        <div className="sketch-chip-row" role="group" aria-label="主题模式">
          {themeOptions.map((item) => (
            <button
              key={item.id}
              type="button"
              className="sketch-chip"
              aria-pressed={preferences.themeOverride === item.id}
              onClick={() => updatePreferences({ themeOverride: item.id })}
              data-testid={`theme-option-${item.id}`}
            >
              {item.label}
            </button>
          ))}
        </div>
      </div>

      <div style={{ display: 'flex', flexDirection: 'column', gap: '8px' }}>
        <span style={{ fontWeight: 500 }}>粉丝增长涨跌色习惯</span>
        <div className="sketch-chip-row" style={{ alignItems: 'center' }}>
          <button
            type="button"
            className="sketch-chip"
            aria-pressed={preferences.trendColorScheme === 'red-up-green-down'}
            onClick={() =>
              updatePreferences({ trendColorScheme: 'red-up-green-down' })
            }
            data-testid="delta-scheme-red-up"
          >
            涨红跌绿（默认）
          </button>
          <button
            type="button"
            className="sketch-chip"
            aria-pressed={preferences.trendColorScheme === 'green-up-red-down'}
            onClick={() =>
              updatePreferences({ trendColorScheme: 'green-up-red-down' })
            }
            data-testid="delta-scheme-green-up"
          >
            涨绿跌红
          </button>
        </div>
      </div>

      {/* Live Preview Area */}
      <div
        className="sketch-card sketch-card--subtle"
        style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}
        data-testid="appearance-live-preview"
      >
        <div style={{ fontSize: '12px', fontWeight: 600, color: 'var(--sketch-ink-muted)' }}>
          实时样式预览（同步反映当前主题 Token 与涨跌色）
        </div>
        <div style={{ display: 'flex', flexWrap: 'wrap', gap: '10px', alignItems: 'center' }}>
          <DeltaBadge delta={128} prefix="涨粉 " variant="hatched" />
          <DeltaBadge delta={-24} prefix="掉粉 " variant="pill" />
          <DeltaBadge delta={0} prefix="持平 " variant="inline" />
        </div>
        <div style={{ display: 'flex', gap: '8px', alignItems: 'flex-end', height: '24px' }}>
          <span
            style={{
              width: '12px',
              height: '20px',
              borderRadius: '2px',
              backgroundColor: 'var(--sketch-delta-up)',
            }}
            title="上涨柱状示意"
          />
          <span
            style={{
              width: '12px',
              height: '12px',
              borderRadius: '2px',
              backgroundColor: 'var(--sketch-delta-down)',
            }}
            title="下降柱状示意"
          />
          <span style={{ fontSize: '11px', color: 'var(--sketch-ink-muted)' }}>
            主题：{preferences.themeOverride} · 涨跌方案：
            {preferences.trendColorScheme === 'red-up-green-down' ? '涨红跌绿' : '涨绿跌红'}
          </span>
        </div>
      </div>
    </SketchCard>
  );
}
