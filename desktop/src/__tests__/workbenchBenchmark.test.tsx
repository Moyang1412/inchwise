import { fireEvent, render, screen, waitFor } from '@testing-library/react';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import * as tauriCore from '@tauri-apps/api/core';
import * as tauriEvent from '@tauri-apps/api/event';
import { InMemoryDesktopBridge, resetDefaultMockBridge } from '../api';
import App from '../App';
import { getLocalTodayDay, addDaysToCivilDay } from '../domain/followerTrends';
import { PREFERENCE_KEYS } from '../state/preferences';

vi.mock('@tauri-apps/api/core', () => ({
  isTauri: vi.fn(),
  invoke: vi.fn(),
}));

vi.mock('@tauri-apps/api/event', () => ({
  listen: vi.fn(),
}));

async function setupBenchmarkWorkspace() {
  const bridge = new InMemoryDesktopBridge();
  const today = getLocalTodayDay();
  const oldDate = `${addDaysToCivilDay(today, -3)}T10:00:00Z`;

  // Own account with 3+ mature works so blogger median comparison works
  const ownAcc = (await bridge.invoke('create_account', {
    input: { brand: '主品牌', platform: 'B站', displayName: '我方B站号' },
  })) as { id: string };
  await bridge.invoke('bind_account', {
    input: { id: ownAcc.id, platform: 'B站', remoteId: '88812345' },
  });
  bridge.seedFollowerWorks(ownAcc.id, [
    {
      id: 'own-1',
      title: '己方作品1',
      url: null,
      publishedAt: oldDate,
      fetchedAt: `${today}T09:00:00Z`,
      views: 10000,
      likes: 400,
      comments: 30,
      shares: 10,
      collects: 50,
      previousValues: null,
      pageIndex: 0,
      coverUrl: null,
    },
    {
      id: 'own-2',
      title: '己方作品2',
      url: null,
      publishedAt: oldDate,
      fetchedAt: `${today}T09:00:00Z`,
      views: 12000,
      likes: 450,
      comments: 35,
      shares: 12,
      collects: 60,
      previousValues: null,
      pageIndex: 0,
      coverUrl: null,
    },
    {
      id: 'own-3',
      title: '己方作品3',
      url: null,
      publishedAt: oldDate,
      fetchedAt: `${today}T09:00:00Z`,
      views: 15000,
      likes: 500,
      comments: 40,
      shares: 15,
      collects: 70,
      previousValues: null,
      pageIndex: 0,
      coverUrl: null,
    },
  ]);

  await bridge.invoke('save_credentials', {
    input: { monidApiKey: { action: 'set', value: 'monid_live_mock_placeholder_0001' } },
  });

  window.__INCHWISE_MOCK_BRIDGE__ = bridge;
  localStorage.setItem(PREFERENCE_KEYS.onboardingCompleted, 'true');
  localStorage.setItem(PREFERENCE_KEYS.activeTab, JSON.stringify('benchmarks'));

  return { bridge, ownAcc };
}

describe('FI-14c BenchmarkPage, BenchmarkAccountModal & Cross-Page Schedule Prefill', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    delete window.__INCHWISE_MOCK_BRIDGE__;
    resetDefaultMockBridge();
    vi.mocked(tauriCore.isTauri).mockReturnValue(false);
    vi.mocked(tauriEvent.listen).mockResolvedValue(() => {});
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('parses link, shows download progress & cancellation, plays Range video, inserts ⌘T timecode, runs ASR/AI, and converts to schedule', async () => {
    const { bridge } = await setupBenchmarkWorkspace();
    bridge.setBenchmarkDownloadMode('pending');

    render(<App />);
    expect(await screen.findByTestId('benchmark-page')).toBeInTheDocument();

    // Quick add link -> starts pending download -> cancel -> retry instant
    fireEvent.change(screen.getByTestId('benchmark-quick-link-input'), {
      target: { value: 'https://www.bilibili.com/video/BV1xx411c7mD' },
    });
    fireEvent.click(screen.getByTestId('benchmark-quick-add-btn'));

    expect(await screen.findByTestId('benchmark-downloading-strip')).toBeInTheDocument();
    fireEvent.click(screen.getByTestId('benchmark-cancel-download-btn'));
    expect(await screen.findByTestId('benchmark-pending-strip')).toBeInTheDocument();

    // Switch to instant download and download video
    bridge.setBenchmarkDownloadMode('instant');
    fireEvent.click(screen.getByTestId('benchmark-download-btn'));

    const player = (await screen.findByTestId('benchmark-video-player')) as HTMLVideoElement;
    expect(player).toHaveAttribute(
      'src',
      expect.stringContaining('inchwise-media://localhost/benchmarks/videos/'),
    );

    // Speed 1.5× (via dropdown) & ±3s seek & ⌘T timecode insertion
    fireEvent.click(screen.getByTestId('benchmark-speed-trigger'));
    fireEvent.click(screen.getByTestId('benchmark-speed-1.5'));
    expect(screen.getByTestId('benchmark-speed-trigger')).toHaveTextContent('1.5×');
    fireEvent.click(screen.getByTestId('benchmark-seek-forward'));
    fireEvent.click(screen.getByTestId('benchmark-seek-forward'));
    expect(screen.getByTestId('benchmark-clock')).toHaveTextContent('00:06');

    fireEvent.keyDown(window, { key: 't', metaKey: true });
    const notesArea = screen.getByTestId('benchmark-notes-textarea') as HTMLTextAreaElement;
    expect(notesArea.value).toContain('[00:06]');

    // Click timestamp pill to seek
    const pill = screen.getByTestId('timestamp-pill-00:06');
    fireEvent.click(pill);

    // Wait 800ms autosave using blur or fake timers
    fireEvent.blur(notesArea);
    await waitFor(() => {
      expect(screen.getByTestId('benchmark-notes-save-status')).toHaveTextContent('已保存 ✓');
    });

    // ASR & AI tabs: missing AI key shows KeySetupPrompt; configuring unlocks both
    fireEvent.click(screen.getByTestId('study-tab-transcript'));
    expect(screen.getByTestId('benchmark-asr-key-prompt')).toBeInTheDocument();

    await bridge.invoke('save_credentials', {
      input: { aiApiKey: { action: 'set', value: 'sk-bench-ai-1234' } },
    });

    fireEvent.click(screen.getByTestId('benchmark-transcribe-btn'));
    expect(await screen.findByTestId('benchmark-transcript-text')).toHaveTextContent(
      '为什么大多数人拍短视频前 3 秒就划走了',
    );

    fireEvent.click(screen.getByTestId('study-tab-ai'));
    fireEvent.click(screen.getByTestId('benchmark-ai-analyze-btn'));
    expect(await screen.findByTestId('benchmark-ai-breakdown-text')).toHaveTextContent(
      '1. 前 3 秒钩子与留人机制',
    );

    // Delete local file (via overflow menu) keeps notes & transcript
    fireEvent.click(screen.getByTestId('benchmark-more-menu-btn'));
    fireEvent.click(screen.getByTestId('benchmark-remove-local-btn'));
    fireEvent.click(screen.getByTestId('benchmark-confirm-remove-local-btn'));
    expect(await screen.findByTestId('benchmark-pending-strip')).toBeInTheDocument();
    fireEvent.click(screen.getByTestId('study-tab-notes'));
    expect((screen.getByTestId('benchmark-notes-textarea') as HTMLTextAreaElement).value).toContain(
      '[00:06]',
    );

    // Cross-page "转为排期选题" -> navigates to SchedulePage & auto-opens prefilled ScheduleModal
    fireEvent.click(screen.getByTestId('benchmark-convert-schedule-btn'));
    expect(await screen.findByTestId('schedule-page')).toBeInTheDocument();
    const schedDialog = await screen.findByTestId('schedule-modal-dialog');
    expect(schedDialog).toHaveAttribute('open');
    expect((screen.getByTestId('schedule-notes-input') as HTMLTextAreaElement).value).toContain(
      '【拉片笔记】',
    );
    expect((screen.getByTestId('schedule-notes-input') as HTMLTextAreaElement).value).toContain(
      '【AI 结构拆解】',
    );

    fireEvent.click(screen.getByTestId('schedule-modal-submit'));
    await waitFor(() => {
      expect(schedDialog).not.toHaveAttribute('open');
    });
    expect(
      bridge.buildWorkspaceSnapshot().publishSchedules.some((s) => Boolean(s.benchmarkVideoId)),
    ).toBe(true);
  });

  it('supports local import after failed download, multi-video blob retention, ⌘T guard without ready video, and duration-clamped seeks', async () => {
    const { bridge } = await setupBenchmarkWorkspace();
    const today = getLocalTodayDay();

    // Unknown domain must reject cleanly like Rust
    await expect(
      bridge.invoke('parse_benchmark_video_link', { input: 'https://unknown-site.example.org/foo' }),
    ).rejects.toThrow(/未识别到受支持的视频链接/);

    bridge.seedBenchmarkVideos([
      {
        id: 'bv-failed',
        platform: 'B站',
        sourceUrl: 'https://www.bilibili.com/video/BV1fail00001',
        canonicalId: 'BV1fail00001',
        author: '博主A',
        title: '下载失败后本地导入测试',
        summaryText: '',
        publishedAt: null,
        views: 5000,
        likes: 200,
        comments: 10,
        shares: 5,
        collects: 20,
        durationSeconds: 92,
        localVideoFilename: null,
        coverFilename: null,
        playbackUrl: null,
        coverUrl: null,
        fileSizeBytes: null,
        downloadState: 'pending',
        downloadError: null,
        notes: '',
        transcript: '',
        aiBreakdown: '',
        sourceBenchmarkAccountId: null,
        addedAt: `${today}T08:00:00Z`,
        updatedAt: `${today}T08:00:00Z`,
      },
      {
        id: 'bv-second',
        platform: 'B站',
        sourceUrl: 'https://www.bilibili.com/video/BV1sec000002',
        canonicalId: 'BV1sec000002',
        author: '博主B',
        title: '第二个对标视频',
        summaryText: '',
        publishedAt: null,
        views: 8000,
        likes: 300,
        comments: 15,
        shares: 8,
        collects: 30,
        durationSeconds: 60,
        localVideoFilename: null,
        coverFilename: null,
        playbackUrl: null,
        coverUrl: null,
        fileSizeBytes: null,
        downloadState: 'pending',
        downloadError: null,
        notes: '',
        transcript: '',
        aiBreakdown: '',
        sourceBenchmarkAccountId: null,
        addedAt: `${today}T07:00:00Z`,
        updatedAt: `${today}T07:00:00Z`,
      },
    ]);

    const createObjSpy = vi
      .spyOn(URL, 'createObjectURL')
      .mockImplementationOnce(() => 'blob:bench-1')
      .mockImplementationOnce(() => 'blob:bench-2');
    const revokeObjSpy = vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => {});

    try {
      render(<App />);
      expect(await screen.findByTestId('benchmark-page')).toBeInTheDocument();

      // ⌘T must NOT insert timestamp when video is not ready
      fireEvent.keyDown(window, { key: 't', metaKey: true });
      expect((screen.getByTestId('benchmark-notes-textarea') as HTMLTextAreaElement).value).toBe('');

      // Simulate failed download event in downloadProgressMap
      bridge.emit('media://download-progress', {
        videoId: 'bv-failed',
        fraction: 0,
        stageText: '下载失败',
        state: 'failed',
        error: '模拟下载超时',
      });
      expect(await screen.findByTestId('benchmark-failed-strip')).toBeInTheDocument();

      // Import local video -> must clear stale failed progress and mount playable player
      fireEvent.change(screen.getByTestId('benchmark-local-file-input'), {
        target: { files: [new File(['v1'], 'local-1.mp4', { type: 'video/mp4' })] },
      });
      const player1 = (await screen.findByTestId('benchmark-video-player')) as HTMLVideoElement;
      expect(player1).toHaveAttribute('src', 'blob:bench-1');

      // Timecode pill past duration (92s) must clamp to 92s
      fireEvent.change(screen.getByTestId('benchmark-notes-textarea'), {
        target: { value: '[05:00] 超出时长时间码' },
      });
      fireEvent.click(await screen.findByTestId('timestamp-pill-05:00'));
      expect(player1.currentTime).toBeLessThanOrEqual(92);

      // Switch to second video and attach second local file -> blob:bench-1 must NOT be revoked
      fireEvent.click(screen.getByTestId('benchmark-video-row-bv-second'));
      await waitFor(() => {
        expect(screen.getByTestId('benchmark-video-title')).toHaveTextContent('第二个对标视频');
      });
      fireEvent.change(screen.getByTestId('benchmark-local-file-input'), {
        target: { files: [new File(['v2'], 'local-2.mp4', { type: 'video/mp4' })] },
      });
      const player2 = (await screen.findByTestId('benchmark-video-player')) as HTMLVideoElement;
      expect(player2).toHaveAttribute('src', 'blob:bench-2');
      expect(revokeObjSpy).not.toHaveBeenCalledWith('blob:bench-1');

      // Switch back to bv-failed -> blob:bench-1 still works
      fireEvent.click(screen.getByTestId('benchmark-video-row-bv-failed'));
      await waitFor(() => {
        expect(screen.getByTestId('benchmark-video-player')).toHaveAttribute('src', 'blob:bench-1');
      });
    } finally {
      createObjSpy.mockRestore();
      revokeObjSpy.mockRestore();
    }
  });

  it('scopes ASR transcribing & AI errors per video.id, flushes on unmount/filter, and aborts video switch on failed save', async () => {
    const { bridge } = await setupBenchmarkWorkspace();
    const today = getLocalTodayDay();
    await bridge.invoke('save_credentials', {
      input: { aiApiKey: { action: 'set', value: 'sk-bench-scope-1234' } },
    });
    bridge.seedBenchmarkVideos([
      {
        id: 'bv-asr-1',
        platform: 'B站',
        sourceUrl: 'https://www.bilibili.com/video/BV1asr000001',
        canonicalId: 'BV1asr000001',
        author: 'UP1',
        title: 'ASR 视频一',
        summaryText: '',
        publishedAt: null,
        views: 1000,
        likes: 50,
        comments: 2,
        shares: 1,
        collects: 3,
        durationSeconds: 45,
        localVideoFilename: 'bv-asr-1.mp4',
        coverFilename: null,
        playbackUrl: 'inchwise-media://localhost/benchmarks/videos/bv-asr-1.mp4',
        coverUrl: null,
        fileSizeBytes: 1024,
        downloadState: 'ready',
        downloadError: null,
        notes: '',
        transcript: '',
        aiBreakdown: '',
        sourceBenchmarkAccountId: null,
        addedAt: `${today}T09:00:00Z`,
        updatedAt: `${today}T09:00:00Z`,
      },
      {
        id: 'bv-asr-2',
        platform: '抖音',
        sourceUrl: 'https://www.douyin.com/video/7000000000000002',
        canonicalId: '7000000000000002',
        author: 'UP2',
        title: 'ASR 视频二',
        summaryText: '',
        publishedAt: null,
        views: null,
        likes: 300,
        comments: 5,
        shares: 2,
        collects: 10,
        durationSeconds: 30,
        localVideoFilename: 'bv-asr-2.mp4',
        coverFilename: null,
        playbackUrl: 'inchwise-media://localhost/benchmarks/videos/bv-asr-2.mp4',
        coverUrl: null,
        fileSizeBytes: 1024,
        downloadState: 'ready',
        downloadError: null,
        notes: '',
        transcript: '',
        aiBreakdown: '',
        sourceBenchmarkAccountId: null,
        addedAt: `${today}T08:00:00Z`,
        updatedAt: `${today}T08:00:00Z`,
      },
    ]);
    bridge.setBenchmarkTranscribeMode('pending');

    const { unmount } = render(<App />);
    expect(await screen.findByTestId('benchmark-page')).toBeInTheDocument();

    // Start pending ASR on Video 1, switch to Video 2 -> Video 2 must NOT show 取消转写
    fireEvent.click(screen.getByTestId('study-tab-transcript'));
    fireEvent.click(screen.getByTestId('benchmark-transcribe-btn'));
    expect(await screen.findByTestId('benchmark-cancel-transcribe-btn')).toBeInTheDocument();

    fireEvent.click(screen.getByTestId('benchmark-video-row-bv-asr-2'));
    await waitFor(() => {
      expect(screen.getByTestId('benchmark-video-title')).toHaveTextContent('ASR 视频二');
    });
    expect(screen.queryByTestId('benchmark-cancel-transcribe-btn')).not.toBeInTheDocument();
    expect(screen.getByTestId('benchmark-transcribe-btn')).toBeInTheDocument();

    // Switch back to Video 1 -> Video 1 still shows 取消转写; cancel it cleanly
    fireEvent.click(screen.getByTestId('benchmark-video-row-bv-asr-1'));
    expect(await screen.findByTestId('benchmark-cancel-transcribe-btn')).toBeInTheDocument();
    fireEvent.click(screen.getByTestId('benchmark-cancel-transcribe-btn'));

    // Failing update_benchmark_video must abort video switch and keep unsaved notes
    fireEvent.click(screen.getByTestId('study-tab-notes'));
    fireEvent.change(screen.getByTestId('benchmark-notes-textarea'), {
      target: { value: '保存失败时不可丢弃' },
    });
    const origInvoke = bridge.invoke.bind(bridge);
    const invokeSpy = vi.spyOn(bridge, 'invoke').mockImplementation(async (cmd, args) => {
      if (cmd === 'update_benchmark_video') {
        throw new Error('模拟写入失败');
      }
      return origInvoke(cmd, args);
    });

    fireEvent.click(screen.getByTestId('benchmark-video-row-bv-asr-2'));
    await waitFor(() => {
      expect(screen.getByTestId('benchmark-notes-save-status')).toHaveTextContent('没有保存成功');
    });
    expect(screen.getByTestId('benchmark-video-title')).toHaveTextContent('ASR 视频一');
    expect((screen.getByTestId('benchmark-notes-textarea') as HTMLTextAreaElement).value).toBe(
      '保存失败时不可丢弃',
    );
    invokeSpy.mockRestore();

    // Filter switch before 800ms must flush Video 1 notes
    fireEvent.change(screen.getByTestId('benchmark-platform-filter'), {
      target: { value: '抖音' },
    });
    await waitFor(() => {
      expect(
        bridge.buildWorkspaceSnapshot().benchmarkVideos.find((v) => v.id === 'bv-asr-1')?.notes,
      ).toBe('保存失败时不可丢弃');
    });

    // Unmount before 800ms must flush Video 2 notes
    await waitFor(() => {
      expect(screen.getByTestId('benchmark-video-title')).toHaveTextContent('ASR 视频二');
    });
    fireEvent.change(screen.getByTestId('benchmark-notes-textarea'), {
      target: { value: '卸载前同步落盘' },
    });
    unmount();
    await waitFor(() => {
      expect(
        bridge.buildWorkspaceSnapshot().benchmarkVideos.find((v) => v.id === 'bv-asr-2')?.notes,
      ).toBe('卸载前同步落盘');
    });
  });

  it('adds benchmark blogger with own-account guard, refreshes stats/median comparison, and downloads study work', async () => {
    await setupBenchmarkWorkspace();
    render(<App />);

    expect(await screen.findByTestId('benchmark-page')).toBeInTheDocument();
    fireEvent.click(screen.getByTestId('benchmark-tab-bloggers'));

    // Open modal & test own-account guard
    fireEvent.click(screen.getByTestId('benchmark-add-blogger-btn'));
    expect(screen.getByTestId('benchmark-account-modal')).toHaveAttribute('open');

    fireEvent.change(screen.getByTestId('benchmark-account-input'), {
      target: { value: 'https://space.bilibili.com/88812345' },
    });
    fireEvent.change(screen.getByTestId('benchmark-account-platform-select'), {
      target: { value: 'B站' },
    });
    fireEvent.click(screen.getByTestId('benchmark-account-submit'));
    expect(await screen.findByTestId('benchmark-account-error')).toHaveTextContent(
      '这是你自己的账号，不用加成对标。',
    );

    // Direct numeric UID parse test
    fireEvent.change(screen.getByTestId('benchmark-account-input'), {
      target: { value: 'https://space.bilibili.com/98765432' },
    });
    expect(await screen.findByTestId('benchmark-direct-parsed-hint')).toHaveTextContent(
      '已本地识别：B站 · 98765432',
    );
    fireEvent.change(screen.getByTestId('benchmark-account-name-input'), {
      target: { value: '标杆UP主' },
    });
    fireEvent.click(screen.getByTestId('benchmark-account-submit'));

    await waitFor(() => {
      expect(screen.getByTestId('benchmark-account-modal')).not.toHaveAttribute('open');
    });

    // Blogger detail shows refreshed stats & own-median comparison & recent works
    expect(await screen.findByTestId('benchmark-blogger-detail')).toBeInTheDocument();
    expect(await screen.findByTestId('blogger-stats-line')).toHaveTextContent('粉丝 4.8万');
    expect(await screen.findByTestId('blogger-median-comparison')).toHaveTextContent('是你的');

    // One-click 下载拉片 -> switches to 拉片库 & shows 去拉片 on blogger page
    const dlBtns = await screen.findAllByText('下载拉片');
    fireEvent.click(dlBtns[0]);
    expect(await screen.findByTestId('benchmark-video-detail')).toBeInTheDocument();
  });

  it('aborts quick-add video switch on failed notes flush, resets filter retry latch on clear, and preserves active blob URL when replace fails', async () => {
    const { bridge } = await setupBenchmarkWorkspace();
    const today = getLocalTodayDay();
    bridge.seedBenchmarkVideos([
      {
        id: 'bv-b1',
        platform: 'B站',
        sourceUrl: 'https://www.bilibili.com/video/BV1keep00001',
        canonicalId: 'BV1keep00001',
        author: '博主1',
        title: '原视频1',
        summaryText: '',
        publishedAt: null,
        views: 2000,
        likes: 80,
        comments: 5,
        shares: 2,
        collects: 10,
        durationSeconds: 40,
        localVideoFilename: null,
        coverFilename: null,
        playbackUrl: null,
        coverUrl: null,
        fileSizeBytes: null,
        downloadState: 'pending',
        downloadError: null,
        notes: '',
        transcript: '',
        aiBreakdown: '',
        sourceBenchmarkAccountId: null,
        addedAt: `${today}T09:00:00Z`,
        updatedAt: `${today}T09:00:00Z`,
      },
      {
        id: 'bv-d1',
        platform: '抖音',
        sourceUrl: 'https://www.douyin.com/video/7000000000000099',
        canonicalId: '7000000000000099',
        author: '博主2',
        title: '目标抖音视频',
        summaryText: '',
        publishedAt: null,
        views: 5000,
        likes: 200,
        comments: 10,
        shares: 4,
        collects: 15,
        durationSeconds: 30,
        localVideoFilename: null,
        coverFilename: null,
        playbackUrl: null,
        coverUrl: null,
        fileSizeBytes: null,
        downloadState: 'pending',
        downloadError: null,
        notes: '',
        transcript: '',
        aiBreakdown: '',
        sourceBenchmarkAccountId: null,
        addedAt: `${today}T08:00:00Z`,
        updatedAt: `${today}T08:00:00Z`,
      },
    ]);

    const createObjSpy = vi
      .spyOn(URL, 'createObjectURL')
      .mockImplementationOnce(() => 'blob:safe-1')
      .mockImplementationOnce(() => 'blob:safe-2');
    const revokeObjSpy = vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => {});

    let failUpdate = false;
    let failAttach = false;
    const origInvoke = bridge.invoke.bind(bridge);
    const invokeSpy = vi.spyOn(bridge, 'invoke').mockImplementation(async (cmd, args) => {
      if (cmd === 'update_benchmark_video' && failUpdate) {
        throw new Error('模拟笔记保存失败');
      }
      if (cmd === 'attach_local_benchmark_video' && failAttach) {
        throw new Error('不支持的文件格式');
      }
      return origInvoke(cmd, args);
    });

    try {
      render(<App />);
      expect(await screen.findByTestId('benchmark-page')).toBeInTheDocument();
      expect(await screen.findByTestId('benchmark-video-title')).toHaveTextContent('原视频1');

      // Attach working blob:safe-1 first, then fail replacement -> blob:safe-1 must NOT be revoked
      const fileInput = screen.getByTestId('benchmark-local-file-input');
      fireEvent.change(fileInput, {
        target: { files: [new File(['good'], 'good.mp4', { type: 'video/mp4' })] },
      });
      await waitFor(() => {
        expect(screen.getByTestId('benchmark-video-player')).toHaveAttribute('src', 'blob:safe-1');
      });

      failAttach = true;
      fireEvent.change(fileInput, {
        target: { files: [new File(['bad'], 'bad.exe', { type: 'application/octet-stream' })] },
      });
      await waitFor(() => {
        expect(screen.getByTestId('benchmark-video-stage')).toHaveTextContent('不支持的文件格式');
      });
      expect(revokeObjSpy).not.toHaveBeenCalledWith('blob:safe-1');
      expect(screen.getByTestId('benchmark-video-player')).toHaveAttribute('src', 'blob:safe-1');
      failAttach = false;

      // Edit notes, make update_benchmark_video fail, then submit quick-add link -> must abort switching & keep notes
      fireEvent.change(screen.getByTestId('benchmark-notes-textarea'), {
        target: { value: '绝不能丢的笔记' },
      });
      failUpdate = true;

      fireEvent.change(screen.getByTestId('benchmark-quick-link-input'), {
        target: { value: 'https://www.bilibili.com/video/BV302000001' },
      });
      fireEvent.submit(screen.getByTestId('benchmark-quick-link-form'));

      await waitFor(() => {
        expect(screen.getByTestId('benchmark-notes-save-status')).toHaveTextContent('没有保存成功');
      });
      expect(screen.getByTestId('benchmark-video-title')).toHaveTextContent('原视频1');
      expect((screen.getByTestId('benchmark-notes-textarea') as HTMLTextAreaElement).value).toBe(
        '绝不能丢的笔记',
      );

      // Filter to 抖音 while failing -> aborted & latched; clear filter to 全部平台, recover backend, re-filter 抖音 -> flushes & switches without re-editing
      const platformFilter = screen.getByTestId('benchmark-platform-filter');
      fireEvent.change(platformFilter, { target: { value: '抖音' } });
      await waitFor(() => {
        expect(screen.getByTestId('benchmark-video-title')).toHaveTextContent('原视频1');
      });

      fireEvent.change(platformFilter, { target: { value: '全部平台' } });
      failUpdate = false;
      fireEvent.change(platformFilter, { target: { value: '抖音' } });

      await waitFor(() => {
        expect(screen.getByTestId('benchmark-video-title')).toHaveTextContent('目标抖音视频');
      });
      expect(
        bridge.buildWorkspaceSnapshot().benchmarkVideos.find((v) => v.id === 'bv-b1')?.notes,
      ).toBe('绝不能丢的笔记');
    } finally {
      invokeSpy.mockRestore();
      createObjSpy.mockRestore();
      revokeObjSpy.mockRestore();
    }
  });

  it('evicts least-recently-used blob URL after revisiting video #1 when exceeding 8 cached blobs, and blocks cross-account replaceSnapshotId', async () => {
    const { bridge, ownAcc } = await setupBenchmarkWorkspace();
    const today = getLocalTodayDay();

    // Cross-account replaceSnapshotId must reject without deleting the other account's snapshot
    const otherAcc = (await bridge.invoke('create_account', {
      input: { brand: '副品牌', platform: '抖音', displayName: '副号抖音' },
    })) as { id: string };
    const snapOther = (await bridge.invoke('record_account_snapshot', {
      input: { accountId: otherAcc.id, date: today, followers: 5000, source: 'manual' },
    })) as { snapshot: { id: string } };
    await expect(
      bridge.invoke('record_account_snapshot', {
        input: {
          accountId: ownAcc.id,
          date: today,
          followers: 12000,
          source: 'manual',
          replaceSnapshotId: snapOther.snapshot.id,
        },
      }),
    ).rejects.toThrow(/不属于当前账号/);
    expect(
      bridge.buildWorkspaceSnapshot().accountSnapshots.some((s) => s.id === snapOther.snapshot.id),
    ).toBe(true);

    // Seed 9 benchmark videos to test bounded LRU (cap = 8) with touch-on-read
    const videos = Array.from({ length: 9 }, (_, i) => ({
      id: `bv-lru-${i + 1}`,
      platform: 'B站',
      sourceUrl: `https://www.bilibili.com/video/BV1lru00000${i + 1}`,
      canonicalId: `BV1lru00000${i + 1}`,
      author: 'UP',
      title: `LRU测试视频${i + 1}`,
      summaryText: '',
      publishedAt: null,
      views: 1000,
      likes: 10,
      comments: 1,
      shares: 0,
      collects: 0,
      durationSeconds: 30,
      localVideoFilename: null,
      coverFilename: null,
      playbackUrl: null,
      coverUrl: null,
      fileSizeBytes: null,
      downloadState: 'pending' as const,
      downloadError: null,
      notes: '',
      transcript: '',
      aiBreakdown: '',
      sourceBenchmarkAccountId: null,
      addedAt: `${today}T09:0${8 - i}:00Z`,
      updatedAt: `${today}T09:0${8 - i}:00Z`,
    }));
    bridge.seedBenchmarkVideos(videos);

    let seq = 0;
    const createObjSpy = vi
      .spyOn(URL, 'createObjectURL')
      .mockImplementation(() => `blob:lru-${++seq}`);
    const revokeObjSpy = vi.spyOn(URL, 'revokeObjectURL').mockImplementation(() => {});

    try {
      render(<App />);
      expect(await screen.findByTestId('benchmark-page')).toBeInTheDocument();

      // Attach local videos 1..8
      for (let i = 1; i <= 8; i++) {
        fireEvent.click(screen.getByTestId(`benchmark-video-row-bv-lru-${i}`));
        await waitFor(() => {
          expect(screen.getByTestId('benchmark-video-title')).toHaveTextContent(`LRU测试视频${i}`);
        });
        fireEvent.change(screen.getByTestId('benchmark-local-file-input'), {
          target: { files: [new File([`v${i}`], `lru-${i}.mp4`, { type: 'video/mp4' })] },
        });
        await waitFor(() => {
          expect(screen.getByTestId('benchmark-video-player')).toHaveAttribute('src', `blob:lru-${i}`);
        });
      }
      expect(revokeObjSpy).not.toHaveBeenCalled();

      // Revisit video #1 -> refreshes LRU recency so #2 is now the oldest
      fireEvent.click(screen.getByTestId('benchmark-video-row-bv-lru-1'));
      await waitFor(() => {
        expect(screen.getByTestId('benchmark-video-player')).toHaveAttribute('src', 'blob:lru-1');
      });

      // Attach video #9 -> must evict blob:lru-2 (NOT blob:lru-1!)
      fireEvent.click(screen.getByTestId('benchmark-video-row-bv-lru-9'));
      await waitFor(() => {
        expect(screen.getByTestId('benchmark-video-title')).toHaveTextContent('LRU测试视频9');
      });
      fireEvent.change(screen.getByTestId('benchmark-local-file-input'), {
        target: { files: [new File(['v9'], 'lru-9.mp4', { type: 'video/mp4' })] },
      });
      await waitFor(() => {
        expect(screen.getByTestId('benchmark-video-player')).toHaveAttribute('src', 'blob:lru-9');
      });

      expect(revokeObjSpy).toHaveBeenCalledWith('blob:lru-2');
      expect(revokeObjSpy).not.toHaveBeenCalledWith('blob:lru-1');
    } finally {
      createObjSpy.mockRestore();
      revokeObjSpy.mockRestore();
    }
  });
});
