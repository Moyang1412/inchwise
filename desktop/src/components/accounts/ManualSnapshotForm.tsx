import { useEffect, useId, useState, type FormEvent } from 'react';
import {
  deleteAccountSnapshot,
  normalizeCivilDate,
  parseChineseNumber,
  recordAccountSnapshot,
  type AccountSnapshotDto,
} from '../../api';
import { getLocalTodayDay } from '../../domain/followerTrends';
import { SketchButton, SketchCard, TabularNumber } from '../sketchbook';

export interface ManualSnapshotEditTarget {
  snapshot: AccountSnapshotDto;
}

export interface ManualSnapshotFormProps {
  accountId: string;
  activeSnapshots: AccountSnapshotDto[];
  editTarget: ManualSnapshotEditTarget | null;
  onCancelEdit: () => void;
  onSaved: () => Promise<void>;
}

export function ManualSnapshotForm({
  accountId,
  activeSnapshots,
  editTarget,
  onCancelEdit,
  onSaved,
}: ManualSnapshotFormProps) {
  const dateInputId = useId();
  const followersInputId = useId();
  const viewsInputId = useId();
  const likesInputId = useId();
  const worksInputId = useId();

  const [dateRaw, setDateRaw] = useState<string>(() => getLocalTodayDay());
  const [followersRaw, setFollowersRaw] = useState('');
  const [viewsRaw, setViewsRaw] = useState('');
  const [likesRaw, setLikesRaw] = useState('');
  const [worksRaw, setWorksRaw] = useState('');
  const [showMoreFields, setShowMoreFields] = useState(false);
  const [saving, setSaving] = useState(false);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [okMsg, setOkMsg] = useState<string | null>(null);

  useEffect(() => {
    setDateRaw(getLocalTodayDay());
    setFollowersRaw('');
    setViewsRaw('');
    setLikesRaw('');
    setWorksRaw('');
    setShowMoreFields(false);
    setErrorMsg(null);
    setOkMsg(null);
  }, [accountId]);

  useEffect(() => {
    if (!editTarget) return;
    const snap = editTarget.snapshot;
    setDateRaw(snap.date);
    setFollowersRaw(String(snap.followers));
    setViewsRaw(snap.views !== null ? String(snap.views) : '');
    setLikesRaw(snap.likes !== null ? String(snap.likes) : '');
    setWorksRaw(snap.works !== null ? String(snap.works) : '');
    if (snap.views !== null || snap.likes !== null || snap.works !== null) {
      setShowMoreFields(true);
    }
    setErrorMsg(null);
    setOkMsg(null);
  }, [editTarget]);

  const normalizedCandidateDay = (() => {
    const cleaned = dateRaw.trim().replace(/\//g, '-');
    const m = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(cleaned);
    if (!m) return null;
    return `${m[1]}-${m[2].padStart(2, '0')}-${m[3].padStart(2, '0')}`;
  })();

  const existingSameDay = normalizedCandidateDay
    ? activeSnapshots.find((s) => s.date === normalizedCandidateDay) ?? null
    : null;

  const handleSubmit = async (e: FormEvent) => {
    e.preventDefault();
    if (saving) return;
    setErrorMsg(null);
    setOkMsg(null);
    setSaving(true);

    try {
      const normalizedDate = await normalizeCivilDate(dateRaw);
      await parseChineseNumber(followersRaw, '粉丝数');
      if (viewsRaw.trim()) await parseChineseNumber(viewsRaw, '累计播放/阅读');
      if (likesRaw.trim()) await parseChineseNumber(likesRaw, '累计获赞');
      if (worksRaw.trim()) await parseChineseNumber(worksRaw, '作品数');

      await recordAccountSnapshot({
        accountId,
        date: normalizedDate,
        followersRaw: followersRaw.trim(),
        viewsRaw: viewsRaw.trim() || null,
        likesRaw: likesRaw.trim() || null,
        worksRaw: worksRaw.trim() || null,
        source: 'manual',
      });

      if (editTarget && editTarget.snapshot.date !== normalizedDate) {
        await deleteAccountSnapshot(editTarget.snapshot.id);
      }

      onCancelEdit();
      setFollowersRaw('');
      setViewsRaw('');
      setLikesRaw('');
      setWorksRaw('');
      setOkMsg(`已记录 ${normalizedDate} 快照`);
      await onSaved();
    } catch (err) {
      setErrorMsg(err instanceof Error ? err.message : String(err));
    } finally {
      setSaving(false);
    }
  };

  return (
    <SketchCard variant="raised" data-testid="manual-snapshot-form-card">
      <form
        onSubmit={(e) => void handleSubmit(e)}
        style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}
      >
        <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}>
          <h3 style={{ margin: 0, fontSize: '14px', fontWeight: 600 }}>
            {editTarget ? `编辑快照（原 ${editTarget.snapshot.date}）` : '手工录入快照'}
          </h3>
          {editTarget ? (
            <SketchButton
              variant="inline"
              size="sm"
              onClick={onCancelEdit}
              data-testid="manual-cancel-edit-btn"
            >
              取消编辑
            </SketchButton>
          ) : null}
        </div>

        <div
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))',
            gap: '10px',
          }}
        >
          <div className="sketch-field">
            <label htmlFor={dateInputId} className="sketch-field-label">
              统计日期
            </label>
            <input
              id={dateInputId}
              type="text"
              className="sketch-input sketch-mono"
              value={dateRaw}
              onChange={(e) => setDateRaw(e.target.value)}
              placeholder="YYYY-MM-DD"
              required
              data-testid="manual-date-input"
            />
          </div>

          <div className="sketch-field">
            <label htmlFor={followersInputId} className="sketch-field-label">
              粉丝数（支持 万/w/千/k）
            </label>
            <input
              id={followersInputId}
              type="text"
              className="sketch-input"
              value={followersRaw}
              onChange={(e) => setFollowersRaw(e.target.value)}
              placeholder="如 1.2万 / 12,345 / 1.2w / 2.5千"
              required
              data-testid="manual-followers-input"
            />
          </div>
        </div>

        {existingSameDay ? (
          <div
            style={{ fontSize: '12px', color: 'var(--sketch-warning-amber)' }}
            data-testid="manual-overwrite-hint"
          >
            该日已有记录（<TabularNumber value={existingSameDay.followers} format="integer" />{' '}
            粉），提交将更新并保留旧值
          </div>
        ) : null}

        <div>
          <SketchButton
            variant="inline"
            size="sm"
            onClick={() => setShowMoreFields((prev) => !prev)}
            data-testid="manual-toggle-more-btn"
          >
            {showMoreFields ? '收起更多字段' : '更多字段（播放 / 获赞 / 作品数）'}
          </SketchButton>
        </div>

        {showMoreFields ? (
          <div
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(auto-fit, minmax(150px, 1fr))',
              gap: '10px',
            }}
            data-testid="manual-extra-fields"
          >
            <div className="sketch-field">
              <label htmlFor={viewsInputId} className="sketch-field-label">
                累计播放 / 阅读
              </label>
              <input
                id={viewsInputId}
                type="text"
                className="sketch-input"
                value={viewsRaw}
                onChange={(e) => setViewsRaw(e.target.value)}
                placeholder="可选，如 8.5万"
                data-testid="manual-views-input"
              />
            </div>
            <div className="sketch-field">
              <label htmlFor={likesInputId} className="sketch-field-label">
                累计获赞
              </label>
              <input
                id={likesInputId}
                type="text"
                className="sketch-input"
                value={likesRaw}
                onChange={(e) => setLikesRaw(e.target.value)}
                placeholder="可选，如 3.2千"
                data-testid="manual-likes-input"
              />
            </div>
            <div className="sketch-field">
              <label htmlFor={worksInputId} className="sketch-field-label">
                作品数
              </label>
              <input
                id={worksInputId}
                type="text"
                className="sketch-input"
                value={worksRaw}
                onChange={(e) => setWorksRaw(e.target.value)}
                placeholder="可选整数"
                data-testid="manual-works-input"
              />
            </div>
          </div>
        ) : null}

        {errorMsg ? (
          <div
            className="sketch-feedback sketch-feedback--error"
            role="alert"
            data-testid="manual-error-feedback"
          >
            {errorMsg}
          </div>
        ) : null}

        {okMsg ? (
          <div className="sketch-feedback sketch-feedback--ok" role="status">
            {okMsg}
          </div>
        ) : null}

        <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
          <SketchButton
            type="submit"
            variant="primaryInk"
            size="sm"
            disabled={saving}
            data-testid="manual-submit-btn"
          >
            {saving ? '保存中…' : editTarget ? '更新快照' : '保存快照'}
          </SketchButton>
        </div>
      </form>
    </SketchCard>
  );
}
