import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  addBenchmarkVideo,
  checkLocalEnvironment,
  deleteBenchmarkVideo,
  downloadBenchmarkVideo,
  openExternalUrl,
  parseBenchmarkVideoLink,
  refreshBenchmarks,
  subscribeDownloadProgress,
  subscribeRefreshProgress,
  subscribeTranscribeProgress,
  updateBenchmarkVideo,
  type BenchmarkVideoDto,
  type GatewayRefreshProgressEvent,
  type MediaDownloadProgressEvent,
  type TranscribeProgressEvent,
} from '../api';
import { BenchmarkAccountModal } from '../components/benchmark/BenchmarkAccountModal';
import { BenchmarkBloggerDetail } from '../components/benchmark/BenchmarkBloggerDetail';
import {
  BenchmarkStudyWorkspace,
  type StudySaveStatus,
  type StudyTab,
} from '../components/benchmark/BenchmarkStudyWorkspace';
import { BenchmarkVideoStage } from '../components/benchmark/BenchmarkVideoStage';
import {
  formatCompactNumber,
  LineArtEmptyState,
  normalizePlatformName,
  PlatformLogo,
  SketchButton,
  SketchCard,
} from '../components/sketchbook';
import {
  BENCHMARK_ACCOUNT_LIMIT,
  BENCHMARK_VIDEO_LIMIT,
  BENCHMARK_VIDEO_PLATFORMS,
  computeBenchmarkAccountSummary,
  fallbackBenchmarkTitle,
  formatClock,
  formatTimestampToken,
} from '../domain/benchmark';
import { getLocalTodayDay } from '../domain/followerTrends';
import { isEditableElement, useNavigation } from '../state/navigation';
import { useSchedulePrefill } from '../state/workbenchDraft';
import { useWorkspace } from '../state/workspace';

type SidebarTab = 'videos' | 'bloggers';

const SIDEBAR_TAB_KEY = 'inchwise.ui.benchmarkSidebarTab';

function readSidebarTabPref(): SidebarTab {
  try {
    return window.localStorage.getItem(SIDEBAR_TAB_KEY) === 'bloggers'
      ? 'bloggers'
      : 'videos';
  } catch {
    return 'videos';
  }
}

function writeSidebarTabPref(tab: SidebarTab): void {
  try {
    window.localStorage.setItem(SIDEBAR_TAB_KEY, tab);
  } catch {
    // ignore
  }
}

export function BenchmarkPage() {
  const { snapshot } = useWorkspace();
  const { activeTab, isSetupWizardOpen, navigateTo } = useNavigation();
  const { setSchedulePrefill } = useSchedulePrefill();

  const todayDay = getLocalTodayDay();
  const [sidebarTab, setSidebarTab] = useState<SidebarTab>(() => readSidebarTabPref());
  const [platformFilter, setPlatformFilter] = useState<string>('全部平台');

  const [quickLinkInput, setQuickLinkInput] = useState('');
  const [quickAdding, setQuickAdding] = useState(false);
  const quickAddingRef = useRef(false);
  const [quickStatusLabel, setQuickStatusLabel] = useState<string | null>(null);
  const [quickStatusError, setQuickStatusError] = useState(false);

  const [selectedVideoId, setSelectedVideoId] = useState<string | null>(null);
  const [selectedAccountId, setSelectedAccountId] = useState<string | null>(null);
  const [studyTab, setStudyTab] = useState<StudyTab>('notes');

  const [notesDraft, setNotesDraft] = useState('');
  const [saveStatus, setSaveStatus] = useState<StudySaveStatus>('idle');
  const [saveError, setSaveError] = useState<string | null>(null);
  const [confirmDeleteVideo, setConfirmDeleteVideo] = useState(false);

  const [accountModalOpen, setAccountModalOpen] = useState(false);
  const [refreshingAll, setRefreshingAll] = useState(false);
  const refreshingAllRef = useRef(false);
  const deletingVideoRef = useRef(false);
  const [refreshProgress, setRefreshProgress] =
    useState<GatewayRefreshProgressEvent | null>(null);

  const [ytDlpReady, setYtDlpReady] = useState(false);
  const [downloadProgressMap, setDownloadProgressMap] = useState<
    Record<string, MediaDownloadProgressEvent>
  >({});
  const [transcribeProgressMap, setTranscribeProgressMap] = useState<
    Record<string, TranscribeProgressEvent>
  >({});

  const videoRef = useRef<HTMLVideoElement | null>(null);
  const notesTextareaRef = useRef<HTMLTextAreaElement | null>(null);
  const debounceTimerRef = useRef<number | null>(null);
  const dirtyRef = useRef(false);
  const mountedRef = useRef(true);
  const lastAutoFlushSigRef = useRef<string | null>(null);
  const filterFlushGenRef = useRef(0);
  const flushNotesSaveRef = useRef<() => Promise<boolean>>(async () => true);
  const latestNotesRef = useRef<{ videoId: string | null; notes: string }>({
    videoId: null,
    notes: '',
  });

  const allVideos = snapshot?.benchmarkVideos ?? [];
  const allAccounts = snapshot?.benchmarkAccounts ?? [];

  const filteredVideos = useMemo(() => {
    if (platformFilter === '全部平台') return allVideos;
    return allVideos.filter((v) => normalizePlatformName(v.platform) === platformFilter);
  }, [allVideos, platformFilter]);

  const filteredAccounts = useMemo(() => {
    if (platformFilter === '全部平台') return allAccounts;
    return allAccounts.filter((a) => normalizePlatformName(a.platform) === platformFilter);
  }, [allAccounts, platformFilter]);

  // Subscribe to progress events & local env
  useEffect(() => {
    let active = true;
    const unsubs: Array<() => void> = [];

    void checkLocalEnvironment()
      .then((rep) => {
        if (!active) return;
        const ytdlp = rep.tools.find((t) => t.id === 'yt-dlp');
        setYtDlpReady(ytdlp?.status === 'ready');
      })
      .catch(() => {});

    void subscribeDownloadProgress((ev) => {
      if (!active) return;
      setDownloadProgressMap((prev) => ({ ...prev, [ev.videoId]: ev }));
    }).then((fn) => {
      if (active) unsubs.push(fn);
      else fn();
    });

    void subscribeTranscribeProgress((ev) => {
      if (!active) return;
      setTranscribeProgressMap((prev) => ({ ...prev, [ev.videoId]: ev }));
    }).then((fn) => {
      if (active) unsubs.push(fn);
      else fn();
    });

    void subscribeRefreshProgress((ev) => {
      if (!active || ev.stage !== 'benchmark') return;
      setRefreshProgress(ev);
    }).then((fn) => {
      if (active) unsubs.push(fn);
      else fn();
    });

    return () => {
      active = false;
      for (const fn of unsubs) fn();
    };
  }, []);

  // Ensure valid selection (flush dirty notes before filter-driven video switch)
  useEffect(() => {
    const sig = `${filteredVideos.map((v) => v.id).join(',')}|${selectedVideoId ?? ''}`;
    if (filteredVideos.length === 0) {
      if (
        dirtyRef.current &&
        latestNotesRef.current.videoId &&
        lastAutoFlushSigRef.current !== sig
      ) {
        lastAutoFlushSigRef.current = sig;
        void flushNotesSaveRef.current();
      }
      if (allVideos.length === 0) setSelectedVideoId(null);
    } else if (filteredVideos.some((v) => v.id === selectedVideoId)) {
      lastAutoFlushSigRef.current = null;
    } else {
      const nextId = filteredVideos[0].id;
      if ((dirtyRef.current || saveStatus === 'error') && latestNotesRef.current.videoId) {
        if (lastAutoFlushSigRef.current === sig) return;
        lastAutoFlushSigRef.current = sig;
        const gen = ++filterFlushGenRef.current;
        void flushNotesSaveRef.current().then((ok) => {
          if (!mountedRef.current || gen !== filterFlushGenRef.current) return;
          if (ok) {
            setSelectedVideoId(nextId);
          }
        });
      } else {
        lastAutoFlushSigRef.current = null;
        setSelectedVideoId(nextId);
      }
    }
  }, [filteredVideos, allVideos.length, selectedVideoId, saveStatus]);

  useEffect(() => {
    if (filteredAccounts.length === 0) {
      if (allAccounts.length === 0) setSelectedAccountId(null);
    } else if (!filteredAccounts.some((a) => a.id === selectedAccountId)) {
      setSelectedAccountId(filteredAccounts[0].id);
    }
  }, [filteredAccounts, allAccounts.length, selectedAccountId]);

  const selectedVideo = useMemo(
    () =>
      allVideos.find((v) => v.id === selectedVideoId) ?? filteredVideos[0] ?? null,
    [allVideos, filteredVideos, selectedVideoId],
  );

  const selectedAccount = useMemo(
    () =>
      allAccounts.find((a) => a.id === selectedAccountId) ??
      filteredAccounts[0] ??
      null,
    [allAccounts, filteredAccounts, selectedAccountId],
  );

  // Sync draft when selectedVideo changes
  const loadedVideoIdRef = useRef<string | null>(null);
  useEffect(() => {
    if (!selectedVideo) {
      loadedVideoIdRef.current = null;
      latestNotesRef.current = { videoId: null, notes: '' };
      setNotesDraft('');
      setSaveStatus('idle');
      setSaveError(null);
      setConfirmDeleteVideo(false);
      dirtyRef.current = false;
      return;
    }
    if (loadedVideoIdRef.current !== selectedVideo.id) {
      loadedVideoIdRef.current = selectedVideo.id;
      const nextNotes = selectedVideo.notes ?? '';
      setNotesDraft(nextNotes);
      setSaveStatus('idle');
      setSaveError(null);
      setConfirmDeleteVideo(false);
      dirtyRef.current = false;
      latestNotesRef.current = { videoId: selectedVideo.id, notes: nextNotes };
    }
  }, [selectedVideo]);

  const flushNotesSave = useCallback(async (): Promise<boolean> => {
    if (debounceTimerRef.current !== null) {
      window.clearTimeout(debounceTimerRef.current);
      debounceTimerRef.current = null;
    }
    const { videoId, notes } = latestNotesRef.current;
    if (!videoId || !dirtyRef.current) return true;
    if (mountedRef.current) {
      setSaveStatus('saving');
      setSaveError(null);
    }
    try {
      await updateBenchmarkVideo({ id: videoId, notes });
      lastAutoFlushSigRef.current = null;
      const stillSameVideo = latestNotesRef.current.videoId === videoId;
      const unchangedSinceSave = stillSameVideo && latestNotesRef.current.notes === notes;
      if (unchangedSinceSave) {
        dirtyRef.current = false;
      }
      if (mountedRef.current && stillSameVideo) {
        setSaveStatus('saved');
      }
      return true;
    } catch (err) {
      if (mountedRef.current && latestNotesRef.current.videoId === videoId) {
        setSaveStatus('error');
        setSaveError(err instanceof Error ? err.message : String(err));
      }
      return false;
    }
  }, []);

  flushNotesSaveRef.current = flushNotesSave;

  useEffect(() => {
    mountedRef.current = true;
    return () => {
      mountedRef.current = false;
      if (debounceTimerRef.current !== null) {
        window.clearTimeout(debounceTimerRef.current);
        debounceTimerRef.current = null;
      }
      if (dirtyRef.current && latestNotesRef.current.videoId) {
        void flushNotesSaveRef.current();
      }
    };
  }, []);

  const handleNotesChange = useCallback(
    (next: string) => {
      setNotesDraft(next);
      if (!selectedVideo) return;
      latestNotesRef.current = { videoId: selectedVideo.id, notes: next };
      lastAutoFlushSigRef.current = null;
      dirtyRef.current = true;
      setSaveStatus('typing');
      setSaveError(null);
      if (debounceTimerRef.current !== null) {
        window.clearTimeout(debounceTimerRef.current);
      }
      debounceTimerRef.current = window.setTimeout(() => {
        void flushNotesSaveRef.current();
      }, 800);
    },
    [selectedVideo],
  );

  const handleSelectVideo = useCallback(
    async (videoId: string) => {
      if (videoId === selectedVideoId) return;
      if (dirtyRef.current || saveStatus === 'error') {
        const ok = await flushNotesSave();
        if (!ok) return;
      }
      setSelectedVideoId(videoId);
    },
    [selectedVideoId, saveStatus, flushNotesSave],
  );

  const handleSidebarTabChange = useCallback(
    async (next: SidebarTab) => {
      if (next === sidebarTab) return;
      if (sidebarTab === 'videos' && next !== 'videos' && (dirtyRef.current || saveStatus === 'error')) {
        const ok = await flushNotesSave();
        if (!ok) return;
      }
      setSidebarTab(next);
      writeSidebarTabPref(next);
    },
    [sidebarTab, saveStatus, flushNotesSave],
  );

  // ↑ / ↓ keyboard navigation in active list
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      if (accountModalOpen || isSetupWizardOpen || isEditableElement(e.target)) return;
      if (e.key !== 'ArrowUp' && e.key !== 'ArrowDown') return;

      if (sidebarTab === 'videos' && filteredVideos.length > 0) {
        e.preventDefault();
        const idx = filteredVideos.findIndex((v) => v.id === selectedVideo?.id);
        const nextIdx =
          e.key === 'ArrowDown'
            ? Math.min(filteredVideos.length - 1, idx < 0 ? 0 : idx + 1)
            : Math.max(0, idx < 0 ? 0 : idx - 1);
        const target = filteredVideos[nextIdx];
        if (target) void handleSelectVideo(target.id);
      } else if (sidebarTab === 'bloggers' && filteredAccounts.length > 0) {
        e.preventDefault();
        const idx = filteredAccounts.findIndex((a) => a.id === selectedAccount?.id);
        const nextIdx =
          e.key === 'ArrowDown'
            ? Math.min(filteredAccounts.length - 1, idx < 0 ? 0 : idx + 1)
            : Math.max(0, idx < 0 ? 0 : idx - 1);
        const target = filteredAccounts[nextIdx];
        if (target) setSelectedAccountId(target.id);
      }
    };
    window.addEventListener('keydown', onKeyDown);
    return () => window.removeEventListener('keydown', onKeyDown);
  }, [
    accountModalOpen,
    isSetupWizardOpen,
    sidebarTab,
    filteredVideos,
    filteredAccounts,
    selectedVideo?.id,
    selectedAccount?.id,
    handleSelectVideo,
  ]);

  const handleQuickAddLink = async (e: React.FormEvent) => {
    e.preventDefault();
    if (quickAddingRef.current || quickAdding) return;
    const raw = quickLinkInput.trim();
    if (!raw) return;
    quickAddingRef.current = true;
    setQuickAdding(true);
    setQuickStatusError(false);
    setQuickStatusLabel('正在解析链接…');
    try {
      const parsed = await parseBenchmarkVideoLink(raw);
      if (dirtyRef.current || saveStatus === 'error') {
        const ok = await flushNotesSave();
        if (!ok) {
          setQuickStatusError(true);
          setQuickStatusLabel('当前视频笔记保存失败，暂未加入并切换新视频');
          return;
        }
      }
      const normPlatform = normalizePlatformName(parsed.platform);
      const created = await addBenchmarkVideo({
        platform: normPlatform,
        sourceUrl: parsed.url,
        canonicalId: parsed.canonicalId,
      });
      setQuickLinkInput('');
      await handleSidebarTabChange('videos');
      setSelectedVideoId(created.id);
      if (created.downloadState !== 'ready') {
        setQuickStatusLabel(`已加入拉片库（${normPlatform}），正在后台下载…`);
        void downloadBenchmarkVideo(created.id).catch(() => {});
      } else {
        setQuickStatusLabel('已定位到拉片库已有视频');
      }
    } catch (err) {
      setQuickStatusError(true);
      setQuickStatusLabel(err instanceof Error ? err.message : String(err));
    } finally {
      quickAddingRef.current = false;
      setQuickAdding(false);
    }
  };

  const handleRefreshAllBloggers = async () => {
    if (refreshingAllRef.current || refreshingAll) return;
    refreshingAllRef.current = true;
    setRefreshingAll(true);
    setRefreshProgress(null);
    try {
      await refreshBenchmarks(null);
    } catch (err) {
      setQuickStatusError(true);
      setQuickStatusLabel(err instanceof Error ? err.message : String(err));
    } finally {
      refreshingAllRef.current = false;
      setRefreshingAll(false);
    }
  };

  const handleInsertTimestamp = useCallback(
    (seconds: number) => {
      const token = `${formatTimestampToken(seconds)} `;
      const current = latestNotesRef.current.notes;
      const prefix = current.trim() && !current.endsWith('\n') ? '\n' : '';
      const next = `${current}${prefix}${token}`;
      setStudyTab('notes');
      handleNotesChange(next);
      requestAnimationFrame(() => notesTextareaRef.current?.focus());
    },
    [handleNotesChange],
  );

  const handleSeekToSeconds = useCallback(
    (seconds: number) => {
      const el = videoRef.current;
      if (!el) return;
      const duration =
        Number.isFinite(el.duration) && el.duration > 0
          ? el.duration
          : selectedVideo?.durationSeconds && selectedVideo.durationSeconds > 0
            ? selectedVideo.durationSeconds
            : null;
      const target =
        duration !== null
          ? Math.max(0, Math.min(duration, seconds))
          : Math.max(0, seconds);
      try {
        el.currentTime = target;
        const playRes = el.play();
        if (playRes && typeof playRes.catch === 'function') {
          playRes.catch(() => {});
        }
      } catch {
        // ignore in jsdom
      }
    },
    [selectedVideo?.durationSeconds],
  );

  const handleConvertToSchedule = async () => {
    if (!selectedVideo) return;
    if (dirtyRef.current || saveStatus === 'error') {
      const ok = await flushNotesSave();
      if (!ok) return;
    }
    const parts: string[] = [];
    const curNotes = latestNotesRef.current.notes.trim();
    if (curNotes) {
      parts.push(`【拉片笔记】\n${curNotes.slice(0, 800)}`);
    }
    const aiText = selectedVideo.aiBreakdown.trim();
    if (aiText) {
      parts.push(`【AI 结构拆解】\n${aiText.slice(0, 800)}`);
    }
    if (selectedVideo.sourceUrl.trim()) {
      parts.push(`参考对标：${selectedVideo.sourceUrl.trim()}`);
    }

    setSchedulePrefill({
      title: fallbackBenchmarkTitle(selectedVideo),
      platforms: [normalizePlatformName(selectedVideo.platform)],
      notes: parts.join('\n\n'),
      benchmarkVideoId: selectedVideo.id,
      scheduledDay: todayDay,
    });
    navigateTo({ tab: 'schedule' });
  };

  const handleDeleteVideo = async () => {
    if (!selectedVideo || deletingVideoRef.current) return;
    deletingVideoRef.current = true;
    try {
      await deleteBenchmarkVideo(selectedVideo.id, true);
      setConfirmDeleteVideo(false);
    } catch (err) {
      setQuickStatusError(true);
      setQuickStatusLabel(err instanceof Error ? err.message : String(err));
    } finally {
      deletingVideoRef.current = false;
    }
  };

  const gatewayConfigured = Boolean(
    snapshot?.credentialsStatus.monid.configured ||
      snapshot?.credentialsStatus.tikhub.configured,
  );
  const aiConfigured = Boolean(snapshot?.credentialsStatus.ai.configured);

  const renderVideoRowStatus = (v: BenchmarkVideoDto) => {
    const prog = downloadProgressMap[v.id];
    const hasLocalSrc = Boolean(v.localVideoFilename || v.playbackUrl);
    const state =
      v.downloadState === 'ready' && hasLocalSrc
        ? 'ready'
        : (prog?.state ?? v.downloadState);
    if (state === 'downloading') {
      const pct =
        prog && typeof prog.fraction === 'number'
          ? `${Math.round(prog.fraction * 100)}%`
          : '下载中';
      return { dot: 'downloading', text: pct };
    }
    if (state === 'ready' && (v.localVideoFilename || v.playbackUrl)) {
      const studied = Boolean(v.notes.trim() || v.transcript.trim() || v.aiBreakdown.trim());
      return { dot: 'ready', text: studied ? '已拆解' : '可拉片' };
    }
    if (state === 'failed') {
      return { dot: 'failed', text: '下载失败' };
    }
    return { dot: 'pending', text: v.notes.trim() ? '有笔记' : '待下载' };
  };

  const renderMetricBadges = (v: BenchmarkVideoDto) => {
    const items = [
      { label: '播放', val: v.views },
      { label: '赞', val: v.likes },
      { label: '评论', val: v.comments },
      { label: '收藏', val: v.collects },
      { label: '分享', val: v.shares },
    ].filter((x): x is { label: string; val: number } => x.val !== null);
    if (items.length === 0) return null;
    return (
      <div className="wb-metric-grid">
        {items.map((item) => (
          <div key={item.label} className="wb-metric-tile">
            <span className="wb-metric-label">{item.label}</span>
            <span className="wb-metric-value tabular-nums">
              {formatCompactNumber(item.val)}
            </span>
          </div>
        ))}
      </div>
    );
  };

  return (
    <section className="wb-page" aria-labelledby="benchmark-page-title" data-testid="benchmark-page">
      <header className="sketch-page-header">
        <div>
          <h1 id="benchmark-page-title" className="sketch-page-title">
            对标拆解
          </h1>
          <p className="sketch-page-subtitle">
            贴入链接下载无水印视频，倍速打点记笔记、转写口播并一键转为排期选题
          </p>
        </div>
      </header>

      <SketchCard variant="raised">
        <form
          onSubmit={(e) => void handleQuickAddLink(e)}
          style={{ display: 'flex', flexDirection: 'column', gap: 8 }}
          data-testid="benchmark-quick-link-form"
        >
          <div className="wb-toolbar-row">
            <input
              type="text"
              className="sketch-input"
              style={{ flex: '1 1 320px' }}
              placeholder="粘贴抖音、TikTok、B站、小红书、YouTube 或视频号链接…"
              value={quickLinkInput}
              onChange={(e) => setQuickLinkInput(e.target.value)}
              data-testid="benchmark-quick-link-input"
            />
            <SketchButton
              type="submit"
              variant="primaryInk"
              size="sm"
              disabled={quickAdding || !quickLinkInput.trim()}
              data-testid="benchmark-quick-add-btn"
            >
              {quickAdding ? '解析中…' : '添加'}
            </SketchButton>
          </div>
          {quickStatusLabel ? (
            <div
              className={
                quickStatusError
                  ? 'sketch-feedback sketch-feedback--error'
                  : 'sketch-feedback sketch-feedback--ok'
              }
              data-testid="benchmark-quick-status"
            >
              {quickStatusLabel}
            </div>
          ) : null}
        </form>
      </SketchCard>

      <div className="wb-split-layout">
        <aside className="wb-sidebar-panel" aria-label="对标列表">
          <SketchCard variant="raised" className="wb-sidebar-panel">
            <div className="wb-toolbar-row">
              <strong className="tabular-nums">
                {sidebarTab === 'videos'
                  ? `拉片库 · ${allVideos.length} 条视频`
                  : `对标博主 · ${allAccounts.length} 位博主`}
              </strong>
              <span
                className="tabular-nums"
                style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}
              >
                {sidebarTab === 'videos'
                  ? `上限 ${BENCHMARK_VIDEO_LIMIT}`
                  : `上限 ${BENCHMARK_ACCOUNT_LIMIT}`}
              </span>
            </div>

            <div className="sketch-segmented-group" role="tablist">
              <button
                type="button"
                role="tab"
                aria-selected={sidebarTab === 'videos'}
                aria-pressed={sidebarTab === 'videos'}
                className="sketch-segmented-btn tabular-nums"
                onClick={() => handleSidebarTabChange('videos')}
                data-testid="benchmark-tab-videos"
              >
                拉片库 ({allVideos.length})
              </button>
              <button
                type="button"
                role="tab"
                aria-selected={sidebarTab === 'bloggers'}
                aria-pressed={sidebarTab === 'bloggers'}
                className="sketch-segmented-btn tabular-nums"
                onClick={() => handleSidebarTabChange('bloggers')}
                data-testid="benchmark-tab-bloggers"
              >
                对标博主 ({allAccounts.length})
              </button>
            </div>

            <select
              className="sketch-select"
              aria-label="按平台筛选对标内容"
              value={platformFilter}
              onChange={(e) => setPlatformFilter(e.target.value)}
              data-testid="benchmark-platform-filter"
            >
              <option value="全部平台">全部平台</option>
              {BENCHMARK_VIDEO_PLATFORMS.map((p) => (
                <option key={p} value={p}>
                  {p}
                </option>
              ))}
            </select>

            {sidebarTab === 'bloggers' ? (
              <div className="wb-toolbar-row">
                <SketchButton
                  variant="primaryInk"
                  size="sm"
                  onClick={() => setAccountModalOpen(true)}
                  data-testid="benchmark-add-blogger-btn"
                >
                  + 添加博主…
                </SketchButton>
                {allAccounts.length > 0 ? (
                  <SketchButton
                    variant="quiet"
                    size="sm"
                    disabled={refreshingAll || !gatewayConfigured}
                    onClick={() => void handleRefreshAllBloggers()}
                    data-testid="benchmark-refresh-all-btn"
                  >
                    {refreshingAll
                      ? refreshProgress
                        ? `刷新 ${refreshProgress.done}/${refreshProgress.total}`
                        : '刷新中…'
                      : '全部刷新'}
                  </SketchButton>
                ) : null}
              </div>
            ) : null}
          </SketchCard>

          {sidebarTab === 'videos' ? (
            filteredVideos.length === 0 ? (
              <SketchCard variant="raised">
                <LineArtEmptyState
                  art="works"
                  title="拉片库还是空的"
                  subtitle="在顶部粘贴视频链接，或先添加对标博主抓取代表作。"
                />
              </SketchCard>
            ) : (
              <div className="wb-list-scroll sketch-scrollable" data-testid="benchmark-video-list">
                {filteredVideos.map((v) => {
                  const status = renderVideoRowStatus(v);
                  const isSel = v.id === selectedVideo?.id;
                  return (
                    <button
                      key={v.id}
                      type="button"
                      className="wb-list-row"
                      data-selected={isSel ? 'true' : 'false'}
                      data-testid={`benchmark-video-row-${v.id}`}
                      onClick={() => void handleSelectVideo(v.id)}
                    >
                      <PlatformLogo platform={v.platform} size={18} />
                      <div className="wb-list-row-body">
                        <span className="wb-list-row-title">
                          {fallbackBenchmarkTitle(v)}
                        </span>
                        <div className="wb-list-row-sub">
                          <span className="tabular-nums">
                            {v.author || normalizePlatformName(v.platform)}
                            {v.durationSeconds ? ` · ${formatClock(v.durationSeconds)}` : ''}
                          </span>
                          <span style={{ display: 'inline-flex', alignItems: 'center', gap: 4 }}>
                            <span className="wb-status-dot" data-state={status.dot} />
                            <span>{status.text}</span>
                          </span>
                        </div>
                      </div>
                    </button>
                  );
                })}
              </div>
            )
          ) : filteredAccounts.length === 0 ? (
            <SketchCard variant="raised">
              <LineArtEmptyState
                art="works"
                title="还没有对标博主"
                subtitle="添加同赛道优质创作者，持续追踪粉丝增长与爆款作品。"
                action={{
                  label: '添加对标博主',
                  onClick: () => setAccountModalOpen(true),
                  prominent: true,
                }}
              />
            </SketchCard>
          ) : (
            <div className="wb-list-scroll sketch-scrollable" data-testid="benchmark-blogger-list">
              {filteredAccounts.map((acc) => {
                const isSel = acc.id === selectedAccount?.id;
                const summary = computeBenchmarkAccountSummary(
                  acc,
                  snapshot?.benchmarkSnapshots?.[acc.id] ?? [],
                  snapshot?.benchmarkWorks?.[acc.id],
                  snapshot?.accounts ?? [],
                  snapshot?.followerWorks ?? {},
                  todayDay,
                );
                return (
                  <button
                    key={acc.id}
                    type="button"
                    className="wb-list-row"
                    data-selected={isSel ? 'true' : 'false'}
                    data-testid={`benchmark-blogger-row-${acc.id}`}
                    onClick={() => setSelectedAccountId(acc.id)}
                  >
                    <PlatformLogo platform={acc.platform} size={18} />
                    <div className="wb-list-row-body">
                      <span className="wb-list-row-title">{acc.name}</span>
                      <div className="wb-list-row-sub tabular-nums">
                        {summary.latestFollowers !== null ? (
                          <span>
                            粉丝 {formatCompactNumber(summary.latestFollowers)}
                            {summary.sevenDayDelta !== null
                              ? ` · 7 天 ${summary.sevenDayDelta >= 0 ? '+' : ''}${formatCompactNumber(summary.sevenDayDelta)}`
                              : ''}
                            {` · ${summary.worksCount} 条作品`}
                          </span>
                        ) : (
                          <span>等待刷新</span>
                        )}
                      </div>
                    </div>
                  </button>
                );
              })}
            </div>
          )}
        </aside>

        {sidebarTab === 'videos' ? (
          selectedVideo ? (
            <section className="wb-detail-panel" aria-label="对标视频拆解台" data-testid="benchmark-video-detail">
              <SketchCard variant="raised">
                <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }}>
                  <div className="wb-toolbar-row" style={{ alignItems: 'flex-start' }}>
                    <h2
                      className="wb-line-clamp-2"
                      style={{ margin: 0, fontSize: 'var(--text-page-title)', fontWeight: 700, flex: '1 1 260px' }}
                      data-testid="benchmark-video-title"
                    >
                      {fallbackBenchmarkTitle(selectedVideo)}
                    </h2>
                    <div className="wb-inline-actions">
                      <SketchButton
                        variant="primaryInk"
                        size="sm"
                        onClick={() => void handleConvertToSchedule()}
                        data-testid="benchmark-convert-schedule-btn"
                      >
                        转为排期选题
                      </SketchButton>
                      {selectedVideo.sourceUrl && /^https?:\/\//i.test(selectedVideo.sourceUrl) ? (
                        <SketchButton
                          variant="quiet"
                          size="sm"
                          onClick={() => void openExternalUrl(selectedVideo.sourceUrl).catch(() => {})}
                        >
                          在平台打开 ↗
                        </SketchButton>
                      ) : null}
                      <SketchButton
                        variant="inline"
                        size="sm"
                        onClick={() => setConfirmDeleteVideo(true)}
                        data-testid="benchmark-delete-video-btn"
                      >
                        删除…
                      </SketchButton>
                    </div>
                  </div>

                  {confirmDeleteVideo ? (
                    <div className="sketch-feedback sketch-feedback--error" data-testid="benchmark-delete-video-confirm">
                      <div className="wb-toolbar-row">
                        <span>删除该对标视频记录（同时清理本地缓存视频与笔记）？</span>
                        <div className="wb-inline-actions">
                          <SketchButton
                            variant="primaryInk"
                            size="sm"
                            onClick={() => void handleDeleteVideo()}
                            data-testid="benchmark-confirm-delete-video-btn"
                          >
                            确认删除
                          </SketchButton>
                          <SketchButton
                            variant="quiet"
                            size="sm"
                            onClick={() => setConfirmDeleteVideo(false)}
                          >
                            取消
                          </SketchButton>
                        </div>
                      </div>
                    </div>
                  ) : null}

                  <div className="wb-meta-line">
                    <PlatformLogo platform={selectedVideo.platform} size={15} />
                    <span>{normalizePlatformName(selectedVideo.platform)}</span>
                    {selectedVideo.author ? <span>· {selectedVideo.author}</span> : null}
                    {selectedVideo.publishedAt ? (
                      <span className="tabular-nums">· {selectedVideo.publishedAt.slice(0, 10)}</span>
                    ) : null}
                  </div>

                  {selectedVideo.summaryText ? (
                    <p
                      className="wb-line-clamp-3"
                      style={{ margin: 0, fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)' }}
                    >
                      {selectedVideo.summaryText}
                    </p>
                  ) : null}

                  {renderMetricBadges(selectedVideo)}
                </div>
              </SketchCard>

              <BenchmarkVideoStage
                video={selectedVideo}
                downloadProgress={downloadProgressMap[selectedVideo.id] ?? null}
                ytDlpReady={ytDlpReady}
                videoRef={videoRef}
                isShortcutActive={
                  activeTab === 'benchmarks' &&
                  sidebarTab === 'videos' &&
                  !accountModalOpen &&
                  !isSetupWizardOpen
                }
                onInsertTimestamp={handleInsertTimestamp}
                onClearDownloadProgress={(videoId) => {
                  setDownloadProgressMap((prev) => {
                    if (!(videoId in prev)) return prev;
                    const copy = { ...prev };
                    delete copy[videoId];
                    return copy;
                  });
                }}
                onStageNotice={(msg) => {
                  setQuickStatusError(false);
                  setQuickStatusLabel(msg);
                }}
              />

              <BenchmarkStudyWorkspace
                video={selectedVideo}
                activeTab={studyTab}
                onTabChange={setStudyTab}
                notesDraft={notesDraft}
                onNotesChange={handleNotesChange}
                onBlurFlush={() => void flushNotesSave()}
                saveStatus={saveStatus}
                saveError={saveError}
                notesTextareaRef={notesTextareaRef}
                onSeekToSeconds={handleSeekToSeconds}
                aiConfigured={aiConfigured}
                transcribeProgress={transcribeProgressMap[selectedVideo.id] ?? null}
              />
            </section>
          ) : (
            <section className="wb-detail-panel">
              <SketchCard variant="raised">
                <LineArtEmptyState
                  art="review"
                  title="选一条对标视频开始拉片"
                  subtitle="支持倍速播放、快捷键插时间码、本地视频导入、口播转写与 AI 5 模块拆解。"
                />
              </SketchCard>
            </section>
          )
        ) : selectedAccount ? (
          <BenchmarkBloggerDetail
            account={selectedAccount}
            snapshots={snapshot?.benchmarkSnapshots?.[selectedAccount.id] ?? []}
            worksCache={snapshot?.benchmarkWorks?.[selectedAccount.id]}
            ownAccounts={snapshot?.accounts ?? []}
            ownWorksMap={snapshot?.followerWorks ?? {}}
            benchmarkVideos={allVideos}
            gatewayConfigured={gatewayConfigured}
            onOpenVideo={(videoId) => {
              handleSidebarTabChange('videos');
              setSelectedVideoId(videoId);
            }}
          />
        ) : (
          <section className="wb-detail-panel">
            <SketchCard variant="raised">
              <LineArtEmptyState
                art="review"
                title="选一位对标博主查看详情"
                subtitle="对比同平台己方作品中位数，并把爆款作品一键收入拉片库。"
              />
            </SketchCard>
          </section>
        )}
      </div>

      <BenchmarkAccountModal
        open={accountModalOpen}
        onClose={() => setAccountModalOpen(false)}
        existingBenchmarks={allAccounts}
        ownAccounts={snapshot?.accounts ?? []}
        ownBindings={snapshot?.platformBindings ?? {}}
        gatewayConfigured={gatewayConfigured}
        onAdded={(acc) => {
          handleSidebarTabChange('bloggers');
          setSelectedAccountId(acc.id);
        }}
      />
    </section>
  );
}
