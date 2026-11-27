import { useEffect, useRef, useState } from 'react';
import {
  createPublishSchedule,
  deletePublishSchedule,
  updatePublishSchedule,
  type AccountDto,
  type PublishedWorkView,
  type PublishScheduleDto,
} from '../../api';
import {
  ALL_SUPPORTED_PLATFORMS,
  normalizePlatformName,
  PlatformLogo,
  SketchButton,
} from '../sketchbook';
import {
  normalizeScheduleStatusValue,
  SCHEDULE_STATUS_OPTIONS,
  type ScheduleStatusValue,
} from '../../domain/publishCalendar';
import type { ScheduleDraftPrefill } from '../../state/workbenchDraft';

export interface ScheduleModalProps {
  open: boolean;
  mode: 'create' | 'edit';
  initialDay: string;
  schedule?: PublishScheduleDto | null;
  reconciledWorks?: Record<string, PublishedWorkView>;
  prefill?: ScheduleDraftPrefill | null;
  accounts: AccountDto[];
  availableBrands: string[];
  onClose: () => void;
  onJumpToPublishedWork?: (accountId: string, workId: string) => void;
}

const NEW_BRAND_OPTION = '__NEW_BRAND__';

export function ScheduleModal({
  open,
  mode,
  initialDay,
  schedule,
  reconciledWorks,
  prefill,
  accounts,
  availableBrands,
  onClose,
  onJumpToPublishedWork,
}: ScheduleModalProps) {
  const dialogRef = useRef<HTMLDialogElement | null>(null);
  const wasOpenRef = useRef(false);

  const [title, setTitle] = useState('');
  const [brandChoice, setBrandChoice] = useState('');
  const [customBrand, setCustomBrand] = useState('');
  const [platforms, setPlatforms] = useState<string[]>(['B站']);
  const [scheduledDay, setScheduledDay] = useState(initialDay);
  const [status, setStatus] = useState<ScheduleStatusValue>('待写稿');
  const [notes, setNotes] = useState('');
  const [benchmarkVideoId, setBenchmarkVideoId] = useState<string | null>(null);
  const [confirmDelete, setConfirmDelete] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const submittingRef = useRef(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);

  useEffect(() => {
    const justOpened = open && !wasOpenRef.current;
    wasOpenRef.current = open;
    if (!justOpened) return;

    setErrorMsg(null);
    setConfirmDelete(false);
    submittingRef.current = false;
    setSubmitting(false);

    if (mode === 'edit' && schedule) {
      setTitle(schedule.title);
      if (availableBrands.includes(schedule.brand)) {
        setBrandChoice(schedule.brand);
        setCustomBrand('');
      } else {
        setBrandChoice(NEW_BRAND_OPTION);
        setCustomBrand(schedule.brand);
      }
      setPlatforms(
        schedule.platforms.length > 0
          ? schedule.platforms.map((p) => normalizePlatformName(p))
          : ['B站'],
      );
      setScheduledDay(schedule.scheduledDay);
      setStatus(normalizeScheduleStatusValue(schedule.status));
      setNotes(schedule.notes ?? '');
      setBenchmarkVideoId(schedule.benchmarkVideoId ?? null);
      return;
    }

    // Create mode (with optional prefill from BenchmarkPage)
    const defaultBrand =
      prefill?.brand && availableBrands.includes(prefill.brand)
        ? prefill.brand
        : availableBrands[0] ?? NEW_BRAND_OPTION;
    const defaultPlatForBrand =
      accounts.find(
        (a) => a.enabled && (defaultBrand === NEW_BRAND_OPTION || a.brand === defaultBrand),
      )?.platform ?? 'B站';

    setTitle(prefill?.title ?? '');
    setBrandChoice(defaultBrand);
    setCustomBrand(
      prefill?.brand && !availableBrands.includes(prefill.brand) ? prefill.brand : '',
    );
    setPlatforms(
      prefill?.platforms && prefill.platforms.length > 0
        ? prefill.platforms.map((p) => normalizePlatformName(p))
        : [normalizePlatformName(defaultPlatForBrand)],
    );
    setScheduledDay(prefill?.scheduledDay || initialDay);
    setStatus('待写稿');
    setNotes(prefill?.notes ?? '');
    setBenchmarkVideoId(prefill?.benchmarkVideoId ?? null);
  }, [open, mode, schedule, prefill, initialDay, accounts, availableBrands]);

  useEffect(() => {
    const dialog = dialogRef.current;
    if (!dialog) return;
    if (open) {
      if (!dialog.open) {
        if (typeof dialog.showModal === 'function') {
          dialog.showModal();
        } else {
          dialog.setAttribute('open', '');
        }
      }
    } else if (dialog.open) {
      if (typeof dialog.close === 'function') {
        dialog.close();
      } else {
        dialog.removeAttribute('open');
      }
    }
  }, [open]);

  const effectiveBrand =
    brandChoice === NEW_BRAND_OPTION ? customBrand.trim() : brandChoice.trim();

  const togglePlatform = (plat: string) => {
    setPlatforms((prev) =>
      prev.includes(plat) ? prev.filter((p) => p !== plat) : [...prev, plat],
    );
  };

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    if (submittingRef.current || submitting) return;
    const cleanTitle = title.trim();
    if (!cleanTitle) {
      setErrorMsg('请填写选题标题。');
      return;
    }
    if (!effectiveBrand) {
      setErrorMsg('请选择或输入所属品牌。');
      return;
    }
    if (platforms.length === 0) {
      setErrorMsg('请至少选择一个发布平台。');
      return;
    }
    if (!/^\d{4}-\d{2}-\d{2}$/.test(scheduledDay.trim())) {
      setErrorMsg('请选择有效的预计发布日期（YYYY-MM-DD）。');
      return;
    }

    submittingRef.current = true;
    setSubmitting(true);
    setErrorMsg(null);
    try {
      if (mode === 'edit' && schedule) {
        await updatePublishSchedule({
          id: schedule.id,
          title: cleanTitle,
          brand: effectiveBrand,
          platforms,
          scheduledDay: scheduledDay.trim(),
          status,
          notes,
          benchmarkVideoId,
        });
      } else {
        await createPublishSchedule({
          title: cleanTitle,
          brand: effectiveBrand,
          platforms,
          scheduledDay: scheduledDay.trim(),
          status,
          notes,
          benchmarkVideoId,
        });
      }
      onClose();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err));
    } finally {
      submittingRef.current = false;
      setSubmitting(false);
    }
  };

  const handleDelete = async () => {
    if (!schedule || submittingRef.current || submitting) return;
    submittingRef.current = true;
    setSubmitting(true);
    setErrorMsg(null);
    try {
      await deletePublishSchedule(schedule.id);
      onClose();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err));
    } finally {
      submittingRef.current = false;
      setSubmitting(false);
    }
  };

  const matchedReconciled = Object.entries(reconciledWorks ?? {});

  return (
    <dialog
      ref={dialogRef}
      className="sketch-dialog"
      role="dialog"
      aria-modal="true"
      onCancel={(e) => {
        e.preventDefault();
        if (!submitting) onClose();
      }}
      data-testid="schedule-modal-dialog"
    >
      <form onSubmit={(e) => void handleSubmit(e)}>
        <div className="sketch-dialog-header">
          <div>
            <h2 className="sketch-dialog-title">
              {mode === 'edit' ? '编辑排期' : '新建排期'}
            </h2>
            <p className="sketch-dialog-subtitle">
              规划多平台发布日程；作品发布前后 ±1 天内会自动对账关联
            </p>
          </div>
          <SketchButton
            variant="quiet"
            size="sm"
            disabled={submitting}
            onClick={onClose}
          >
            关闭
          </SketchButton>
        </div>

        <div className="sketch-dialog-body sketch-scrollable">
          {mode === 'edit' && matchedReconciled.length > 0 ? (
            <div className="sketch-feedback sketch-feedback--ok" data-testid="schedule-reconciled-banner">
              <div style={{ display: 'flex', flexDirection: 'column', gap: 4 }}>
                <strong>已自动关联已发布作品</strong>
                {matchedReconciled.map(([plat, work]) => (
                  <div key={plat} className="wb-toolbar-row">
                    <span>
                      {plat} 已关联《{work.title}》
                    </span>
                    {onJumpToPublishedWork ? (
                      <SketchButton
                        variant="inline"
                        size="sm"
                        onClick={() => {
                          onClose();
                          onJumpToPublishedWork(work.accountId, work.id);
                        }}
                      >
                        去复盘 →
                      </SketchButton>
                    ) : null}
                  </div>
                ))}
              </div>
            </div>
          ) : null}

          {errorMsg ? (
            <div className="sketch-feedback sketch-feedback--error" role="alert">
              {errorMsg}
            </div>
          ) : null}

          <div className="sketch-field">
            <label className="sketch-field-label" htmlFor="schedule-title-input">
              选题标题
            </label>
            <input
              id="schedule-title-input"
              type="text"
              className="sketch-input"
              placeholder="例如：3 个提升完播率的开头钩子拆解"
              value={title}
              onChange={(e) => setTitle(e.target.value)}
              data-testid="schedule-title-input"
            />
          </div>

          <div className="wb-filter-row">
            <div className="sketch-field" style={{ flex: '1 1 180px' }}>
              <label className="sketch-field-label" htmlFor="schedule-brand-select">
                所属品牌
              </label>
              <select
                id="schedule-brand-select"
                className="sketch-select"
                value={brandChoice}
                onChange={(e) => setBrandChoice(e.target.value)}
                data-testid="schedule-brand-select"
              >
                {availableBrands.map((b) => (
                  <option key={b} value={b}>
                    {b}
                  </option>
                ))}
                <option value={NEW_BRAND_OPTION}>＋ 新建品牌…</option>
              </select>
              {brandChoice === NEW_BRAND_OPTION ? (
                <input
                  type="text"
                  className="sketch-input"
                  placeholder="输入品牌或 IP 名称"
                  value={customBrand}
                  onChange={(e) => setCustomBrand(e.target.value)}
                  data-testid="schedule-custom-brand-input"
                />
              ) : null}
            </div>

            <div className="sketch-field" style={{ flex: '1 1 160px' }}>
              <label className="sketch-field-label" htmlFor="schedule-day-input">
                预计发布日期
              </label>
              <input
                id="schedule-day-input"
                type="date"
                className="sketch-input tabular-nums"
                value={scheduledDay}
                onChange={(e) => setScheduledDay(e.target.value)}
                data-testid="schedule-day-input"
              />
            </div>
          </div>

          <div className="sketch-field">
            <span className="sketch-field-label">发布平台（可多选）</span>
            <div className="sketch-platform-tile-grid">
              {ALL_SUPPORTED_PLATFORMS.map((plat) => {
                const checked = platforms.includes(plat);
                return (
                  <button
                    key={plat}
                    type="button"
                    className="sketch-platform-tile"
                    aria-pressed={checked}
                    onClick={() => togglePlatform(plat)}
                    data-testid={`schedule-platform-${plat}`}
                  >
                    <PlatformLogo platform={plat} size={18} />
                    <span>{plat}</span>
                  </button>
                );
              })}
            </div>
          </div>

          <div className="sketch-field">
            <span className="sketch-field-label">当前状态</span>
            <div className="sketch-segmented-group" role="group" aria-label="排期状态">
              {SCHEDULE_STATUS_OPTIONS.map((opt) => (
                <button
                  key={opt}
                  type="button"
                  className="sketch-segmented-btn"
                  aria-pressed={status === opt}
                  onClick={() => setStatus(opt)}
                  data-testid={`schedule-status-${opt}`}
                >
                  {opt}
                </button>
              ))}
            </div>
          </div>

          <div className="sketch-field">
            <label className="sketch-field-label" htmlFor="schedule-notes-input">
              选题备注（可选）
            </label>
            <textarea
              id="schedule-notes-input"
              className="wb-textarea"
              placeholder="脚本提纲、拍摄要点或参考对标链接…"
              value={notes}
              onChange={(e) => setNotes(e.target.value)}
              data-testid="schedule-notes-input"
            />
          </div>
        </div>

        <div className="sketch-dialog-footer">
          <div>
            {mode === 'edit' && schedule ? (
              confirmDelete ? (
                <div className="wb-inline-actions">
                  <SketchButton
                    variant="primaryInk"
                    size="sm"
                    disabled={submitting}
                    onClick={() => void handleDelete()}
                    data-testid="schedule-modal-confirm-delete"
                  >
                    确认删除
                  </SketchButton>
                  <SketchButton
                    variant="quiet"
                    size="sm"
                    disabled={submitting}
                    onClick={() => setConfirmDelete(false)}
                  >
                    取消
                  </SketchButton>
                </div>
              ) : (
                <SketchButton
                  variant="inline"
                  size="sm"
                  disabled={submitting}
                  onClick={() => setConfirmDelete(true)}
                  data-testid="schedule-modal-delete"
                >
                  删除排期
                </SketchButton>
              )
            ) : null}
          </div>

          <div className="wb-inline-actions">
            <SketchButton
              variant="quiet"
              disabled={submitting}
              onClick={onClose}
            >
              取消
            </SketchButton>
            <SketchButton
              type="submit"
              variant="primaryInk"
              disabled={submitting}
              data-testid="schedule-modal-submit"
            >
              {submitting ? '保存中…' : mode === 'edit' ? '保存修改' : '创建排期'}
            </SketchButton>
          </div>
        </div>
      </form>
    </dialog>
  );
}
