import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useRef,
  useState,
  type ReactNode,
} from 'react';
import { undoDeleteAccount } from '../api';
import { isEditableElement, useNavigation } from './navigation';
import { useWorkspace } from './workspace';

export interface PendingAccountUndo {
  undoId: string;
  displayName: string;
  accountId: string;
  brand: string;
}

export interface UndoFeedbackMessage {
  type: 'ok' | 'error';
  message: string;
}

export interface AccountUndoContextValue {
  pendingUndo: PendingAccountUndo | null;
  undoFeedback: UndoFeedbackMessage | null;
  undoing: boolean;
  registerDeletedAccount: (entry: PendingAccountUndo) => void;
  performUndo: () => Promise<void>;
  dismissUndo: () => void;
}

const AccountUndoContext = createContext<AccountUndoContextValue | null>(null);

export function AccountUndoProvider({ children }: { children: ReactNode }) {
  const { refreshSnapshot } = useWorkspace();
  const { navigateTo } = useNavigation();
  const [pendingUndo, setPendingUndo] = useState<PendingAccountUndo | null>(null);
  const [undoFeedback, setUndoFeedback] = useState<UndoFeedbackMessage | null>(null);
  const [undoing, setUndoing] = useState(false);

  const pendingUndoRef = useRef<PendingAccountUndo | null>(null);
  const undoingRef = useRef(false);
  const feedbackTimerRef = useRef<number | null>(null);

  pendingUndoRef.current = pendingUndo;
  undoingRef.current = undoing;

  const clearFeedbackTimer = () => {
    if (feedbackTimerRef.current !== null) {
      window.clearTimeout(feedbackTimerRef.current);
      feedbackTimerRef.current = null;
    }
  };

  useEffect(() => {
    return () => {
      clearFeedbackTimer();
    };
  }, []);

  const scheduleFeedbackClear = useCallback(() => {
    clearFeedbackTimer();
    feedbackTimerRef.current = window.setTimeout(() => {
      setUndoFeedback(null);
      feedbackTimerRef.current = null;
    }, 4500);
  }, []);

  const registerDeletedAccount = useCallback((entry: PendingAccountUndo) => {
    clearFeedbackTimer();
    setUndoFeedback(null);
    setPendingUndo(entry);
  }, []);

  const dismissUndo = useCallback(() => {
    clearFeedbackTimer();
    setPendingUndo(null);
    setUndoFeedback(null);
  }, []);

  const performUndo = useCallback(async () => {
    const current = pendingUndoRef.current;
    if (!current || undoingRef.current) {
      return;
    }
    undoingRef.current = true;
    setUndoing(true);
    setUndoFeedback(null);
    clearFeedbackTimer();
    try {
      const res = await undoDeleteAccount(current.undoId);
      setPendingUndo(null);
      await refreshSnapshot();
      navigateTo({
        tab: 'accounts',
        selectedBrand: current.brand,
        selectedAccountId: res.restoredAccountId,
      });
      setUndoFeedback({
        type: 'ok',
        message: `已恢复账号「${current.displayName}」及其历史快照。`,
      });
      scheduleFeedbackClear();
    } catch (err) {
      setPendingUndo(null);
      setUndoFeedback({
        type: 'error',
        message: err instanceof Error ? err.message : String(err),
      });
      scheduleFeedbackClear();
    } finally {
      undoingRef.current = false;
      setUndoing(false);
    }
  }, [navigateTo, refreshSnapshot, scheduleFeedbackClear]);

  useEffect(() => {
    const onKeyDown = (event: KeyboardEvent) => {
      if (
        !(event.metaKey || event.ctrlKey) ||
        event.altKey ||
        event.shiftKey ||
        event.key.toLowerCase() !== 'z'
      ) {
        return;
      }
      if (!pendingUndoRef.current || undoingRef.current) {
        return;
      }
      if (isEditableElement(event.target)) {
        return;
      }
      if (document.querySelector('dialog[open]')) {
        return;
      }
      event.preventDefault();
      void performUndo();
    };
    window.addEventListener('keydown', onKeyDown);
    return () => {
      window.removeEventListener('keydown', onKeyDown);
    };
  }, [performUndo]);

  const value = useMemo<AccountUndoContextValue>(
    () => ({
      pendingUndo,
      undoFeedback,
      undoing,
      registerDeletedAccount,
      performUndo,
      dismissUndo,
    }),
    [pendingUndo, undoFeedback, undoing, registerDeletedAccount, performUndo, dismissUndo],
  );

  return (
    <AccountUndoContext.Provider value={value}>
      {children}
    </AccountUndoContext.Provider>
  );
}

export function useAccountUndo(): AccountUndoContextValue {
  const ctx = useContext(AccountUndoContext);
  if (!ctx) {
    throw new Error('useAccountUndo must be used inside AccountUndoProvider');
  }
  return ctx;
}
