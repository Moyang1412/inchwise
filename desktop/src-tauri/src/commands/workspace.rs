use crate::credentials::{CredentialStatusSnapshot, CredentialStore};
use crate::media::protocol::build_media_url;
use crate::media::{ImageFolder, RemoteImageCache, BENCHMARK_VIDEOS_SUBDIR};
use crate::scheduler::SchedulerStatusSnapshot;
use crate::state::numeric::format_iso_utc_seconds;
use crate::state::{
    compute_review_checklist, is_platform_without_public_plays, normalize_platform_name,
    AccountCsvMapping, AccountRecord, AccountSnapshotRecord, BackupInfo, BenchmarkAccount,
    BenchmarkSnapshot, BenchmarkVideo, BenchmarkWorksCache, CachedFollowerWork, PlatformBinding,
    PublishScheduleRecord, ReconciledSchedulesResult, WorkGrowthSample, WorkReviewChecklist,
    WorkReviewNote, WorksListState, WorkspaceStore,
};
use crate::{
    build_app_info, AppConfig, AppInfo, ManagedAccountUndo, ManagedActiveDownloads,
    ManagedActiveTranscriptions, ManagedCredentialStore, ManagedImageCache, ManagedScheduler,
    ManagedWorkspaceStore, WorkspaceStartupStatus,
};
use chrono::Utc;
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::Path;

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AccountDto {
    pub id: String,
    pub brand: String,
    pub platform: String,
    pub display_name: String,
    pub url: String,
    pub enabled: bool,
    pub notes: String,
    pub avatar_url: Option<String>,
}

impl AccountDto {
    pub fn from_record(rec: &AccountRecord, image_cache: Option<&RemoteImageCache>) -> Self {
        let avatar_url = image_cache.and_then(|cache| {
            let key = RemoteImageCache::file_key(&rec.id);
            let path = cache.file(ImageFolder::Avatars, &key)?;
            let fname = path.file_name()?.to_str()?;
            let rel = format!("{}/{fname}", ImageFolder::Avatars.relative_path());
            build_media_url(&rel, false).ok()
        });
        Self {
            id: rec.id.clone(),
            brand: rec.brand.clone(),
            platform: rec.platform.clone(),
            display_name: rec.display_name.clone(),
            url: rec.url.clone(),
            enabled: rec.enabled,
            notes: rec.notes.clone(),
            avatar_url,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlatformBindingDto {
    pub id: String,
    pub platform: String,
}

impl From<&PlatformBinding> for PlatformBindingDto {
    fn from(b: &PlatformBinding) -> Self {
        Self {
            id: b.id.clone(),
            platform: b.platform.clone(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct AccountSnapshotDto {
    pub id: String,
    pub account_id: String,
    pub date: String,
    pub followers: i64,
    pub views: Option<i64>,
    pub likes: Option<i64>,
    pub works: Option<i64>,
    pub source: String,
    pub captured_at: String,
    pub status: String,
    pub submitted_by: String,
    pub submitted_at: String,
    pub decided_at: String,
    pub previous_values_note: String,
}

impl From<&AccountSnapshotRecord> for AccountSnapshotDto {
    fn from(s: &AccountSnapshotRecord) -> Self {
        Self {
            id: s.id.clone(),
            account_id: s.account_id.clone(),
            date: s.date.clone(),
            followers: s.followers,
            views: s.views,
            likes: s.likes,
            works: s.works,
            source: s.source.clone(),
            captured_at: s.captured_at.clone(),
            status: s.status.as_str().to_string(),
            submitted_by: s.submitted_by.clone(),
            submitted_at: s.submitted_at.clone(),
            decided_at: s.decided_at.clone(),
            previous_values_note: s.previous_values_note.clone(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AccountCsvMappingDto {
    pub name: String,
    pub platform: String,
    pub date_column: String,
    pub followers_column: String,
    #[serde(default)]
    pub views_column: String,
    #[serde(default)]
    pub likes_column: String,
    #[serde(default)]
    pub works_column: String,
}

impl From<&AccountCsvMapping> for AccountCsvMappingDto {
    fn from(m: &AccountCsvMapping) -> Self {
        Self {
            name: m.name.clone(),
            platform: m.platform.clone(),
            date_column: m.date_column.clone(),
            followers_column: m.followers_column.clone(),
            views_column: m.views_column.clone(),
            likes_column: m.likes_column.clone(),
            works_column: m.works_column.clone(),
        }
    }
}

impl From<AccountCsvMappingDto> for AccountCsvMapping {
    fn from(m: AccountCsvMappingDto) -> Self {
        Self {
            name: m.name,
            platform: m.platform,
            date_column: m.date_column,
            followers_column: m.followers_column,
            views_column: m.views_column,
            likes_column: m.likes_column,
            works_column: m.works_column,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FollowerWorkDto {
    pub id: String,
    pub title: String,
    pub url: Option<String>,
    pub published_at: Option<String>,
    pub fetched_at: Option<String>,
    pub views: Option<i64>,
    pub likes: Option<i64>,
    pub comments: Option<i64>,
    pub shares: Option<i64>,
    pub collects: Option<i64>,
    pub previous_values: Option<BTreeMap<String, i64>>,
    pub page_index: Option<i64>,
    pub cover_url: Option<String>,
}

impl FollowerWorkDto {
    pub fn from_cached(
        cached: &CachedFollowerWork,
        platform: &str,
        image_cache: Option<&RemoteImageCache>,
    ) -> Self {
        let hide_zero = is_platform_without_public_plays(platform);
        let views = if hide_zero && cached.work.views == Some(0) {
            None
        } else {
            cached.work.views
        };
        let cover_url = image_cache.and_then(|cache| {
            let key = RemoteImageCache::work_cover_file_key(
                &normalize_platform_name(platform),
                &cached.work.id,
            );
            let path = cache.file(ImageFolder::WorkCovers, &key)?;
            let fname = path.file_name()?.to_str()?;
            let rel = format!("{}/{fname}", ImageFolder::WorkCovers.relative_path());
            build_media_url(&rel, false).ok()
        });
        Self {
            id: cached.work.id.clone(),
            title: cached.work.title.clone(),
            url: cached.work.url.clone(),
            published_at: cached.work.published_at.map(format_iso_utc_seconds),
            fetched_at: cached.fetched_at.map(format_iso_utc_seconds),
            views,
            likes: cached.work.likes,
            comments: cached.work.comments,
            shares: cached.work.shares,
            collects: cached.work.collects,
            previous_values: cached.previous_values.clone(),
            page_index: cached.page_index,
            cover_url,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WorksListStateDto {
    pub binding: String,
    pub seen: Vec<String>,
    pub seen_count_hint: Option<u64>,
    pub complete: bool,
    pub resume: Option<BTreeMap<String, String>>,
    pub retry_after: Option<String>,
}

impl From<&WorksListState> for WorksListStateDto {
    fn from(s: &WorksListState) -> Self {
        Self {
            binding: s.binding.clone(),
            seen: s.seen.clone(),
            seen_count_hint: s.seen_count_hint,
            complete: s.complete,
            resume: s.resume.clone(),
            retry_after: s.retry_after.map(format_iso_utc_seconds),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WorkGrowthSampleDto {
    pub at: String,
    pub values: BTreeMap<String, i64>,
}

impl From<&WorkGrowthSample> for WorkGrowthSampleDto {
    fn from(s: &WorkGrowthSample) -> Self {
        Self {
            at: format_iso_utc_seconds(s.at),
            values: s.values.clone(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WorkReviewNoteDto {
    pub local_video_path: Option<String>,
    pub shortcomings: String,
    pub improvements: String,
    pub updated_at: Option<String>,
    pub checklist: WorkReviewChecklist,
}

impl WorkReviewNoteDto {
    pub fn from_note(note: &WorkReviewNote, root_dir: &Path) -> Self {
        Self {
            local_video_path: note.local_video_path.clone(),
            shortcomings: note.shortcomings.clone(),
            improvements: note.improvements.clone(),
            updated_at: note.updated_at.map(format_iso_utc_seconds),
            checklist: compute_review_checklist(root_dir, Some(note)),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BenchmarkAccountDto {
    pub id: String,
    pub platform: String,
    pub binding: String,
    pub name: String,
    pub url: Option<String>,
    pub added_at: String,
}

impl From<&BenchmarkAccount> for BenchmarkAccountDto {
    fn from(b: &BenchmarkAccount) -> Self {
        Self {
            id: b.id.clone(),
            platform: b.platform.clone(),
            binding: b.binding.clone(),
            name: b.name.clone(),
            url: b.url.clone(),
            added_at: format_iso_utc_seconds(b.added_at),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BenchmarkSnapshotDto {
    pub day: String,
    pub followers: i64,
    pub at: Option<String>,
}

impl From<&BenchmarkSnapshot> for BenchmarkSnapshotDto {
    fn from(s: &BenchmarkSnapshot) -> Self {
        Self {
            day: s.day.clone(),
            followers: s.followers,
            at: s.at.map(format_iso_utc_seconds),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BenchmarkWorksCacheDto {
    pub fetched_at: Option<String>,
    pub works: Vec<FollowerWorkDto>,
}

impl BenchmarkWorksCacheDto {
    pub fn from_cache(
        c: &BenchmarkWorksCache,
        platform: &str,
        image_cache: Option<&RemoteImageCache>,
    ) -> Self {
        Self {
            fetched_at: c.fetched_at.map(format_iso_utc_seconds),
            works: c
                .works
                .iter()
                .map(|w| FollowerWorkDto::from_cached(w, platform, image_cache))
                .collect(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BenchmarkVideoDto {
    pub id: String,
    pub platform: String,
    pub source_url: String,
    pub canonical_id: Option<String>,
    pub author: String,
    pub title: String,
    pub summary_text: String,
    pub published_at: Option<String>,
    pub views: Option<i64>,
    pub likes: Option<i64>,
    pub comments: Option<i64>,
    pub shares: Option<i64>,
    pub collects: Option<i64>,
    pub duration_seconds: Option<f64>,
    pub local_video_filename: Option<String>,
    pub cover_filename: Option<String>,
    pub playback_url: Option<String>,
    pub cover_url: Option<String>,
    pub file_size_bytes: Option<i64>,
    pub download_state: String,
    pub download_error: Option<String>,
    pub notes: String,
    pub transcript: String,
    pub ai_breakdown: String,
    pub source_benchmark_account_id: Option<String>,
    pub added_at: String,
    pub updated_at: String,
}

impl From<&BenchmarkVideo> for BenchmarkVideoDto {
    fn from(v: &BenchmarkVideo) -> Self {
        let playback_url = v.local_video_filename.as_deref().and_then(|fname| {
            let rel = format!("{BENCHMARK_VIDEOS_SUBDIR}/{fname}");
            build_media_url(&rel, false).ok()
        });
        let cover_url = v.cover_filename.as_deref().and_then(|fname| {
            let rel = format!("{BENCHMARK_VIDEOS_SUBDIR}/{fname}");
            build_media_url(&rel, false).ok()
        });
        Self {
            id: v.id.clone(),
            platform: v.platform.clone(),
            source_url: v.source_url.clone(),
            canonical_id: v.canonical_id.clone(),
            author: v.author.clone(),
            title: v.title.clone(),
            summary_text: v.summary_text.clone(),
            published_at: v.published_at.map(format_iso_utc_seconds),
            views: v.views,
            likes: v.likes,
            comments: v.comments,
            shares: v.shares,
            collects: v.collects,
            duration_seconds: v.duration_seconds,
            local_video_filename: v.local_video_filename.clone(),
            cover_filename: v.cover_filename.clone(),
            playback_url,
            cover_url,
            file_size_bytes: v.file_size_bytes,
            download_state: v.download_state.as_str().to_string(),
            download_error: v.download_error.clone(),
            notes: v.notes.clone(),
            transcript: v.transcript.clone(),
            ai_breakdown: v.ai_breakdown.clone(),
            source_benchmark_account_id: v.source_benchmark_account_id.clone(),
            added_at: format_iso_utc_seconds(v.added_at),
            updated_at: format_iso_utc_seconds(v.updated_at),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PublishScheduleDto {
    pub id: String,
    pub title: String,
    pub brand: String,
    pub platforms: Vec<String>,
    pub scheduled_day: String,
    pub status: String,
    pub notes: String,
    pub benchmark_video_id: Option<String>,
    pub linked_work_id: Option<String>,
    pub created_at: String,
    pub updated_at: String,
}

impl From<&PublishScheduleRecord> for PublishScheduleDto {
    fn from(r: &PublishScheduleRecord) -> Self {
        Self {
            id: r.id.clone(),
            title: r.title.clone(),
            brand: r.brand.clone(),
            platforms: r.platforms.clone(),
            scheduled_day: r.scheduled_day.clone(),
            status: r.status.as_str().to_string(),
            notes: r.notes.clone(),
            benchmark_video_id: r.benchmark_video_id.clone(),
            linked_work_id: r.linked_work_id.clone(),
            created_at: r.created_at.clone(),
            updated_at: r.updated_at.clone(),
        }
    }
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WorkspaceSnapshotDto {
    pub startup_status: WorkspaceStartupStatus,
    pub revision: u64,
    pub state_hash: String,
    pub updated_at: Option<String>,
    pub state_id: String,
    pub last_persist_warning: Option<String>,
    pub status_message: String,
    pub safe_data_dir: String,
    pub is_isolated_root: bool,
    pub accounts: Vec<AccountDto>,
    pub platform_bindings: BTreeMap<String, PlatformBindingDto>,
    pub account_snapshots: Vec<AccountSnapshotDto>,
    pub account_csv_mappings: Vec<AccountCsvMappingDto>,
    pub follower_works: BTreeMap<String, Vec<FollowerWorkDto>>,
    pub follower_works_lists: BTreeMap<String, WorksListStateDto>,
    pub works_fetched_days: BTreeMap<String, String>,
    pub work_growth_history: BTreeMap<String, BTreeMap<String, Vec<WorkGrowthSampleDto>>>,
    pub work_reviews: BTreeMap<String, WorkReviewNoteDto>,
    pub benchmark_accounts: Vec<BenchmarkAccountDto>,
    pub benchmark_snapshots: BTreeMap<String, Vec<BenchmarkSnapshotDto>>,
    pub benchmark_works: BTreeMap<String, BenchmarkWorksCacheDto>,
    pub benchmark_videos: Vec<BenchmarkVideoDto>,
    pub publish_schedules: Vec<PublishScheduleDto>,
    pub reconciled_schedules: ReconciledSchedulesResult,
    pub credentials_status: CredentialStatusSnapshot,
    pub scheduler_status: Option<SchedulerStatusSnapshot>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SafeDataDirDto {
    pub root_dir: String,
    pub backups_dir: String,
    pub is_isolated_root: bool,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RestoreBackupResult {
    pub message: String,
    pub snapshot: WorkspaceSnapshotDto,
}

pub fn build_workspace_snapshot_from_store(
    store: &WorkspaceStore,
    startup_status: WorkspaceStartupStatus,
    cred_store: &CredentialStore,
    image_cache: Option<&RemoteImageCache>,
    scheduler_status: Option<SchedulerStatusSnapshot>,
) -> WorkspaceSnapshotDto {
    let state = store.state();
    let root_dir = &store.paths().root_dir;
    let raw_accounts = state.accounts();
    let platform_by_account: BTreeMap<String, String> = raw_accounts
        .iter()
        .map(|a| (a.id.clone(), a.platform.clone()))
        .collect();

    let accounts = raw_accounts
        .iter()
        .map(|a| AccountDto::from_record(a, image_cache))
        .collect();
    let raw_bindings = state.platform_bindings();
    let works_owners = state.follower_works_owners();
    let platform_bindings = raw_bindings
        .iter()
        .map(|(k, v)| (k.clone(), PlatformBindingDto::from(v)))
        .collect();
    let account_snapshots = state
        .account_snapshots()
        .iter()
        .map(AccountSnapshotDto::from)
        .collect();
    let account_csv_mappings = state
        .account_csv_mappings()
        .iter()
        .map(AccountCsvMappingDto::from)
        .collect();

    let mut follower_works = BTreeMap::new();
    for acct in &raw_accounts {
        let platform_norm = crate::state::normalize_platform_name(&acct.platform);
        let Some(binding) = raw_bindings.get(&acct.id) else {
            continue;
        };
        if crate::state::normalize_platform_name(&binding.platform) != platform_norm {
            continue;
        }
        let expected_owner = format!("{platform_norm}:{}", binding.id);
        if works_owners.get(&acct.id).map(String::as_str) != Some(expected_owner.as_str()) {
            continue;
        }
        let plat = &acct.platform;
        let works: Vec<FollowerWorkDto> = state
            .follower_works(&acct.id)
            .iter()
            .map(|w| FollowerWorkDto::from_cached(w, plat, image_cache))
            .collect();
        if !works.is_empty() {
            follower_works.insert(acct.id.clone(), works);
        }
    }

    let follower_works_lists = state
        .follower_works_lists()
        .into_iter()
        .map(|(k, v)| (k, WorksListStateDto::from(&v)))
        .collect();

    let work_growth_history = state
        .follower_work_history()
        .into_iter()
        .map(|(acc_id, works_map)| {
            let mapped = works_map
                .into_iter()
                .map(|(wid, samples)| {
                    (
                        wid,
                        samples.iter().map(WorkGrowthSampleDto::from).collect(),
                    )
                })
                .collect();
            (acc_id, mapped)
        })
        .collect();

    let work_reviews = state
        .work_reviews()
        .into_iter()
        .map(|(k, v)| (k, WorkReviewNoteDto::from_note(&v, root_dir)))
        .collect();

    let raw_bench_accounts = state.benchmark_accounts();
    let bench_platform: BTreeMap<String, String> = raw_bench_accounts
        .iter()
        .map(|b| (b.id.clone(), b.platform.clone()))
        .collect();
    let benchmark_accounts = raw_bench_accounts
        .iter()
        .map(BenchmarkAccountDto::from)
        .collect();
    let benchmark_snapshots = state
        .benchmark_snapshots()
        .into_iter()
        .map(|(k, v)| (k, v.iter().map(BenchmarkSnapshotDto::from).collect()))
        .collect();
    let benchmark_works = state
        .benchmark_works()
        .into_iter()
        .map(|(k, v)| {
            let plat = bench_platform.get(&k).map(String::as_str).unwrap_or("");
            (k, BenchmarkWorksCacheDto::from_cache(&v, plat, image_cache))
        })
        .collect();
    let benchmark_videos = state
        .benchmark_videos()
        .iter()
        .map(BenchmarkVideoDto::from)
        .collect();
    let publish_schedules = state
        .publish_schedules()
        .iter()
        .map(PublishScheduleDto::from)
        .collect();
    let reconciled_schedules = state.reconcile_publish_schedules(None);

    let updated_at = state
        .raw
        .get("updatedAt")
        .and_then(|v| v.as_str())
        .map(ToString::to_string);
    let _ = platform_by_account;

    WorkspaceSnapshotDto {
        startup_status,
        revision: store.snapshot().revision,
        state_hash: store.snapshot().hash.clone(),
        updated_at,
        state_id: store.snapshot().state_id.clone(),
        last_persist_warning: store.last_persist_warning().map(ToString::to_string),
        status_message: store.status_message().to_string(),
        safe_data_dir: root_dir.to_string_lossy().into_owned(),
        is_isolated_root: store.is_isolated_root(),
        accounts,
        platform_bindings,
        account_snapshots,
        account_csv_mappings,
        follower_works,
        follower_works_lists,
        works_fetched_days: state.works_fetched_days(),
        work_growth_history,
        work_reviews,
        benchmark_accounts,
        benchmark_snapshots,
        benchmark_works,
        benchmark_videos,
        publish_schedules,
        reconciled_schedules,
        credentials_status: cred_store.masked_status(),
        scheduler_status,
    }
}

pub fn build_error_workspace_snapshot(
    startup_status: WorkspaceStartupStatus,
    config: &AppConfig,
    cred_store: &CredentialStore,
    scheduler_status: Option<SchedulerStatusSnapshot>,
) -> WorkspaceSnapshotDto {
    WorkspaceSnapshotDto {
        startup_status,
        revision: 0,
        state_hash: String::new(),
        updated_at: None,
        state_id: String::new(),
        last_persist_warning: None,
        status_message: String::new(),
        safe_data_dir: config.paths.root_dir.to_string_lossy().into_owned(),
        is_isolated_root: config.paths.is_isolated_root,
        accounts: Vec::new(),
        platform_bindings: BTreeMap::new(),
        account_snapshots: Vec::new(),
        account_csv_mappings: Vec::new(),
        follower_works: BTreeMap::new(),
        follower_works_lists: BTreeMap::new(),
        works_fetched_days: BTreeMap::new(),
        work_growth_history: BTreeMap::new(),
        work_reviews: BTreeMap::new(),
        benchmark_accounts: Vec::new(),
        benchmark_snapshots: BTreeMap::new(),
        benchmark_works: BTreeMap::new(),
        benchmark_videos: Vec::new(),
        publish_schedules: Vec::new(),
        reconciled_schedules: ReconciledSchedulesResult {
            reconciled: BTreeMap::new(),
            calendar_entries: Vec::new(),
        },
        credentials_status: cred_store.masked_status(),
        scheduler_status,
    }
}

pub fn restore_backup_inner(
    store: &mut WorkspaceStore,
    file_name: &str,
) -> Result<String, String> {
    let clean = file_name.trim();
    if clean.is_empty()
        || clean.starts_with('.')
        || clean.contains('/')
        || clean.contains('\\')
        || clean.contains('\0')
        || clean.contains("..")
        || !clean.ends_with(".json")
    {
        return Err("备份文件名不安全或格式无效。".into());
    }
    let backups_dir = &store.paths().backups_dir;
    let dir_meta = std::fs::symlink_metadata(backups_dir)
        .map_err(|_| "找不到备份目录。".to_string())?;
    if dir_meta.file_type().is_symlink() || !dir_meta.is_dir() {
        return Err("拒绝从符号链接或非目录恢复备份。".into());
    }
    let canon_root =
        std::fs::canonicalize(&store.paths().root_dir).map_err(|e| e.to_string())?;
    let canon_dir = std::fs::canonicalize(backups_dir).map_err(|e| e.to_string())?;
    if !canon_dir.starts_with(&canon_root) {
        return Err("备份目录越界，已拒绝。".into());
    }

    let backup_path = backups_dir.join(clean);
    let meta = std::fs::symlink_metadata(&backup_path)
        .map_err(|_| "找不到指定的备份文件。".to_string())?;
    if meta.file_type().is_symlink() || !meta.is_file() {
        return Err("拒绝从符号链接或非文件恢复备份。".into());
    }
    let canon_file = std::fs::canonicalize(&backup_path).map_err(|e| e.to_string())?;
    if !canon_file.starts_with(&canon_dir) {
        return Err("备份路径越界，已拒绝。".into());
    }
    store.restore_backup(&canon_file).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn ping() -> &'static str {
    "pong"
}

#[tauri::command]
pub fn app_info(config: tauri::State<'_, AppConfig>) -> AppInfo {
    build_app_info(&config)
}

#[tauri::command]
pub fn workspace_startup_status(
    managed: tauri::State<'_, ManagedWorkspaceStore>,
) -> WorkspaceStartupStatus {
    managed.startup_status()
}

#[tauri::command]
pub async fn get_workspace_snapshot(
    config: tauri::State<'_, AppConfig>,
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    cred_store: tauri::State<'_, ManagedCredentialStore>,
    image_cache: tauri::State<'_, ManagedImageCache>,
    scheduler: tauri::State<'_, ManagedScheduler>,
) -> Result<WorkspaceSnapshotDto, String> {
    let sched_snap = Some(scheduler.scheduler.status_snapshot(Utc::now()).await);
    let startup_status = managed.startup_status();
    if !startup_status.ready {
        return Ok(build_error_workspace_snapshot(
            startup_status,
            &config,
            cred_store.inner().inner(),
            sched_snap,
        ));
    }
    managed.with_store(|store| {
        Ok(build_workspace_snapshot_from_store(
            store,
            startup_status,
            cred_store.inner().inner(),
            Some(&image_cache.cache),
            sched_snap,
        ))
    })
}

#[tauri::command]
pub fn list_backups(managed: tauri::State<'_, ManagedWorkspaceStore>) -> Result<Vec<BackupInfo>, String> {
    managed.with_store(|store| store.list_backups().map_err(|e| e.to_string()))
}

#[tauri::command]
pub fn create_backup(managed: tauri::State<'_, ManagedWorkspaceStore>) -> Result<BackupInfo, String> {
    managed.with_store(|store| {
        let path = store.create_backup().map_err(|e| e.to_string())?;
        let file_name = path
            .file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("backup.json")
            .to_string();
        let size_bytes = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
        Ok(BackupInfo {
            file_name,
            size_bytes,
        })
    })
}

#[tauri::command]
#[allow(clippy::too_many_arguments)]
pub async fn restore_backup<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    cred_store: tauri::State<'_, ManagedCredentialStore>,
    image_cache: tauri::State<'_, ManagedImageCache>,
    scheduler: tauri::State<'_, ManagedScheduler>,
    active_downloads: tauri::State<'_, ManagedActiveDownloads>,
    active_transcriptions: tauri::State<'_, ManagedActiveTranscriptions>,
    undo_state: tauri::State<'_, ManagedAccountUndo>,
    file_name: String,
) -> Result<RestoreBackupResult, String> {
    let _workspace_guard = super::gateway::workspace_refresh_barrier()
        .write_owned()
        .await;
    let sched_snap = Some(scheduler.scheduler.status_snapshot(Utc::now()).await);
    let startup_status = managed.startup_status();
    let (message, revision, snapshot) = managed.with_store_mut(|store| {
        let message = restore_backup_inner(store, &file_name)?;
        super::gateway::bump_workspace_restore_epoch();
        active_downloads.cancel_all();
        active_transcriptions.cancel_all();
        undo_state.clear();
        let rev = store.snapshot().revision;
        let snap = build_workspace_snapshot_from_store(
            store,
            startup_status,
            cred_store.inner().inner(),
            Some(&image_cache.cache),
            sched_snap,
        );
        Ok((message, rev, snap))
    })?;
    super::emit_state_updated(&app, "restore_backup", revision);
    Ok(RestoreBackupResult { message, snapshot })
}

#[tauri::command]
pub fn get_safe_data_dir(config: tauri::State<'_, AppConfig>) -> SafeDataDirDto {
    SafeDataDirDto {
        root_dir: config.paths.root_dir.to_string_lossy().into_owned(),
        backups_dir: config
            .paths
            .root_dir
            .join("backups")
            .to_string_lossy()
            .into_owned(),
        is_isolated_root: config.paths.is_isolated_root,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::media::CachedRemoteImage;
    use crate::state::FollowerWork;

    #[test]
    fn benchmark_works_cache_maps_cached_cover_url() {
        let dir = tempfile::tempdir().unwrap();
        let cache = RemoteImageCache::new(dir.path());
        let key = RemoteImageCache::work_cover_file_key("B站", "bv-cover");
        cache
            .install(
                ImageFolder::WorkCovers,
                &key,
                &CachedRemoteImage {
                    contents: vec![0xFF, 0xD8, 0xFF],
                    file_extension: "jpg".into(),
                    content_type: "image/jpeg".into(),
                    source_fingerprint: None,
                },
            )
            .unwrap();
        let cache_data = BenchmarkWorksCache {
            fetched_at: None,
            works: vec![CachedFollowerWork {
                work: FollowerWork {
                    id: "bv-cover".into(),
                    title: "封面作品".into(),
                    url: None,
                    published_at: None,
                    views: None,
                    likes: None,
                    comments: None,
                    shares: None,
                    collects: None,
                },
                fetched_at: None,
                previous_values: None,
                page_index: None,
            }],
        };
        let dto = BenchmarkWorksCacheDto::from_cache(&cache_data, "B站", Some(&cache));
        assert!(dto.works[0].cover_url.is_some());
    }
}
