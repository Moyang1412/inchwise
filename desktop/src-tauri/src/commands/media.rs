use super::workspace::BenchmarkVideoDto;
use super::{emit_state_updated, MediaDownloadProgressEvent, EVENT_DOWNLOAD_PROGRESS};
use crate::media::protocol::build_media_url;
use crate::media::{
    BenchmarkVideoLink, DownloadCancelToken, ImageFolder, MediaError, RemoteImageCache,
};
use crate::state::BenchmarkVideoDownloadState;
use crate::{ManagedActiveDownloads, ManagedBenchmarkDownloader, ManagedImageCache, ManagedWorkspaceStore};
use chrono::Utc;
use serde::Serialize;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
use tauri::Emitter;

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CachedImageDto {
    pub relative_path: String,
    pub playback_url: String,
}

struct DownloadTokenGuard {
    video_id: String,
    tokens: Arc<Mutex<HashMap<String, DownloadCancelToken>>>,
}

impl Drop for DownloadTokenGuard {
    fn drop(&mut self) {
        if let Ok(mut guard) = self.tokens.lock() {
            guard.remove(&self.video_id);
        }
    }
}

pub fn parse_image_folder(raw: &str) -> Result<ImageFolder, String> {
    match raw.trim() {
        "avatars" => Ok(ImageFolder::Avatars),
        "workCovers" | "work_covers" | "covers/works" => Ok(ImageFolder::WorkCovers),
        other => Err(format!("不支持的图片缓存目录：{other}")),
    }
}

pub fn get_media_playback_url_inner(relative_path: &str) -> Result<String, String> {
    build_media_url(relative_path, false).map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn ensure_cached_image(
    image_cache: tauri::State<'_, ManagedImageCache>,
    folder: String,
    key: String,
    url: String,
) -> Result<CachedImageDto, String> {
    let folder_enum = parse_image_folder(&folder)?;
    let safe_key = RemoteImageCache::file_key(&key);
    let cache = Arc::clone(&image_cache.cache);
    let path = cache
        .ensure_cached(folder_enum, &safe_key, &url)
        .await
        .map_err(|e| e.to_string())?;
    let fname = path
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or_else(|| "缓存图片文件名无效。".to_string())?;
    let relative_path = format!("{}/{fname}", folder_enum.relative_path());
    let playback_url = build_media_url(&relative_path, false).map_err(|e| e.to_string())?;
    Ok(CachedImageDto {
        relative_path,
        playback_url,
    })
}

#[tauri::command]
pub fn get_media_playback_url(relative_path: String) -> Result<String, String> {
    get_media_playback_url_inner(&relative_path)
}

#[tauri::command]
pub fn parse_benchmark_video_link(input: String) -> Result<BenchmarkVideoLink, String> {
    BenchmarkVideoLink::extract(&input).map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn download_benchmark_video<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    downloader: tauri::State<'_, ManagedBenchmarkDownloader>,
    active_downloads: tauri::State<'_, ManagedActiveDownloads>,
    video_id: String,
) -> Result<BenchmarkVideoDto, String> {
    let (source_url, root_dir) = managed.with_store(|store| {
        let video = store
            .state()
            .benchmark_videos()
            .into_iter()
            .find(|v| v.id == video_id)
            .ok_or_else(|| "找不到对标视频。".to_string())?;
        Ok((video.source_url, store.paths().root_dir.clone()))
    })?;

    let link = BenchmarkVideoLink::extract(&source_url).map_err(|e| e.to_string())?;
    let token = DownloadCancelToken::new();
    {
        let mut guard = active_downloads
            .tokens
            .lock()
            .map_err(|_| "download lock poisoned".to_string())?;
        if guard.contains_key(&video_id) {
            return Err("该视频正在下载中，请稍候。".into());
        }
        guard.insert(video_id.clone(), token.clone());
    }
    let _guard = DownloadTokenGuard {
        video_id: video_id.clone(),
        tokens: Arc::clone(&active_downloads.tokens),
    };

    let rev_start = managed.with_store_mut(|store| {
        store
            .update_benchmark_video(&video_id, Utc::now(), |v| {
                v.download_state = BenchmarkVideoDownloadState::Downloading;
                v.download_error = None;
            })
            .map_err(|e| e.to_string())?;
        Ok(store.snapshot().revision)
    })?;
    emit_state_updated(&app, "benchmark_download_started", rev_start);
    let _ = app.emit(
        EVENT_DOWNLOAD_PROGRESS,
        MediaDownloadProgressEvent {
            video_id: video_id.clone(),
            fraction: None,
            stage_text: "准备下载…".into(),
            state: "downloading".into(),
            error: None,
        },
    );

    let app_cb = app.clone();
    let vid_cb = video_id.clone();
    let dl = Arc::clone(&downloader.downloader);
    let dl_res = dl
        .download(&video_id, &link, &root_dir, &token, move |prog| {
            let _ = app_cb.emit(
                EVENT_DOWNLOAD_PROGRESS,
                MediaDownloadProgressEvent {
                    video_id: vid_cb.clone(),
                    fraction: prog.fraction,
                    stage_text: prog.stage_text,
                    state: "downloading".into(),
                    error: None,
                },
            );
        })
        .await;

    match dl_res {
        Ok(media) => {
            let (dto, rev) = managed.with_store_mut(|store| {
                let updated = store
                    .update_benchmark_video(&video_id, Utc::now(), |item| {
                        item.local_video_filename = Some(media.video_filename.clone());
                        item.cover_filename = media.cover_filename.clone();
                        item.file_size_bytes = Some(media.file_size_bytes);
                        if let Some(dur) = media.duration_seconds {
                            item.duration_seconds = Some(dur);
                        }
                        item.download_state = BenchmarkVideoDownloadState::Ready;
                        item.download_error = None;
                        if item.title.is_empty() {
                            item.title = media.title.clone();
                        }
                        if item.author.is_empty() {
                            item.author = media.author.clone();
                        }
                        if item.summary_text.is_empty() {
                            item.summary_text = media.summary_text.clone();
                        }
                        if item.published_at.is_none() {
                            item.published_at = media.published_at;
                        }
                        if item.views.is_none() {
                            item.views = media.views;
                        }
                        if item.likes.is_none() {
                            item.likes = media.likes;
                        }
                        if item.comments.is_none() {
                            item.comments = media.comments;
                        }
                        if item.shares.is_none() {
                            item.shares = media.shares;
                        }
                        if item.collects.is_none() {
                            item.collects = media.collects;
                        }
                    })
                    .map_err(|e| e.to_string())?;
                Ok((BenchmarkVideoDto::from(&updated), store.snapshot().revision))
            })?;
            let _ = app.emit(
                EVENT_DOWNLOAD_PROGRESS,
                MediaDownloadProgressEvent {
                    video_id: video_id.clone(),
                    fraction: Some(1.0),
                    stage_text: "下载完成".into(),
                    state: "ready".into(),
                    error: None,
                },
            );
            emit_state_updated(&app, "benchmark_download_finished", rev);
            Ok(dto)
        }
        Err(MediaError::Cancelled) => {
            let (_dto, rev) = managed.with_store_mut(|store| {
                let videos_dir = store.paths().root_dir.join("benchmarks").join("videos");
                let updated = store
                    .update_benchmark_video(&video_id, Utc::now(), |item| {
                        let has_file = item
                            .local_video_filename
                            .as_deref()
                            .is_some_and(|n| videos_dir.join(n).is_file());
                        item.download_state = if has_file {
                            BenchmarkVideoDownloadState::Ready
                        } else {
                            BenchmarkVideoDownloadState::Pending
                        };
                        item.download_error = None;
                    })
                    .map_err(|e| e.to_string())?;
                Ok((BenchmarkVideoDto::from(&updated), store.snapshot().revision))
            })?;
            let _ = app.emit(
                EVENT_DOWNLOAD_PROGRESS,
                MediaDownloadProgressEvent {
                    video_id,
                    fraction: None,
                    stage_text: "已取消".into(),
                    state: "pending".into(),
                    error: None,
                },
            );
            emit_state_updated(&app, "benchmark_download_cancelled", rev);
            Err(MediaError::Cancelled.to_string())
        }
        Err(err) => {
            let msg = err.to_string();
            let rev = managed.with_store_mut(|store| {
                store
                    .update_benchmark_video(&video_id, Utc::now(), |item| {
                        item.download_state = BenchmarkVideoDownloadState::Failed;
                        item.download_error = Some(msg.clone());
                    })
                    .map_err(|e| e.to_string())?;
                Ok(store.snapshot().revision)
            })?;
            let _ = app.emit(
                EVENT_DOWNLOAD_PROGRESS,
                MediaDownloadProgressEvent {
                    video_id,
                    fraction: None,
                    stage_text: "下载失败".into(),
                    state: "failed".into(),
                    error: Some(msg.clone()),
                },
            );
            emit_state_updated(&app, "benchmark_download_failed", rev);
            Err(msg)
        }
    }
}

#[tauri::command]
pub fn cancel_benchmark_download(
    active_downloads: tauri::State<'_, ManagedActiveDownloads>,
    video_id: String,
) -> Result<bool, String> {
    let guard = active_downloads
        .tokens
        .lock()
        .map_err(|_| "download lock poisoned".to_string())?;
    if let Some(token) = guard.get(&video_id) {
        token.cancel();
        Ok(true)
    } else {
        Ok(false)
    }
}
