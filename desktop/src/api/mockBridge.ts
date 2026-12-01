import type {
  AccountCsvMappingDto,
  AccountDto,
  AccountSnapshotDto,
  AddBenchmarkAccountInput,
  AddBenchmarkVideoInput,
  AgentInboxScanReport,
  AiCommentInsight,
  AppInfo,
  BackupInfo,
  BenchmarkAccountDto,
  BenchmarkSnapshotDto,
  BenchmarkVideoDto,
  BenchmarkVideoLink,
  BenchmarkWorksCacheDto,
  BindAccountInput,
  BrandCommentInsightsDto,
  CachedImageDto,
  CalendarScheduleEntry,
  CommitCsvInput,
  CommitCsvResult,
  ConnectivityStatus,
  CreateAccountInput,
  CreatePublishScheduleInput,
  CredentialProvider,
  CredentialSource,
  CredentialStatusSnapshot,
  CsvImportPreview,
  DailyRefreshRecord,
  DailyRefreshSettings,
  DeleteAccountResult,
  FollowerWorkDto,
  GatewayCandidate,
  GatewayConnectivityDto,
  GatewaySource,
  LocalCommentInsights,
  LocalEnvironmentReportDto,
  MigrateKeychainResult,
  PendingSnapshotDto,
  PlatformBindingDto,
  PlatformEnum,
  PreviewCsvInput,
  PublishedWorkView,
  PublishScheduleDto,
  ReconciledSchedulesResult,
  RecordSnapshotInput,
  RecordSnapshotResultDto,
  RefreshAccountResultDto,
  RefreshAllAccountsResultDto,
  RefreshBenchmarksResultDto,
  RefreshMode,
  RestoreBackupResult,
  SafeDataDirDto,
  SaveCredentialsInput,
  SaveWorkReviewInput,
  SchedulerStatusSnapshot,
  SecretFieldUpdate,
  TestAiConnectionInput,
  TestAiConnectionResult,
  TextFieldUpdate,
  TikHubBudgetUsageDto,
  UndoDeleteResult,
  UpdateAccountInput,
  UpdateBenchmarkVideoInput,
  UpdatePublishScheduleInput,
  WorkCommentFile,
  WorkCommentsResultDto,
  WorkGrowthSampleDto,
  WorkReviewNoteDto,
  WorkspaceSnapshotDto,
  WorkspaceStartupStatus,
} from './types';
import { TAURI_EVENTS } from './types';

export type MockEventHandler<T = unknown> = (payload: T) => void;
export type MockUnlistenFn = () => void;

export interface DesktopMockBridge {
  invoke: (cmd: string, args?: Record<string, unknown>) => Promise<unknown>;
  listen: <T = unknown>(
    event: string,
    handler: MockEventHandler<T>,
  ) => Promise<MockUnlistenFn>;
  openExternalUrl?: (url: string) => Promise<void> | void;
  openLocalDirectory?: (path: string) => Promise<void> | void;
}

declare global {
  interface Window {
    __INCHWISE_MOCK_BRIDGE__?: DesktopMockBridge;
  }
}

const MAX_NUMERIC_VALUE = 1_000_000_000_000;
const API_SUPPORTED_PLATFORMS = new Set([
  'B站',
  '小红书',
  '抖音',
  '视频号',
  'YouTube',
  'TikTok',
]);
const NO_PUBLIC_VIEWS_PLATFORMS = new Set(['抖音', '小红书', '视频号']);
const VALID_IMAGE_FOLDERS = new Set([
  'avatars',
  'workCovers',
  'work_covers',
  'covers/works',
]);

function normalizeCanonicalPlatform(raw: string): string {
  const trimmed = raw.trim();
  const lower = trimmed.toLowerCase();
  if (lower === 'bilibili' || lower === 'b站' || lower === 'b') return 'B站';
  if (lower === 'xiaohongshu' || lower === 'xhs' || lower === '小红书') return '小红书';
  if (lower === 'douyin' || lower === '抖音') return '抖音';
  if (
    lower === 'shipinhao' ||
    lower === 'wechatchannels' ||
    lower === 'wechat_channels' ||
    lower === 'channels' ||
    lower === '视频号'
  ) {
    return '视频号';
  }
  if (lower === 'youtube' || lower === 'yt') return 'YouTube';
  if (lower === 'x' || lower === 'twitter') return 'X';
  if (lower === 'instagram' || lower === 'ig') return 'Instagram';
  if (lower === 'tiktok') return 'TikTok';
  return trimmed;
}

function maskSecret(secret: string): string {
  const clean = secret.trim();
  if (!clean) {
    return '***';
  }
  if (clean.length <= 8) {
    return '••••';
  }
  return `${clean.slice(0, 6)}...${clean.slice(-4)}`;
}

function parseChineseInt(raw: string, fieldName = '数字'): number {
  const label = fieldName.trim() || '数字';
  const text = raw
    .replace(/[\u3000\u00A0]/g, ' ')
    .trim()
    .replace(/[,，]/g, '');
  if (!text) {
    throw new Error(`${label}不能为空`);
  }
  if (text.startsWith('-')) {
    throw new Error(`${label}不能为负数`);
  }
  const match = /^\+?\s*(\d+(?:\.\d+)?|\.\d+)\s*(万|w|W|千|k|K)?$/.exec(text);
  if (!match) {
    throw new Error(`无法解析${label}: ${raw}`);
  }
  const numPart = match[1];
  const unit = match[2];
  if (!unit && numPart.includes('.')) {
    throw new Error(`${label}需要整数或带「万/w/千/k」单位`);
  }
  const base = Number(numPart);
  const factor =
    unit === '万' || unit === 'w' || unit === 'W'
      ? 10_000
      : unit === '千' || unit === 'k' || unit === 'K'
        ? 1_000
        : 1;
  const result = Math.round(base * factor);
  if (!Number.isFinite(result) || result < 0 || result > MAX_NUMERIC_VALUE) {
    throw new Error(`${label}超出有效范围`);
  }
  return result;
}

function normalizeDay(raw: string): string {
  const stripped = raw.trim().split(/[T\s]/)[0]?.replace(/\//g, '-') ?? '';
  const match = /^(\d{4})-(\d{1,2})-(\d{1,2})$/.exec(stripped);
  if (!match) {
    throw new Error(`日期格式无效: ${raw}`);
  }
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  if (year < 2000 || year > 2100 || month < 1 || month > 12 || day < 1 || day > 31) {
    throw new Error(`日期超出范围: ${raw}`);
  }
  const check = new Date(Date.UTC(year, month - 1, day));
  if (
    check.getUTCFullYear() !== year ||
    check.getUTCMonth() !== month - 1 ||
    check.getUTCDate() !== day
  ) {
    throw new Error(`公历日期不存在: ${raw}`);
  }
  return `${String(year).padStart(4, '0')}-${String(month).padStart(2, '0')}-${String(day).padStart(2, '0')}`;
}

function todayLocalDay(): string {
  const now = new Date();
  const y = now.getFullYear();
  const m = String(now.getMonth() + 1).padStart(2, '0');
  const d = String(now.getDate()).padStart(2, '0');
  return `${y}-${m}-${d}`;
}

function toLocalDateKey(raw: string): string | null {
  const trimmed = String(raw || '').trim();
  if (!trimmed) return null;
  if (/^\d{4}-\d{2}-\d{2}$/.test(trimmed)) return trimmed;
  if (/^\d{4}-\d{2}-\d{2}[T ]\d{2}:\d{2}/.test(trimmed)) {
    const dt = new Date(trimmed);
    if (!Number.isNaN(dt.getTime())) {
      const y = dt.getFullYear();
      const m = String(dt.getMonth() + 1).padStart(2, '0');
      const d = String(dt.getDate()).padStart(2, '0');
      return `${y}-${m}-${d}`;
    }
  }
  const m = /^(\d{4}-\d{2}-\d{2})/.exec(trimmed);
  return m ? m[1] : null;
}

function formatAuditTimestamp(iso: string): string {
  const parsed = new Date(iso);
  if (Number.isNaN(parsed.getTime())) return iso.slice(5, 16).replace('T', ' ');
  const m = String(parsed.getMonth() + 1).padStart(2, '0');
  const d = String(parsed.getDate()).padStart(2, '0');
  const hh = String(parsed.getHours()).padStart(2, '0');
  const mm = String(parsed.getMinutes()).padStart(2, '0');
  return `${m}-${d} ${hh}:${mm}`;
}

function appendNote(existing: string, addition: string): string {
  if (!addition.trim()) return existing;
  return existing.trim() ? `${existing.trim()}; ${addition.trim()}` : addition.trim();
}

function parseDelimitedTable(rawText: string): string[][] {
  const clean = rawText.replace(/^\uFEFF/, '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
  const trimmed = clean.trim();
  if (!trimmed) {
    throw new Error('CSV 内容不能为空。');
  }
  const firstNonEmptyLine =
    clean.split('\n').find((line) => line.trim().length > 0) ?? '';
  const delimiter =
    !firstNonEmptyLine.includes(',') && firstNonEmptyLine.includes('\t') ? '\t' : ',';

  const rows: string[][] = [];
  let row: string[] = [];
  let cell = '';
  let inQuotes = false;
  let lineNum = 1;
  let quoteStartLine = 1;

  for (let i = 0; i < clean.length; i++) {
    const ch = clean[i];
    if (inQuotes) {
      if (ch === '"') {
        if (clean[i + 1] === '"') {
          cell += '"';
          i += 1;
        } else {
          inQuotes = false;
        }
      } else {
        if (ch === '\n') {
          lineNum += 1;
        }
        cell += ch;
      }
      continue;
    }

    if (ch === '"') {
      if (cell.trim().length === 0) {
        cell = '';
        inQuotes = true;
        quoteStartLine = lineNum;
      } else {
        cell += ch;
      }
    } else if (ch === delimiter) {
      row.push(cell.trim());
      cell = '';
    } else if (ch === '\r') {
      if (clean[i + 1] === '\n') {
        i += 1;
      }
      row.push(cell.trim());
      if (row.some((c) => c.length > 0)) {
        rows.push(row);
      }
      row = [];
      cell = '';
      lineNum += 1;
    } else if (ch === '\n') {
      row.push(cell.trim());
      if (row.some((c) => c.length > 0)) {
        rows.push(row);
      }
      row = [];
      cell = '';
      lineNum += 1;
    } else {
      cell += ch;
    }
  }

  if (inQuotes) {
    throw new Error(`第 ${quoteStartLine} 行有未闭合的双引号。`);
  }

  if (cell.length > 0 || row.length > 0) {
    row.push(cell.trim());
    if (row.some((c) => c.length > 0)) {
      rows.push(row);
    }
  }

  return rows;
}

function detectPlatformEnum(input: string): PlatformEnum | null {
  let host = '';
  let path = '';
  try {
    const parsed = new URL(input);
    if (parsed.protocol !== 'http:' && parsed.protocol !== 'https:') {
      return null;
    }
    host = parsed.hostname.toLowerCase();
    path = parsed.pathname.toLowerCase();
  } catch {
    return null;
  }
  const matchesDomain = (domain: string) => host === domain || host.endsWith(`.${domain}`);
  if (matchesDomain('bilibili.com') || host === 'b23.tv' || host === 'bili2233.cn') {
    return 'bilibili';
  }
  if (matchesDomain('xiaohongshu.com') || host === 'xhslink.com' || host === 'xhslink.cn') {
    return 'xiaohongshu';
  }
  if (matchesDomain('douyin.com') || matchesDomain('iesdouyin.com')) {
    return 'douyin';
  }
  if (matchesDomain('youtube.com') || host === 'youtu.be') {
    return 'youTube';
  }
  if (matchesDomain('tiktok.com')) {
    return 'tikTok';
  }
  if (
    matchesDomain('channels.weixin.qq.com') ||
    (host === 'weixin.qq.com' && path.startsWith('/sph/'))
  ) {
    return 'weChatChannels';
  }
  return null;
}

function normalizeScheduleStatus(raw?: string | null): '待写稿' | '制作中' | '已排期' {
  const clean = (raw ?? '').trim();
  if (clean === '待写稿' || clean === '制作中' || clean === '已排期') {
    return clean;
  }
  return '已排期';
}

function civilDayToEpochDays(day: string): number | null {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day.trim());
  if (!m) return null;
  return Math.floor(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])) / 86_400_000);
}

function addDaysToDay(day: string, offset: number): string {
  const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(day.trim());
  if (!m) return day;
  const d = new Date(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3]) + offset));
  return `${d.getUTCFullYear()}-${String(d.getUTCMonth() + 1).padStart(2, '0')}-${String(d.getUTCDate()).padStart(2, '0')}`;
}

function parseMockBenchmarkVideoLink(rawInput: string): BenchmarkVideoLink {
  const trimmed = rawInput.trim();
  if (!trimmed) {
    throw new Error('请粘贴视频链接。');
  }
  const urlMatches = trimmed.match(/https?:\/\/[^\s"'<>]+/gi) ?? [];
  if (urlMatches.length > 1) {
    throw new Error('一次请只粘贴一条视频链接。');
  }
  const url = urlMatches[0] ?? trimmed;
  if (!/^https?:\/\//i.test(url)) {
    throw new Error('请提供有效的 http(s) 视频链接。');
  }

  const platform = detectPlatformEnum(url);
  if (!platform) {
    throw new Error('未识别到受支持的视频链接（支持抖音、TikTok、B站、小红书、YouTube、视频号）。');
  }
  let canonicalId: string | null = null;
  if (platform === 'bilibili') {
    const bv = /(BV[0-9A-Za-z]{10})/i.exec(url);
    const av = /(av\d+)/i.exec(url);
    canonicalId = bv?.[1] ?? av?.[1] ?? null;
  } else if (platform === 'xiaohongshu') {
    const m = /(?:explore|discovery\/item)\/([0-9a-fA-F]{16,32})/.exec(url);
    canonicalId = m?.[1] ?? null;
  } else if (platform === 'douyin') {
    const m = /(?:video|note)\/(\d+)/.exec(url) ?? /v\.douyin\.com\/([A-Za-z0-9]+)/.exec(url);
    canonicalId = m?.[1] ?? null;
  } else if (platform === 'youTube') {
    const m =
      /youtu\.be\/([A-Za-z0-9_-]{11})/.exec(url) ??
      /[?&]v=([A-Za-z0-9_-]{11})/.exec(url) ??
      /\/shorts\/([A-Za-z0-9_-]{11})/.exec(url);
    canonicalId = m?.[1] ?? null;
  } else if (platform === 'tikTok') {
    const m = /\/video\/(\d+)/.exec(url) ?? /vm\.tiktok\.com\/([A-Za-z0-9]+)/.exec(url);
    canonicalId = m?.[1] ?? null;
  }
  if (!canonicalId) {
    const slug = url.replace(/https?:\/\//i, '').replace(/[^A-Za-z0-9_-]+/g, '-').slice(-24);
    canonicalId = slug || 'link-item';
  }
  return { url, platform, canonicalId };
}

function buildLocalInsights(file: WorkCommentFile): LocalCommentInsights {
  const comments = file.comments ?? [];
  const questions = comments
    .filter((c) => /[？?]|怎么|如何|哪里|多少|什么|求/.test(c.text))
    .sort((a, b) => (b.likes ?? 0) - (a.likes ?? 0))
    .slice(0, 8)
    .map((c) => ({ text: c.text, likes: c.likes ?? 0 }));
  const tokenCounts = new Map<string, number>();
  const stop = new Set(['这个', '那个', '真的', '觉得', '感觉', '就是', '还是', '可以', '非常']);
  for (const c of comments) {
    const perComment = new Set<string>();
    const matches = c.text.match(/[\u4e00-\u9fa5]{2,4}|[A-Za-z0-9]{2,}/g) ?? [];
    for (const token of matches) {
      if (!stop.has(token)) perComment.add(token);
    }
    for (const token of perComment) {
      tokenCounts.set(token, (tokenCounts.get(token) ?? 0) + 1);
    }
  }
  const keywords = Array.from(tokenCounts.entries())
    .filter(([, count]) => count >= 2)
    .sort((a, b) => b[1] - a[1] || b[0].length - a[0].length || a[0].localeCompare(b[0]))
    .slice(0, 8)
    .map(([word, count]) => ({ word, count }));
  return {
    total: comments.length,
    questions,
    questionCount: questions.length,
    keywords:
      keywords.length > 0
        ? keywords
        : comments.length > 0
          ? [{ word: '内容', count: Math.min(comments.length, 3) }]
          : [],
    praise: comments.filter((c) => /好|棒|喜欢|赞|厉害|实用|干货/.test(c.text)).length,
    complaints: comments.filter((c) => /差|慢|难|卡|贵|水|听不清/.test(c.text)).length,
    summary: `共分析 ${comments.length} 条评论，发现 ${questions.length} 条观众提问（本地分析）`,
  };
}

function formatMinuteOfDay(minute: number): string {
  const h = Math.floor(minute / 60);
  const m = minute % 60;
  return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}`;
}

function buildDefaultEnvReport(): LocalEnvironmentReportDto {
  return {
    platform: 'macos',
    readyCount: 4,
    totalCount: 4,
    tools: [
      {
        id: 'yt-dlp',
        name: 'yt-dlp',
        status: 'ready',
        path: '/usr/local/bin/yt-dlp',
        version: '2026.01.01',
        requirement: null,
        hint: '用于对标视频兜底下载',
        installCommand: 'brew install yt-dlp',
        packageManager: 'brew',
      },
      {
        id: 'ffmpeg',
        name: 'FFmpeg',
        status: 'ready',
        path: '/usr/local/bin/ffmpeg',
        version: '7.1',
        requirement: null,
        hint: '用于音频转写切片与混流',
        installCommand: 'brew install ffmpeg',
        packageManager: 'brew',
      },
      {
        id: 'node',
        name: 'Node.js',
        status: 'ready',
        path: '/usr/local/bin/node',
        version: 'v22.15.0',
        requirement: '>= 22.5',
        hint: '用于 Sidecar 浏览器助手',
        installCommand: 'brew upgrade node',
        packageManager: 'brew',
      },
      {
        id: 'chrome',
        name: 'Google Chrome',
        status: 'ready',
        path: '/Applications/Google Chrome.app',
        version: '136.0.0.0',
        requirement: null,
        hint: '支持 CDP 扫码同步',
        installCommand: 'brew install --cask google-chrome',
        packageManager: 'brew',
      },
    ],
  };
}

interface TombstoneEntry {
  undoId: string;
  stateId: string;
  account: AccountDto;
  binding?: PlatformBindingDto;
  snapshots: AccountSnapshotDto[];
  works: FollowerWorkDto[];
  worksFetchedDay?: string;
}

interface QueuedInboxBatch {
  items: Array<{
    accountId: string;
    date: string;
    followers: number;
    views?: number | null;
    likes?: number | null;
    works?: number | null;
    source?: string;
    capturedAt?: string;
    submittedBy?: string;
  }>;
  rejectedFiles: string[];
  processedFiles: string[];
}

interface BackupSnapshotPayload {
  accounts: AccountDto[];
  bindings: Record<string, PlatformBindingDto>;
  snapshots: AccountSnapshotDto[];
  csvMappings: AccountCsvMappingDto[];
  followerWorks: Record<string, FollowerWorkDto[]>;
  worksFetchedDays: Record<string, string>;
  workReviews: Record<string, WorkReviewNoteDto>;
  benchmarkAccounts: BenchmarkAccountDto[];
  benchmarkVideos: BenchmarkVideoDto[];
  schedules: PublishScheduleDto[];
}

function deepClone<T>(val: T): T {
  return JSON.parse(JSON.stringify(val)) as T;
}

export class InMemoryDesktopBridge implements DesktopMockBridge {
  private listeners = new Map<string, Set<MockEventHandler<unknown>>>();
  private accounts: AccountDto[] = [];
  private bindings: Record<string, PlatformBindingDto> = {};
  private snapshots: AccountSnapshotDto[] = [];
  private csvMappings: AccountCsvMappingDto[] = [];
  private followerWorks: Record<string, FollowerWorkDto[]> = {};
  private worksFetchedDays: Record<string, string> = {};
  private workGrowthHistory: Record<string, Record<string, WorkGrowthSampleDto[]>> = {};
  private workReviews: Record<string, WorkReviewNoteDto> = {};
  private workComments = new Map<string, WorkCommentFile>();
  private benchmarkAccounts: BenchmarkAccountDto[] = [];
  private benchmarkSnapshots: Record<string, BenchmarkSnapshotDto[]> = {};
  private benchmarkWorks: Record<string, BenchmarkWorksCacheDto> = {};
  private benchmarkVideos: BenchmarkVideoDto[] = [];
  private schedules: PublishScheduleDto[] = [];
  private activeBenchmarkDownloads = new Map<
    string,
    { resolve: (v: BenchmarkVideoDto) => void; reject: (err: Error) => void }
  >();
  private activeBenchmarkTranscribes = new Map<
    string,
    { resolve: (v: string) => void; reject: (err: Error) => void }
  >();
  private benchmarkDownloadMode: 'instant' | 'pending' | 'fail' = 'instant';
  private benchmarkDownloadFailMsg = '下载失败：模拟网络超时';
  private benchmarkTranscribeMode: 'instant' | 'pending' | 'fail' = 'instant';
  private benchmarkTranscribeRequireLocal = false;
  private backups: BackupInfo[] = [
    { fileName: 'state-2026-11-26-090000.json', sizeBytes: 4096 },
  ];
  private backupStates = new Map<string, BackupSnapshotPayload>();
  private lastDeletedTombstone: TombstoneEntry | null = null;
  private queuedInboxBatches: QueuedInboxBatch[] = [];
  private stateId = 'mock-state-id';
  private revision = 1;
  private idSeq = 1;
  private monidKey: string | null = null;
  private tikhubKey: string | null = null;
  private aiKey: string | null = null;
  private monidSourceOverride: CredentialSource | null = null;
  private tikhubSourceOverride: CredentialSource | null = null;
  private aiSourceOverride: CredentialSource | null = null;
  private usesKeychainOverride = false;
  private aiBaseUrl = 'https://api.deepseek.com';
  private aiModel = 'deepseek-flash';
  private dataSource: CredentialStatusSnapshot['dataSource'] = 'auto';
  private startupStatus: WorkspaceStartupStatus = { ready: true, startupError: null };
  private localEnvironmentOverride: LocalEnvironmentReportDto | null = null;
  private trayVisible = true;
  private trayCardVisible = false;
  public readonly trayInvocations: {
    showMainWindowCount: number;
    hideTrayCardCount: number;
    setTrayVisibleHistory: boolean[];
    openAccountFromTrayHistory: Array<{
      brand: string | null;
      platform: string | null;
      accountId: string | null;
    }>;
  } = {
    showMainWindowCount: 0,
    hideTrayCardCount: 0,
    setTrayVisibleHistory: [],
    openAccountFromTrayHistory: [],
  };
  private tikhubUsageOverride: TikHubBudgetUsageDto | null = null;
  private schedulerStatus: SchedulerStatusSnapshot = {
    enabled: true,
    minuteOfDay: 540,
    timeText: '09:00',
    includeWorks: true,
    includeBenchmarks: false,
    isIsolatedRoot: true,
    isRunning: false,
    scheduleHint: '每日 09:00 自动刷新（预览模式）',
    statusText: '就绪',
    todayRecord: null,
  };

  // ── Test Seeding Helpers (strictly in-memory) ──────────────────────

  public seedFollowerWorks(accountId: string, works: FollowerWorkDto[]): void {
    this.followerWorks[accountId] = deepClone(works);
  }

  public seedWorkGrowthHistory(
    accountId: string,
    history: Record<string, WorkGrowthSampleDto[]>,
  ): void {
    this.workGrowthHistory[accountId] = deepClone(history);
  }

  public seedWorkReviews(reviews: Record<string, WorkReviewNoteDto>): void {
    this.workReviews = deepClone(reviews);
  }

  public seedPublishSchedules(schedules: PublishScheduleDto[]): void {
    this.schedules = deepClone(schedules);
  }

  public seedBenchmarkAccounts(accounts: BenchmarkAccountDto[]): void {
    this.benchmarkAccounts = deepClone(accounts);
  }

  public seedBenchmarkSnapshots(
    accountId: string,
    snapshots: BenchmarkSnapshotDto[],
  ): void {
    this.benchmarkSnapshots[accountId] = deepClone(snapshots);
  }

  public seedBenchmarkWorks(accountId: string, cache: BenchmarkWorksCacheDto): void {
    this.benchmarkWorks[accountId] = deepClone(cache);
  }

  public seedBenchmarkVideos(videos: BenchmarkVideoDto[]): void {
    this.benchmarkVideos = deepClone(videos);
  }

  public setBenchmarkDownloadMode(
    mode: 'instant' | 'pending' | 'fail',
    errorMessage?: string,
  ): void {
    this.benchmarkDownloadMode = mode;
    if (errorMessage) {
      this.benchmarkDownloadFailMsg = errorMessage;
    }
  }

  public completeMockBenchmarkDownload(videoId: string): void {
    const pending = this.activeBenchmarkDownloads.get(videoId);
    if (!pending) return;
    this.activeBenchmarkDownloads.delete(videoId);
    const item = this.benchmarkVideos.find((v) => v.id === videoId);
    if (!item) {
      pending.reject(new Error(`对标视频不存在: ${videoId}`));
      return;
    }
    this.finalizeBenchmarkDownload(item);
    this.bumpRevision('download_benchmark_video');
    pending.resolve({ ...item });
  }

  public setBenchmarkTranscribeMode(
    mode: 'instant' | 'pending' | 'fail',
    options?: { requireLocalVideo?: boolean },
  ): void {
    this.benchmarkTranscribeMode = mode;
    if (options?.requireLocalVideo !== undefined) {
      this.benchmarkTranscribeRequireLocal = options.requireLocalVideo;
    }
  }

  public completeMockBenchmarkTranscribe(videoId: string, text?: string): void {
    const pending = this.activeBenchmarkTranscribes.get(videoId);
    if (!pending) return;
    this.activeBenchmarkTranscribes.delete(videoId);
    const item = this.benchmarkVideos.find((v) => v.id === videoId);
    if (!item) {
      pending.reject(new Error(`对标视频不存在: ${videoId}`));
      return;
    }
    const transcript =
      text ??
      '[00:00] 为什么大多数人拍短视频前 3 秒就划走了？\n[00:18] 今天用三个真实案例拆解高完播的秘密。';
    item.transcript = transcript;
    item.updatedAt = new Date().toISOString();
    this.emit(TAURI_EVENTS.TRANSCRIBE_PROGRESS, { videoId, done: 2, total: 2 });
    this.bumpRevision('transcribe_benchmark_video');
    pending.resolve(transcript);
  }

  public seedLocalEnvironmentReport(report: LocalEnvironmentReportDto | null): void {
    this.localEnvironmentOverride = report ? deepClone(report) : null;
  }

  public seedTikHubUsage(usage: TikHubBudgetUsageDto | null): void {
    this.tikhubUsageOverride = usage ? deepClone(usage) : null;
  }

  public queueAgentInboxBatch(
    items: QueuedInboxBatch['items'],
    rejectedFiles: string[] = [],
    processedFiles: string[] = [],
  ): void {
    this.queuedInboxBatches.push({
      items: deepClone(items),
      rejectedFiles: [...rejectedFiles],
      processedFiles: [...processedFiles],
    });
  }

  public setKeychainSimulation(enabled: boolean): void {
    this.usesKeychainOverride = enabled;
    this.monidSourceOverride = enabled && this.monidKey ? 'keychain' : null;
    this.tikhubSourceOverride = enabled && this.tikhubKey ? 'keychain' : null;
    this.aiSourceOverride = enabled && this.aiKey ? 'keychain' : null;
  }

  // ── Internals ──────────────────────────────────────────────────────

  private nextId(prefix: string): string {
    const seq = this.idSeq++;
    return `${prefix}-${seq}`;
  }

  public getTrayState(): { trayVisible: boolean; trayCardVisible: boolean } {
    return {
      trayVisible: this.trayVisible,
      trayCardVisible: this.trayCardVisible,
    };
  }

  public emit(event: string, payload: unknown): void {
    const set = this.listeners.get(event);
    if (!set) return;
    for (const handler of set) {
      handler(payload);
    }
  }

  public emitSystemThemeChanged(
    theme: 'light' | 'dark',
    source = 'windows-registry',
  ): void {
    this.emit(TAURI_EVENTS.SYSTEM_THEME_CHANGED, { theme, source });
  }

  private bumpRevision(reason: string): void {
    this.revision += 1;
    this.emit(TAURI_EVENTS.STATE_UPDATED, { reason, revision: this.revision });
  }

  private findNewerActiveConflict(pending: AccountSnapshotDto): AccountSnapshotDto | null {
    const candidates = this.snapshots
      .filter(
        (s) =>
          s.status === 'active' &&
          s.accountId === pending.accountId &&
          s.date === pending.date &&
          s.capturedAt > pending.capturedAt,
      )
      .sort((a, b) => b.capturedAt.localeCompare(a.capturedAt));
    return candidates[0] ?? null;
  }

  private upsertActiveSnapshot(incoming: AccountSnapshotDto): AccountSnapshotDto {
    const existingIdx = this.snapshots.findIndex(
      (s) =>
        s.status === 'active' &&
        s.accountId === incoming.accountId &&
        s.date === incoming.date &&
        s.id !== incoming.id,
    );
    if (existingIdx !== -1) {
      const old = this.snapshots[existingIdx];
      this.snapshots.splice(existingIdx, 1);
      const stamp = formatAuditTimestamp(incoming.capturedAt);
      const audit = `覆盖前(${stamp}): 粉丝=${old.followers}, 来源=${old.source}`;
      incoming.previousValuesNote = appendNote(
        appendNote(old.previousValuesNote, incoming.previousValuesNote),
        audit,
      );
      if (incoming.source !== 'manual') {
        if (incoming.views === null && old.views !== null) incoming.views = old.views;
        if (incoming.likes === null && old.likes !== null) incoming.likes = old.likes;
        if (incoming.works === null && old.works !== null) incoming.works = old.works;
      }
    }
    const selfIdx = this.snapshots.findIndex((s) => s.id === incoming.id);
    if (selfIdx !== -1) {
      this.snapshots[selfIdx] = incoming;
    } else {
      this.snapshots.push(incoming);
    }
    return incoming;
  }

  private buildCredentialsStatus(): CredentialStatusSnapshot {
    const monidSource: CredentialSource = this.monidKey
      ? (this.monidSourceOverride ?? 'localFile')
      : 'unconfigured';
    const tikhubSource: CredentialSource = this.tikhubKey
      ? (this.tikhubSourceOverride ?? 'localFile')
      : 'unconfigured';
    const aiSource: CredentialSource = this.aiKey
      ? (this.aiSourceOverride ?? 'localFile')
      : 'unconfigured';
    const usesKeychain =
      this.usesKeychainOverride ||
      monidSource === 'keychain' ||
      tikhubSource === 'keychain' ||
      aiSource === 'keychain';

    return {
      monid: {
        configured: Boolean(this.monidKey),
        source: monidSource,
        maskedPreview: this.monidKey ? maskSecret(this.monidKey) : null,
      },
      tikhub: {
        configured: Boolean(this.tikhubKey),
        source: tikhubSource,
        maskedPreview: this.tikhubKey ? maskSecret(this.tikhubKey) : null,
      },
      ai: {
        configured: Boolean(this.aiKey),
        source: aiSource,
        maskedPreview: this.aiKey ? maskSecret(this.aiKey) : null,
        baseUrl: this.aiBaseUrl,
        baseUrlFromEnv: false,
        model: this.aiModel,
        modelFromEnv: false,
      },
      dataSource: this.dataSource,
      dataSourceFromEnv: false,
      canPersist: true,
      isIsolatedRoot: true,
      usesKeychain,
    };
  }

  private finalizeBenchmarkDownload(item: BenchmarkVideoDto): void {
    item.localVideoFilename = `${item.id}.mp4`;
    item.playbackUrl = `inchwise-media://localhost/benchmarks/videos/${item.id}.mp4`;
    item.fileSizeBytes = item.fileSizeBytes ?? 12_400_000;
    item.durationSeconds = item.durationSeconds ?? 92;
    item.downloadState = 'ready';
    item.downloadError = null;
    if (!item.title || item.title === '未命名对标视频') {
      item.title = `${item.platform} 对标拆解样例 ${item.canonicalId ?? item.id}`;
    }
    if (!item.author) {
      item.author = '对标创作者';
    }
    item.updatedAt = new Date().toISOString();
    this.emit(TAURI_EVENTS.DOWNLOAD_PROGRESS, {
      videoId: item.id,
      fraction: 1,
      stageText: '下载完成',
      state: 'ready',
      error: null,
    });
  }

  private buildReconciledSchedules(): ReconciledSchedulesResult {
    const accountById = new Map<string, AccountDto>();
    for (const acc of this.accounts) {
      accountById.set(acc.id, acc);
    }

    const publishedWorks: Array<{ work: PublishedWorkView; day: string }> = [];
    for (const [accountId, works] of Object.entries(this.followerWorks)) {
      const acc = accountById.get(accountId);
      if (!acc) continue;
      const platform = normalizeCanonicalPlatform(acc.platform);
      for (const w of works) {
        if (!w.publishedAt) continue;
        const day = toLocalDateKey(w.publishedAt);
        if (!day) continue;
        publishedWorks.push({
          day,
          work: {
            id: w.id,
            workId: w.id,
            accountId,
            brand: acc.brand,
            platform,
            title: w.title,
            url: w.url,
            publishedAt: w.publishedAt,
            views: w.views,
            likes: w.likes,
            comments: w.comments,
            shares: w.shares,
            collects: w.collects,
          },
        });
      }
    }

    interface CandidateMatch {
      scheduleId: string;
      scheduleDay: string;
      platform: string;
      work: PublishedWorkView;
      score: number;
      dayDist: number;
    }

    const candidates: CandidateMatch[] = [];
    for (const sched of this.schedules) {
      const schedEpoch = civilDayToEpochDays(sched.scheduledDay);
      const schedTitle = sched.title.trim().toLowerCase();
      for (const rawPlat of sched.platforms) {
        const platform = normalizeCanonicalPlatform(rawPlat);
        for (const pw of publishedWorks) {
          if (pw.work.brand !== sched.brand || pw.work.platform !== platform) {
            continue;
          }
          const explicitLink =
            Boolean(sched.linkedWorkId) &&
            (sched.linkedWorkId === pw.work.id || sched.linkedWorkId === pw.work.workId);
          const workEpoch = civilDayToEpochDays(pw.day);
          const dayDist =
            schedEpoch !== null && workEpoch !== null
              ? Math.abs(workEpoch - schedEpoch)
              : 999;
          if (!explicitLink && dayDist > 1) {
            continue;
          }
          const workTitle = pw.work.title.trim().toLowerCase();
          const exactTitle = schedTitle.length > 0 && schedTitle === workTitle;
          const substrTitle =
            schedTitle.length > 0 &&
            (workTitle.includes(schedTitle) || schedTitle.includes(workTitle));
          const score =
            (explicitLink ? 10 : 0) +
            (exactTitle ? 3 : substrTitle ? 2 : 0) +
            (dayDist === 0 ? 1 : 0);
          candidates.push({
            scheduleId: sched.id,
            scheduleDay: sched.scheduledDay,
            platform,
            work: pw.work,
            score,
            dayDist,
          });
        }
      }
    }

    candidates.sort(
      (a, b) =>
        b.score - a.score ||
        a.dayDist - b.dayDist ||
        a.scheduleDay.localeCompare(b.scheduleDay) ||
        a.scheduleId.localeCompare(b.scheduleId) ||
        a.work.id.localeCompare(b.work.id),
    );

    const matchedSlotKeys = new Set<string>();
    const matchedWorkKeys = new Set<string>();
    const reconciled: Record<string, Record<string, PublishedWorkView>> = {};

    for (const cand of candidates) {
      const slotKey = `${cand.scheduleId}::${cand.platform}`;
      const workKey = `${cand.work.accountId}::${cand.work.id}`;
      if (matchedSlotKeys.has(slotKey) || matchedWorkKeys.has(workKey)) {
        continue;
      }
      matchedSlotKeys.add(slotKey);
      matchedWorkKeys.add(workKey);
      if (!reconciled[cand.scheduleId]) {
        reconciled[cand.scheduleId] = {};
      }
      reconciled[cand.scheduleId][cand.platform] = deepClone(cand.work);
    }

    const calendarEntries: CalendarScheduleEntry[] = [];
    for (const sched of this.schedules) {
      for (const rawPlat of sched.platforms) {
        const platform = normalizeCanonicalPlatform(rawPlat);
        const slotKey = `${sched.id}::${platform}`;
        if (matchedSlotKeys.has(slotKey)) {
          continue;
        }
        calendarEntries.push({
          day: sched.scheduledDay,
          accountId: null,
          brand: sched.brand,
          platform,
          title: sched.title,
          state: 'scheduled',
          scheduleId: sched.id,
        });
      }
    }

    return { reconciled, calendarEntries };
  }

  public buildWorkspaceSnapshot(): WorkspaceSnapshotDto {
    return {
      startupStatus: { ...this.startupStatus },
      revision: this.revision,
      stateHash: `sha256:mock-${String(this.revision).padStart(8, '0')}`,
      updatedAt: new Date().toISOString(),
      stateId: this.stateId,
      lastPersistWarning: null,
      statusMessage: 'Web 预览内存工作区已就绪',
      safeDataDir: '/mock/inchwise-preview',
      isIsolatedRoot: true,
      accounts: deepClone(this.accounts),
      platformBindings: deepClone(this.bindings),
      accountSnapshots: deepClone(this.snapshots),
      accountCsvMappings: deepClone(this.csvMappings),
      followerWorks: deepClone(this.followerWorks),
      followerWorksLists: {},
      worksFetchedDays: { ...this.worksFetchedDays },
      workGrowthHistory: deepClone(this.workGrowthHistory),
      workReviews: deepClone(this.workReviews),
      benchmarkAccounts: deepClone(this.benchmarkAccounts),
      benchmarkSnapshots: deepClone(this.benchmarkSnapshots),
      benchmarkWorks: deepClone(this.benchmarkWorks),
      benchmarkVideos: deepClone(this.benchmarkVideos),
      publishSchedules: deepClone(this.schedules),
      reconciledSchedules: this.buildReconciledSchedules(),
      credentialsStatus: this.buildCredentialsStatus(),
      schedulerStatus: { ...this.schedulerStatus },
    };
  }

  async listen<T = unknown>(
    event: string,
    handler: MockEventHandler<T>,
  ): Promise<MockUnlistenFn> {
    let set = this.listeners.get(event);
    if (!set) {
      set = new Set();
      this.listeners.set(event, set);
    }
    const wrapped = handler as MockEventHandler<unknown>;
    set.add(wrapped);
    return () => {
      set?.delete(wrapped);
    };
  }

  private assertGatewayConfigured(): GatewaySource {
    if (this.dataSource === 'monid' && this.monidKey) return 'monid';
    if (this.dataSource === 'tikHub' && this.tikhubKey) return 'tikHub';
    if (this.monidKey) return 'monid';
    if (this.tikhubKey) return 'tikHub';
    throw new Error('请先在设置或引导向导中配置 Monid 或 TikHub API 密钥。');
  }

  private performAccountRefresh(
    account: AccountDto,
    mode: RefreshMode = 'smart',
  ): RefreshAccountResultDto {
    const binding = this.bindings[account.id];
    if (!binding) {
      throw new Error('该账号尚未绑定平台 ID，请先绑定。');
    }
    const platform = normalizeCanonicalPlatform(account.platform);
    if (!API_SUPPORTED_PLATFORMS.has(platform)) {
      throw new Error(`${platform} 暂不支持数据网关自动刷新，请使用浏览器助手或手动录入。`);
    }
    const source = this.assertGatewayConfigured();

    const today = todayLocalDay();
    const nowIso = new Date().toISOString();
    const alreadyFetchedToday = this.worksFetchedDays[account.id] === today;
    const shouldFetchWorks =
      mode === 'forceWithWorks' || (mode === 'smart' && !alreadyFetchedToday);
    const skippedWorksToday = mode === 'smart' && alreadyFetchedToday;

    this.emit(TAURI_EVENTS.REFRESH_PROGRESS, {
      accountId: account.id,
      stage: 'profile',
      message: '正在读取账号资料与粉丝数…',
      done: 1,
      total: shouldFetchWorks ? 4 : 2,
    });

    if (shouldFetchWorks) {
      this.emit(TAURI_EVENTS.REFRESH_PROGRESS, {
        accountId: account.id,
        stage: 'works',
        message: '正在拉取近期作品列表…',
        done: 2,
        total: 4,
      });
      this.emit(TAURI_EVENTS.REFRESH_PROGRESS, {
        accountId: account.id,
        stage: 'covers',
        message: '正在缓存作品封面…',
        done: 3,
        total: 4,
      });

      const existingWorks = this.followerWorks[account.id] ?? [];
      const sampleWork: FollowerWorkDto = {
        id: `work-${account.id}-1`,
        title: `${account.displayName} 最新内容复盘`,
        url: account.url || `https://example.com/${account.id}/work/1`,
        publishedAt: `${today}T08:30:00Z`,
        fetchedAt: nowIso,
        views: NO_PUBLIC_VIEWS_PLATFORMS.has(platform) ? null : 18500,
        likes: 640,
        comments: 48,
        shares: 32,
        collects: 120,
        previousValues: null,
        pageIndex: 0,
        coverUrl: existingWorks[0]?.coverUrl ?? null,
      };

      if (existingWorks.length === 0) {
        this.followerWorks[account.id] = [sampleWork];
      }
      this.worksFetchedDays[account.id] = today;
    }

    let followers: number | null = null;
    let warning: string | null = null;
    if (platform === '视频号') {
      warning = shouldFetchWorks
        ? '视频号公开主页隐藏粉丝数，作品列表仍继续更新。'
        : '视频号公开主页隐藏粉丝数，可通过「用登录账号拉取」同步粉丝数。';
    } else {
      const prevLatest = this.snapshots
        .filter((s) => s.accountId === account.id && s.status === 'active')
        .sort((a, b) => b.date.localeCompare(a.date))[0];
      followers = prevLatest ? prevLatest.followers + 120 : 12800;
      const snap: AccountSnapshotDto = {
        id: this.nextId('snap'),
        accountId: account.id,
        date: today,
        followers,
        views: prevLatest?.views ?? null,
        likes: prevLatest?.likes ?? null,
        works: (this.followerWorks[account.id] ?? []).length,
        source: `gateway:${source}`,
        capturedAt: nowIso,
        status: 'active',
        submittedBy: source,
        submittedAt: nowIso,
        decidedAt: nowIso,
        previousValuesNote: '',
      };
      this.upsertActiveSnapshot(snap);
    }

    this.emit(TAURI_EVENTS.REFRESH_PROGRESS, {
      accountId: account.id,
      stage: 'done',
      message: '数据刷新完成',
      done: shouldFetchWorks ? 4 : 2,
      total: shouldFetchWorks ? 4 : 2,
    });

    return {
      accountId: account.id,
      followers,
      worksKept: (this.followerWorks[account.id] ?? []).length,
      warning,
      source,
      worksFetched: shouldFetchWorks,
      skippedWorksToday,
    };
  }

  async invoke(cmd: string, args: Record<string, unknown> = {}): Promise<unknown> {
    switch (cmd) {
      case 'ping':
        return 'pong';
      case 'app_info':
        return {
          name: 'Inchwise',
          version: '1.0.0',
          platform: 'web-preview',
          arch: 'x86_64',
          rootDir: '/mock/inchwise-preview',
          isIsolatedRoot: true,
          stateSchemaVersion: 2,
        } satisfies AppInfo;
      case 'workspace_startup_status':
        return { ...this.startupStatus };
      case 'get_workspace_snapshot':
        return this.buildWorkspaceSnapshot();
      case 'list_backups':
        return [...this.backups];
      case 'create_backup': {
        const fileName = `state-manual-${this.revision}-${this.idSeq++}.json`;
        const payload: BackupSnapshotPayload = {
          accounts: deepClone(this.accounts),
          bindings: deepClone(this.bindings),
          snapshots: deepClone(this.snapshots),
          csvMappings: deepClone(this.csvMappings),
          followerWorks: deepClone(this.followerWorks),
          worksFetchedDays: deepClone(this.worksFetchedDays),
          workReviews: deepClone(this.workReviews),
          benchmarkAccounts: deepClone(this.benchmarkAccounts),
          benchmarkVideos: deepClone(this.benchmarkVideos),
          schedules: deepClone(this.schedules),
        };
        this.backupStates.set(fileName, payload);
        const created: BackupInfo = {
          fileName,
          sizeBytes: 4096 + this.accounts.length * 128 + this.snapshots.length * 64,
        };
        this.backups = [created, ...this.backups];
        return created;
      }
      case 'restore_backup': {
        const fileName = String(args.fileName ?? '');
        if (!this.backups.some((b) => b.fileName === fileName)) {
          throw new Error(`备份文件不存在: ${fileName}`);
        }
        const saved = this.backupStates.get(fileName);
        if (saved) {
          this.accounts = deepClone(saved.accounts);
          this.bindings = deepClone(saved.bindings);
          this.snapshots = deepClone(saved.snapshots);
          this.csvMappings = deepClone(saved.csvMappings);
          this.followerWorks = deepClone(saved.followerWorks);
          this.worksFetchedDays = deepClone(saved.worksFetchedDays ?? {});
          this.workReviews = deepClone(saved.workReviews);
          this.benchmarkAccounts = deepClone(saved.benchmarkAccounts);
          this.benchmarkVideos = deepClone(saved.benchmarkVideos);
          this.schedules = deepClone(saved.schedules);
          this.lastDeletedTombstone = null;
        } else {
          this.worksFetchedDays = {};
        }
        this.bumpRevision('restore_backup');
        return {
          message: `已从备份 ${fileName} 恢复`,
          snapshot: this.buildWorkspaceSnapshot(),
        } satisfies RestoreBackupResult;
      }
      case 'get_safe_data_dir':
        return {
          rootDir: '/mock/inchwise-preview',
          backupsDir: '/mock/inchwise-preview/backups',
          isIsolatedRoot: true,
        } satisfies SafeDataDirDto;

      case 'create_account': {
        const input = args.input as CreateAccountInput;
        const brand = input.brand.trim();
        const platform = normalizeCanonicalPlatform(input.platform);
        const displayName = input.displayName.trim();
        if (!brand || !platform || !displayName) {
          throw new Error('品牌、平台与显示名称均不能为空。');
        }
        const id = this.nextId('acc');
        const account: AccountDto = {
          id,
          brand,
          platform,
          displayName,
          url: input.url?.trim() ?? '',
          enabled: true,
          notes: input.notes?.trim() ?? '',
          avatarUrl: null,
        };
        this.accounts.push(account);
        if (input.followerBindingId && input.followerBindingId.trim()) {
          this.bindings[id] = {
            id: input.followerBindingId.trim(),
            platform: account.platform,
          };
        }
        this.bumpRevision('create_account');
        return { ...account };
      }
      case 'update_account': {
        const input = args.input as UpdateAccountInput;
        const found = this.accounts.find((a) => a.id === input.id);
        if (!found) throw new Error(`账号不存在: ${input.id}`);
        if (input.brand != null) {
          const clean = input.brand.trim();
          if (!clean) throw new Error('品牌名称不能为空。');
          found.brand = clean;
        }
        if (input.platform != null) {
          const clean = normalizeCanonicalPlatform(input.platform);
          if (!clean) throw new Error('平台名称不能为空。');
          if (found.platform !== clean) {
            delete this.worksFetchedDays[input.id];
          }
          found.platform = clean;
        }
        if (input.displayName != null) {
          const clean = input.displayName.trim();
          if (!clean) throw new Error('账号显示名称不能为空。');
          found.displayName = clean;
        }
        if (input.url != null) found.url = input.url.trim();
        if (input.notes != null) found.notes = input.notes;
        if (input.enabled != null) found.enabled = input.enabled;
        this.bumpRevision('update_account');
        return { ...found };
      }
      case 'set_account_enabled': {
        const id = String(args.id ?? '');
        const enabled = Boolean(args.enabled);
        const found = this.accounts.find((a) => a.id === id);
        if (!found) throw new Error(`账号不存在: ${id}`);
        found.enabled = enabled;
        this.bumpRevision('set_account_enabled');
        return { ...found };
      }
      case 'rename_brand': {
        const from = String(args.from ?? '').trim();
        const to = String(args.to ?? '').trim();
        if (!from || !to || from === to) {
          throw new Error('品牌名无效或未变更。');
        }
        const hasSource = this.accounts.some((a) => a.brand === from);
        if (!hasSource) {
          throw new Error('找不到原品牌。');
        }
        const hasConflict = this.accounts.some((a) => a.brand === to);
        if (hasConflict) {
          throw new Error('目标品牌名称已存在。');
        }
        for (const acc of this.accounts) {
          if (acc.brand === from) acc.brand = to;
        }
        this.bumpRevision('rename_brand');
        return this.accounts.map((a) => ({ ...a }));
      }
      case 'delete_account': {
        const id = String(args.id ?? '');
        const idx = this.accounts.findIndex((a) => a.id === id);
        if (idx === -1) throw new Error(`账号不存在: ${id}`);
        const [removed] = this.accounts.splice(idx, 1);
        const binding = this.bindings[id];
        delete this.bindings[id];
        const removedSnapshots = this.snapshots.filter((s) => s.accountId === id);
        this.snapshots = this.snapshots.filter((s) => s.accountId !== id);
        const removedWorks = this.followerWorks[id] ?? [];
        delete this.followerWorks[id];
        const removedWorksFetchedDay = this.worksFetchedDays[id];
        delete this.worksFetchedDays[id];

        const undoId = this.nextId('undo');
        this.lastDeletedTombstone = {
          undoId,
          stateId: this.stateId,
          account: removed,
          binding,
          snapshots: removedSnapshots,
          works: removedWorks,
          worksFetchedDay: removedWorksFetchedDay,
        };
        this.bumpRevision('delete_account');
        return { undoId, displayName: removed.displayName } satisfies DeleteAccountResult;
      }
      case 'undo_delete_account': {
        const tombstone = this.lastDeletedTombstone;
        if (!tombstone) {
          throw new Error('没有可撤销的删除操作。');
        }
        const requestedId = args.undoId ? String(args.undoId) : null;
        if (requestedId && requestedId !== tombstone.undoId) {
          throw new Error('撤销编号已过期或不匹配。');
        }
        if (tombstone.stateId !== this.stateId) {
          throw new Error('工作台已切换或重置，无法撤销删除账号。');
        }
        if (this.accounts.some((a) => a.id === tombstone.account.id)) {
          throw new Error('目标账号 ID 已被占用，无法撤销。');
        }
        this.lastDeletedTombstone = null;
        this.accounts.push(tombstone.account);
        if (tombstone.binding) {
          this.bindings[tombstone.account.id] = tombstone.binding;
        }
        this.snapshots.push(...tombstone.snapshots);
        if (tombstone.works.length > 0) {
          this.followerWorks[tombstone.account.id] = tombstone.works;
        }
        if (tombstone.worksFetchedDay) {
          this.worksFetchedDays[tombstone.account.id] = tombstone.worksFetchedDay;
        }
        this.bumpRevision('undo_delete_account');
        return { restoredAccountId: tombstone.account.id } satisfies UndoDeleteResult;
      }
      case 'bind_account': {
        const input = args.input as BindAccountInput;
        const found = this.accounts.find((a) => a.id === input.id);
        if (!found) throw new Error(`账号不存在: ${input.id}`);
        const remoteId = (input.remoteId ?? '').trim();
        const platform = normalizeCanonicalPlatform(input.platform ?? '');
        if (!remoteId || !platform) {
          throw new Error('绑定平台与远端 ID 不能为空。');
        }
        found.platform = platform;
        this.bindings[input.id] = { id: remoteId, platform };
        delete this.worksFetchedDays[input.id];
        if (input.displayName && input.displayName.trim()) {
          found.displayName = input.displayName.trim();
        }
        if (input.url != null) found.url = input.url.trim();
        this.bumpRevision('bind_account');
        return { ...found };
      }
      case 'unbind_account': {
        const id = String(args.id ?? '');
        const hadBinding = Boolean(this.bindings[id]);
        const hadWorksDay = Object.prototype.hasOwnProperty.call(this.worksFetchedDays, id);
        if (!hadBinding && !hadWorksDay) {
          return false;
        }
        delete this.bindings[id];
        delete this.worksFetchedDays[id];
        this.bumpRevision('unbind_account');
        return hadBinding;
      }

      case 'parse_chinese_number':
        return parseChineseInt(
          String(args.raw ?? ''),
          args.fieldName ? String(args.fieldName) : '数字',
        );
      case 'normalize_civil_date':
        return normalizeDay(String(args.raw ?? ''));
      case 'record_account_snapshot': {
        const input = args.input as RecordSnapshotInput;
        if (!this.accounts.some((a) => a.id === input.accountId)) {
          throw new Error(`账号不存在: ${input.accountId}`);
        }
        const date = normalizeDay(input.date);
        const followers =
          input.followers != null
            ? input.followers
            : input.followersRaw != null
              ? parseChineseInt(input.followersRaw, '粉丝数')
              : 0;
        if (followers < 0) {
          throw new Error('粉丝数不能为负数');
        }
        const views =
          input.views !== undefined && input.views !== null
            ? input.views
            : input.viewsRaw && input.viewsRaw.trim()
              ? parseChineseInt(input.viewsRaw, '播放量')
              : null;
        const likes =
          input.likes !== undefined && input.likes !== null
            ? input.likes
            : input.likesRaw && input.likesRaw.trim()
              ? parseChineseInt(input.likesRaw, '获赞数')
              : null;
        const works =
          input.works !== undefined && input.works !== null
            ? input.works
            : input.worksRaw && input.worksRaw.trim()
              ? parseChineseInt(input.worksRaw, '作品数')
              : null;

        const source = input.source?.trim() || 'manual';
        const capturedAt = input.capturedAt ?? new Date().toISOString();
        const status =
          input.statusOverride ?? (source.startsWith('agent:') ? 'pending' : 'active');

        const existingActive = this.snapshots.find(
          (s) => s.accountId === input.accountId && s.date === date && s.status === 'active',
        );

        // statusGuardingZero: non-manual 0-follower overwrite guard
        if (
          status === 'active' &&
          followers === 0 &&
          existingActive &&
          existingActive.followers > 0 &&
          source !== 'manual'
        ) {
          return {
            snapshot: { ...existingActive },
            keptExisting: true,
            conflictPending: false,
          } satisfies RecordSnapshotResultDto;
        }

        const nowIso = new Date().toISOString();
        const snap: AccountSnapshotDto = {
          id: this.nextId('snap'),
          accountId: input.accountId,
          date,
          followers,
          views,
          likes,
          works,
          source,
          capturedAt,
          status,
          submittedBy: source.startsWith('agent:') ? source : 'manual',
          submittedAt: nowIso,
          decidedAt: status === 'active' ? nowIso : '',
          previousValuesNote: '',
        };

        if (status === 'active') {
          this.upsertActiveSnapshot(snap);
        } else {
          this.snapshots.push(snap);
        }
        this.bumpRevision('record_account_snapshot');
        return {
          snapshot: { ...snap },
          keptExisting: false,
          conflictPending: snap.status === 'pending',
        } satisfies RecordSnapshotResultDto;
      }
      case 'delete_account_snapshot': {
        const id = String(args.id ?? '');
        const before = this.snapshots.length;
        this.snapshots = this.snapshots.filter((s) => s.id !== id);
        if (this.snapshots.length === before) {
          return false;
        }
        this.bumpRevision('delete_account_snapshot');
        return true;
      }
      case 'list_pending_snapshots': {
        const accountId = args.accountId ? String(args.accountId) : null;
        return this.snapshots
          .filter((s) => s.status === 'pending' && (!accountId || s.accountId === accountId))
          .map(
            (snapshot): PendingSnapshotDto => ({
              snapshot: { ...snapshot },
              newerActiveConflict: this.findNewerActiveConflict(snapshot),
            }),
          );
      }
      case 'approve_pending_snapshot': {
        const id = String(args.id ?? '');
        const force = Boolean(args.force);
        const snap = this.snapshots.find((s) => s.id === id);
        if (!snap) throw new Error(`找不到待审快照: ${id}`);
        if (snap.status !== 'pending') {
          throw new Error('该快照已不是待审状态。');
        }
        const nowIso = new Date().toISOString();
        snap.decidedAt = nowIso;

        const newerActive = !force ? this.findNewerActiveConflict(snap) : null;
        if (newerActive) {
          snap.status = 'rejected';
          const note =
            newerActive.followers === snap.followers
              ? `没有采用：这一天已有同样的数，而且更新（${newerActive.source}）`
              : `没有采用：这一天已有更新的数据（${newerActive.followers}，${newerActive.source}）`;
          snap.previousValuesNote = appendNote(snap.previousValuesNote, note);
          this.bumpRevision('approve_pending_snapshot');
          return { ...snap };
        }

        snap.status = 'active';
        this.upsertActiveSnapshot(snap);
        this.bumpRevision('approve_pending_snapshot');
        return { ...snap };
      }
      case 'reject_pending_snapshot': {
        const id = String(args.id ?? '');
        const reason = args.reason ? String(args.reason).trim() : '';
        const snap = this.snapshots.find((s) => s.id === id);
        if (!snap) throw new Error(`找不到待审快照: ${id}`);
        if (snap.status !== 'pending') {
          throw new Error('该快照已不是待审状态。');
        }
        snap.status = 'rejected';
        snap.decidedAt = new Date().toISOString();
        if (reason) {
          snap.previousValuesNote = appendNote(snap.previousValuesNote, `rejected: ${reason}`);
        }
        this.bumpRevision('reject_pending_snapshot');
        return { ...snap };
      }
      case 'scan_agent_inbox': {
        const batch = this.queuedInboxBatches.shift();
        if (!batch) {
          return {
            importedCount: 0,
            rejectedFiles: [],
            processedFiles: [],
          } satisfies AgentInboxScanReport;
        }
        const nowIso = new Date().toISOString();
        let importedCount = 0;
        for (const item of batch.items) {
          if (!this.accounts.some((a) => a.id === item.accountId)) {
            continue;
          }
          const date = normalizeDay(item.date);
          this.snapshots.push({
            id: this.nextId('snap'),
            accountId: item.accountId,
            date,
            followers: item.followers,
            views: item.views ?? null,
            likes: item.likes ?? null,
            works: item.works ?? null,
            source: item.source ?? 'agent:inbox',
            capturedAt: item.capturedAt ?? nowIso,
            status: 'pending',
            submittedBy: item.submittedBy ?? 'agent',
            submittedAt: nowIso,
            decidedAt: '',
            previousValuesNote: '',
          });
          importedCount += 1;
        }
        if (importedCount > 0) {
          this.bumpRevision('scan_agent_inbox');
        }
        return {
          importedCount,
          rejectedFiles: batch.rejectedFiles,
          processedFiles: batch.processedFiles,
        } satisfies AgentInboxScanReport;
      }
      case 'save_csv_mapping': {
        const mapping = args.input as AccountCsvMappingDto;
        this.csvMappings = [
          ...this.csvMappings.filter(
            (m) => !(m.name === mapping.name && m.platform === mapping.platform),
          ),
          { ...mapping },
        ];
        this.bumpRevision('save_csv_mapping');
        return { ...mapping };
      }
      case 'preview_csv_import': {
        const input = args.input as PreviewCsvInput;
        const rows = parseDelimitedTable(input.csvText);
        if (rows.length === 0) {
          throw new Error('CSV 表头不能为空。');
        }
        const headers = rows[0];
        if (headers.some((h) => !h.trim())) {
          throw new Error('CSV 表头存在空列名。');
        }
        const headerSet = new Set<string>();
        for (const h of headers) {
          if (headerSet.has(h)) {
            throw new Error(`CSV 表头存在重复列名: ${h}`);
          }
          headerSet.add(h);
        }

        const dateCol = input.mapping.dateColumn.trim();
        const followersCol = input.mapping.followersColumn.trim();
        if (!dateCol || !followersCol) {
          throw new Error('请先指定日期列与粉丝数列。');
        }

        const chosenColumns = [
          dateCol,
          followersCol,
          input.mapping.viewsColumn?.trim() ?? '',
          input.mapping.likesColumn?.trim() ?? '',
          input.mapping.worksColumn?.trim() ?? '',
        ].filter(Boolean);
        if (new Set(chosenColumns).size !== chosenColumns.length) {
          throw new Error('不能把多个字段映射到同一列。');
        }

        const dateIdx = headers.indexOf(dateCol);
        const followersIdx = headers.indexOf(followersCol);
        if (dateIdx === -1) {
          throw new Error(`找不到日期列: ${dateCol}`);
        }
        if (followersIdx === -1) {
          throw new Error(`找不到粉丝数列: ${followersCol}`);
        }
        const viewsCol = input.mapping.viewsColumn?.trim();
        const likesCol = input.mapping.likesColumn?.trim();
        const worksCol = input.mapping.worksColumn?.trim();
        const viewsIdx = viewsCol ? headers.indexOf(viewsCol) : -1;
        const likesIdx = likesCol ? headers.indexOf(likesCol) : -1;
        const worksIdx = worksCol ? headers.indexOf(worksCol) : -1;
        if (viewsCol && viewsIdx === -1) throw new Error(`找不到播放列: ${viewsCol}`);
        if (likesCol && likesIdx === -1) throw new Error(`找不到获赞列: ${likesCol}`);
        if (worksCol && worksIdx === -1) throw new Error(`找不到作品数列: ${worksCol}`);

        const validRows: CsvImportPreview['validRows'] = [];
        const invalidRows: CsvImportPreview['invalidRows'] = [];
        const seenDates = new Set<string>();

        for (let i = 1; i < rows.length; i++) {
          const cols = rows[i];
          try {
            const date = normalizeDay(cols[dateIdx] ?? '');
            const followers = parseChineseInt(cols[followersIdx] ?? '', '粉丝数');
            const views =
              viewsIdx >= 0 && (cols[viewsIdx] ?? '').trim()
                ? parseChineseInt(cols[viewsIdx], '播放量')
                : null;
            const likes =
              likesIdx >= 0 && (cols[likesIdx] ?? '').trim()
                ? parseChineseInt(cols[likesIdx], '获赞数')
                : null;
            const works =
              worksIdx >= 0 && (cols[worksIdx] ?? '').trim()
                ? parseChineseInt(cols[worksIdx], '作品数')
                : null;
            const willOverwrite =
              seenDates.has(date) ||
              this.snapshots.some(
                (s) =>
                  s.accountId === input.accountId &&
                  s.date === date &&
                  s.status === 'active',
              );
            seenDates.add(date);
            validRows.push({
              lineNumber: i + 1,
              date,
              followers,
              views,
              likes,
              works,
              willOverwrite,
            });
          } catch (err) {
            invalidRows.push({
              lineNumber: i + 1,
              reason: err instanceof Error ? err.message : String(err),
              rawSummary: cols.join(', '),
            });
          }
        }
        return {
          headers,
          validRows,
          invalidRows,
          willInsertCount: validRows.filter((r) => !r.willOverwrite).length,
          willOverwriteCount: validRows.filter((r) => r.willOverwrite).length,
        } satisfies CsvImportPreview;
      }
      case 'commit_csv_import': {
        const input = args.input as CommitCsvInput;
        if (!this.accounts.some((a) => a.id === input.accountId)) {
          throw new Error(`账号不存在: ${input.accountId}`);
        }
        const preview = (await this.invoke('preview_csv_import', {
          input: {
            csvText: input.csvText,
            accountId: input.accountId,
            mapping: input.mapping,
          },
        })) as CsvImportPreview;
        if (preview.validRows.length === 0) {
          throw new Error('没有可导入的有效数据行。');
        }
        const nowIso = new Date().toISOString();
        const status = input.statusOverride ?? 'active';
        for (const row of preview.validRows) {
          const snap: AccountSnapshotDto = {
            id: this.nextId('snap'),
            accountId: input.accountId,
            date: row.date,
            followers: row.followers,
            views: row.views,
            likes: row.likes,
            works: row.works,
            source: input.sourceOverride ?? `csv:${input.fileName}`,
            capturedAt: nowIso,
            status,
            submittedBy: 'csv',
            submittedAt: nowIso,
            decidedAt: nowIso,
            previousValuesNote: '',
          };
          if (status === 'active') {
            this.upsertActiveSnapshot(snap);
          } else {
            this.snapshots.push(snap);
          }
        }
        this.bumpRevision('commit_csv_import');
        return { importedCount: preview.validRows.length } satisfies CommitCsvResult;
      }

      case 'save_work_review': {
        const input = args.input as SaveWorkReviewInput;
        const cleanPath =
          input.localVideoPath && input.localVideoPath.trim()
            ? input.localVideoPath.trim()
            : null;
        const shortcomings = input.shortcomings ?? '';
        const improvements = input.improvements ?? '';
        const isEmpty = !cleanPath && !shortcomings.trim() && !improvements.trim();
        const colonIdx = input.workId.indexOf(':');
        const legacyRawId = colonIdx >= 0 ? input.workId.slice(colonIdx + 1) : '';
        const existing = this.workReviews[input.workId];

        if (isEmpty) {
          let changed = false;
          if (existing) {
            delete this.workReviews[input.workId];
            changed = true;
          }
          if (legacyRawId && this.workReviews[legacyRawId]) {
            delete this.workReviews[legacyRawId];
            changed = true;
          }
          if (changed) {
            this.bumpRevision('save_work_review');
          }
          return null;
        }

        if (
          existing &&
          (existing.localVideoPath ?? null) === cleanPath &&
          existing.shortcomings === shortcomings &&
          existing.improvements === improvements
        ) {
          return deepClone(existing);
        }

        const hasShort = Boolean(shortcomings.trim());
        const hasImp = Boolean(improvements.trim());
        const note: WorkReviewNoteDto = {
          localVideoPath: cleanPath,
          shortcomings,
          improvements,
          updatedAt: new Date().toISOString(),
          checklist: {
            step1Compare: 'done',
            step2Watch: cleanPath ? 'done' : 'todo',
            step3Notes: hasShort && hasImp ? 'done' : hasShort || hasImp ? 'partial' : 'todo',
          },
        };
        this.workReviews[input.workId] = note;
        this.bumpRevision('save_work_review');
        return deepClone(note);
      }
      case 'load_work_comments': {
        const key = `${String(args.accountId)}::${String(args.workId)}`;
        const file = this.workComments.get(key) ?? null;
        return {
          file,
          insights: file ? buildLocalInsights(file) : null,
        } satisfies WorkCommentsResultDto;
      }
      case 'save_work_comments': {
        const file = args.file as WorkCommentFile;
        const key = `${file.accountId}::${file.workId}`;
        this.workComments.set(key, file);
        return {
          file,
          insights: buildLocalInsights(file),
        } satisfies WorkCommentsResultDto;
      }
      case 'get_work_growth_history': {
        const accountId = String(args.accountId ?? '');
        const workId = args.workId ? String(args.workId) : null;
        const byWork = this.workGrowthHistory[accountId] ?? {};
        if (workId) {
          return (
            byWork[workId] ? { [workId]: deepClone(byWork[workId]) } : {}
          ) satisfies Record<string, WorkGrowthSampleDto[]>;
        }
        return deepClone(byWork) satisfies Record<string, WorkGrowthSampleDto[]>;
      }

      case 'create_publish_schedule': {
        const input = args.input as CreatePublishScheduleInput;
        const title = (input.title ?? '').trim();
        const brand = (input.brand ?? '').trim();
        const platforms = Array.from(
          new Set(
            (input.platforms ?? [])
              .map((p) => normalizeCanonicalPlatform(p))
              .filter(Boolean),
          ),
        );
        if (!title) throw new Error('排期标题不能为空。');
        if (!brand) throw new Error('排期品牌不能为空。');
        if (platforms.length === 0) throw new Error('至少选择一个发布平台。');

        const now = new Date().toISOString();
        const item: PublishScheduleDto = {
          id: this.nextId('sched'),
          title,
          brand,
          platforms,
          scheduledDay: normalizeDay(input.scheduledDay),
          status: normalizeScheduleStatus(input.status),
          notes: input.notes ?? '',
          benchmarkVideoId:
            input.benchmarkVideoId && input.benchmarkVideoId.trim()
              ? input.benchmarkVideoId.trim()
              : null,
          linkedWorkId:
            input.linkedWorkId && input.linkedWorkId.trim()
              ? input.linkedWorkId.trim()
              : null,
          createdAt: now,
          updatedAt: now,
        };
        this.schedules.push(item);
        this.bumpRevision('create_publish_schedule');
        return deepClone(item);
      }
      case 'update_publish_schedule': {
        const input = args.input as UpdatePublishScheduleInput;
        const item = this.schedules.find((s) => s.id === input.id);
        if (!item) throw new Error(`排期不存在: ${input.id}`);
        if (input.title != null) {
          const clean = input.title.trim();
          if (!clean) throw new Error('排期标题不能为空。');
          item.title = clean;
        }
        if (input.brand != null) {
          const clean = input.brand.trim();
          if (!clean) throw new Error('排期品牌不能为空。');
          item.brand = clean;
        }
        if (input.platforms != null) {
          const plats = Array.from(
            new Set(
              input.platforms.map((p) => normalizeCanonicalPlatform(p)).filter(Boolean),
            ),
          );
          if (plats.length === 0) throw new Error('至少选择一个发布平台。');
          item.platforms = plats;
        }
        if (input.scheduledDay != null) item.scheduledDay = normalizeDay(input.scheduledDay);
        if (input.status != null) item.status = normalizeScheduleStatus(input.status);
        if (input.notes != null) item.notes = input.notes;
        if (input.benchmarkVideoId !== undefined) {
          item.benchmarkVideoId =
            input.benchmarkVideoId && input.benchmarkVideoId.trim()
              ? input.benchmarkVideoId.trim()
              : null;
        }
        if (input.linkedWorkId !== undefined) {
          item.linkedWorkId =
            input.linkedWorkId && input.linkedWorkId.trim() ? input.linkedWorkId.trim() : null;
        }
        item.updatedAt = new Date().toISOString();
        this.bumpRevision('update_publish_schedule');
        return deepClone(item);
      }
      case 'delete_publish_schedule': {
        const id = String(args.id ?? '');
        const before = this.schedules.length;
        this.schedules = this.schedules.filter((s) => s.id !== id);
        if (this.schedules.length === before) {
          return false;
        }
        this.bumpRevision('delete_publish_schedule');
        return true;
      }
      case 'reconcile_publish_schedules':
        return this.buildReconciledSchedules();

      case 'add_benchmark_account': {
        const input = args.input as AddBenchmarkAccountInput;
        const platform = normalizeCanonicalPlatform(input.platform ?? '');
        const binding = (input.binding ?? '').trim();
        const name = (input.name ?? '').trim();
        if (!platform || !binding || !name) {
          throw new Error('平台、博主标识和名称不能为空。');
        }
        if (
          this.benchmarkAccounts.some(
            (b) => normalizeCanonicalPlatform(b.platform) === platform && b.binding === binding,
          )
        ) {
          throw new Error('该对标博主已在列表中。');
        }
        if (this.benchmarkAccounts.length >= 20) {
          throw new Error('对标账号最多 20 个。');
        }
        const item: BenchmarkAccountDto = {
          id: this.nextId('bacc'),
          platform,
          binding,
          name,
          url: input.url?.trim() || null,
          addedAt: new Date().toISOString(),
        };
        this.benchmarkAccounts.push(item);
        this.bumpRevision('add_benchmark_account');
        return deepClone(item);
      }
      case 'remove_benchmark_account': {
        const id = String(args.id ?? '');
        const before = this.benchmarkAccounts.length;
        this.benchmarkAccounts = this.benchmarkAccounts.filter((b) => b.id !== id);
        if (this.benchmarkAccounts.length === before) {
          return false;
        }
        delete this.benchmarkSnapshots[id];
        delete this.benchmarkWorks[id];
        this.bumpRevision('remove_benchmark_account');
        return true;
      }
      case 'add_benchmark_video': {
        const input = args.input as AddBenchmarkVideoInput;
        const platform = normalizeCanonicalPlatform(input.platform ?? '');
        const sourceUrl = (input.sourceUrl ?? '').trim();
        const canonicalId = input.canonicalId?.trim() || null;
        if (!platform || !sourceUrl) {
          throw new Error('平台和视频链接不能为空。');
        }
        const existing = this.benchmarkVideos.find(
          (v) =>
            v.sourceUrl === sourceUrl ||
            (canonicalId !== null &&
              normalizeCanonicalPlatform(v.platform) === platform &&
              v.canonicalId === canonicalId),
        );
        if (existing) {
          if ((!existing.title || existing.title === '未命名对标视频') && input.title?.trim()) {
            existing.title = input.title.trim();
          }
          if (!existing.author && input.author?.trim()) {
            existing.author = input.author.trim();
          }
          if (!existing.summaryText && input.summaryText?.trim()) {
            existing.summaryText = input.summaryText.trim();
          }
          if (existing.views == null && input.views != null) existing.views = input.views;
          if (existing.likes == null && input.likes != null) existing.likes = input.likes;
          if (existing.comments == null && input.comments != null) existing.comments = input.comments;
          if (existing.shares == null && input.shares != null) existing.shares = input.shares;
          if (existing.collects == null && input.collects != null) existing.collects = input.collects;
          if (!existing.sourceBenchmarkAccountId && input.sourceBenchmarkAccountId) {
            existing.sourceBenchmarkAccountId = input.sourceBenchmarkAccountId;
          }
          existing.updatedAt = new Date().toISOString();
          this.bumpRevision('add_benchmark_video');
          return deepClone(existing);
        }
        if (this.benchmarkVideos.length >= 200) {
          throw new Error('对标视频最多 200 条。');
        }
        const now = new Date().toISOString();
        const item: BenchmarkVideoDto = {
          id: this.nextId('bvid'),
          platform,
          sourceUrl,
          canonicalId,
          author: input.author?.trim() ?? '',
          title: input.title?.trim() || '未命名对标视频',
          summaryText: input.summaryText?.trim() ?? '',
          publishedAt: null,
          views: input.views ?? null,
          likes: input.likes ?? null,
          comments: input.comments ?? null,
          shares: input.shares ?? null,
          collects: input.collects ?? null,
          durationSeconds: null,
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
          sourceBenchmarkAccountId: input.sourceBenchmarkAccountId ?? null,
          addedAt: now,
          updatedAt: now,
        };
        this.benchmarkVideos.push(item);
        this.bumpRevision('add_benchmark_video');
        return deepClone(item);
      }
      case 'update_benchmark_video': {
        const input = args.input as UpdateBenchmarkVideoInput;
        const item = this.benchmarkVideos.find((v) => v.id === input.id);
        if (!item) throw new Error(`对标视频不存在: ${input.id}`);
        if (input.title != null) item.title = input.title;
        if (input.author != null) item.author = input.author;
        if (input.summaryText != null) item.summaryText = input.summaryText;
        if (input.notes != null) item.notes = input.notes;
        if (input.transcript != null) item.transcript = input.transcript;
        if (input.aiBreakdown != null) item.aiBreakdown = input.aiBreakdown;
        item.updatedAt = new Date().toISOString();
        this.bumpRevision('update_benchmark_video');
        return deepClone(item);
      }
      case 'attach_local_benchmark_video': {
        const videoId = String(args.videoId ?? '');
        const sourcePath = String(args.sourcePath ?? '').trim();
        const item = this.benchmarkVideos.find((v) => v.id === videoId);
        if (!item) throw new Error(`对标视频不存在: ${videoId}`);
        if (!sourcePath) throw new Error('请选择或输入本地视频路径。');
        const extMatch = /\.([a-zA-Z0-9]+)$/.exec(sourcePath);
        const ext = extMatch ? extMatch[1].toLowerCase() : 'mp4';
        if (extMatch && !['mp4', 'mov', 'm4v', 'mkv', 'webm'].includes(ext)) {
          throw new Error(`不支持的视频格式 .${ext}，请使用 mp4 / mov / m4v / mkv / webm。`);
        }
        const filename = `${videoId}.${ext}`;
        item.localVideoFilename = filename;
        item.downloadState = 'ready';
        item.downloadError = null;
        item.fileSizeBytes = item.fileSizeBytes ?? 8_500_000;
        item.durationSeconds = item.durationSeconds ?? 75;
        item.playbackUrl = `inchwise-media://localhost/benchmarks/videos/${filename}`;
        item.updatedAt = new Date().toISOString();
        this.bumpRevision('attach_local_benchmark_video');
        return deepClone(item);
      }
      case 'remove_benchmark_video_local_file': {
        const videoId = String(args.videoId ?? '');
        const item = this.benchmarkVideos.find((v) => v.id === videoId);
        if (!item) throw new Error(`对标视频不存在: ${videoId}`);
        item.localVideoFilename = null;
        item.playbackUrl = null;
        item.fileSizeBytes = null;
        item.downloadState = 'pending';
        item.downloadError = null;
        item.updatedAt = new Date().toISOString();
        this.bumpRevision('remove_benchmark_video_local_file');
        return deepClone(item);
      }
      case 'delete_benchmark_video': {
        const videoId = String(args.videoId ?? '');
        const before = this.benchmarkVideos.length;
        this.benchmarkVideos = this.benchmarkVideos.filter((v) => v.id !== videoId);
        if (this.benchmarkVideos.length === before) {
          return false;
        }
        this.bumpRevision('delete_benchmark_video');
        return true;
      }

      case 'search_gateway_users':
      case 'resolve_gateway_account': {
        const platform = normalizeCanonicalPlatform(String(args.platform ?? ''));
        if (!API_SUPPORTED_PLATFORMS.has(platform)) {
          throw new Error(`${platform || '该平台'} 暂不支持数据网关查询，请使用浏览器助手或手工录入。`);
        }
        this.assertGatewayConfigured();
        const query = String(args.keyword ?? args.input ?? '').trim() || '创作者示例';
        return [
          {
            id: `uid-${platform}-${query.slice(0, 12)}`,
            name: query,
            handle: `@${query.replace(/[^a-zA-Z0-9_\u4e00-\u9fa5]/g, '') || 'creator'}`,
            avatarUrl: null,
            followers: platform === '视频号' ? null : 12800,
            profileUrl: `https://example.com/${encodeURIComponent(platform)}/${encodeURIComponent(query)}`,
          },
        ] satisfies GatewayCandidate[];
      }
      case 'refresh_account_data': {
        const accountId = String(args.accountId ?? '');
        const rawMode = args.mode;
        if (
          rawMode != null &&
          rawMode !== 'smart' &&
          rawMode !== 'followersOnly' &&
          rawMode !== 'forceWithWorks'
        ) {
          throw new Error(`无效的刷新模式: ${String(rawMode)}`);
        }
        const mode: RefreshMode = rawMode ?? 'smart';
        const account = this.accounts.find((a) => a.id === accountId);
        if (!account) {
          throw new Error(`账号不存在: ${accountId}`);
        }
        const res = this.performAccountRefresh(account, mode);
        this.bumpRevision('refresh_account_data');
        return res;
      }
      case 'refresh_all_accounts': {
        const rawMode = args.mode;
        if (
          rawMode != null &&
          rawMode !== 'smart' &&
          rawMode !== 'followersOnly' &&
          rawMode !== 'forceWithWorks'
        ) {
          throw new Error(`无效的刷新模式: ${String(rawMode)}`);
        }
        const mode: RefreshMode = rawMode ?? 'smart';
        const eligible = this.accounts.filter((a) => {
          const plat = normalizeCanonicalPlatform(a.platform);
          return a.enabled && Boolean(this.bindings[a.id]) && API_SUPPORTED_PLATFORMS.has(plat);
        });
        const results: RefreshAccountResultDto[] = [];
        const errors: Record<string, string> = {};
        for (const acc of eligible) {
          try {
            results.push(this.performAccountRefresh(acc, mode));
          } catch (err) {
            errors[acc.id] = err instanceof Error ? err.message : String(err);
          }
        }
        if (results.length > 0) {
          this.bumpRevision('refresh_all_accounts');
        }
        return {
          updatedCount: results.length,
          results,
          errors,
        } satisfies RefreshAllAccountsResultDto;
      }
      case 'refresh_benchmarks': {
        this.assertGatewayConfigured();
        const idsArg = Array.isArray(args.benchmarkIds)
          ? (args.benchmarkIds as string[])
          : null;
        const targets = idsArg
          ? this.benchmarkAccounts.filter((b) => idsArg.includes(b.id))
          : [...this.benchmarkAccounts];
        const today = todayLocalDay();
        const weekAgo = addDaysToDay(today, -7);
        const nowIso = new Date().toISOString();
        const total = targets.length;
        let updatedCount = 0;

        targets.forEach((acc, index) => {
          this.emit(TAURI_EVENTS.REFRESH_PROGRESS, {
            accountId: acc.id,
            stage: 'benchmark',
            message: `正在同步对标博主 ${acc.name}…`,
            done: index + 1,
            total,
          });
          const existingSnaps = this.benchmarkSnapshots[acc.id] ?? [];
          const latestFollowers =
            existingSnaps.length > 0
              ? existingSnaps[existingSnaps.length - 1].followers + 860
              : 48200;
          const nextSnaps = [...existingSnaps];
          if (!nextSnaps.some((s) => s.day <= weekAgo)) {
            nextSnaps.unshift({
              day: weekAgo,
              followers: Math.max(0, latestFollowers - 3200),
              at: `${weekAgo}T09:00:00Z`,
            });
          }
          const todayIdx = nextSnaps.findIndex((s) => s.day === today);
          const todaySnap: BenchmarkSnapshotDto = {
            day: today,
            followers: latestFollowers,
            at: nowIso,
          };
          if (todayIdx !== -1) {
            nextSnaps[todayIdx] = todaySnap;
          } else {
            nextSnaps.push(todaySnap);
          }
          nextSnaps.sort((a, b) => a.day.localeCompare(b.day));
          this.benchmarkSnapshots[acc.id] = nextSnaps;

          const existingCache = this.benchmarkWorks[acc.id];
          if (!existingCache || existingCache.works.length === 0) {
            const plat = normalizeCanonicalPlatform(acc.platform);
            const hideViews = NO_PUBLIC_VIEWS_PLATFORMS.has(plat);
            this.benchmarkWorks[acc.id] = {
              fetchedAt: nowIso,
              works: [1, 2, 3].map((n) => ({
                id: `${acc.id}-w-${n}`,
                title: `${acc.name} 高互动代表作 #${n}`,
                url: `https://example.com/${acc.id}/work/${n}`,
                publishedAt: `${addDaysToDay(today, -n * 2)}T10:00:00Z`,
                fetchedAt: nowIso,
                views: hideViews ? null : 42000 + n * 15000,
                likes: 1800 + n * 420,
                comments: 140 + n * 35,
                shares: 88 + n * 20,
                collects: 360 + n * 90,
                previousValues: null,
                pageIndex: 0,
                coverUrl: null,
              })),
            };
          } else {
            existingCache.fetchedAt = nowIso;
          }
          updatedCount += 1;
        });

        this.bumpRevision('refresh_benchmarks');
        return {
          updatedCount,
          errors: {},
        } satisfies RefreshBenchmarksResultDto;
      }
      case 'test_gateway_connection': {
        const source = (args.source as GatewaySource | undefined) ?? 'monid';
        const temporaryApiKey =
          typeof args.temporaryApiKey === 'string' ? args.temporaryApiKey.trim() : '';
        const savedKey = source === 'monid' ? this.monidKey : this.tikhubKey;
        const effectiveKey = temporaryApiKey || savedKey || '';
        if (!effectiveKey) {
          throw new Error(
            source === 'monid' ? '未配置 Monid API Key' : '未配置 TikHub API Key',
          );
        }
        return {
          source,
          ok: true,
          balanceUsd: source === 'monid' ? 12.5 : null,
          heldUsd: source === 'monid' ? 0 : null,
          freeCreditUsd: source === 'monid' ? 0.5 : null,
          currency: 'USD',
          accountLabel: source === 'monid' ? 'Monid Preview' : 'TikHub Preview',
          topupUrl: source === 'monid' ? 'https://monid.ai' : 'https://api.tikhub.io',
          monthlyQuotaUsed: source === 'tikHub' ? 42 : null,
          monthlyQuotaLimit: source === 'tikHub' ? 5000 : null,
          summary:
            source === 'monid'
              ? 'Monid 连通正常（当前余额 $12.50）'
              : 'TikHub 连通正常（本月已用 42 / 5000 次）',
        } satisfies ConnectivityStatus;
      }
      case 'get_monid_wallet_balance': {
        if (!this.monidKey) {
          throw new Error('请先在服务设置中配置 Monid API 密钥。');
        }
        return {
          source: 'monid',
          ok: true,
          balanceUsd: 12.5,
          heldUsd: 0,
          freeCreditUsd: 0.5,
          currency: 'USD',
          accountLabel: 'Monid Preview',
          topupUrl: 'https://monid.ai',
          monthlyQuotaUsed: null,
          monthlyQuotaLimit: null,
          summary: '余额 $12.50',
        } satisfies ConnectivityStatus;
      }
      case 'get_tikhub_monthly_usage':
        return (
          this.tikhubUsageOverride ?? {
            used: 42,
            limit: 5000,
            estimatedUsd: 0.42,
            budgetText: '42 / 5,000 次（预估 $0.42）',
          }
        ) satisfies TikHubBudgetUsageDto;
      case 'get_gateway_connectivity':
        return {
          dataSource: this.dataSource,
          monid: this.monidKey
            ? ((await this.invoke('get_monid_wallet_balance')) as ConnectivityStatus)
            : null,
          tikhub: this.tikhubKey
            ? ({
                source: 'tikHub',
                ok: true,
                balanceUsd: null,
                heldUsd: null,
                freeCreditUsd: null,
                currency: 'USD',
                accountLabel: 'TikHub Preview',
                topupUrl: 'https://api.tikhub.io',
                monthlyQuotaUsed: 42,
                monthlyQuotaLimit: 5000,
                summary: 'TikHub 连通正常',
              } satisfies ConnectivityStatus)
            : null,
          tikhubUsage:
            this.tikhubUsageOverride ?? {
              used: 42,
              limit: 5000,
              estimatedUsd: 0.42,
              budgetText: '42 / 5,000 次（预估 $0.42）',
            },
        } satisfies GatewayConnectivityDto;

      case 'get_credential_status':
        return this.buildCredentialsStatus();
      case 'save_credentials': {
        const input = args.input as SaveCredentialsInput;
        const applySecret = (
          update: SecretFieldUpdate | null | undefined,
          current: string | null,
        ): string | null => {
          if (!update || update.action === 'unchanged') return current;
          if (update.action === 'remove') return null;
          return update.value.trim();
        };
        const applyText = (
          update: TextFieldUpdate | null | undefined,
          current: string,
          fallback: string,
        ): string => {
          if (!update || update.action === 'unchanged') return current;
          if (update.action === 'resetDefault') return fallback;
          return update.value.trim();
        };
        this.monidKey = applySecret(input.monidApiKey, this.monidKey);
        this.tikhubKey = applySecret(input.tikhubApiKey, this.tikhubKey);
        this.aiKey = applySecret(input.aiApiKey, this.aiKey);
        if (input.monidApiKey?.action === 'set' || input.monidApiKey?.action === 'remove') {
          this.monidSourceOverride = null;
        }
        if (input.tikhubApiKey?.action === 'set' || input.tikhubApiKey?.action === 'remove') {
          this.tikhubSourceOverride = null;
        }
        if (input.aiApiKey?.action === 'set' || input.aiApiKey?.action === 'remove') {
          this.aiSourceOverride = null;
        }
        this.aiBaseUrl = applyText(input.aiBaseUrl, this.aiBaseUrl, 'https://api.deepseek.com');
        this.aiModel = applyText(input.aiModel, this.aiModel, 'deepseek-flash');
        if (input.dataSource) {
          this.dataSource = input.dataSource;
        }
        return this.buildCredentialsStatus();
      }
      case 'migrate_keychain_credentials': {
        const migratedProviders: CredentialProvider[] = [];
        if (this.monidKey && this.monidSourceOverride === 'keychain') {
          this.monidSourceOverride = 'localFile';
          migratedProviders.push('monid');
        }
        if (this.tikhubKey && this.tikhubSourceOverride === 'keychain') {
          this.tikhubSourceOverride = 'localFile';
          migratedProviders.push('tikHub');
        }
        if (this.aiKey && this.aiSourceOverride === 'keychain') {
          this.aiSourceOverride = 'localFile';
          migratedProviders.push('deepSeek');
        }
        this.usesKeychainOverride = false;
        return {
          migratedProviders,
          status: this.buildCredentialsStatus(),
        } satisfies MigrateKeychainResult;
      }
      case 'test_ai_connection': {
        const input = (args.input as TestAiConnectionInput | null | undefined) ?? {};
        const key = input.apiKey?.trim() || this.aiKey || '';
        if (!key) {
          throw new Error('未配置 AI API Key');
        }
        const model = input.model?.trim() || this.aiModel || 'deepseek-flash';
        return {
          ok: true,
          message: `连接正常（当前模型 ${model}）`,
        } satisfies TestAiConnectionResult;
      }

      case 'analyze_work_comments_local': {
        const key = `${String(args.accountId)}::${String(args.workId)}`;
        const file = this.workComments.get(key);
        return file ? buildLocalInsights(file) : null;
      }
      case 'get_brand_comment_insights': {
        const brandFilter =
          typeof args.brand === 'string' && args.brand.trim() ? args.brand.trim() : null;
        const allowedAccountIds = new Set(
          this.accounts
            .filter((a) => !brandFilter || a.brand.trim() === brandFilter)
            .map((a) => a.id),
        );
        const mergedComments: WorkCommentFile['comments'] = [];
        let matchingWorks = 0;
        for (const file of this.workComments.values()) {
          if (!allowedAccountIds.has(file.accountId)) continue;
          const items = file.comments ?? [];
          if (items.length === 0) continue;
          matchingWorks += 1;
          mergedComments.push(...items);
        }
        if (matchingWorks === 0 || mergedComments.length === 0) {
          return null satisfies BrandCommentInsightsDto | null;
        }
        return {
          insights: buildLocalInsights({
            platform: '',
            accountId: '',
            workId: '',
            fetchedAt: new Date().toISOString(),
            comments: mergedComments,
          }),
          works: matchingWorks,
        } satisfies BrandCommentInsightsDto;
      }
      case 'summarize_work_comments_ai': {
        if (!this.aiKey) {
          throw new Error('请先在设置中配置 AI API 密钥。');
        }
        const key = `${String(args.accountId ?? '')}::${String(args.workId ?? '')}`;
        const file = this.workComments.get(key);
        if (!file || !(file.comments?.length)) {
          throw new Error('暂无已拉取的评论数据。');
        }
        return {
          praisePoints: ['结构清晰', '案例具体好落地'],
          painPoints: ['开头略慢', '字幕偏小'],
          topicIdeas: ['续集实战对比', '常见踩坑清单'],
          nextImprovement: '前 3 秒直接抛出核心结论，并用对照案例收尾',
          analyzedCommentCount: file.comments.length,
          generatedAt: new Date().toISOString(),
        } satisfies AiCommentInsight;
      }
      case 'transcribe_benchmark_video': {
        const videoId = String(args.videoId ?? '');
        const item = this.benchmarkVideos.find((v) => v.id === videoId);
        if (!item) throw new Error(`对标视频不存在: ${videoId}`);
        if (
          this.benchmarkTranscribeRequireLocal &&
          !item.localVideoFilename &&
          !item.playbackUrl
        ) {
          throw new Error('请先下载或导入本地视频。');
        }
        if (!this.aiKey) {
          throw new Error('请先在设置中配置 AI API 密钥。');
        }
        if (this.benchmarkTranscribeMode === 'fail') {
          throw new Error('转写失败：模拟 ASR 接口异常');
        }
        if (this.benchmarkTranscribeMode === 'pending') {
          this.emit(TAURI_EVENTS.TRANSCRIBE_PROGRESS, { videoId, done: 1, total: 2 });
          return await new Promise<string>((resolve, reject) => {
            this.activeBenchmarkTranscribes.set(videoId, { resolve, reject });
          });
        }
        const transcript =
          '[00:00] 为什么大多数人拍短视频前 3 秒就划走了？\n[00:18] 今天用三个真实案例拆解高完播的秘密。';
        this.emit(TAURI_EVENTS.TRANSCRIBE_PROGRESS, { videoId, done: 1, total: 2 });
        this.emit(TAURI_EVENTS.TRANSCRIBE_PROGRESS, { videoId, done: 2, total: 2 });
        item.transcript = transcript;
        item.updatedAt = new Date().toISOString();
        this.bumpRevision('transcribe_benchmark_video');
        return transcript;
      }
      case 'cancel_benchmark_transcribe': {
        const videoId = String(args.videoId ?? '');
        const pending = this.activeBenchmarkTranscribes.get(videoId);
        if (!pending) return false;
        this.activeBenchmarkTranscribes.delete(videoId);
        pending.reject(new Error('已取消'));
        return true;
      }
      case 'analyze_benchmark_structure': {
        const videoId = String(args.videoId ?? '');
        const item = this.benchmarkVideos.find((v) => v.id === videoId);
        if (!item) throw new Error(`对标视频不存在: ${videoId}`);
        if (!this.aiKey) {
          throw new Error('请先在设置中配置 AI API 密钥。');
        }
        if (!item.transcript.trim() && !item.summaryText.trim() && !item.title.trim()) {
          throw new Error('请先补充视频标题、简介或口播逐字稿。');
        }
        const breakdown = [
          '1. 前 3 秒钩子与留人机制：用反常识提问切入痛点，在前 3 秒给出收益承诺。',
          '2. 内容结构与节奏脉络：问题引入（00:00-00:15）→ 案例拆解（00:15-00:50）→ 方法复盘。',
          '3. 情绪转折与表达亮点：对比句式制造落差，配合实拍特写放大直观感。',
          '4. 互动引导与转化设计：结尾抛出二选一问题引导评论区讨论。',
          '5. 可迁移借鉴清单：\n- 开头直切具体场景\n- 每 15 秒补一次视觉变化\n- 结尾留具体行动指令',
        ].join('\n\n');
        item.aiBreakdown = breakdown;
        item.updatedAt = new Date().toISOString();
        this.bumpRevision('analyze_benchmark_structure');
        return breakdown;
      }

      case 'ensure_cached_image': {
        const folder = String(args.folder ?? '');
        if (!VALID_IMAGE_FOLDERS.has(folder)) {
          throw new Error(`不支持的图片缓存目录: ${folder}`);
        }
        const key = String(args.key ?? '').trim();
        if (!key) {
          throw new Error('图片缓存 key 不能为空');
        }
        const relativePath = `${folder}/${key}.jpg`;
        return {
          relativePath,
          playbackUrl: `inchwise-media://localhost/${relativePath}`,
        } satisfies CachedImageDto;
      }
      case 'parse_benchmark_video_link':
        return parseMockBenchmarkVideoLink(String(args.input ?? ''));
      case 'download_benchmark_video': {
        const videoId = String(args.videoId ?? '');
        const found = this.benchmarkVideos.find((v) => v.id === videoId);
        if (!found) throw new Error(`对标视频不存在: ${videoId}`);
        if (this.activeBenchmarkDownloads.has(videoId)) {
          throw new Error('该视频正在下载中，请稍候。');
        }
        if (this.benchmarkDownloadMode === 'fail') {
          found.downloadState = 'failed';
          found.downloadError = this.benchmarkDownloadFailMsg;
          this.emit(TAURI_EVENTS.DOWNLOAD_PROGRESS, {
            videoId,
            fraction: null,
            stageText: '下载失败',
            state: 'failed',
            error: this.benchmarkDownloadFailMsg,
          });
          this.bumpRevision('download_benchmark_video');
          throw new Error(this.benchmarkDownloadFailMsg);
        }
        if (this.benchmarkDownloadMode === 'pending') {
          found.downloadState = 'downloading';
          found.downloadError = null;
          this.emit(TAURI_EVENTS.DOWNLOAD_PROGRESS, {
            videoId,
            fraction: 0.35,
            stageText: '正在下载视频流…',
            state: 'downloading',
            error: null,
          });
          return await new Promise<BenchmarkVideoDto>((resolve, reject) => {
            this.activeBenchmarkDownloads.set(videoId, { resolve, reject });
          });
        }
        this.emit(TAURI_EVENTS.DOWNLOAD_PROGRESS, {
          videoId,
          fraction: 0.4,
          stageText: '正在下载视频…',
          state: 'downloading',
          error: null,
        });
        this.finalizeBenchmarkDownload(found);
        this.bumpRevision('download_benchmark_video');
        return deepClone(found);
      }
      case 'cancel_benchmark_download': {
        const videoId = String(args.videoId ?? '');
        const pending = this.activeBenchmarkDownloads.get(videoId);
        if (!pending) return false;
        this.activeBenchmarkDownloads.delete(videoId);
        const found = this.benchmarkVideos.find((v) => v.id === videoId);
        if (found) {
          found.downloadState = found.localVideoFilename ? 'ready' : 'pending';
          found.downloadError = null;
        }
        this.emit(TAURI_EVENTS.DOWNLOAD_PROGRESS, {
          videoId,
          fraction: null,
          stageText: '已取消',
          state: found?.downloadState ?? 'pending',
          error: null,
        });
        this.bumpRevision('cancel_benchmark_download');
        pending.reject(new Error('已取消'));
        return true;
      }
      case 'get_media_playback_url':
        return `inchwise-media://localhost/${String(args.relativePath ?? '').replace(/^\/+/, '')}`;

      case 'get_scheduler_status':
        return { ...this.schedulerStatus };
      case 'update_scheduler_settings': {
        const settings = args.settings as DailyRefreshSettings;
        const minuteOfDay =
          Number.isFinite(settings.minuteOfDay) &&
          settings.minuteOfDay >= 0 &&
          settings.minuteOfDay < 1440
            ? Math.round(settings.minuteOfDay)
            : 540;
        const timeText = formatMinuteOfDay(minuteOfDay);
        this.schedulerStatus = {
          ...this.schedulerStatus,
          enabled: settings.enabled,
          minuteOfDay,
          timeText,
          includeWorks: settings.includeWorks,
          includeBenchmarks: settings.includeBenchmarks,
          scheduleHint: settings.enabled
            ? `每日 ${timeText} 自动刷新（预览模式）`
            : '已关闭每日自动刷新',
        };
        this.emit(TAURI_EVENTS.SCHEDULER_STATUS, { ...this.schedulerStatus });
        return { ...this.schedulerStatus };
      }
      case 'trigger_daily_refresh': {
        const record: DailyRefreshRecord = {
          day: todayLocalDay(),
          attempts: 1,
          lastAttempt: new Date().toISOString(),
          followersDone: true,
          worksDone: this.schedulerStatus.includeWorks,
          benchmarksDone: this.schedulerStatus.includeBenchmarks,
          failed: false,
          note: '预览模式手动触发完成',
        };
        this.schedulerStatus = { ...this.schedulerStatus, todayRecord: record };
        this.emit(TAURI_EVENTS.SCHEDULER_STATUS, { ...this.schedulerStatus });
        this.bumpRevision('trigger_daily_refresh');
        return record;
      }

      case 'check_local_environment':
        return deepClone(this.localEnvironmentOverride ?? buildDefaultEnvReport());

      case 'set_tray_visible': {
        const visible = Boolean(args.visible);
        this.trayVisible = visible;
        if (!visible) {
          this.trayCardVisible = false;
        }
        this.trayInvocations.setTrayVisibleHistory.push(visible);
        return this.trayVisible;
      }
      case 'show_main_window':
        this.trayCardVisible = false;
        this.trayInvocations.showMainWindowCount += 1;
        return null;
      case 'open_account_from_tray': {
        const payload = {
          brand: typeof args.brand === 'string' ? args.brand : null,
          platform: typeof args.platform === 'string' ? args.platform : null,
          accountId: typeof args.accountId === 'string' ? args.accountId : null,
        };
        this.trayCardVisible = false;
        this.trayInvocations.openAccountFromTrayHistory.push(payload);
        this.emit(TAURI_EVENTS.TRAY_NAVIGATE_ACCOUNT, payload);
        return null;
      }
      case 'hide_tray_card':
        this.trayCardVisible = false;
        this.trayInvocations.hideTrayCardCount += 1;
        return null;

      default:
        throw new Error(`Unknown command: ${cmd}`);
    }
  }
}

let defaultMockBridge: InMemoryDesktopBridge | null = null;

export function getDefaultMockBridge(): InMemoryDesktopBridge {
  if (!defaultMockBridge) {
    defaultMockBridge = new InMemoryDesktopBridge();
  }
  return defaultMockBridge;
}

export function resetDefaultMockBridge(): InMemoryDesktopBridge {
  defaultMockBridge = new InMemoryDesktopBridge();
  return defaultMockBridge;
}
