import {
  useCallback,
  useEffect,
  useRef,
  useState,
  type DragEvent,
  type RefObject,
} from 'react';
import {
  attachLocalBenchmarkVideo,
  cancelBenchmarkDownload,
  downloadBenchmarkVideo,
  isTauriRuntime,
  removeBenchmarkVideoLocalFile,
  type BenchmarkVideoDto,
  type MediaDownloadProgressEvent,
} from '../../api';
import { SketchButton, SketchCard } from '../sketchbook';
import { formatClock, formatFileSize } from '../../domain/benchmark';

const SPEED_OPTIONS = [0.5, 1, 1.25, 1.5, 2] as const;

export interface BenchmarkVideoStageProps {
  video: BenchmarkVideoDto;
  downloadProgress: MediaDownloadProgressEvent | null;
  ytDlpReady: boolean;
  videoRef: RefObject<HTMLVideoElement | null>;
  isShortcutActive: boolean;
  onInsertTimestamp: (seconds: number) => void;
  onClearDownloadProgress?: (videoId: string) => void;
  onStageNotice?: (msg: string) => void;
}

export function BenchmarkVideoStage({
  video,
  downloadProgress,
  ytDlpReady,
  videoRef,
  isShortcutActive,
  onInsertTimestamp,
  onClearDownloadProgress,
  onStageNotice,
}: BenchmarkVideoStageProps) {
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const localBlobUrlsRef = useRef<Record<string, string>>({});
  const currentTimeRef = useRef(0);
  const [currentTime, setCurrentTime] = useState(0);
  const [duration, setDuration] = useState(video.durationSeconds ?? 0);
  const [playbackRate, setPlaybackRate] = useState(1);
  const [dragging, setDragging] = useState(false);
  const [showPathInput, setShowPathInput] = useState(false);
  const [manualPath, setManualPath] = useState('');
  const [confirmRemoveLocal, setConfirmRemoveLocal] = useState(false);
  const [busy, setBusy] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [localBlobUrls, setLocalBlobUrls] = useState<Record<string, string>>({});

  useEffect(() => {
    currentTimeRef.current = 0;
    setCurrentTime(0);
    setDuration(video.durationSeconds ?? 0);
    setPlaybackRate(1);
    setConfirmRemoveLocal(false);
    setShowPathInput(false);
    setErrorMsg(null);
  }, [video.id, video.durationSeconds]);

  useEffect(() => {
    currentTimeRef.current = currentTime;
  }, [currentTime]);

  const mountedRef = useRef(true);
  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      for (const u of Object.values(localBlobUrlsRef.current)) {
        try {
          URL.revokeObjectURL(u);
        } catch {
          // ignore
        }
      }
      localBlobUrlsRef.current = {};
    };
  }, []);

  // Native Tauri drag-drop listener when running in desktop shell
  const attachPath = useCallback(
    async (sourcePath: string, file?: File) => {
      const trimmed = sourcePath.trim();
      if (!trimmed) return;
      setBusy(true);
      setErrorMsg(null);
      try {
        await attachLocalBenchmarkVideo(video.id, trimmed);
        if (!mountedRef.current) return;
        const prevUrl = localBlobUrlsRef.current[video.id];
        if (file) {
          try {
            const blobUrl = URL.createObjectURL(file);
            if (prevUrl && prevUrl !== blobUrl) {
              try {
                URL.revokeObjectURL(prevUrl);
              } catch {
                // ignore
              }
            }
            localBlobUrlsRef.current[video.id] = blobUrl;
            setLocalBlobUrls((prev) => ({ ...prev, [video.id]: blobUrl }));
          } catch {
            // ignore
          }
        } else if (prevUrl) {
          try {
            URL.revokeObjectURL(prevUrl);
          } catch {
            // ignore
          }
          delete localBlobUrlsRef.current[video.id];
          setLocalBlobUrls((prev) => {
            if (!(video.id in prev)) return prev;
            const copy = { ...prev };
            delete copy[video.id];
            return copy;
          });
        }
        onClearDownloadProgress?.(video.id);
        setShowPathInput(false);
        setManualPath('');
      } catch (err) {
        if (mountedRef.current) {
          setErrorMsg(err instanceof Error ? err.message : String(err));
        }
      } finally {
        if (mountedRef.current) {
          setBusy(false);
        }
      }
    },
    [video.id, onClearDownloadProgress],
  );

  useEffect(() => {
    if (!isTauriRuntime() || !isShortcutActive) return;
    let unlisten: (() => void) | undefined;
    let active = true;
    void import('@tauri-apps/api/webview')
      .then(({ getCurrentWebview }) =>
        getCurrentWebview().onDragDropEvent((event) => {
          if (!active) return;
          if (event.payload.type === 'over') {
            setDragging(true);
          } else if (event.payload.type === 'leave') {
            setDragging(false);
          } else if (event.payload.type === 'drop') {
            setDragging(false);
            const firstPath = event.payload.paths?.[0];
            if (firstPath) {
              void attachPath(firstPath);
            }
          }
        }),
      )
      .then((fn) => {
        if (active) unlisten = fn;
        else fn();
      })
      .catch(() => {});

    return () => {
      active = false;
      unlisten?.();
    };
  }, [isShortcutActive, attachPath]);

  const effectiveSrc = localBlobUrls[video.id] || video.playbackUrl || null;
  const effectiveState =
    video.downloadState === 'ready' && Boolean(effectiveSrc)
      ? 'ready'
      : (downloadProgress?.state ?? video.downloadState);
  const hasReadyVideo = effectiveState === 'ready' && Boolean(effectiveSrc);

  // Global ⌘T / Ctrl+T shortcut to insert [mm:ss] into notes
  useEffect(() => {
    if (!isShortcutActive || !hasReadyVideo) return;
    const onKeyDown = (e: KeyboardEvent) => {
      if (!(e.metaKey || e.ctrlKey) || e.altKey || e.shiftKey) return;
      if (e.key.toLowerCase() !== 't') return;
      e.preventDefault();
      const sec = videoRef.current?.currentTime ?? currentTimeRef.current;
      onInsertTimestamp(sec);
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [isShortcutActive, hasReadyVideo, onInsertTimestamp, videoRef]);

  const handleSpeedChange = (rate: number) => {
    setPlaybackRate(rate);
    if (videoRef.current) {
      try {
        videoRef.current.playbackRate = rate;
      } catch {
        // ignore in jsdom
      }
    }
  };

  const handleSeekOffset = (deltaSec: number) => {
    const el = videoRef.current;
    const base = el && Number.isFinite(el.currentTime) ? el.currentTime : currentTime;
    const maxSec = duration > 0 ? duration : Number.MAX_SAFE_INTEGER;
    const next = Math.max(0, Math.min(maxSec, base + deltaSec));
    setCurrentTime(next);
    if (el) {
      try {
        el.currentTime = next;
      } catch {
        // ignore in jsdom
      }
    }
  };

  const handleTriggerDownload = async () => {
    setBusy(true);
    setErrorMsg(null);
    try {
      await downloadBenchmarkVideo(video.id);
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      if (msg !== '已取消') {
        setErrorMsg(msg);
      }
    } finally {
      setBusy(false);
    }
  };

  const handleCancelDownload = async () => {
    setBusy(true);
    try {
      await cancelBenchmarkDownload(video.id);
      onStageNotice?.('已取消下载');
    } catch {
      // ignore
    } finally {
      setBusy(false);
    }
  };

  const handleRemoveLocal = async () => {
    setBusy(true);
    setErrorMsg(null);
    try {
      await removeBenchmarkVideoLocalFile(video.id);
      onClearDownloadProgress?.(video.id);
      const prevUrl = localBlobUrlsRef.current[video.id];
      if (prevUrl) {
        try {
          URL.revokeObjectURL(prevUrl);
        } catch {
          // ignore
        }
        delete localBlobUrlsRef.current[video.id];
      }
      setLocalBlobUrls((prev) => {
        const copy = { ...prev };
        delete copy[video.id];
        return copy;
      });
      setConfirmRemoveLocal(false);
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  };

  const handleFilePicked = (file: File | null | undefined) => {
    if (!file) return;
    const rawPath = (file as File & { path?: string }).path || file.name;
    void attachPath(rawPath, file);
  };

  const handleDrop = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setDragging(false);
    const file = e.dataTransfer?.files?.[0];
    if (file) {
      handleFilePicked(file);
    }
  };

  const progressFraction =
    downloadProgress && typeof downloadProgress.fraction === 'number'
      ? Math.max(0.06, Math.min(1, downloadProgress.fraction))
      : 0.12;

  return (
    <SketchCard variant="raised" data-testid="benchmark-video-stage">
      <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
        <input
          ref={fileInputRef}
          type="file"
          accept="video/*"
          style={{ display: 'none' }}
          data-testid="benchmark-local-file-input"
          onChange={(e) => {
            handleFilePicked(e.target.files?.[0]);
            e.target.value = '';
          }}
        />

        {hasReadyVideo ? (
          <>
            <div
              className="wb-stage-surface"
              data-dragging={dragging ? 'true' : 'false'}
              onDragOver={(e) => {
                e.preventDefault();
                setDragging(true);
              }}
              onDragLeave={() => setDragging(false)}
              onDrop={handleDrop}
            >
              <video
                ref={videoRef}
                className="wb-stage-video"
                src={effectiveSrc ?? undefined}
                controls
                preload="metadata"
                data-testid="benchmark-video-player"
                onLoadedMetadata={(e) => {
                  const d = e.currentTarget.duration;
                  if (Number.isFinite(d) && d > 0) setDuration(d);
                }}
                onTimeUpdate={(e) => {
                  if (Number.isFinite(e.currentTarget.currentTime)) {
                    setCurrentTime(e.currentTarget.currentTime);
                  }
                }}
                onRateChange={(e) => {
                  if (Number.isFinite(e.currentTarget.playbackRate)) {
                    setPlaybackRate(e.currentTarget.playbackRate);
                  }
                }}
              />
            </div>

            <div className="wb-player-controls" data-testid="benchmark-player-controls">
              <div className="wb-inline-actions" role="group" aria-label="播放倍速">
                {SPEED_OPTIONS.map((rate) => (
                  <button
                    key={rate}
                    type="button"
                    className="sketch-chip tabular-nums"
                    aria-pressed={Math.abs(playbackRate - rate) < 0.01}
                    onClick={() => handleSpeedChange(rate)}
                    data-testid={`benchmark-speed-${rate}`}
                  >
                    {rate}×
                  </button>
                ))}
              </div>

              <div className="wb-inline-actions">
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => handleSeekOffset(-3)}
                  data-testid="benchmark-seek-back"
                >
                  -3秒
                </SketchButton>
                <SketchButton
                  variant="quiet"
                  size="sm"
                  onClick={() => handleSeekOffset(3)}
                  data-testid="benchmark-seek-forward"
                >
                  +3秒
                </SketchButton>
                <span
                  className="sketch-mono tabular-nums"
                  style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)', padding: '0 4px' }}
                  data-testid="benchmark-clock"
                >
                  {formatClock(currentTime)} / {formatClock(duration)}
                </span>
                <SketchButton
                  variant="primaryInk"
                  size="sm"
                  title="插入当前时间码到拆解笔记 (⌘T / Ctrl+T)"
                  onClick={() => {
                    const sec = videoRef.current?.currentTime ?? currentTime;
                    onInsertTimestamp(sec);
                  }}
                  data-testid="benchmark-insert-timestamp-btn"
                >
                  插时间码
                </SketchButton>
              </div>
            </div>

            <div className="wb-toolbar-row" style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
              <span className="tabular-nums">
                本地文件：{video.localVideoFilename || '已导入视频'}
                {video.fileSizeBytes ? ` · ${formatFileSize(video.fileSizeBytes)}` : ''}
              </span>
              <div className="wb-inline-actions">
                <SketchButton
                  variant="inline"
                  size="sm"
                  onClick={() => fileInputRef.current?.click()}
                  data-testid="benchmark-replace-local-btn"
                >
                  替换本地视频…
                </SketchButton>
                <SketchButton
                  variant="inline"
                  size="sm"
                  onClick={() => setConfirmRemoveLocal(true)}
                  data-testid="benchmark-remove-local-btn"
                >
                  删本地视频
                </SketchButton>
              </div>
            </div>

            {confirmRemoveLocal ? (
              <div className="sketch-feedback sketch-feedback--error" data-testid="benchmark-remove-local-confirm">
                <div className="wb-toolbar-row">
                  <span>
                    仅删除本地视频释放空间，完整保留拆解笔记、口播逐字稿和 AI 拆解。
                  </span>
                  <div className="wb-inline-actions">
                    <SketchButton
                      variant="primaryInk"
                      size="sm"
                      disabled={busy}
                      onClick={() => void handleRemoveLocal()}
                      data-testid="benchmark-confirm-remove-local-btn"
                    >
                      确认删本地视频
                    </SketchButton>
                    <SketchButton
                      variant="quiet"
                      size="sm"
                      disabled={busy}
                      onClick={() => setConfirmRemoveLocal(false)}
                    >
                      取消
                    </SketchButton>
                  </div>
                </div>
              </div>
            ) : null}
          </>
        ) : effectiveState === 'downloading' ? (
          <div className="wb-stage-strip" data-testid="benchmark-downloading-strip">
            <div style={{ display: 'flex', flexDirection: 'column', gap: 6, flex: '1 1 240px' }}>
              <div className="wb-toolbar-row">
                <strong style={{ fontSize: 'var(--text-secondary)' }}>
                  {downloadProgress?.stageText || '正在下载视频…'}
                </strong>
                <span className="tabular-nums" style={{ fontSize: 'var(--text-caption)' }}>
                  {Math.round(progressFraction * 100)}%
                </span>
              </div>
              <div className="sketch-progress-track" style={{ height: 6 }}>
                <div
                  className="sketch-progress-fill"
                  style={{ width: `${Math.round(progressFraction * 100)}%` }}
                />
              </div>
            </div>
            <SketchButton
              variant="quiet"
              size="sm"
              disabled={busy}
              onClick={() => void handleCancelDownload()}
              data-testid="benchmark-cancel-download-btn"
            >
              取消下载
            </SketchButton>
          </div>
        ) : effectiveState === 'failed' ? (
          <div
            className="wb-stage-strip"
            data-dragging={dragging ? 'true' : 'false'}
            onDragOver={(e) => {
              e.preventDefault();
              setDragging(true);
            }}
            onDragLeave={() => setDragging(false)}
            onDrop={handleDrop}
            data-testid="benchmark-failed-strip"
          >
            <div style={{ display: 'flex', flexDirection: 'column', gap: 4, flex: '1 1 220px' }}>
              <strong style={{ fontSize: 'var(--text-secondary)', color: 'var(--sketch-negative-red)' }}>
                ⚠ 本地视频暂未下载成功
              </strong>
              <span style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
                {downloadProgress?.error || video.downloadError || '可重试下载或直接导入本地 MP4'}
              </span>
            </div>
            <div className="wb-inline-actions">
              <SketchButton
                variant="primaryInk"
                size="sm"
                disabled={busy}
                onClick={() => void handleTriggerDownload()}
                data-testid="benchmark-retry-download-btn"
              >
                重试下载
              </SketchButton>
              <SketchButton
                variant="quiet"
                size="sm"
                onClick={() => fileInputRef.current?.click()}
                data-testid="benchmark-import-local-btn"
              >
                导入本地…
              </SketchButton>
              <SketchButton
                variant="inline"
                size="sm"
                onClick={() => setShowPathInput((v) => !v)}
              >
                输入路径
              </SketchButton>
            </div>
          </div>
        ) : (
          <div
            className="wb-stage-strip"
            data-dragging={dragging ? 'true' : 'false'}
            onDragOver={(e) => {
              e.preventDefault();
              setDragging(true);
            }}
            onDragLeave={() => setDragging(false)}
            onDrop={handleDrop}
            data-testid="benchmark-pending-strip"
          >
            <div style={{ display: 'flex', flexDirection: 'column', gap: 4, flex: '1 1 220px' }}>
              <strong style={{ fontSize: 'var(--text-secondary)' }}>尚未缓存本地视频</strong>
              <span style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
                {ytDlpReady
                  ? '可自动下载无水印/源视频，或拖入本地 MP4 逐帧拉片'
                  : '支持无水印直链下载（兜底需安装 yt-dlp），或拖入本地 MP4'}
              </span>
            </div>
            <div className="wb-inline-actions">
              <SketchButton
                variant="primaryInk"
                size="sm"
                disabled={busy}
                onClick={() => void handleTriggerDownload()}
                data-testid="benchmark-download-btn"
              >
                下载视频
              </SketchButton>
              <SketchButton
                variant="quiet"
                size="sm"
                onClick={() => fileInputRef.current?.click()}
                data-testid="benchmark-import-local-btn"
              >
                导入本地…
              </SketchButton>
              <SketchButton
                variant="inline"
                size="sm"
                onClick={() => setShowPathInput((v) => !v)}
              >
                输入路径
              </SketchButton>
            </div>
          </div>
        )}

        {showPathInput ? (
          <div className="wb-toolbar-row" data-testid="benchmark-manual-path-row">
            <input
              type="text"
              className="sketch-input"
              style={{ flex: '1 1 220px' }}
              placeholder="粘贴本地视频路径（mp4 / mov / m4v / mkv / webm）"
              value={manualPath}
              onChange={(e) => setManualPath(e.target.value)}
              data-testid="benchmark-manual-path-input"
            />
            <SketchButton
              variant="primaryInk"
              size="sm"
              disabled={busy || !manualPath.trim()}
              onClick={() => void attachPath(manualPath)}
              data-testid="benchmark-manual-path-submit"
            >
              关联视频
            </SketchButton>
          </div>
        ) : null}

        {errorMsg ? (
          <div className="sketch-feedback sketch-feedback--error" role="alert">
            {errorMsg}
          </div>
        ) : null}
      </div>
    </SketchCard>
  );
}
