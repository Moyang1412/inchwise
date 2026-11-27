import { useNavigation } from '../../state/navigation';
import {
  useUiPreferences,
  type NavTab,
} from '../../state/preferences';
import { useWorkspace } from '../../state/workspace';
import { NavGlyphTile } from '../sketchbook';

interface NavEntry {
  tab: NavTab;
  label: string;
  shortcut: string;
}

const PRIMARY_NAV_ITEMS: readonly NavEntry[] = [
  { tab: 'today', label: '今天', shortcut: '⌘1' },
  { tab: 'schedule', label: '排期', shortcut: '⌘2' },
  { tab: 'review', label: '复盘', shortcut: '⌘3' },
  { tab: 'accounts', label: '账号', shortcut: '⌘4' },
  { tab: 'benchmarks', label: '对标', shortcut: '⌘5' },
];

export function Sidebar() {
  const { activeTab, navigateTo, openSetupWizard } = useNavigation();
  const { preferences, updatePreferences } = useUiPreferences();
  const { snapshot } = useWorkspace();

  const collapsed = preferences.sidebarCollapsed;
  const creds = snapshot?.credentialsStatus;
  const gatewayLabel = creds?.monid.configured
    ? creds.tikhub.configured
      ? 'Monid + TikHub'
      : 'Monid 已就绪'
    : creds?.tikhub.configured
      ? 'TikHub 已就绪'
      : '未配置密钥';

  const renderNavItem = (item: NavEntry) => {
    const isActive = activeTab === item.tab;
    return (
      <li key={item.tab}>
        <button
          type="button"
          className="sketch-nav-item-btn"
          aria-current={isActive ? 'page' : undefined}
          aria-label={collapsed ? item.label : undefined}
          onClick={() => navigateTo({ tab: item.tab })}
          data-testid={`nav-item-${item.tab}`}
        >
          <span className="sketch-nav-item-leading">
            <NavGlyphTile tab={item.tab} active={isActive} />
            {!collapsed ? (
              <span className="sketch-nav-item-label">{item.label}</span>
            ) : null}
          </span>
          {!collapsed ? (
            <span className="sketch-nav-shortcut" aria-hidden="true">
              {item.shortcut}
            </span>
          ) : null}
        </button>
      </li>
    );
  };

  return (
    <aside
      className="sketch-sidebar"
      style={{ width: collapsed ? '60px' : `${preferences.sidebarWidth}px` }}
      data-collapsed={collapsed ? 'true' : 'false'}
      data-testid="app-sidebar"
    >
      <div>
        <div className="sketch-sidebar-header">
          <div className="sketch-brand-lockup">
            <svg
              width="20"
              height="20"
              viewBox="0 0 22 22"
              fill="none"
              aria-hidden="true"
              style={{ flexShrink: 0 }}
            >
              <circle
                cx="11"
                cy="11"
                r="8.5"
                stroke="var(--sketch-ink)"
                strokeWidth="1.3"
                strokeDasharray="2.5 2.5"
              />
              <circle cx="11" cy="11" r="3" fill="var(--sketch-seed-vermilion)" />
            </svg>
            {!collapsed ? <span className="sketch-brand-title">积微 Inchwise</span> : null}
          </div>

          <button
            type="button"
            className="sketch-sidebar-collapse-btn"
            aria-expanded={!collapsed}
            aria-label={collapsed ? '展开侧栏' : '折叠侧栏'}
            onClick={() => updatePreferences({ sidebarCollapsed: !collapsed })}
            data-testid="sidebar-collapse-toggle"
          >
            <svg width="14" height="14" viewBox="0 0 16 16" fill="none" aria-hidden="true">
              <path
                d={collapsed ? 'M6 3L11 8L6 13' : 'M10 3L5 8L10 13'}
                stroke="currentColor"
                strokeWidth="1.6"
                strokeLinecap="round"
                strokeLinejoin="round"
              />
            </svg>
          </button>
        </div>

        <nav aria-label="主导航">
          <ul className="sketch-nav-list">
            {PRIMARY_NAV_ITEMS.map((item) => renderNavItem(item))}
          </ul>
        </nav>
      </div>

      <div className="sketch-sidebar-footer">
        <nav aria-label="系统设置">
          <ul className="sketch-nav-list">
            {renderNavItem({ tab: 'settings', label: '设置', shortcut: '⌘,' })}
          </ul>
        </nav>

        {!collapsed ? (
          <button
            type="button"
            className="sketch-sidebar-status-chip"
            onClick={() => openSetupWizard(1)}
            data-testid="sidebar-gateway-chip"
          >
            <span>数据网关</span>
            <span style={{ fontWeight: 600, color: 'var(--sketch-ink)' }}>{gatewayLabel}</span>
          </button>
        ) : null}
      </div>
    </aside>
  );
}
