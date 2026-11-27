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
import {
  getSafeDataDir,
  getWorkspaceSnapshot,
  isTauriRuntime,
  subscribeStateUpdated,
  type SafeDataDirDto,
  type WorkspaceSnapshotDto,
} from '../api';

export interface WorkspaceContextValue {
  snapshot: WorkspaceSnapshotDto | null;
  safeDataDir: SafeDataDirDto | null;
  loading: boolean;
  error: string | null;
  isTauri: boolean;
  refreshSnapshot: () => Promise<void>;
}

const WorkspaceContext = createContext<WorkspaceContextValue | null>(null);

export function WorkspaceProvider({ children }: { children: ReactNode }) {
  const [snapshot, setSnapshot] = useState<WorkspaceSnapshotDto | null>(null);
  const [safeDataDir, setSafeDataDir] = useState<SafeDataDirDto | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const generationRef = useRef(0);
  const mountedRef = useRef(true);
  const inTauri = isTauriRuntime();

  const refreshSnapshot = useCallback(async () => {
    const gen = ++generationRef.current;
    const isStale = () => !mountedRef.current || gen !== generationRef.current;
    setLoading(true);
    setError(null);
    try {
      const [snap, dir] = await Promise.all([
        getWorkspaceSnapshot(),
        getSafeDataDir().catch(() => null),
      ]);
      if (isStale()) return;
      setSnapshot(snap);
      if (dir) {
        setSafeDataDir(dir);
      } else if (snap.safeDataDir) {
        setSafeDataDir({
          rootDir: snap.safeDataDir,
          backupsDir: `${snap.safeDataDir.replace(/\/+$/, '')}/backups`,
          isIsolatedRoot: snap.isIsolatedRoot,
        });
      }
    } catch (err) {
      if (isStale()) return;
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      if (!isStale()) {
        setLoading(false);
      }
    }
  }, []);

  useEffect(() => {
    mountedRef.current = true;
    void refreshSnapshot();

    let cancelled = false;
    let unlisten: (() => void) | undefined;
    void subscribeStateUpdated(() => {
      if (!cancelled) {
        void refreshSnapshot();
      }
    }).then((fn) => {
      if (cancelled) {
        fn();
      } else {
        unlisten = fn;
      }
    });

    return () => {
      cancelled = true;
      mountedRef.current = false;
      generationRef.current += 1;
      unlisten?.();
    };
  }, [refreshSnapshot]);

  const value = useMemo<WorkspaceContextValue>(
    () => ({
      snapshot,
      safeDataDir,
      loading,
      error,
      isTauri: inTauri,
      refreshSnapshot,
    }),
    [snapshot, safeDataDir, loading, error, inTauri, refreshSnapshot],
  );

  return (
    <WorkspaceContext.Provider value={value}>{children}</WorkspaceContext.Provider>
  );
}

export function useWorkspace(): WorkspaceContextValue {
  const ctx = useContext(WorkspaceContext);
  if (!ctx) {
    throw new Error('useWorkspace must be used inside WorkspaceProvider');
  }
  return ctx;
}
