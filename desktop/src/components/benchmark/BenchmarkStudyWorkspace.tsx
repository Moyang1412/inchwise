import { useEffect, useMemo, useRef, useState, type RefObject } from 'react';
import {
  analyzeBenchmarkStructure,
  cancelBenchmarkTranscribe,
  transcribeBenchmarkVideo,
  type BenchmarkVideoDto,
  type TranscribeProgressEvent,
} from '../../api';
import { KeySetupPrompt, SketchButton, SketchCard } from '../sketchbook';
import {
  BENCHMARK_NOTE_STARTERS,
  extractBenchmarkTimestamps,
} from '../../domain/benchmark';

export type StudyTab = 'notes' | 'transcript' | 'ai';
export type StudySaveStatus = 'idle' | 'typing' | 'saving' | 'saved' | 'error';

export interface BenchmarkStudyWorkspaceProps {
  video: BenchmarkVideoDto;
  activeTab: StudyTab;
  onTabChange: (tab: StudyTab) => void;
  notesDraft: string;
  onNotesChange: (next: string) => void;
  onBlurFlush: () => void;
  saveStatus: StudySaveStatus;
  saveError: string | null;
  notesTextareaRef: RefObject<HTMLTextAreaElement | null>;
  onSeekToSeconds: (seconds: number) => void;
  aiConfigured: boolean;
  transcribeProgress: TranscribeProgressEvent | null;
}

export function BenchmarkStudyWorkspace({
  video,
  activeTab,
  onTabChange,
  notesDraft,
  onNotesChange,
  onBlurFlush,
  saveStatus,
  saveError,
  notesTextareaRef,
  onSeekToSeconds,
  aiConfigured,
  transcribeProgress,
}: BenchmarkStudyWorkspaceProps) {
  const [transcribingById, setTranscribingById] = useState<Record<string, boolean>>({});
  const [analyzingById, setAnalyzingById] = useState<Record<string, boolean>>({});
  const [aiError, setAiError] = useState<string | null>(null);
  const [needsAiKeyError, setNeedsAiKeyError] = useState(false);
  const [copiedKey, setCopiedKey] = useState<string | null>(null);
  const activeVideoIdRef = useRef(video.id);
  activeVideoIdRef.current = video.id;

  useEffect(() => {
    setAiError(null);
    setNeedsAiKeyError(false);
    setCopiedKey(null);
  }, [video.id]);

  const transcribing = Boolean(transcribingById[video.id]);
  const analyzing = Boolean(analyzingById[video.id]);

  const timestamps = useMemo(() => extractBenchmarkTimestamps(notesDraft), [notesDraft]);
  const hasLocalVideo =
    video.downloadState === 'ready' &&
    Boolean(video.localVideoFilename || video.playbackUrl);
  const hasTranscript = Boolean(video.transcript.trim());
  const hasAiBreakdown = Boolean(video.aiBreakdown.trim());
  const canAnalyzeAi = Boolean(
    video.transcript.trim() || video.summaryText.trim() || video.title.trim(),
  );

  const handleAppendStarter = (starter: string) => {
    const prefix = notesDraft.trim() ? `${notesDraft.replace(/\s+$/, '')}\n` : '';
    onNotesChange(`${prefix}· ${starter}：`);
    requestAnimationFrame(() => notesTextareaRef.current?.focus());
  };

  const handleCopyText = async (key: string, text: string) => {
    try {
      await navigator.clipboard?.writeText(text);
      setCopiedKey(key);
      window.setTimeout(() => setCopiedKey(null), 1400);
    } catch {
      // ignore
    }
  };

  const handleAppendSectionToNotes = (heading: string, content: string) => {
    const clean = content.trim();
    if (!clean) return;
    const prefix = notesDraft.trim() ? `${notesDraft.replace(/\s+$/, '')}\n\n` : '';
    onNotesChange(`${prefix}${heading}\n${clean}`);
    onTabChange('notes');
    requestAnimationFrame(() => notesTextareaRef.current?.focus());
  };

  const handleTranscribe = async () => {
    const targetId = video.id;
    setTranscribingById((prev) => ({ ...prev, [targetId]: true }));
    setAiError(null);
    setNeedsAiKeyError(false);
    try {
      await transcribeBenchmarkVideo(targetId);
    } catch (err) {
      if (activeVideoIdRef.current === targetId) {
        const msg = err instanceof Error ? err.message : String(err);
        if (msg !== '已取消') {
          if (msg.includes('密钥') || msg.includes('API Key') || msg.includes('NotConfigured')) {
            setNeedsAiKeyError(true);
          }
          setAiError(msg);
        }
      }
    } finally {
      setTranscribingById((prev) => {
        if (!prev[targetId]) return prev;
        const next = { ...prev };
        delete next[targetId];
        return next;
      });
    }
  };

  const handleCancelTranscribe = async () => {
    const targetId = video.id;
    try {
      await cancelBenchmarkTranscribe(targetId);
    } catch {
      // ignore
    } finally {
      setTranscribingById((prev) => {
        if (!prev[targetId]) return prev;
        const next = { ...prev };
        delete next[targetId];
        return next;
      });
    }
  };

  const handleAnalyzeStructure = async () => {
    const targetId = video.id;
    setAnalyzingById((prev) => ({ ...prev, [targetId]: true }));
    setAiError(null);
    setNeedsAiKeyError(false);
    try {
      await analyzeBenchmarkStructure(targetId);
    } catch (err) {
      if (activeVideoIdRef.current === targetId) {
        const msg = err instanceof Error ? err.message : String(err);
        if (msg.includes('密钥') || msg.includes('API Key') || msg.includes('NotConfigured')) {
          setNeedsAiKeyError(true);
        }
        setAiError(msg);
      }
    } finally {
      setAnalyzingById((prev) => {
        if (!prev[targetId]) return prev;
        const next = { ...prev };
        delete next[targetId];
        return next;
      });
    }
  };

  const saveLabel =
    saveStatus === 'typing'
      ? '正在输入…'
      : saveStatus === 'saving'
        ? '保存中…'
        : saveStatus === 'saved'
          ? '已保存 ✓'
          : saveStatus === 'error'
            ? '没有保存成功，内容还在这里'
            : '';

  return (
    <SketchCard variant="raised" data-testid="benchmark-study-workspace">
      <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
        <div className="wb-toolbar-row">
          <div className="sketch-segmented-group" role="tablist" aria-label="拉片学习区">
            <button
              type="button"
              role="tab"
              aria-selected={activeTab === 'notes'}
              aria-pressed={activeTab === 'notes'}
              className="sketch-segmented-btn"
              onClick={() => onTabChange('notes')}
              data-testid="study-tab-notes"
            >
              拆解笔记
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeTab === 'transcript'}
              aria-pressed={activeTab === 'transcript'}
              className="sketch-segmented-btn"
              onClick={() => onTabChange('transcript')}
              data-testid="study-tab-transcript"
            >
              口播逐字稿{hasTranscript ? ' ✓' : ''}
            </button>
            <button
              type="button"
              role="tab"
              aria-selected={activeTab === 'ai'}
              aria-pressed={activeTab === 'ai'}
              className="sketch-segmented-btn"
              onClick={() => onTabChange('ai')}
              data-testid="study-tab-ai"
            >
              AI 结构拆解{hasAiBreakdown ? ' ✓' : ''}
            </button>
          </div>

          {activeTab === 'notes' && saveLabel ? (
            <span
              data-testid="benchmark-notes-save-status"
              style={{
                fontSize: 'var(--text-caption)',
                fontWeight: 600,
                color:
                  saveStatus === 'error'
                    ? 'var(--sketch-negative-red)'
                    : saveStatus === 'saved'
                      ? 'var(--sketch-positive-green)'
                      : 'var(--sketch-ink-muted)',
              }}
            >
              {saveLabel}
            </span>
          ) : null}
        </div>

        {activeTab === 'notes' ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }} data-testid="study-panel-notes">
            {timestamps.length > 0 ? (
              <div className="sketch-chip-row" data-testid="benchmark-timestamp-pills">
                {timestamps.map((ts) => (
                  <button
                    key={ts.token}
                    type="button"
                    className="wb-timestamp-pill tabular-nums"
                    onClick={() => onSeekToSeconds(ts.seconds)}
                    data-testid={`timestamp-pill-${ts.clock}`}
                  >
                    <span>▶ {ts.clock}</span>
                    {ts.snippet ? <span>{ts.snippet}</span> : null}
                  </button>
                ))}
              </div>
            ) : null}

            <div className="sketch-chip-row">
              {BENCHMARK_NOTE_STARTERS.map((starter) => (
                <button
                  key={starter}
                  type="button"
                  className="sketch-chip"
                  onClick={() => handleAppendStarter(starter)}
                >
                  + {starter}
                </button>
              ))}
            </div>

            {saveStatus === 'error' && saveError ? (
              <div className="sketch-feedback sketch-feedback--error" role="alert">
                没有保存成功，内容还在这里：{saveError}
              </div>
            ) : null}

            <textarea
              ref={notesTextareaRef}
              className="wb-textarea"
              style={{ minHeight: 160 }}
              placeholder="边看边记（⌘T / Ctrl+T 插入当前时间码，点击上方胶囊可跳播）…"
              value={notesDraft}
              onChange={(e) => onNotesChange(e.target.value)}
              onBlur={onBlurFlush}
              data-testid="benchmark-notes-textarea"
            />
          </div>
        ) : activeTab === 'transcript' ? (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }} data-testid="study-panel-transcript">
            {!aiConfigured || needsAiKeyError ? (
              <KeySetupPrompt
                kind="ai"
                variant="inline"
                description="配置 AI 密钥后可使用 ffmpeg 切片口播转写。"
                testId="benchmark-asr-key-prompt"
              />
            ) : null}

            <div className="wb-toolbar-row">
              <div className="wb-inline-actions">
                {transcribing ? (
                  <SketchButton
                    variant="quiet"
                    size="sm"
                    onClick={() => void handleCancelTranscribe()}
                    data-testid="benchmark-cancel-transcribe-btn"
                  >
                    取消转写
                  </SketchButton>
                ) : (
                  <SketchButton
                    variant="primaryInk"
                    size="sm"
                    disabled={!hasLocalVideo}
                    onClick={() => void handleTranscribe()}
                    data-testid="benchmark-transcribe-btn"
                  >
                    {hasTranscript ? '重新提取口播' : '提取口播逐字稿'}
                  </SketchButton>
                )}
                {hasTranscript ? (
                  <>
                    <SketchButton
                      variant="quiet"
                      size="sm"
                      onClick={() => void handleCopyText('transcript', video.transcript)}
                    >
                      {copiedKey === 'transcript' ? '已复制 ✓' : '复制'}
                    </SketchButton>
                    <SketchButton
                      variant="quiet"
                      size="sm"
                      onClick={() =>
                        handleAppendSectionToNotes('【口播逐字稿】', video.transcript)
                      }
                      data-testid="benchmark-transcript-to-notes-btn"
                    >
                      写入笔记
                    </SketchButton>
                  </>
                ) : null}
              </div>

              {!hasLocalVideo ? (
                <span style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
                  请先下载或导入本地视频
                </span>
              ) : transcribing && transcribeProgress ? (
                <span
                  className="tabular-nums"
                  style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}
                  data-testid="benchmark-transcribe-progress"
                >
                  正在识别第 {transcribeProgress.done} 段（共 {transcribeProgress.total} 段）…
                </span>
              ) : null}
            </div>

            {aiError ? (
              <div className="sketch-feedback sketch-feedback--error" role="alert">
                {aiError}
              </div>
            ) : null}

            {hasTranscript ? (
              <pre
                style={{
                  margin: 0,
                  padding: 12,
                  borderRadius: 'var(--radius-md)',
                  border: '1px solid var(--sketch-ink-faint)',
                  backgroundColor: 'var(--sketch-subtle-paper)',
                  whiteSpace: 'pre-wrap',
                  fontSize: 'var(--text-secondary)',
                  lineHeight: 1.6,
                }}
                data-testid="benchmark-transcript-text"
              >
                {video.transcript}
              </pre>
            ) : (
              <p style={{ margin: 0, fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)' }}>
                通过本地 ffmpeg 切片提取 16kHz 单声道音频并生成带时间段的口播逐字稿。
              </p>
            )}
          </div>
        ) : (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 10 }} data-testid="study-panel-ai">
            {!aiConfigured || needsAiKeyError ? (
              <KeySetupPrompt
                kind="ai"
                variant="inline"
                description="配置 DeepSeek / OpenAI-Compatible 密钥后可生成 5 模块结构拆解。"
                testId="benchmark-ai-key-prompt"
              />
            ) : null}

            <div className="wb-toolbar-row">
              <div className="wb-inline-actions">
                <SketchButton
                  variant="primaryInk"
                  size="sm"
                  disabled={analyzing || !canAnalyzeAi}
                  onClick={() => void handleAnalyzeStructure()}
                  data-testid="benchmark-ai-analyze-btn"
                >
                  {analyzing
                    ? '拆解中…'
                    : hasAiBreakdown
                      ? '重新生成拆解'
                      : 'AI 拆解结构'}
                </SketchButton>
                {hasAiBreakdown ? (
                  <>
                    <SketchButton
                      variant="quiet"
                      size="sm"
                      onClick={() => void handleCopyText('ai', video.aiBreakdown)}
                    >
                      {copiedKey === 'ai' ? '已复制 ✓' : '复制'}
                    </SketchButton>
                    <SketchButton
                      variant="quiet"
                      size="sm"
                      onClick={() =>
                        handleAppendSectionToNotes('【AI 结构拆解】', video.aiBreakdown)
                      }
                      data-testid="benchmark-ai-to-notes-btn"
                    >
                      写入笔记
                    </SketchButton>
                  </>
                ) : null}
              </div>

              <span style={{ fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)' }}>
                {hasTranscript ? '将结合口播逐字稿与作品信息拆解' : '未转写口播，将基于标题与简介拆解'}
              </span>
            </div>

            {aiError ? (
              <div className="sketch-feedback sketch-feedback--error" role="alert">
                {aiError}
              </div>
            ) : null}

            {hasAiBreakdown ? (
              <pre
                style={{
                  margin: 0,
                  padding: 12,
                  borderRadius: 'var(--radius-md)',
                  border: '1px solid var(--sketch-ink-faint)',
                  backgroundColor: 'var(--sketch-subtle-paper)',
                  whiteSpace: 'pre-wrap',
                  fontSize: 'var(--text-secondary)',
                  lineHeight: 1.6,
                }}
                data-testid="benchmark-ai-breakdown-text"
              >
                {video.aiBreakdown}
              </pre>
            ) : (
              <SketchCard variant="subtle">
                <div style={{ fontSize: 'var(--text-secondary)', color: 'var(--sketch-ink-muted)', lineHeight: 1.6 }}>
                  <strong style={{ color: 'var(--sketch-ink)' }}>5 模块结构拆解涵盖：</strong>
                  <div>1. 前 3 秒钩子与留人机制</div>
                  <div>2. 内容结构与节奏脉络</div>
                  <div>3. 情绪转折与表达亮点</div>
                  <div>4. 互动引导与转化设计</div>
                  <div>5. 可迁移借鉴清单 3 条</div>
                </div>
              </SketchCard>
            )}
          </div>
        )}
      </div>
    </SketchCard>
  );
}
