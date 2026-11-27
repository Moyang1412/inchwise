import { StrictMode } from 'react';
import { createRoot } from 'react-dom/client';
import App from './App';
import './styles/tokens.css';
import './styles/base.css';
import { applyDeltaScheme, setThemeOverride } from './styles/theme';
import { readUiPreferences, toDeltaColorScheme } from './state/preferences';

const initialPreferences = readUiPreferences();
setThemeOverride(initialPreferences.themeOverride);
applyDeltaScheme(toDeltaColorScheme(initialPreferences.trendColorScheme));

const rootElement = document.getElementById('root');
if (!rootElement) {
  throw new Error('Root element #root not found');
}

createRoot(rootElement).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
