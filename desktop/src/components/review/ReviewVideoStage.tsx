import { useEffect, useRef, useState, type DragEvent } from 'react';
import { getMediaPlaybackUrl } from '../../api';
import { SketchButton, SketchCard } from '../sketchbook';

const CONTROLLED_MEDIA_PREFIX = /^(benchmarks|avatars|covers)\//i;

export interface ReviewVideoStageProps {
  localVideoPath: string | null;
  onAttachPath: (nextPath: string) => void;
  onUnlinkVideo: () => void;
}

export function ReviewVideoStage({
  localVideoPath,
  onAttachPath,
  onUnlinkVideo,
}: ReviewVideoStageProps) {
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const blobUrlsRef = useRef<Record<string, string>>({});
  const [blobByPath, setBlobByPath] = useState<Record<string, string>>({});
  const [controlledUrl, setControlledUrl] = useState<string | null>(null);
  const [dragging, setDragging] = useState(false);
  const [playbackError, setPlaybackError] = useState<string | null>(null);

  const isControlledRelative = Boolean(
    localVideoPath && CONTROLLED_MEDIA_PREFIX.test(localVideoPath.trim()),
  );

  useEffect(() => {
    let active = true;
    setPlaybackError(null);
    if (!localVideoPath || !isControlledRelative) {
      setControlledUrl(null);
      return;
    }
    void getMediaPlaybackUrl(localVideoPath.trim())
      .then((url) => {
        if (active) setControlledUrl(url);
      })
      .catch((err) => {
        if (active) {
          setControlledUrl(null);
          setPlaybackError(err instanceof Error ? err.message : String(err));
        }
      });
    return () => {
      active = false;
    };
  }, [localVideoPath, isControlledRelative]);

  useEffect(() => {
    return () => {
      for (const url of Object.values(blobUrlsRef.current)) {
        try {
          URL.revokeObjectURL(url);
        } catch {
          // ignore
        }
      }
      blobUrlsRef.current = {};
    };
  }, []);

  const attachFile = (file: File | null | undefined) => {
    if (!file) return;
    const rawPath = (file as File & { path?: string }).path?.trim() || file.name;
    let nextBlob = '';
    try {
      nextBlob = URL.createObjectURL(file);
    } catch {
      nextBlob = '';
    }
    if (nextBlob) {
      const prevUrl = blobUrlsRef.current[rawPath];
      if (prevUrl && prevUrl !== nextBlob) {
        try {
          URL.revokeObjectURL(prevUrl);
        } catch {
          // ignore
        }
      }
      blobUrlsRef.current[rawPath] = nextBlob;
      setBlobByPath((prev) => ({ ...prev, [rawPath]: nextBlob }));
    }
    setPlaybackError(null);
    onAttachPath(rawPath);
  };

  const handleDrop = (e: DragEvent<HTMLDivElement>) => {
    e.preventDefault();
    setDragging(false);
    const file = e.dataTransfer?.files?.[0];
    if (file) {
      attachFile(file);
    }
  };

  const activeBlobUrl = localVideoPath ? blobByPath[localVideoPath] ?? null : null;
  const videoSrc = isControlledRelative ? controlledUrl : activeBlobUrl;

  return (
    <SketchCard variant="raised" data-testid="review-video-stage">
      <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
        <div className="wb-toolbar-row">
          <strong style={{ fontSize: 'var(--text-section-title)' }}>回看成片</strong>
          <div className="wb-inline-actions">
            <input
              ref={fileInputRef}
              type="file"
              accept="video/*"
              style={{ display: 'none' }}
              data-testid="review-video-file-input"
              onChange={(e) => {
                attachFile(e.target.files?.[0]);
                e.target.value = '';
              }}
            />
            <SketchButton
              variant="quiet"
              size="sm"
              onClick={() => fileInputRef.current?.click()}
              data-testid="review-video-select-btn"
            >
              {localVideoPath ? '更换…' : '选择本地视频…'}
            </SketchButton>
            {localVideoPath ? (
              <SketchButton
                variant="inline"
                size="sm"
                onClick={onUnlinkVideo}
                data-testid="review-video-unlink-btn"
              >
                取消关联
              </SketchButton>
            ) : null}
          </div>
        </div>

        {videoSrc ? (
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
              className="wb-stage-video"
              src={videoSrc}
              controls
              preload="metadata"
              data-testid="review-video-player"
              onError={() =>
                setPlaybackError('视频流加载失败，请检查文件或重新拖入本地视频。')
              }
            />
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
          >
            <div style={{ display: 'flex', flexDirection: 'column', gap: 3 }}>
              <span style={{ fontSize: 'var(--text-secondary)', fontWeight: 600 }}>
                {localVideoPath
                  ? '找不到或受限：请重新选择或拖入视频文件'
                  : '拖入或选择导出的成片，对照数据复盘前 3 秒'}
              </span>
              {localVideoPath ? (
                <span
                  className="sketch-mono"
                  style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}
                >
                  已记录路径：{localVideoPath}
                </span>
              ) : null}
              {playbackError ? (
                <span style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-negative-red)' }}>
                  {playbackError}
                </span>
              ) : null}
            </div>
          </div>
        )}
      </div>
    </SketchCard>
  );
}
