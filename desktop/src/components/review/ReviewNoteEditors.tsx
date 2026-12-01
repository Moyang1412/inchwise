import type { RefObject } from 'react';
import { SketchButton } from '../sketchbook';
import {
  IMPROVEMENTS_STARTERS,
  SHORTCOMINGS_STARTERS,
  type PreviousReviewCallout,
} from '../../domain/workReview';

export type ReviewSaveStatus = 'idle' | 'typing' | 'saving' | 'saved' | 'error';

export interface ReviewNoteEditorsProps {
  shortcomings: string;
  improvements: string;
  onChangeShortcomings: (val: string) => void;
  onChangeImprovements: (val: string) => void;
  onBlurFlush: () => void;
  saveStatus: ReviewSaveStatus;
  saveError: string | null;
  previousCallout: PreviousReviewCallout | null;
  onJumpToCallout: (workId: string) => void;
  onNextPendingWork?: () => void;
  shortcomingsRef: RefObject<HTMLTextAreaElement | null>;
  improvementsRef: RefObject<HTMLTextAreaElement | null>;
}

function appendStarterLine(current: string, starter: string): string {
  const prefix = current.trim() ? `${current.replace(/\s+$/, '')}\n` : '';
  return `${prefix}· ${starter}：`;
}

export function ReviewNoteEditors({
  shortcomings,
  improvements,
  onChangeShortcomings,
  onChangeImprovements,
  onBlurFlush,
  saveStatus,
  saveError,
  previousCallout,
  onJumpToCallout,
  onNextPendingWork,
  shortcomingsRef,
  improvementsRef,
}: ReviewNoteEditorsProps) {
  const handleInsertShortcoming = (starter: string) => {
    onChangeShortcomings(appendStarterLine(shortcomings, starter));
    requestAnimationFrame(() => shortcomingsRef.current?.focus());
  };

  const handleInsertImprovement = (starter: string) => {
    onChangeImprovements(appendStarterLine(improvements, starter));
    requestAnimationFrame(() => improvementsRef.current?.focus());
  };

  const statusText =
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
    <div className="wb-review-notes-section" data-testid="review-note-editors">
      <div className="wb-toolbar-row">
        <strong style={{ fontSize: 'var(--text-section-title)' }}>复盘笔记</strong>
        <div className="wb-inline-actions" style={{ gap: 10 }}>
          {statusText ? (
            <span
              data-testid="review-save-status"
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
              {statusText}
            </span>
          ) : null}
          {onNextPendingWork ? (
            <SketchButton
              variant="inline"
              size="sm"
              onClick={onNextPendingWork}
              data-testid="review-next-pending-btn"
            >
              下一条待复盘 →
            </SketchButton>
          ) : null}
        </div>
      </div>

      {previousCallout ? (
        <div className="wb-callout-banner" data-testid="review-previous-callout">
          <span style={{ minWidth: 0, flex: '1 1 220px' }}>
            ↩︎ 上一条「{previousCallout.shortTitle}」说下次要：{previousCallout.improvements}
            <span style={{ display: 'block', fontSize: 'var(--text-caption)', color: 'var(--sketch-ink-muted)', marginTop: 2 }}>
              这一条做到了吗？做到或没做到，都值得在下面写一句。
            </span>
          </span>
          <SketchButton
            variant="inline"
            size="sm"
            onClick={() => onJumpToCallout(previousCallout.workId)}
            data-testid="review-previous-callout-jump"
          >
            看那条
          </SketchButton>
        </div>
      ) : null}

      {saveStatus === 'error' && saveError ? (
        <div className="sketch-feedback sketch-feedback--error" role="alert">
          没有保存成功，内容还在这里：{saveError}
        </div>
      ) : null}

      <div className="wb-notes-two-col">
        <div className="sketch-field">
          <label className="sketch-field-label" htmlFor="review-shortcomings-input">
            哪里不足
          </label>
          <div className="sketch-chip-row">
            {SHORTCOMINGS_STARTERS.map((starter) => (
              <button
                key={starter}
                type="button"
                className="sketch-chip"
                onClick={() => handleInsertShortcoming(starter)}
                data-testid={`review-shortcoming-chip-${starter}`}
              >
                + {starter}
              </button>
            ))}
          </div>
          <textarea
            id="review-shortcomings-input"
            ref={shortcomingsRef}
            className="wb-textarea"
            placeholder="对照数据和成片，记录这次哪里没做好…"
            value={shortcomings}
            onChange={(e) => onChangeShortcomings(e.target.value)}
            onBlur={onBlurFlush}
            data-testid="review-shortcomings-textarea"
          />
        </div>

        <div className="sketch-field">
          <label className="sketch-field-label" htmlFor="review-improvements-input">
            下次怎么改
          </label>
          <div className="sketch-chip-row">
            {IMPROVEMENTS_STARTERS.map((starter) => (
              <button
                key={starter}
                type="button"
                className="sketch-chip"
                onClick={() => handleInsertImprovement(starter)}
                data-testid={`review-improvement-chip-${starter}`}
              >
                + {starter}
              </button>
            ))}
          </div>
          <textarea
            id="review-improvements-input"
            ref={improvementsRef}
            className="wb-textarea"
            placeholder="写下下一条可以直接执行的具体改法…"
            value={improvements}
            onChange={(e) => onChangeImprovements(e.target.value)}
            onBlur={onBlurFlush}
            data-testid="review-improvements-textarea"
          />
        </div>
      </div>
    </div>
  );
}
