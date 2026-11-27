import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import '../styles/tokens.css';
import '../styles/base.css';
import './tray.css';
import { applyDeltaScheme, setThemeOverride } from '../styles/theme';
import { readUiPreferences, toDeltaColorScheme } from '../state/preferences';
import { WorkspaceProvider } from '../state/workspace';
import { TrayApp } from './TrayApp';

const initialPreferences = readUiPreferences();
setThemeOverride(initialPreferences.themeOverride);
applyDeltaScheme(toDeltaColorScheme(initialPreferences.trendColorScheme));

const rootElement = document.getElementById('root');
if (!rootElement) {
  throw new Error('Root element #root not found');
}

createRoot(rootElement).render(
  <StrictMode>
    <WorkspaceProvider>
      <TrayApp />
    </WorkspaceProvider>
  </StrictMode>,
);
