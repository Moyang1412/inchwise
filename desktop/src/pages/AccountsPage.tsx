import { useEffect, useMemo, useState } from 'react';
import type { AccountDto, AccountSnapshotDto } from '../api';
import {
  AccountConnectModal,
  AccountDetailHeader,
  AccountFollowerChart,
  AccountWorksCard,
  BrandAccountTree,
  CsvImportPanel,
  ManualSnapshotForm,
  PendingReviewSection,
  SidecarGuideCard,
  SnapshotHistoryTable,
  type AccountConnectMode,
  type ManualSnapshotEditTarget,
  type SidecarFeedback,
} from '../components/accounts';
import {
  KeySetupPrompt,
  LineArtEmptyState,
  PlatformLogo,
  SketchButton,
  SketchCard,
  TabularNumber,
  normalizePlatformName,
} from '../components/sketchbook';
import {
  formatMonthDay,
  getLocalTodayDay,
} from '../domain/followerTrends';
import { useNavigation } from '../state/navigation';
import { useWorkspace } from '../state/workspace';

const API_SUPPORTED_PLATFORMS = new Set([
  'B站',
  '小红书',
  '抖音',
  '视频号',
  'YouTube',
  'TikTok',
]);

export function AccountsPage() {
  const { snapshot, refreshSnapshot } = useWorkspace();
  const {
    selectedBrand,
    selectedAccountId,
    accountsFocus,
    navigateTo,
  } = useNavigation();

  const accounts = snapshot?.accounts ?? [];
  const bindings = snapshot?.platformBindings ?? {};
  const snapshots = snapshot?.accountSnapshots ?? [];
  const creds = snapshot?.credentialsStatus;
  const gatewayConfigured = Boolean(creds?.monid.configured || creds?.tikhub.configured);

  const [modalOpen, setModalOpen] = useState(false);
  const [modalMode, setModalMode] = useState<AccountConnectMode>('create');
  const [modalBrand, setModalBrand] = useState<string | null>(null);
  const [modalTarget, setModalTarget] = useState<AccountDto | null>(null);

  const [showCsvImport, setShowCsvImport] = useState(false);
  const [showSidecarGuide, setShowSidecarGuide] = useState(false);
  const [sidecarFeedback, setSidecarFeedback] = useState<SidecarFeedback | null>(null);
  const [manualEditTarget, setManualEditTarget] =
    useState<ManualSnapshotEditTarget | null>(null);

  useEffect(() => {
    if (accountsFocus === 'sidecar') {
      setShowSidecarGuide(true);
    }
  }, [accountsFocus]);

  // Resolve active account + brand synchronously from navigation state & workspace
  const resolved = useMemo(() => {
    if (accounts.length === 0) {
      return { activeBrand: null as string | null, activeAccount: null as AccountDto | null };
    }
    if (selectedAccountId) {
      const exact = accounts.find((a) => a.id === selectedAccountId);
      if (exact) {
        return { activeBrand: exact.brand, activeAccount: exact };
      }
    }
    if (selectedBrand) {
      const brandAccs = accounts.filter((a) => a.brand === selectedBrand);
      if (brandAccs.length > 0) {
        const picked = brandAccs.find((a) => a.enabled) ?? brandAccs[0];
        return { activeBrand: picked.brand, activeAccount: picked };
      }
    }
    const fallback = accounts.find((a) => a.enabled) ?? accounts[0];
    return { activeBrand: fallback.brand, activeAccount: fallback };
  }, [accounts, selectedAccountId, selectedBrand]);

  const activeBrand = resolved.activeBrand;
  const activeAccount = resolved.activeAccount;

  useEffect(() => {
    setManualEditTarget(null);
  }, [activeAccount?.id]);

  const brandAccounts = useMemo(
    () => (activeBrand ? accounts.filter((a) => a.brand === activeBrand) : []),
    [accounts, activeBrand],
  );

  const activeAccountSnapshots = useMemo(
    () =>
      activeAccount
        ? snapshots.filter((s) => s.accountId === activeAccount.id)
        : [],
    [snapshots, activeAccount],
  );

  const activeAccountWorks = useMemo(
    () =>
      activeAccount ? snapshot?.followerWorks[activeAccount.id] ?? [] : [],
    [snapshot?.followerWorks, activeAccount],
  );

  // Latest active snapshot per account for platform summary table
  const latestByAccount = useMemo(() => {
    const map = new Map<string, AccountSnapshotDto>();
    for (const s of snapshots) {
      if (s.status !== 'active') continue;
      const prev = map.get(s.accountId);
      if (
        !prev ||
        s.date > prev.date ||
        (s.date === prev.date && s.capturedAt > prev.capturedAt)
      ) {
        map.set(s.accountId, s);
      }
    }
    return map;
  }, [snapshots]);

  const todayDay = getLocalTodayDay();

  const openCreateModal = (brand?: string | null) => {
    setModalMode('create');
    setModalBrand(brand ?? activeBrand ?? null);
    setModalTarget(null);
    setModalOpen(true);
  };

  const openConnectModal = (acc: AccountDto) => {
    setModalMode('connect');
    setModalBrand(acc.brand);
    setModalTarget(acc);
    setModalOpen(true);
  };

  const openEditModal = (acc: AccountDto) => {
    setModalMode('edit');
    setModalBrand(acc.brand);
    setModalTarget(acc);
    setModalOpen(true);
  };

  const handleSelectBrand = (brand: string) => {
    const brandAccs = accounts.filter((a) => a.brand === brand);
    const nextAcc = brandAccs.find((a) => a.enabled) ?? brandAccs[0] ?? null;
    navigateTo({
      tab: 'accounts',
      selectedBrand: brand,
      selectedAccountId: nextAcc?.id ?? null,
    });
  };

  const handleBrandRenamed = async (oldBrand: string, newBrand: string) => {
    await refreshSnapshot();
    if (selectedBrand === oldBrand || activeBrand === oldBrand) {
      navigateTo({
        tab: 'accounts',
        selectedBrand: newBrand,
        selectedAccountId: activeAccount?.id ?? null,
      });
    }
  };

  return (
    <section
      aria-labelledby="accounts-page-title"
      style={{ display: 'flex', flexDirection: 'column', gap: '16px' }}
    >
      <header className="sketch-page-header">
        <div>
          <h1 id="accounts-page-title" className="sketch-page-title">
            账号与绑定管理
          </h1>
          <p className="sketch-page-subtitle">
            支持 8 平台统一绑定、待审冲突快照审核、手工录入（万/w/千/k）与 CSV 批量导入。
          </p>
        </div>

        <div style={{ display: 'flex', gap: '8px', flexWrap: 'wrap' }}>
          <SketchButton
            variant="primaryInk"
            size="sm"
            onClick={() => openCreateModal(activeBrand)}
            data-testid="accounts-header-create-btn"
          >
            + 新增账号…
          </SketchButton>
          <SketchButton
            variant="quiet"
            size="sm"
            onClick={() => {
              setSidecarFeedback(null);
              setShowSidecarGuide((prev) => !prev);
            }}
            data-testid="accounts-toggle-sidecar-btn"
          >
            {showSidecarGuide ? '收起浏览器助手' : '浏览器助手'}
          </SketchButton>
          <SketchButton
            variant="quiet"
            size="sm"
            onClick={() => navigateTo({ tab: 'today' })}
          >
            返回今天
          </SketchButton>
        </div>
      </header>

      {!gatewayConfigured ? <KeySetupPrompt kind="gateway" variant="banner" /> : null}

      {accounts.length > 0 ? (
        <PendingReviewSection
          accounts={accounts}
          revision={snapshot?.revision ?? 0}
          highlightPending={accountsFocus === 'pending'}
          onChanged={refreshSnapshot}
        />
      ) : null}

      {accounts.length === 0 ? (
        <>
          {showSidecarGuide ? (
            <SidecarGuideCard
              accounts={accounts}
              initialFeedback={sidecarFeedback}
              onStateChanged={refreshSnapshot}
              onDismiss={() => {
                setSidecarFeedback(null);
                setShowSidecarGuide(false);
              }}
            />
          ) : null}
          <SketchCard variant="raised" data-testid="accounts-empty-slot">
          <LineArtEmptyState
            art="works"
            title="暂无账号，从添加第一个账号开始"
            subtitle="支持 B站、小红书、抖音、视频号、YouTube、X、Instagram、TikTok，可反查绑定主页或使用本地录入。"
            action={{
              label: '添加第一个账号',
              onClick: () => openCreateModal(null),
              prominent: true,
            }}
          />
        </SketchCard>
        </>
      ) : (
        <div className="sketch-accounts-layout">
          <BrandAccountTree
            accounts={accounts}
            snapshots={snapshots}
            selectedBrand={activeBrand}
            selectedAccountId={activeAccount?.id ?? null}
            onSelectBrand={handleSelectBrand}
            onBrandRenamed={handleBrandRenamed}
            onOpenCreate={openCreateModal}
            onOpenCsvImport={() => setShowCsvImport((prev) => !prev)}
          />

          <div className="sketch-account-detail-col">
            {/* Brand platform matrix */}
            {activeBrand ? (
              <SketchCard
                variant="raised"
                style={{ display: 'flex', flexDirection: 'column', gap: '10px' }}
                data-testid="brand-platforms-card"
              >
                <div
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'center',
                    gap: '8px',
                  }}
                >
                  <strong style={{ fontSize: '14px' }}>
                    {activeBrand} · 平台矩阵 ({brandAccounts.length})
                  </strong>
                  <SketchButton
                    variant="quiet"
                    size="sm"
                    onClick={() => openCreateModal(activeBrand)}
                    data-testid="brand-add-platform-btn"
                  >
                    + 添加平台…
                  </SketchButton>
                </div>

                <div className="sketch-table-wrapper">
                  <table className="sketch-table">
                    <thead>
                      <tr>
                        <th scope="col">平台</th>
                        <th scope="col">账号名称</th>
                        <th scope="col">粉丝</th>
                        <th scope="col">状态 / 连接</th>
                      </tr>
                    </thead>
                    <tbody>
                      {brandAccounts.map((acc) => {
                        const plat = normalizePlatformName(acc.platform);
                        const isBound = Boolean(bindings[acc.id]);
                        const isApi = API_SUPPORTED_PLATFORMS.has(plat);
                        const latest = latestByAccount.get(acc.id);
                        const isSelected = activeAccount?.id === acc.id;

                        return (
                          <tr
                            key={acc.id}
                            data-selected={isSelected ? 'true' : 'false'}
                            style={{ cursor: 'pointer' }}
                            data-testid={`brand-platform-row-${acc.id}`}
                            onClick={() =>
                              navigateTo({
                                tab: 'accounts',
                                selectedBrand: acc.brand,
                                selectedAccountId: acc.id,
                              })
                            }
                          >
                            <td>
                              <span style={{ display: 'inline-flex', alignItems: 'center', gap: '6px' }}>
                                <PlatformLogo platform={plat} size={16} />
                                <span>{plat}</span>
                              </span>
                            </td>
                            <td style={{ fontWeight: isSelected ? 700 : 500 }}>
                              {acc.displayName}
                            </td>
                            <td className="tabular-nums">
                              <TabularNumber
                                value={latest?.followers ?? null}
                                format="integer"
                              />
                            </td>
                            <td>
                              {!acc.enabled ? (
                                <span style={{ color: 'var(--sketch-ink-muted)' }}>已停用</span>
                              ) : isBound ? (
                                plat === '视频号' && (!latest || latest.followers === 0) ? (
                                  <SketchButton
                                    variant="inline"
                                    size="sm"
                                    onClick={(e) => {
                                      e.stopPropagation();
                                      setSidecarFeedback(null);
                                      setShowSidecarGuide(true);
                                    }}
                                  >
                                    扫码采粉丝…
                                  </SketchButton>
                                ) : (
                                  <span style={{ color: 'var(--sketch-positive-green)' }}>
                                    {latest?.date === todayDay
                                      ? `今天 · 已连接`
                                      : latest
                                        ? `${formatMonthDay(latest.date)} · 已连接`
                                        : '已连接'}
                                  </span>
                                )
                              ) : isApi ? (
                                <SketchButton
                                  variant="inline"
                                  size="sm"
                                  onClick={(e) => {
                                    e.stopPropagation();
                                    openConnectModal(acc);
                                  }}
                                  data-testid={`row-connect-${acc.id}`}
                                >
                                  {plat === '视频号' ? '绑定 / 扫码…' : '连接…'}
                                </SketchButton>
                              ) : (
                                <span style={{ color: 'var(--sketch-ink-muted)' }}>
                                  {latest
                                    ? `手动 · ${formatMonthDay(latest.date)}`
                                    : '手动 / 助手'}
                                </span>
                              )}
                            </td>
                          </tr>
                        );
                      })}
                    </tbody>
                  </table>
                </div>
              </SketchCard>
            ) : null}

            {activeAccount ? (
              <>
                <AccountDetailHeader
                  account={activeAccount}
                  binding={bindings[activeAccount.id]}
                  gatewayConfigured={gatewayConfigured}
                  onEdit={() => openEditModal(activeAccount)}
                  onConnect={() => openConnectModal(activeAccount)}
                  onUpdated={refreshSnapshot}
                  onDeleted={async () => {
                    await refreshSnapshot();
                    navigateTo({
                      tab: 'accounts',
                      selectedAccountId: null,
                    });
                  }}
                />

                {showSidecarGuide ? (
                  <SidecarGuideCard
                    brand={activeAccount.brand}
                    platform={activeAccount.platform}
                    accounts={accounts}
                    initialFeedback={sidecarFeedback}
                    onStateChanged={refreshSnapshot}
                    onDismiss={() => {
                      setSidecarFeedback(null);
                      setShowSidecarGuide(false);
                    }}
                  />
                ) : null}

                <AccountFollowerChart
                  platform={activeAccount.platform}
                  snapshots={activeAccountSnapshots}
                />

                <AccountWorksCard
                  account={activeAccount}
                  works={activeAccountWorks}
                  binding={bindings[activeAccount.id]}
                  onSelectWork={(workId) =>
                    navigateTo({
                      tab: 'review',
                      selectedAccountId: activeAccount.id,
                      selectedWorkId: workId,
                    })
                  }
                  onConnect={() => openConnectModal(activeAccount)}
                  onShowSidecarGuide={() => {
                    setSidecarFeedback(null);
                    setShowSidecarGuide(true);
                  }}
                />

                <ManualSnapshotForm
                  accountId={activeAccount.id}
                  activeSnapshots={activeAccountSnapshots.filter(
                    (s) => s.status === 'active',
                  )}
                  editTarget={manualEditTarget}
                  onCancelEdit={() => setManualEditTarget(null)}
                  onSaved={refreshSnapshot}
                />

                <CsvImportPanel
                  account={activeAccount}
                  savedMappings={snapshot?.accountCsvMappings ?? []}
                  open={showCsvImport}
                  onClose={() => setShowCsvImport(false)}
                  onImported={refreshSnapshot}
                />

                <SnapshotHistoryTable
                  accountId={activeAccount.id}
                  snapshots={activeAccountSnapshots}
                  onEditSnapshot={(snap) => setManualEditTarget({ snapshot: snap })}
                  onDeleted={refreshSnapshot}
                />
              </>
            ) : null}
          </div>
        </div>
      )}

      <AccountConnectModal
        open={modalOpen}
        mode={modalMode}
        preselectedBrand={modalBrand}
        targetAccount={modalTarget}
        onClose={() => setModalOpen(false)}
        onCompleted={(saved) => {
          navigateTo({
            tab: 'accounts',
            selectedBrand: saved.brand,
            selectedAccountId: saved.id,
          });
        }}
        onOpenSidecarGuide={(saved, loginFeedback) => {
          setSidecarFeedback(loginFeedback ?? null);
          setShowSidecarGuide(true);
          navigateTo({
            tab: 'accounts',
            selectedBrand: saved.brand,
            selectedAccountId: saved.id,
          });
        }}
      />
    </section>
  );
}
