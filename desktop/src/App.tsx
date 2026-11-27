import './styles/workbench.css';
import { AppShell } from './components/layout';
import { AccountUndoProvider } from './state/accountUndo';
import { NavigationProvider } from './state/navigation';
import { SchedulePrefillProvider } from './state/workbenchDraft';
import { WorkspaceProvider } from './state/workspace';

export default function App() {
  return (
    <WorkspaceProvider>
      <NavigationProvider>
        <SchedulePrefillProvider>
          <AccountUndoProvider>
            <AppShell />
          </AccountUndoProvider>
        </SchedulePrefillProvider>
      </NavigationProvider>
    </WorkspaceProvider>
  );
}
