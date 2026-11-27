import { beforeEach, describe, expect, it } from 'vitest';
import {
  DEFAULT_UI_PREFERENCES,
  PREFERENCE_KEYS,
  readUiPreferences,
  resetUiPreferences,
  toggleHiddenPlatform,
  updateUiPreferences,
} from '../preferences';

describe('UI preferences (localStorage isolation)', () => {
  beforeEach(() => {
    localStorage.clear();
    document.documentElement.removeAttribute('data-theme');
    document.documentElement.removeAttribute('data-delta-scheme');
  });

  it('returns Sketchbook defaults when localStorage is empty', () => {
    expect(readUiPreferences()).toEqual(DEFAULT_UI_PREFERENCES);
  });

  it('falls back safely when localStorage contains malformed JSON or invalid enum values', () => {
    localStorage.setItem(PREFERENCE_KEYS.onboardingCompleted, '{corrupt');
    localStorage.setItem(PREFERENCE_KEYS.themeOverride, JSON.stringify('sepia'));
    localStorage.setItem(PREFERENCE_KEYS.trendColorScheme, JSON.stringify('blue-up'));
    localStorage.setItem(PREFERENCE_KEYS.hiddenPlatforms, JSON.stringify([123, '  ', '抖音', '抖音']));
    localStorage.setItem(PREFERENCE_KEYS.sidebarWidth, JSON.stringify(9999));
    localStorage.setItem(PREFERENCE_KEYS.activeTab, JSON.stringify('unknown-tab'));
    localStorage.setItem(PREFERENCE_KEYS.todayChartBrand, JSON.stringify('   '));
    localStorage.setItem(PREFERENCE_KEYS.todayChartPlatform, JSON.stringify(42));

    const prefs = readUiPreferences();
    expect(prefs.onboardingCompleted).toBe(false);
    expect(prefs.themeOverride).toBe('system');
    expect(prefs.trendColorScheme).toBe('red-up-green-down');
    expect(prefs.hiddenPlatforms).toEqual(['抖音']);
    expect(prefs.sidebarWidth).toBe(220);
    expect(prefs.activeTab).toBe('today');
    expect(prefs.todayChartBrand).toBeNull();
    expect(prefs.todayChartPlatform).toBeNull();
  });

  it('persists preferences to localStorage and syncs data-theme & data-delta-scheme attributes', () => {
    updateUiPreferences({
      onboardingCompleted: true,
      themeOverride: 'dark',
      trendColorScheme: 'green-up-red-down',
      trayIconEnabled: false,
      todayChartBrand: '积微主号',
      todayChartPlatform: 'B站',
    });

    expect(localStorage.getItem(PREFERENCE_KEYS.onboardingCompleted)).toBe('true');
    expect(document.documentElement.getAttribute('data-theme')).toBe('dark');
    expect(document.documentElement.getAttribute('data-delta-scheme')).toBe('green-up');
    expect(readUiPreferences().trayIconEnabled).toBe(false);
    expect(readUiPreferences().todayChartBrand).toBe('积微主号');
    expect(readUiPreferences().todayChartPlatform).toBe('B站');

    updateUiPreferences({ hiddenPlatforms: ['抖音', '抖音 ', '小红书'] });
    expect(readUiPreferences().hiddenPlatforms).toEqual(['抖音', '小红书']);

    toggleHiddenPlatform('抖音');
    expect(readUiPreferences().hiddenPlatforms).toEqual(['小红书']);

    toggleHiddenPlatform('抖音');
    expect(readUiPreferences().hiddenPlatforms).toEqual(['小红书', '抖音']);

    resetUiPreferences();
    expect(readUiPreferences()).toEqual(DEFAULT_UI_PREFERENCES);
    expect(document.documentElement.hasAttribute('data-theme')).toBe(false);
    expect(document.documentElement.getAttribute('data-delta-scheme')).toBe('red-up');
  });
});
