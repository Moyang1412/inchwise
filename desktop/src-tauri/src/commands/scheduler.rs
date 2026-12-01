use super::gateway::{refresh_account_data_with_store, refresh_account_works_with_store, RefreshMode};
use super::{emit_state_updated, EVENT_SCHEDULER_STATUS};
use crate::gateway::{BoxFuture, GatewayRouter, Platform, WorksOperation};
use crate::media::{ImageFolder, RemoteImageCache};
use crate::scheduler::{
    DailyRefreshExecutor, DailyRefreshRecord, DailyRefreshSettings, FollowersRefreshOutcome,
    SchedulerStatusSnapshot, WorksRefreshOutcome,
};
use crate::state::{normalize_platform_name, WorkspaceStore};
use crate::{ManagedScheduler, ManagedWorkspaceStore};
use chrono::Utc;
use std::collections::HashSet;
use std::sync::{Arc, Mutex};
use tauri::{Emitter, Manager};

pub struct DesktopRefreshExecutor<R: tauri::Runtime> {
    app_handle: tauri::AppHandle<R>,
    router: Arc<GatewayRouter>,
    image_cache: Arc<RemoteImageCache>,
    works_synced_in_cycle: Mutex<HashSet<String>>,
}

impl<R: tauri::Runtime> DesktopRefreshExecutor<R> {
    pub fn new(
        app_handle: tauri::AppHandle<R>,
        router: Arc<GatewayRouter>,
        image_cache: Arc<RemoteImageCache>,
    ) -> Self {
        Self {
            app_handle,
            router,
            image_cache,
            works_synced_in_cycle: Mutex::new(HashSet::new()),
        }
    }

    fn bound_accounts_snapshot(&self) -> Vec<String> {
        let managed = self.app_handle.state::<ManagedWorkspaceStore>();
        bound_accounts_from_mutex(&managed.store)
    }
}

fn bound_accounts_from_mutex(store_mutex: &Mutex<Option<WorkspaceStore>>) -> Vec<String> {
    let Ok(guard) = store_mutex.lock() else {
        return Vec::new();
    };
    let Some(store) = guard.as_ref() else {
        return Vec::new();
    };
    let bindings = store.state().platform_bindings();
    store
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
        .collect()
}

pub async fn execute_scheduler_refresh_followers<F>(
    store_mutex: &Mutex<Option<WorkspaceStore>>,
    startup_error: Option<&str>,
    router: &GatewayRouter,
    image_cache: &RemoteImageCache,
    works_synced_in_cycle: &Mutex<HashSet<String>>,
    on_updated: F,
) -> FollowersRefreshOutcome
where
    F: Fn(&str, u64),
{
    if let Ok(mut synced) = works_synced_in_cycle.lock() {
        synced.clear();
    }
    let ids = bound_accounts_from_mutex(store_mutex);
    if ids.is_empty() {
        return FollowersRefreshOutcome::NothingToRefresh;
    }

    let mut updated = 0usize;
    let mut succeeded_ids = Vec::new();
    let mut errors = Vec::new();
    let mut missing_creds_count = 0usize;

    for aid in ids {
        match refresh_account_data_with_store(
            store_mutex,
            startup_error,
            router,
            image_cache,
            &aid,
            RefreshMode::Smart,
            |_, _, _, _| {},
        )
        .await
        {
            Ok(res) => {
                updated += 1;
                if res.works_fetched || res.skipped_works_today {
                    succeeded_ids.push(aid);
                }
            }
            Err(msg) => {
                if msg.contains("API 密钥") {
                    missing_creds_count += 1;
                }
                errors.push(format!("{aid}: {msg}"));
            }
        }
    }

    if updated > 0 {
        if let Ok(mut synced) = works_synced_in_cycle.lock() {
            synced.extend(succeeded_ids);
        }
        if let Ok(guard) = store_mutex.lock() {
            if let Some(store) = guard.as_ref() {
                on_updated("scheduler_refresh", store.snapshot().revision);
            }
        }
    }

    if !errors.is_empty() {
        if updated == 0 && missing_creds_count == errors.len() {
            return FollowersRefreshOutcome::MissingCredentials;
        }
        return FollowersRefreshOutcome::Failed(errors.join("；"));
    }

    FollowersRefreshOutcome::Updated { accounts: updated }
}

pub async fn execute_scheduler_refresh_works<F>(
    store_mutex: &Mutex<Option<WorkspaceStore>>,
    startup_error: Option<&str>,
    router: &GatewayRouter,
    image_cache: &RemoteImageCache,
    works_synced_in_cycle: &Mutex<HashSet<String>>,
    account_ids: Vec<String>,
    on_updated: F,
) -> WorksRefreshOutcome
where
    F: Fn(&str, u64),
{
    let already_synced: HashSet<String> = works_synced_in_cycle
        .lock()
        .map(|mut g| std::mem::take(&mut *g))
        .unwrap_or_default();

    let pending_ids: Vec<String> = account_ids
        .iter()
        .filter(|id| !already_synced.contains(id.as_str()))
        .cloned()
        .collect();

    if pending_ids.is_empty() {
        return WorksRefreshOutcome {
            summary: format!("已同步 {} 个账号作品", account_ids.len()),
            settled: true,
        };
    }

    let mut updated = 0usize;
    let mut errors = Vec::new();
    let mut persisted = false;
    let total_pending = pending_ids.len();

    for aid in pending_ids {
        match refresh_account_works_with_store(store_mutex, startup_error, router, image_cache, &aid)
            .await
        {
            Ok(res) => {
                persisted = true;
                if let Some(note) = res.stopped_note {
                    errors.push(format!("{aid}: {note}"));
                } else {
                    updated += 1;
                }
            }
            Err(msg) => errors.push(format!("{aid}: {msg}")),
        }
    }

    if persisted {
        if let Ok(guard) = store_mutex.lock() {
            if let Some(store) = guard.as_ref() {
                on_updated("scheduler_works", store.snapshot().revision);
            }
        }
    }

    if errors.is_empty() {
        WorksRefreshOutcome {
            summary: format!("已同步 {} 个账号作品", account_ids.len()),
            settled: true,
        }
    } else {
        WorksRefreshOutcome {
            summary: format!(
                "作品同步失败（成功 {updated}/{total_pending}）：{}",
                errors.join("；")
            ),
            settled: false,
        }
    }
}

impl<R: tauri::Runtime> DailyRefreshExecutor for DesktopRefreshExecutor<R> {
    fn begin_refresh_cycle(&self) -> BoxFuture<'_, ()> {
        Box::pin(async move {
            if let Ok(mut synced) = self.works_synced_in_cycle.lock() {
                synced.clear();
            }
        })
    }

    fn has_pending_followers(&self) -> BoxFuture<'_, bool> {
        Box::pin(async move {
            let managed = self.app_handle.state::<ManagedWorkspaceStore>();
            let today = crate::state::local_civil_day(Utc::now());
            managed
                .with_store(|store| {
                    let bindings = store.state().platform_bindings();
                    let attempts = store.state().follower_attempt_days();
                    let snapshots = store.state().account_snapshots();
                    let pending = store.state().accounts().into_iter().any(|a| {
                        if !a.enabled
                            || !Platform::from_name(&a.platform)
                                .is_some_and(|p| p.is_api_supported())
                        {
                            return false;
                        }
                        if !bindings.get(&a.id).is_some_and(|b| {
                            normalize_platform_name(&b.platform)
                                == normalize_platform_name(&a.platform)
                        }) {
                            return false;
                        }
                        let attempted_today =
                            attempts.get(&a.id).is_some_and(|d| d.as_str() == today);
                        let has_today_snap = snapshots
                            .iter()
                            .any(|s| s.account_id == a.id && s.date == today);
                        !attempted_today && !has_today_snap
                    });
                    Ok(pending)
                })
                .unwrap_or(false)
        })
    }

    fn bound_account_ids(&self) -> BoxFuture<'_, Vec<String>> {
        Box::pin(async move { self.bound_accounts_snapshot() })
    }

    fn has_benchmark_accounts(&self) -> BoxFuture<'_, bool> {
        Box::pin(async move {
            let managed = self.app_handle.state::<ManagedWorkspaceStore>();
            managed
                .with_store(|store| Ok(!store.state().benchmark_accounts().is_empty()))
                .unwrap_or(false)
        })
    }

    fn refresh_followers(&self) -> BoxFuture<'_, FollowersRefreshOutcome> {
        Box::pin(async move {
            let managed = self.app_handle.state::<ManagedWorkspaceStore>();
            execute_scheduler_refresh_followers(
                &managed.store,
                managed.startup_error(),
                &self.router,
                &self.image_cache,
                &self.works_synced_in_cycle,
                |reason, rev| emit_state_updated(&self.app_handle, reason, rev),
            )
            .await
        })
    }

    fn refresh_works(&self, account_ids: Vec<String>) -> BoxFuture<'_, WorksRefreshOutcome> {
        Box::pin(async move {
            let managed = self.app_handle.state::<ManagedWorkspaceStore>();
            execute_scheduler_refresh_works(
                &managed.store,
                managed.startup_error(),
                &self.router,
                &self.image_cache,
                &self.works_synced_in_cycle,
                account_ids,
                |reason, rev| emit_state_updated(&self.app_handle, reason, rev),
            )
            .await
        })
    }

    fn refresh_benchmarks(&self) -> BoxFuture<'_, Option<String>> {
        Box::pin(async move {
            let managed = self.app_handle.state::<ManagedWorkspaceStore>();
            let targets: Vec<(String, Platform, String)> = managed
                .with_store(|store| {
                    Ok(store
                        .state()
                        .benchmark_accounts()
                        .into_iter()
                        .filter_map(|b| {
                            Platform::from_name(&b.platform).map(|p| (b.id, p, b.binding))
                        })
                        .collect())
                })
                .unwrap_or_default();
            if targets.is_empty() {
                return None;
            }
            let mut updated = 0usize;
            for (id, platform, binding) in targets {
                let prof = self
                    .router
                    .fetch_account_profile(platform, &binding, false)
                    .await
                    .ok();
                let works_page = self
                    .router
                    .fetch_account_works(platform, &binding, WorksOperation::Videos, None)
                    .await
                    .ok();
                if let Some(page) = works_page.as_ref() {
                    for work in page.works.iter().take(12) {
                        if let Some(cover) = work.cover_url.as_deref() {
                            let key = RemoteImageCache::work_cover_file_key(
                                platform.as_str(),
                                &work.id,
                            );
                            if let Err(err) = self
                                .image_cache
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
                let works = works_page
                    .map(|p| p.works.into_iter().map(|w| w.into_follower_work()).collect());
                if prof.is_some() || works.is_some() {
                    let followers = prof.as_ref().and_then(|p| p.followers);
                    let name = prof.as_ref().and_then(|p| p.name.clone());
                    if managed
                        .with_store_mut(|store| {
                            store
                                .record_benchmark_refresh(
                                    &id,
                                    followers,
                                    name.as_deref(),
                                    works,
                                    Utc::now(),
                                )
                                .map_err(|e| e.to_string())
                        })
                        .is_ok()
                    {
                        updated += 1;
                    }
                }
            }
            if updated > 0 {
                if let Ok(rev) = managed.with_store(|s| Ok(s.snapshot().revision)) {
                    emit_state_updated(&self.app_handle, "scheduler_benchmarks", rev);
                }
            }
            Some(format!("已更新 {updated} 个对标账号"))
        })
    }
}

#[tauri::command]
pub async fn get_scheduler_status(
    scheduler: tauri::State<'_, ManagedScheduler>,
) -> Result<SchedulerStatusSnapshot, String> {
    Ok(scheduler.scheduler.status_snapshot(Utc::now()).await)
}

#[tauri::command]
pub async fn update_scheduler_settings<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    scheduler: tauri::State<'_, ManagedScheduler>,
    settings: DailyRefreshSettings,
) -> Result<SchedulerStatusSnapshot, String> {
    scheduler
        .scheduler
        .update_settings(settings)
        .await
        .map_err(|e| e.to_string())?;
    let snap = scheduler.scheduler.status_snapshot(Utc::now()).await;
    let _ = app.emit(EVENT_SCHEDULER_STATUS, &snap);
    Ok(snap)
}

#[tauri::command]
pub async fn trigger_daily_refresh<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    scheduler: tauri::State<'_, ManagedScheduler>,
) -> Result<DailyRefreshRecord, String> {
    let record = scheduler
        .scheduler
        .trigger_manual()
        .await
        .map_err(|e| e.to_string())?;
    let snap = scheduler.scheduler.status_snapshot(Utc::now()).await;
    let _ = app.emit(EVENT_SCHEDULER_STATUS, &snap);
    if let Ok(rev) = managed.with_store(|s| Ok(s.snapshot().revision)) {
        emit_state_updated(&app, "trigger_daily_refresh", rev);
    }
    Ok(record)
}
