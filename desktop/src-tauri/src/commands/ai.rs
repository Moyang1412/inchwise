use super::{emit_state_updated, TranscribeProgressEvent, EVENT_TRANSCRIBE_PROGRESS};
use crate::ai::{
    analyze_benchmark_structure as run_benchmark_study, load_work_comments,
    summarize_work_comments_ai as run_comment_insights_ai, transcribe_video_file,
    AiCommentInsight, DeepSeekClient, LocalCommentInsights, WorkComment,
};
use crate::media::DownloadCancelToken;
use crate::state::BenchmarkVideo;
use crate::{ManagedActiveTranscriptions, ManagedCredentialStore, ManagedWorkspaceStore};
use chrono::Utc;
use serde::Serialize;
use tauri::Emitter;

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct BrandCommentInsightsDto {
    pub insights: LocalCommentInsights,
    pub works: usize,
}

fn benchmark_input_matches(
    snapshot: &(String, String, String),
    current: Option<(&str, &str, &str)>,
) -> bool {
    current.is_some_and(|(title, summary_text, transcript)| {
        snapshot.0 == title && snapshot.1 == summary_text && snapshot.2 == transcript
    })
}

struct TranscribeTokenGuard {
    video_id: String,
    tokens: std::sync::Arc<std::sync::Mutex<std::collections::HashMap<String, DownloadCancelToken>>>,
}

impl Drop for TranscribeTokenGuard {
    fn drop(&mut self) {
        if let Ok(mut guard) = self.tokens.lock() {
            guard.remove(&self.video_id);
        }
    }
}

#[tauri::command]
pub fn analyze_work_comments_local(
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    account_id: String,
    work_id: String,
    keyword_limit: Option<usize>,
    question_limit: Option<usize>,
) -> Result<Option<LocalCommentInsights>, String> {
    let root_dir = managed.with_store(|store| Ok(store.paths().root_dir.clone()))?;
    let Some(file) = load_work_comments(&root_dir, &account_id, &work_id).map_err(|e| e.to_string())?
    else {
        return Ok(None);
    };
    if file.comments.is_empty() {
        return Ok(None);
    }
    Ok(Some(LocalCommentInsights::make(
        &file.comments,
        keyword_limit.unwrap_or(8),
        question_limit.unwrap_or(5),
    )))
}

#[tauri::command]
pub fn get_brand_comment_insights(
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    brand: Option<String>,
) -> Result<Option<BrandCommentInsightsDto>, String> {
    let (root_dir, refs) = managed.with_store(|store| {
        let clean_brand = brand
            .as_deref()
            .map(str::trim)
            .filter(|s| !s.is_empty())
            .map(ToString::to_string);
        let refs: Vec<(String, String)> = store
            .state()
            .all_published_works()
            .into_iter()
            .filter(|w| clean_brand.as_deref().is_none_or(|b| w.brand == b))
            .map(|w| (w.account_id, w.work_id))
            .collect();
        Ok((store.paths().root_dir.clone(), refs))
    })?;

    let mut all_comments: Vec<WorkComment> = Vec::new();
    let mut works = 0usize;
    for (account_id, work_id) in refs {
        if let Ok(Some(file)) = load_work_comments(&root_dir, &account_id, &work_id) {
            if !file.comments.is_empty() {
                all_comments.extend(file.comments);
                works += 1;
            }
        }
    }
    if all_comments.is_empty() {
        return Ok(None);
    }
    Ok(Some(BrandCommentInsightsDto {
        insights: LocalCommentInsights::make(&all_comments, 12, 8),
        works,
    }))
}

#[tauri::command]
pub async fn summarize_work_comments_ai(
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    cred_store: tauri::State<'_, ManagedCredentialStore>,
    account_id: String,
    work_id: String,
    title: String,
    platform: String,
) -> Result<AiCommentInsight, String> {
    let root_dir = managed.with_store(|store| Ok(store.paths().root_dir.clone()))?;
    let file = load_work_comments(&root_dir, &account_id, &work_id)
        .map_err(|e| e.to_string())?
        .ok_or_else(|| "暂无已拉取的评论数据。".to_string())?;
    let client = DeepSeekClient::from_credential_store(cred_store.inner().inner())
        .map_err(|e| e.to_string())?;
    run_comment_insights_ai(&client, &title, &platform, &file.comments, Utc::now())
        .await
        .map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn transcribe_benchmark_video<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    cred_store: tauri::State<'_, ManagedCredentialStore>,
    active_transcriptions: tauri::State<'_, ManagedActiveTranscriptions>,
    video_id: String,
) -> Result<String, String> {
    let (restore_epoch, expected_filename, source_path) = {
        let _workspace_guard = super::gateway::workspace_refresh_barrier().read_owned().await;
        let epoch = super::gateway::workspace_restore_epoch();
        let (fname, path) = managed.with_store(|store| {
            let video = store
                .state()
                .benchmark_videos()
                .into_iter()
                .find(|v| v.id == video_id)
                .ok_or_else(|| "找不到对标视频。".to_string())?;
            let fname = video
                .local_video_filename
                .as_deref()
                .filter(|n| BenchmarkVideo::is_safe_filename(n))
                .ok_or_else(|| "请先下载或导入本地视频。".to_string())?
                .to_string();
            let path = store
                .paths()
                .root_dir
                .join("benchmarks")
                .join("videos")
                .join(&fname);
            if !path.is_file() {
                return Err("本地视频文件不存在，请重新下载或导入。".into());
            }
            Ok((fname, path))
        })?;
        (epoch, fname, path)
    };

    let client = DeepSeekClient::from_credential_store(cred_store.inner().inner())
        .map_err(|e| e.to_string())?;

    let token = DownloadCancelToken::new();
    {
        let mut guard = active_transcriptions
            .tokens
            .lock()
            .map_err(|_| "transcription lock poisoned".to_string())?;
        if guard.contains_key(&video_id) {
            return Err("该视频正在转写中，请稍候。".into());
        }
        guard.insert(video_id.clone(), token.clone());
    }
    let _guard = TranscribeTokenGuard {
        video_id: video_id.clone(),
        tokens: std::sync::Arc::clone(&active_transcriptions.tokens),
    };

    let app_cb = app.clone();
    let vid_cb = video_id.clone();
    let transcript = transcribe_video_file(&source_path, &client, &token, move |done, total| {
        let _ = app_cb.emit(
            EVENT_TRANSCRIBE_PROGRESS,
            TranscribeProgressEvent {
                video_id: vid_cb.clone(),
                done,
                total,
            },
        );
    })
    .await
    .map_err(|e| e.to_string())?;

    if transcript.trim().is_empty() {
        return Err("未生成转写内容。".into());
    }

    let rev = {
        let _workspace_guard = super::gateway::workspace_refresh_barrier().read_owned().await;
        if super::gateway::workspace_restore_epoch() != restore_epoch {
            return Err("工作区已恢复备份，已中止写入旧转写结果。".into());
        }
        managed.with_store_mut(|store| {
            let still_matches = store
                .state()
                .benchmark_videos()
                .into_iter()
                .find(|v| v.id == video_id)
                .and_then(|v| v.local_video_filename)
                .is_some_and(|f| f == expected_filename);
            if !still_matches {
                return Err("对标视频已被替换或删除，已中止写入旧转写结果。".into());
            }
            store
                .update_benchmark_video(&video_id, Utc::now(), |v| {
                    v.transcript = transcript.clone();
                })
                .map_err(|e| e.to_string())?;
            Ok(store.snapshot().revision)
        })?
    };
    emit_state_updated(&app, "transcribe_benchmark_video", rev);
    Ok(transcript)
}

#[tauri::command]
pub fn cancel_benchmark_transcribe(
    active_transcriptions: tauri::State<'_, ManagedActiveTranscriptions>,
    video_id: String,
) -> Result<bool, String> {
    let guard = active_transcriptions
        .tokens
        .lock()
        .map_err(|_| "transcription lock poisoned".to_string())?;
    if let Some(token) = guard.get(&video_id) {
        token.cancel();
        Ok(true)
    } else {
        Ok(false)
    }
}

#[tauri::command]
pub async fn analyze_benchmark_structure<R: tauri::Runtime>(
    app: tauri::AppHandle<R>,
    managed: tauri::State<'_, ManagedWorkspaceStore>,
    cred_store: tauri::State<'_, ManagedCredentialStore>,
    video_id: String,
) -> Result<String, String> {
    let (restore_epoch, video, input_fingerprint) = {
        let _workspace_guard = super::gateway::workspace_refresh_barrier().read_owned().await;
        let epoch = super::gateway::workspace_restore_epoch();
        let video = managed.with_store(|store| {
            store
                .state()
                .benchmark_videos()
                .into_iter()
                .find(|v| v.id == video_id)
                .ok_or_else(|| "找不到对标视频。".to_string())
        })?;
        let input_fingerprint = (
            video.title.clone(),
            video.summary_text.clone(),
            video.transcript.clone(),
        );
        (epoch, video, input_fingerprint)
    };

    let client = DeepSeekClient::from_credential_store(cred_store.inner().inner())
        .map_err(|e| e.to_string())?;
    let breakdown = run_benchmark_study(&client, &video)
        .await
        .map_err(|e| e.to_string())?;

    let rev = {
        let _workspace_guard = super::gateway::workspace_refresh_barrier().read_owned().await;
        if super::gateway::workspace_restore_epoch() != restore_epoch {
            return Err("工作区已恢复备份，已中止写入旧分析结果。".into());
        }
        managed.with_store_mut(|store| {
            let current = store
                .state()
                .benchmark_videos()
                .into_iter()
                .find(|v| v.id == video_id);
            let Some(current) = current else {
                return Err("对标视频信息已更新或删除，已中止写入旧分析结果。".into());
            };
            if !benchmark_input_matches(
                &input_fingerprint,
                Some((&current.title, &current.summary_text, &current.transcript)),
            ) {
                return Err("对标视频信息已更新或删除，已中止写入旧分析结果。".into());
            }
            store
                .update_benchmark_video(&video_id, Utc::now(), |v| {
                    v.ai_breakdown = breakdown.clone();
                })
                .map_err(|e| e.to_string())?;
            Ok(store.snapshot().revision)
        })?
    };
    emit_state_updated(&app, "analyze_benchmark_structure", rev);
    Ok(breakdown)
}

#[cfg(test)]
mod tests {
    use super::benchmark_input_matches;

    #[test]
    fn benchmark_input_fingerprint_rejects_changed_or_deleted_video() {
        let snapshot = ("标题".to_string(), "简介".to_string(), "逐字稿".to_string());
        assert!(benchmark_input_matches(
            &snapshot,
            Some(("标题", "简介", "逐字稿"))
        ));
        assert!(!benchmark_input_matches(
            &snapshot,
            Some(("标题已改", "简介", "逐字稿"))
        ));
        assert!(!benchmark_input_matches(&snapshot, None));
    }
}
