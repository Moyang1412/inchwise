use super::{emit_state_updated, GatewayRefreshProgressEvent, EVENT_REFRESH_PROGRESS};
use crate::credentials::{CredentialError, CredentialStore, DataSourcePreference, SecretString};
use crate::gateway::budget::{
    BudgetLedger, ESTIMATED_COST_PER_REQUEST_USD, MONTHLY_BUDGET_TEXT, MONTHLY_REQUEST_LIMIT,
};
use crate::gateway::monid::MonidGateway;
use crate::gateway::paging::{
    fetch_works_list_via_router, fetch_youtube_works_with_shorts_and_rss_via_router,
    FOLLOWER_WORKS_KEPT,
};
use crate::gateway::parser::redact_sensitive;
use crate::gateway::tikhub::TikHubGateway;
use crate::gateway::{
    ConnectivityStatus, DataGateway, GatewayCandidate, GatewayError, GatewayProfile, GatewayRouter,
    GatewaySource, Platform, WorksCursor, WorksOperation,
};
use crate::media::{ImageFolder, RemoteImageCache};
use crate::state::{
    local_civil_day, normalize_platform_name, AccountSnapshotStatus, FollowerWork,
    RecordSnapshotParams, WorksListState, WorkspaceStore,
};
use crate::{
    AppConfig, ManagedCredentialStore, ManagedGatewayRouter, ManagedImageCache,
    ManagedWorkspaceStore,
};
use chrono::{Local, Utc};
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, HashMap};
use std::sync::{Arc, Mutex, OnceLock, Weak};
use tauri::Emitter;

static ACCOUNT_REFRESH_LOCKS: OnceLock<Mutex<HashMap<String, Weak<tokio::sync::Mutex<()>>>>> =
    OnceLock::new();

pub(crate) fn account_refresh_lock(account_id: &str) -> Arc<tokio::sync::Mutex<()>> {
    let locks = ACCOUNT_REFRESH_LOCKS.get_or_init(|| Mutex::new(HashMap::new()));
    let mut guard = locks
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    guard.retain(|_, lock| lock.strong_count() > 0);
    if let Some(lock) = guard.get(account_id).and_then(Weak::upgrade) {
        return lock;
    }
    let lock = Arc::new(tokio::sync::Mutex::new(()));
    guard.insert(account_id.to_string(), Arc::downgrade(&lock));
    lock
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RefreshAccountResultDto {
    pub account_id: String,
    pub followers: Option<i64>,
    pub works_kept: usize,
    pub works_fetched: bool,
    pub skipped_works_today: bool,
    pub warning: Option<String>,
    pub source: Option<GatewaySource>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum RefreshMode {
    #[default]
    Smart,
    FollowersOnly,
    ForceWithWorks,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RefreshAllAccountsResultDto {
    pub updated_count: usize,
    pub results: Vec<RefreshAccountResultDto>,
    pub errors: BTreeMap<String, String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RefreshBenchmarksResultDto {
    pub updated_count: usize,
    pub errors: BTreeMap<String, String>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct TikHubBudgetUsageDto {
    pub used: u32,
    pub limit: u32,
    pub estimated_usd: f64,
    pub budget_text: String,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct GatewayConnectivityDto {
    pub data_source: DataSourcePreference,
    pub monid: Option<ConnectivityStatus>,
    pub tikhub: Option<ConnectivityStatus>,
    pub tikhub_usage: Option<TikHubBudgetUsageDto>,
}

pub fn compute_tikhub_usage(config: &AppConfig) -> Result<TikHubBudgetUsageDto, String> {
    let ledger = BudgetLedger::from_app_paths(&config.paths).map_err(|e| e.to_string())?;
    let (used, limit) = ledger
        .monthly_usage(Local::now())
        .map_err(|e| e.to_string())?;
    Ok(TikHubBudgetUsageDto {
        used,
        limit,
        estimated_usd: f64::from(used) * ESTIMATED_COST_PER_REQUEST_USD,
        budget_text: MONTHLY_BUDGET_TEXT.to_string(),
    })
}

pub async fn test_gateway_connection_inner(
    cred_store: &CredentialStore,
    router: &GatewayRouter,
    config: &AppConfig,
    source: Option<GatewaySource>,
    temporary_api_key: Option<String>,
) -> Result<ConnectivityStatus, String> {
    if let Some(raw_key) = temporary_api_key
        .as_deref()
        .map(str::trim)
        .filter(|s| !s.is_empty())
    {
        let target = source.unwrap_or(GatewaySource::Monid);
        let secret = SecretString::new(raw_key.to_string());
        let res = match target {
            GatewaySource::Monid => {
                let gw = MonidGateway::new(secret)
                    .map_err(|e| redact_sensitive(&e.to_string(), &[raw_key]))?;
                gw.check_connectivity_and_balance().await
            }
            GatewaySource::TikHub => {
                let ledger =
                    BudgetLedger::from_app_paths(&config.paths).map_err(|e| e.to_string())?;
                let gw = TikHubGateway::new(secret, Some(Arc::new(ledger)))
                    .map_err(|e| redact_sensitive(&e.to_string(), &[raw_key]))?;
                gw.check_connectivity_and_balance().await
            }
        };
        return res.map_err(|e| redact_sensitive(&e.to_string(), &[raw_key]));
    }

    if let Some(src) = source {
        return match src {
            GatewaySource::Monid => {
                let key = cred_store.resolve_monid_key().map_err(|e| e.to_string())?;
                MonidGateway::new(key)
                    .map_err(|e| e.to_string())?
                    .check_connectivity_and_balance()
                    .await
                    .map_err(|e| e.to_string())
            }
            GatewaySource::TikHub => {
                let key = cred_store.resolve_tikhub_key().map_err(|e| e.to_string())?;
                let ledger =
                    BudgetLedger::from_app_paths(&config.paths).map_err(|e| e.to_string())?;
                TikHubGateway::new(key, Some(Arc::new(ledger)))
                    .map_err(|e| e.to_string())?
                    .check_connectivity_and_balance()
                    .await
                    .map_err(|e| e.to_string())
            }
        };
    }

    router
        .check_connectivity_and_balance()
        .await
        .map_err(|e| e.to_string())
}

pub async fn get_monid_wallet_balance_inner(
    cred_store: &CredentialStore,
) -> Result<ConnectivityStatus, String> {
    let key = cred_store.resolve_monid_key().map_err(|e| match e {
        CredentialError::MissingKey(_) => "请先在服务设置中配置 Monid API 密钥。".to_string(),
        other => other.to_string(),
    })?;
    let gw = MonidGateway::new(key).map_err(|e| e.to_string())?;
    gw.check_connectivity_and_balance()
        .await
        .map_err(|e| e.to_string())
}

pub async fn get_gateway_connectivity_inner(
    cred_store: &CredentialStore,
    config: &AppConfig,
) -> Result<GatewayConnectivityDto, String> {
    let data_source = cred_store.resolve_data_source_preference();
    let monid = match cred_store.resolve_monid_key() {
        Ok(key) => {
            let gw = MonidGateway::new(key).map_err(|e| e.to_string())?;
            Some(
                gw.check_connectivity_and_balance()
                    .await
                    .unwrap_or_else(|e| ConnectivityStatus {
                        source: GatewaySource::Monid,
                        ok: false,
                        balance_usd: None,
                        held_usd: None,
                        free_credit_usd: None,
                        currency: "USD".into(),
                        account_label: None,
                        topup_url: None,
                        monthly_quota_used: None,
                        monthly_quota_limit: None,
                        summary: e.to_string(),
                    }),
            )
        }
        Err(_) => None,
    };
    let tikhub_usage = compute_tikhub_usage(config).ok();
    let tikhub = match cred_store.resolve_tikhub_key() {
        Ok(key) => {
            let ledger = BudgetLedger::from_app_paths(&config.paths)
                .ok()
                .map(Arc::new);
            let gw = TikHubGateway::new(key, ledger).map_err(|e| e.to_string())?;
            Some(
                gw.check_connectivity_and_balance()
                    .await
                    .unwrap_or_else(|e| ConnectivityStatus {
                        source: GatewaySource::TikHub,
                        ok: false,
                        balance_usd: None,
                        held_usd: None,
                        free_credit_usd: None,
                        currency: "USD".into(),
                        account_label: None,
                        topup_url: None,
                        monthly_quota_used: tikhub_usage.as_ref().map(|u| u.used),
                        monthly_quota_limit: Some(MONTHLY_REQUEST_LIMIT),
                        summary: e.to_string(),
                    }),
            )
        }
        Err(_) => None,
    };

    Ok(GatewayConnectivityDto {
        data_source,
        monid,
        tikhub,
        tikhub_usage,
    })
}

#[derive(Clone)]
struct AccountRefreshContext {
    platform: Platform,
    binding_id: String,
    videos_state: WorksListState,
    shorts_state: WorksListState,
}

fn ensure_account_refresh_identity(
    store: &WorkspaceStore,
    account_id: &str,
    ctx: &AccountRefreshContext,
) -> Result<(), String> {
    let account = store
        .state()
        .find_account(account_id)
        .ok_or_else(|| "刷新已中止：账号已删除。".to_string())?;
    if normalize_platform_name(&account.platform) != ctx.platform.as_str() {
        return Err("刷新已中止：账号平台已变更。".to_string());
    }
    let bindings = store.state().platform_bindings();
    let binding = bindings
        .get(account_id)
        .ok_or_else(|| "刷新已中止：账号已解绑。".to_string())?;
    if normalize_platform_name(&binding.platform) != ctx.platform.as_str()
        || binding.id != ctx.binding_id
    {
        return Err("刷新已中止：账号绑定已变更。".to_string());
    }
    Ok(())
}

async fn cache_avatar_if_current(
    store_mutex: &Mutex<Option<WorkspaceStore>>,
    startup_error: Option<&str>,
    image_cache: &RemoteImageCache,
    account_id: &str,
    ctx: &AccountRefreshContext,
    avatar_url: &str,
) -> Result<(), String> {
    {
        let guard = store_mutex
            .lock()
            .map_err(|_| "workspace store lock poisoned".to_string())?;
        let store = guard.as_ref().ok_or_else(|| {
            startup_error
                .unwrap_or("workspace store is not initialized")
                .to_string()
        })?;
        ensure_account_refresh_identity(store, account_id, ctx)?;
    }
    let key = RemoteImageCache::file_key(account_id);
    let _ = image_cache
        .ensure_cached(ImageFolder::Avatars, &key, avatar_url)
        .await;
    let identity = {
        let guard = store_mutex
            .lock()
            .map_err(|_| "workspace store lock poisoned".to_string())?;
        let store = guard.as_ref().ok_or_else(|| {
            startup_error
                .unwrap_or("workspace store is not initialized")
                .to_string()
        })?;
        ensure_account_refresh_identity(store, account_id, ctx)
    };
    if let Err(err) = identity {
        let _ = image_cache.remove(ImageFolder::Avatars, &key).await;
        return Err(err);
    }
    Ok(())
}

fn extract_account_refresh_context(
    store_mutex: &Mutex<Option<WorkspaceStore>>,
    startup_error: Option<&str>,
    account_id: &str,
) -> Result<AccountRefreshContext, String> {
    let guard = store_mutex
        .lock()
        .map_err(|_| "workspace store lock poisoned".to_string())?;
    let store = guard.as_ref().ok_or_else(|| {
        startup_error
            .unwrap_or("workspace store is not initialized")
            .to_string()
    })?;
    let acct = store
        .state()
        .find_account(account_id)
        .ok_or_else(|| "找不到这个账号。".to_string())?;
    let platform = Platform::from_name(&acct.platform)
        .ok_or_else(|| format!("不支持的平台：{}", acct.platform))?;
    if !platform.is_api_supported() {
        return Err(format!("平台「{}」暂不支持数据网关采集。", acct.platform));
    }
    let bindings = store.state().platform_bindings();
    let binding = bindings
        .get(account_id)
        .filter(|b| normalize_platform_name(&b.platform) == platform.as_str())
        .ok_or_else(|| "该账号尚未绑定平台 ID，请先绑定。".to_string())?;

    let lists = store.state().follower_works_lists();
    let default_list = || WorksListState {
        binding: binding.id.clone(),
        seen: Vec::new(),
        seen_count_hint: None,
        complete: false,
        resume: None,
        retry_after: None,
    };
    let v_state = lists
        .get(account_id)
        .filter(|s| s.binding == binding.id)
        .cloned()
        .unwrap_or_else(default_list);
    let s_state = lists
        .get(&format!("{account_id}#shorts"))
        .filter(|s| s.binding == binding.id)
        .cloned()
        .unwrap_or_else(default_list);

    Ok(AccountRefreshContext {
        platform,
        binding_id: binding.id.clone(),
        videos_state: v_state,
        shorts_state: s_state,
    })
}

struct FetchedWorksBundle {
    follower_works: Vec<FollowerWork>,
    videos_state: WorksListState,
    shorts_state: Option<WorksListState>,
    author_avatar: Option<String>,
    stopped_note: Option<String>,
}

pub struct WorksSyncResult {
    pub kept: usize,
    pub stopped_note: Option<String>,
}

async fn fetch_works_and_cache_covers<F>(
    router: &GatewayRouter,
    image_cache: &RemoteImageCache,
    ctx: AccountRefreshContext,
    now: chrono::DateTime<Utc>,
    on_progress: &F,
) -> Result<(Platform, String, FetchedWorksBundle), String>
where
    F: Fn(&str, &str, usize, usize),
{
    let AccountRefreshContext {
        platform,
        binding_id,
        videos_state,
        shorts_state,
    } = ctx;
    on_progress("works", "正在拉取作品列表…", 2, 4);
    let (works, new_videos_state, new_shorts_state, works_author_avatar, stopped_note) =
        if platform == Platform::YouTube {
            let bundle = fetch_youtube_works_with_shorts_and_rss_via_router(
                router,
                &binding_id,
                videos_state,
                shorts_state,
                FOLLOWER_WORKS_KEPT,
                now,
                router.youtube_rss_base_url(),
            )
            .await
            .map_err(|e| e.to_string())?;
            (
                bundle.works,
                bundle.videos_state,
                Some(bundle.shorts_state),
                bundle.author_avatar_url,
                bundle.stopped,
            )
        } else {
            let list_res = fetch_works_list_via_router(
                router,
                platform,
                &binding_id,
                WorksOperation::Videos,
                videos_state,
                FOLLOWER_WORKS_KEPT,
                now,
            )
            .await
            .map_err(|e| e.to_string())?;
            (
                list_res.works,
                list_res.state,
                None,
                list_res.author_avatar_url,
                list_res.stopped,
            )
        };

    on_progress("covers", "正在缓存作品封面…", 3, 4);
    for w in works.iter().take(30) {
        if let Some(ref cover) = w.cover_url {
            let cover_key = RemoteImageCache::work_cover_file_key(platform.as_str(), &w.id);
            if let Err(err) = image_cache
                .ensure_cached(ImageFolder::WorkCovers, &cover_key, cover)
                .await
            {
                let safe_error = err
                    .to_string()
                    .split('?')
                    .next()
                    .unwrap_or("未知错误")
                    .chars()
                    .filter(|ch| !ch.is_control())
                    .take(200)
                    .collect::<String>();
                eprintln!(
                    "封面缓存失败 platform={} work_id={} error={}",
                    platform.as_str(),
                    w.id,
                    safe_error
                );
            }
        }
    }

    let follower_works: Vec<FollowerWork> =
        works.into_iter().map(|w| w.into_follower_work()).collect();

    Ok((
        platform,
        binding_id,
        FetchedWorksBundle {
            follower_works,
            videos_state: new_videos_state,
            shorts_state: new_shorts_state,
            author_avatar: works_author_avatar,
            stopped_note,
        },
    ))
}

pub async fn refresh_account_works_with_store(
    store_mutex: &Mutex<Option<WorkspaceStore>>,
    startup_error: Option<&str>,
    router: &GatewayRouter,
    image_cache: &RemoteImageCache,
    account_id: &str,
) -> Result<WorksSyncResult, String> {
    let _account_guard = account_refresh_lock(account_id).lock_owned().await;
    let ctx = extract_account_refresh_context(store_mutex, startup_error, account_id)?;
    let now = Utc::now();
    let (platform, binding_id, bundle) =
        fetch_works_and_cache_covers(router, image_cache, ctx.clone(), now, &|_, _, _, _| {})
            .await?;
    let stopped_note = bundle.stopped_note;

    let mut guard = store_mutex
        .lock()
        .map_err(|_| "workspace store lock poisoned".to_string())?;
    let store = guard.as_mut().ok_or_else(|| {
        startup_error
            .unwrap_or("workspace store is not initialized")
            .to_string()
    })?;
    ensure_account_refresh_identity(store, account_id, &ctx)?;

    let kept = store.state_mut().merge_follower_works(
        account_id,
        platform.as_str(),
        &binding_id,
        None,
        bundle.follower_works,
        bundle.videos_state,
        now,
    );

    if let Some(shorts_state) = bundle.shorts_state {
        store.state_mut().merge_follower_works(
            account_id,
            platform.as_str(),
            &binding_id,
            Some("#shorts"),
            Vec::new(),
            shorts_state,
            now,
        );
    }

    let today = local_civil_day(now);
    if stopped_note.is_none() {
        store.state_mut().set_works_fetched_day(account_id, &today);
    }
    store
        .persist("refresh_account_works")
        .map_err(|e| e.to_string())?;
    Ok(WorksSyncResult { kept, stopped_note })
}

pub async fn refresh_account_data_with_store<F>(
    store_mutex: &Mutex<Option<WorkspaceStore>>,
    startup_error: Option<&str>,
    router: &GatewayRouter,
    image_cache: &RemoteImageCache,
    account_id: &str,
    mode: RefreshMode,
    on_progress: F,
) -> Result<RefreshAccountResultDto, String>
where
    F: Fn(&str, &str, usize, usize),
{
    let _account_guard = account_refresh_lock(account_id).lock_owned().await;
    let ctx = extract_account_refresh_context(store_mutex, startup_error, account_id)?;
    let now = Utc::now();
    let today = local_civil_day(now);
    let skipped_works_today = matches!(mode, RefreshMode::Smart)
        && store_mutex
            .lock()
            .map_err(|_| "workspace store lock poisoned".to_string())?
            .as_ref()
            .is_some_and(|store| {
                store
                    .state()
                    .works_fetched_days()
                    .get(account_id)
                    .is_some_and(|day| day == &today)
            });
    let fetch_works = !matches!(mode, RefreshMode::FollowersOnly) && !skipped_works_today;

    let mut warning: Option<String> = None;
    on_progress("profile", "正在读取账号资料与粉丝数…", 1, 4);

    let profile_res: Result<GatewayProfile, GatewayError> = router
        .fetch_account_profile(ctx.platform, &ctx.binding_id, true)
        .await;

    let (followers, profile_source, avatar_url) = match profile_res {
        Ok(prof) => {
            if let Some(ref avatar) = prof.avatar_url {
                cache_avatar_if_current(
                    store_mutex,
                    startup_error,
                    image_cache,
                    account_id,
                    &ctx,
                    avatar,
                )
                .await?;
            }
            if prof.followers_hidden {
                warning = Some(if fetch_works {
                    "视频号公开主页隐藏粉丝数，作品列表仍继续更新。".into()
                } else if skipped_works_today {
                    "视频号公开主页隐藏粉丝数，今日作品已同步，本次未新增粉丝快照；如需更新粉丝请点「用登录账号拉取」或手工补录。".into()
                } else {
                    "视频号公开主页隐藏粉丝数，本次未新增粉丝快照；请点「用登录账号拉取」或手工补录。".into()
                });
            }
            (prof.followers, Some(prof.source), prof.avatar_url)
        }
        Err(GatewayError::WeChatFollowersHidden) => {
            warning = Some(GatewayError::WeChatFollowersHidden.to_string());
            (None, None, None)
        }
        Err(err) => return Err(err.to_string()),
    };

    let fetched_bundle = if fetch_works {
        match fetch_works_and_cache_covers(router, image_cache, ctx.clone(), now, &on_progress)
            .await
        {
            Ok(bundle) => Some(bundle),
            Err(works_err) if followers.is_some() => {
                warning = Some(format!(
                    "粉丝数已更新，但作品列表拉取失败（下次刷新将自动重试）：{works_err}"
                ));
                None
            }
            Err(works_err) => return Err(works_err),
        }
    } else {
        None
    };

    if let Some((_, _, ref bundle)) = fetched_bundle {
        if avatar_url.is_none() {
            if let Some(ref av) = bundle.author_avatar {
                cache_avatar_if_current(
                    store_mutex,
                    startup_error,
                    image_cache,
                    account_id,
                    &ctx,
                    av,
                )
                .await?;
            }
        }

        if let Some(stop_msg) = bundle.stopped_note.clone() {
            warning = Some(match warning {
                Some(prev) => format!("{prev}；{stop_msg}"),
                None => stop_msg,
            });
        }
    }
    let works_fetched = fetched_bundle
        .as_ref()
        .is_some_and(|(_, _, bundle)| bundle.stopped_note.is_none());
    let source_label = profile_source
        .map(|s| format!("api:{}", s.display_name()))
        .unwrap_or_else(|| "api:Monid".to_string());

    let works_kept = {
        let mut guard = store_mutex
            .lock()
            .map_err(|_| "workspace store lock poisoned".to_string())?;
        let store = guard.as_mut().ok_or_else(|| {
            startup_error
                .unwrap_or("workspace store is not initialized")
                .to_string()
        })?;
        ensure_account_refresh_identity(store, account_id, &ctx)?;

        if let Some(f) = followers {
            store
                .record_account_snapshot(
                    RecordSnapshotParams {
                        account_id: account_id.to_string(),
                        date: today.clone(),
                        followers: f,
                        views: None,
                        likes: None,
                        works: None,
                        source: source_label,
                        captured_at: None,
                        status_override: Some(AccountSnapshotStatus::Active),
                        submitted_by: None,
                        submitted_at: None,
                    },
                    now,
                )
                .map_err(|e| e.to_string())?;
        }

        let kept = if let Some((platform, binding_id, bundle)) = fetched_bundle {
            let kept = store.state_mut().merge_follower_works(
                account_id,
                platform.as_str(),
                &binding_id,
                None,
                bundle.follower_works,
                bundle.videos_state,
                now,
            );
            if let Some(shorts_state) = bundle.shorts_state {
                store.state_mut().merge_follower_works(
                    account_id,
                    platform.as_str(),
                    &binding_id,
                    Some("#shorts"),
                    Vec::new(),
                    shorts_state,
                    now,
                );
            }
            if works_fetched {
                store.state_mut().set_works_fetched_day(account_id, &today);
            }
            kept
        } else {
            store.state().follower_works(account_id).len()
        };

        store
            .state_mut()
            .set_follower_attempt_day(account_id, &today);
        store
            .persist("refresh_account_data")
            .map_err(|e| e.to_string())?;
        kept
    };

    on_progress("done", "刷新完成", 4, 4);

    Ok(RefreshAccountResultDto {
        account_id: account_id.to_string(),
        followers,
        works_kept,
        works_fetched,
        skipped_works_today,
        warning,
        source: profile_source,
    })
}

#[tauri::command]
pub async fn search_gateway_users(
    gateway_router: tauri::State<'_, ManagedGatewayRouter>,
    platform: String,
    keyword: String,
    cursor: Option<BTreeMap<String, String>>,
) -> Result<Vec<GatewayCandidate>, String> {
    let plat = Platform::from_name(&platform).ok_or_else(|| format!("不支持的平台：{platform}"))?;
    let cur = cursor.map(WorksCursor);
    gateway_router
        .router
        .search_users(plat, &keyword, cur.as_ref())
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn resolve_gateway_account(
    gateway_router: tauri::State<'_, ManagedGatewayRouter>,
    platform: String,
    input: String,
) -> Result<Vec<GatewayCandidate>, String> {
    let plat = Platform::from_name(&platform).ok_or_else(|| format!("不支持的平台：{platform}"))?;
    gateway_router
        .router
        .resolve_account(plat, &input)
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn refresh_account_data<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    gateway_router: tauri::State<'_, ManagedGatewayRouter>,
    image_cache: tauri::State<'_, ManagedImageCache>,
    account_id: String,
    mode: Option<RefreshMode>,
) -> Result<RefreshAccountResultDto, String> {
    let app_prog = app.clone();
    let aid_prog = account_id.clone();
    let res = refresh_account_data_with_store(
        &managed.store,
        managed.startup_error(),
        &gateway_router.router,
        &image_cache.cache,
        &account_id,
        mode.unwrap_or_default(),
        move |stage, msg, done, total| {
            let _ = app_prog.emit(
                EVENT_REFRESH_PROGRESS,
                GatewayRefreshProgressEvent {
                    account_id: aid_prog.clone(),
                    stage: stage.to_string(),
                    message: msg.to_string(),
                    done,
                    total,
                },
            );
        },
    )
    .await?;

    let rev = managed.with_store(|s| Ok(s.snapshot().revision))?;
    emit_state_updated(&app, "refresh_account_data", rev);
    Ok(res)
}

#[tauri::command]
pub async fn refresh_all_accounts<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    gateway_router: tauri::State<'_, ManagedGatewayRouter>,
    image_cache: tauri::State<'_, ManagedImageCache>,
    mode: Option<RefreshMode>,
) -> Result<RefreshAllAccountsResultDto, String> {
    let account_ids: Vec<String> = managed.with_store(|store| {
        let bindings = store.state().platform_bindings();
        let ids = store
            .state()
            .accounts()
            .into_iter()
            .filter(|a| {
                a.enabled
                    && Platform::from_name(&a.platform).is_some_and(|p| p.is_api_supported())
                    && bindings.get(&a.id).is_some_and(|b| {
                        normalize_platform_name(&b.platform) == normalize_platform_name(&a.platform)
                    })
            })
            .map(|a| a.id)
            .collect();
        Ok(ids)
    })?;

    let total_accounts = account_ids.len().max(1);
    let mut results = Vec::new();
    let mut errors = BTreeMap::new();

    for (idx, aid) in account_ids.into_iter().enumerate() {
        let app_prog = app.clone();
        let aid_prog = aid.clone();
        match refresh_account_data_with_store(
            &managed.store,
            managed.startup_error(),
            &gateway_router.router,
            &image_cache.cache,
            &aid,
            mode.unwrap_or_default(),
            move |stage, msg, _, _| {
                let _ = app_prog.emit(
                    EVENT_REFRESH_PROGRESS,
                    GatewayRefreshProgressEvent {
                        account_id: aid_prog.clone(),
                        stage: stage.to_string(),
                        message: msg.to_string(),
                        done: idx + 1,
                        total: total_accounts,
                    },
                );
            },
        )
        .await
        {
            Ok(r) => results.push(r),
            Err(e) => {
                errors.insert(aid, e);
            }
        }
    }

    let rev = managed.with_store(|s| Ok(s.snapshot().revision))?;
    emit_state_updated(&app, "refresh_all_accounts", rev);

    Ok(RefreshAllAccountsResultDto {
        updated_count: results.len(),
        results,
        errors,
    })
}

#[tauri::command]
pub async fn refresh_benchmarks<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    gateway_router: tauri::State<'_, ManagedGatewayRouter>,
    image_cache: tauri::State<'_, ManagedImageCache>,
    benchmark_ids: Option<Vec<String>>,
) -> Result<RefreshBenchmarksResultDto, String> {
    let targets: Vec<(String, Platform, String)> = managed.with_store(|store| {
        let list = store
            .state()
            .benchmark_accounts()
            .into_iter()
            .filter(|b| {
                benchmark_ids
                    .as_ref()
                    .is_none_or(|ids| ids.iter().any(|id| id == &b.id))
            })
            .filter_map(|b| Platform::from_name(&b.platform).map(|p| (b.id, p, b.binding)))
            .collect();
        Ok(list)
    })?;

    let mut updated_count = 0usize;
    let mut errors = BTreeMap::new();
    let total = targets.len().max(1);

    for (idx, (id, platform, binding)) in targets.into_iter().enumerate() {
        let _ = app.emit(
            EVENT_REFRESH_PROGRESS,
            GatewayRefreshProgressEvent {
                account_id: id.clone(),
                stage: "benchmark".into(),
                message: "正在刷新对标账号…".into(),
                done: idx + 1,
                total,
            },
        );
        let prof_res = gateway_router
            .router
            .fetch_account_profile(platform, &binding, false)
            .await;
        let works_res = gateway_router
            .router
            .fetch_account_works(platform, &binding, WorksOperation::Videos, None)
            .await;

        if let Ok(page) = &works_res {
            for work in page.works.iter().take(12) {
                if let Some(cover) = work.cover_url.as_deref() {
                    let key = RemoteImageCache::work_cover_file_key(platform.as_str(), &work.id);
                    if let Err(err) = image_cache
                        .cache
                        .ensure_cached(ImageFolder::WorkCovers, &key, cover)
                        .await
                    {
                        let safe_error = err
                            .to_string()
                            .split('?')
                            .next()
                            .unwrap_or("未知错误")
                            .chars()
                            .filter(|ch| !ch.is_control())
                            .take(200)
                            .collect::<String>();
                        eprintln!(
                            "封面缓存失败 platform={} work_id={} error={}",
                            platform.as_str(),
                            work.id,
                            safe_error
                        );
                    }
                }
            }
        }

        let followers = prof_res.as_ref().ok().and_then(|p| p.followers);
        let name = prof_res.as_ref().ok().and_then(|p| p.name.clone());
        let works = works_res.as_ref().ok().map(|p| {
            p.works
                .iter()
                .cloned()
                .map(|w| w.into_follower_work())
                .collect()
        });

        if let (Err(pe), Err(_)) = (&prof_res, &works_res) {
            errors.insert(id, pe.to_string());
            continue;
        }

        managed.with_store_mut(|store| {
            store
                .record_benchmark_refresh(&id, followers, name.as_deref(), works, Utc::now())
                .map_err(|e| e.to_string())
        })?;
        updated_count += 1;
    }

    let rev = managed.with_store(|s| Ok(s.snapshot().revision))?;
    if updated_count > 0 {
        emit_state_updated(&app, "refresh_benchmarks", rev);
    }

    Ok(RefreshBenchmarksResultDto {
        updated_count,
        errors,
    })
}

#[tauri::command]
pub async fn test_gateway_connection(
    config: tauri::State<'_, AppConfig>,
    cred_store: tauri::State<'_, ManagedCredentialStore>,
    gateway_router: tauri::State<'_, ManagedGatewayRouter>,
    source: Option<GatewaySource>,
    temporary_api_key: Option<String>,
) -> Result<ConnectivityStatus, String> {
    let store = cred_store.arc();
    test_gateway_connection_inner(
        &store,
        &gateway_router.router,
        &config,
        source,
        temporary_api_key,
    )
    .await
}

#[tauri::command]
pub async fn get_monid_wallet_balance(
    cred_store: tauri::State<'_, ManagedCredentialStore>,
) -> Result<ConnectivityStatus, String> {
    let store = cred_store.arc();
    get_monid_wallet_balance_inner(&store).await
}

#[tauri::command]
pub fn get_tikhub_monthly_usage(
    config: tauri::State<'_, AppConfig>,
) -> Result<TikHubBudgetUsageDto, String> {
    compute_tikhub_usage(&config)
}

#[tauri::command]
pub async fn get_gateway_connectivity(
    config: tauri::State<'_, AppConfig>,
    cred_store: tauri::State<'_, ManagedCredentialStore>,
) -> Result<GatewayConnectivityDto, String> {
    let store = cred_store.arc();
    get_gateway_connectivity_inner(&store, &config).await
}
