use super::client::{validate_wav_container, AsrTranscription};
use super::{AiError, DeepSeekClient};
use crate::media::downloader::find_binary;
use crate::media::DownloadCancelToken;
use std::path::{Path, PathBuf};
use std::time::Duration;
use uuid::Uuid;

pub const ASR_SAMPLE_RATE: u32 = 16_000;
pub const ASR_SEGMENT_SECS: u32 = 110;
pub const MAX_CHUNK_SAMPLES: usize = 120 * 16_000;
pub const MAX_TOTAL_SAMPLES: usize = 30 * 60 * 16_000;
pub const FFMPEG_ASR_TIMEOUT: Duration = Duration::from_secs(150);
const MAX_CLAUSE_SPLIT_CHARS: usize = 60;

pub fn format_asr_clock(secs: f64) -> String {
    let total = if secs.is_finite() && secs >= 0.0 {
        secs.floor() as u64
    } else {
        0
    };
    let h = total / 3600;
    let m = (total % 3600) / 60;
    let s = total % 60;
    if h > 0 {
        format!("{h}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

fn split_long_sentence_clauses(sentence: &str) -> Vec<String> {
    let trimmed = sentence.trim();
    if trimmed.is_empty() {
        return Vec::new();
    }
    let chars: Vec<char> = trimmed.chars().collect();
    if chars.len() <= MAX_CLAUSE_SPLIT_CHARS {
        return vec![trimmed.to_string()];
    }

    let mut result = Vec::new();
    let mut start_idx = 0usize;
    let total = chars.len();
    while start_idx < total {
        if total - start_idx <= MAX_CLAUSE_SPLIT_CHARS {
            let tail: String = chars[start_idx..].iter().collect();
            let clean = tail.trim();
            if !clean.is_empty() {
                result.push(clean.to_string());
            }
            break;
        }

        let target_end = (start_idx + MAX_CLAUSE_SPLIT_CHARS).min(total);
        let search_min = start_idx + 18;
        let mut split_at = None;
        for i in (search_min..target_end).rev() {
            if matches!(chars[i], '，' | '；' | ',' | ';') {
                split_at = Some(i + 1);
                break;
            }
        }
        if split_at.is_none() {
            for i in (search_min..target_end).rev() {
                if chars[i].is_whitespace() {
                    split_at = Some(i + 1);
                    break;
                }
            }
        }
        let end_idx = split_at.unwrap_or(target_end);
        let slice_str: String = chars[start_idx..end_idx].iter().collect();
        let clean = slice_str.trim();
        if !clean.is_empty() {
            result.push(clean.to_string());
        }
        start_idx = end_idx;
        while start_idx < total && chars[start_idx].is_whitespace() {
            start_idx += 1;
        }
    }
    result
}

pub fn split_transcript_sentences(text: &str) -> Vec<String> {
    let mut raw_sentences = Vec::new();
    for line in text.lines() {
        let trimmed_line = line.trim();
        if trimmed_line.is_empty() {
            continue;
        }
        let chars: Vec<char> = trimmed_line.chars().collect();
        let mut buf = String::new();
        for (i, &ch) in chars.iter().enumerate() {
            buf.push(ch);
            let is_cjk_end = matches!(ch, '。' | '！' | '？' | '!' | '?');
            let is_ascii_period_end = ch == '.'
                && !(i > 0
                    && i + 1 < chars.len()
                    && chars[i - 1].is_ascii_digit()
                    && chars[i + 1].is_ascii_digit())
                && chars
                    .get(i + 1)
                    .is_none_or(|next| next.is_whitespace() || matches!(next, '"' | '\'' | '”' | '」' | ')'));
            if is_cjk_end || is_ascii_period_end {
                let piece = buf.trim().to_string();
                if !piece.is_empty() {
                    raw_sentences.push(piece);
                }
                buf.clear();
            }
        }
        let rem = buf.trim().to_string();
        if !rem.is_empty() {
            raw_sentences.push(rem);
        }
    }

    let mut out: Vec<String> = Vec::new();
    for sentence in raw_sentences {
        let is_punct_only = sentence.chars().all(|c| {
            matches!(
                c,
                '。' | '！' | '？' | '!' | '?' | '.' | '，' | ',' | '；' | ';' | '"' | '”' | '」'
            ) || c.is_whitespace()
        });
        if is_punct_only {
            if let Some(last) = out.last_mut() {
                last.push_str(&sentence);
            }
            continue;
        }
        out.extend(split_long_sentence_clauses(&sentence));
    }
    out
}

pub fn format_chunk_with_timestamps(
    transcription: &AsrTranscription,
    chunk_start_secs: f64,
    chunk_duration_secs: f64,
) -> Vec<String> {
    if !transcription.segments.is_empty() {
        let mut lines = Vec::new();
        for seg in &transcription.segments {
            let abs_start = (chunk_start_secs + seg.start).max(0.0);
            let pieces = split_transcript_sentences(&seg.text);
            if pieces.len() <= 1 {
                let clean = seg.text.trim();
                if !clean.is_empty() {
                    lines.push(format!("[{}] {clean}", format_asr_clock(abs_start)));
                }
                continue;
            }
            let seg_span = seg
                .end
                .map(|e| (e - seg.start).max(0.0))
                .unwrap_or(0.0);
            let total_chars: usize = pieces
                .iter()
                .map(|s| s.chars().filter(|c| !c.is_whitespace()).count().max(1))
                .sum();
            let mut acc_chars = 0usize;
            for piece in pieces {
                let offset = if seg_span > 0.0 && total_chars > 0 {
                    seg_span * (acc_chars as f64 / total_chars as f64)
                } else {
                    0.0
                };
                lines.push(format!("[{}] {piece}", format_asr_clock(abs_start + offset)));
                acc_chars += piece.chars().filter(|c| !c.is_whitespace()).count().max(1);
            }
        }
        if !lines.is_empty() {
            return lines;
        }
    }

    let sentences = split_transcript_sentences(&transcription.text);
    if sentences.is_empty() {
        return Vec::new();
    }
    let dur = chunk_duration_secs.max(0.0);
    let total_chars: usize = sentences
        .iter()
        .map(|s| s.chars().filter(|c| !c.is_whitespace()).count().max(1))
        .sum();
    let mut acc_chars = 0usize;
    let mut lines = Vec::with_capacity(sentences.len());
    for sentence in sentences {
        let offset = if dur > 0.0 && total_chars > 0 {
            dur * (acc_chars as f64 / total_chars as f64)
        } else {
            0.0
        };
        lines.push(format!(
            "[{}] {sentence}",
            format_asr_clock(chunk_start_secs + offset)
        ));
        acc_chars += sentence.chars().filter(|c| !c.is_whitespace()).count().max(1);
    }
    lines
}

struct TempDirGuard {
    path: PathBuf,
}

impl TempDirGuard {
    fn create_0700() -> Result<Self, AiError> {
        let dir = std::env::temp_dir().join(format!("inchwise-speech-{}", Uuid::new_v4().simple()));
        std::fs::create_dir_all(&dir)
            .map_err(|err| AiError::Io(format!("无法创建临时语音目录：{err}")))?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&dir, std::fs::Permissions::from_mode(0o700))
                .map_err(|err| AiError::Io(format!("无法设置临时语音目录权限：{err}")))?;
        }
        Ok(Self { path: dir })
    }

    fn path(&self) -> &Path {
        &self.path
    }
}

impl Drop for TempDirGuard {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.path);
    }
}

pub fn resolve_ffmpeg_binary() -> Option<PathBuf> {
    if let Some(found) = find_binary("ffmpeg") {
        return Some(found);
    }
    #[cfg(windows)]
    {
        if let Ok(program_files) = std::env::var("ProgramFiles") {
            let candidate = PathBuf::from(program_files)
                .join("ffmpeg")
                .join("bin")
                .join("ffmpeg.exe");
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

pub fn build_ffmpeg_asr_args(source_path: &Path, output_dir: &Path) -> Vec<String> {
    let output_pattern = output_dir.join("speech-%04d.wav");
    vec![
        "-hide_banner".into(),
        "-loglevel".into(),
        "error".into(),
        "-nostdin".into(),
        "-protocol_whitelist".into(),
        "file".into(),
        "-format_whitelist".into(),
        "wav,mp3,aac,mov,matroska,webm,flac,ogg,aiff,caf,mpegts,avi,mpeg,asf".into(),
        "-i".into(),
        source_path.to_string_lossy().into_owned(),
        "-map".into(),
        "0:a:0".into(),
        "-vn".into(),
        "-sn".into(),
        "-dn".into(),
        "-ac".into(),
        "1".into(),
        "-ar".into(),
        ASR_SAMPLE_RATE.to_string(),
        "-c:a".into(),
        "pcm_s16le".into(),
        "-t".into(),
        "1801".into(),
        "-f".into(),
        "segment".into(),
        "-segment_time".into(),
        ASR_SEGMENT_SECS.to_string(),
        "-reset_timestamps".into(),
        "1".into(),
        "-segment_format".into(),
        "wav".into(),
        output_pattern.to_string_lossy().into_owned(),
    ]
}

pub async fn transcribe_video_file<F>(
    source_path: &Path,
    client: &DeepSeekClient,
    cancel: &DownloadCancelToken,
    on_progress: F,
) -> Result<String, AiError>
where
    F: Fn(usize, usize) + Send + Sync,
{
    let ffmpeg = resolve_ffmpeg_binary().ok_or_else(|| {
        AiError::ExternalTool("没有找到 FFmpeg。请安装 FFmpeg 后再转写音频或视频。".into())
    })?;
    transcribe_video_file_with_ffmpeg(source_path, &ffmpeg, client, cancel, on_progress).await
}

pub async fn transcribe_video_file_with_ffmpeg<F>(
    source_path: &Path,
    ffmpeg_executable: &Path,
    client: &DeepSeekClient,
    cancel: &DownloadCancelToken,
    on_progress: F,
) -> Result<String, AiError>
where
    F: Fn(usize, usize) + Send + Sync,
{
    if cancel.is_cancelled() {
        return Err(AiError::Cancelled);
    }
    let meta = std::fs::symlink_metadata(source_path).map_err(|_| {
        AiError::InvalidInput("请选择本地音频或视频文件。".into())
    })?;
    if meta.file_type().is_symlink() || !meta.is_file() {
        return Err(AiError::InvalidInput("请选择有效的本地常规音视频文件（不支持符号链接）。".into()));
    }
    let temp_dir = TempDirGuard::create_0700()?;
    let args = build_ffmpeg_asr_args(source_path, temp_dir.path());

    run_ffmpeg_segment(ffmpeg_executable, &args, cancel).await?;

    if cancel.is_cancelled() {
        return Err(AiError::Cancelled);
    }

    let mut chunk_paths: Vec<PathBuf> = std::fs::read_dir(temp_dir.path())
        .map_err(|err| AiError::Io(format!("读取切片目录失败：{err}")))?
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| {
            p.file_name()
                .and_then(|n| n.to_str())
                .is_some_and(|n| n.starts_with("speech-") && n.ends_with(".wav"))
        })
        .collect();
    chunk_paths.sort_by(|a, b| a.file_name().cmp(&b.file_name()));

    if chunk_paths.is_empty() {
        return Err(AiError::InvalidInput("音频提取后未生成有效语音切片。".into()));
    }

    let mut validated_chunks: Vec<(Vec<u8>, f64, f64)> = Vec::with_capacity(chunk_paths.len());
    let mut total_samples: usize = 0;

    for chunk_path in &chunk_paths {
        let bytes = std::fs::read(chunk_path)
            .map_err(|err| AiError::Io(format!("读取语音切片失败：{err}")))?;
        let (sample_rate, samples) = validate_wav_container(&bytes)?;
        if sample_rate != ASR_SAMPLE_RATE {
            return Err(AiError::InvalidInput(format!(
                "语音切片采样率异常（期望 16000 Hz，实际 {sample_rate} Hz）。"
            )));
        }
        if samples == 0 || samples > MAX_CHUNK_SAMPLES {
            return Err(AiError::InvalidInput(
                "单个语音切片超过 120 秒上限或为空。".into(),
            ));
        }
        let chunk_start_secs = total_samples as f64 / ASR_SAMPLE_RATE as f64;
        let chunk_duration_secs = samples as f64 / ASR_SAMPLE_RATE as f64;
        total_samples = total_samples
            .checked_add(samples)
            .ok_or_else(|| AiError::InvalidInput("音频总长度超出上限。".into()))?;
        if total_samples > MAX_TOTAL_SAMPLES {
            return Err(AiError::InvalidInput(
                "音频超过 30 分钟上限，暂不支持整条转写。".into(),
            ));
        }
        validated_chunks.push((bytes, chunk_start_secs, chunk_duration_secs));
    }

    let total = validated_chunks.len();
    let mut timed_lines: Vec<String> = Vec::new();

    for (idx, (wav_bytes, chunk_start_secs, chunk_duration_secs)) in
        validated_chunks.into_iter().enumerate()
    {
        if cancel.is_cancelled() {
            return Err(AiError::Cancelled);
        }
        on_progress(idx + 1, total);

        let result = tokio::select! {
            _ = cancel.cancelled() => return Err(AiError::Cancelled),
            res = client.transcribe_wav_timed(&wav_bytes) => res,
        };
        let transcription = match result {
            Ok(t) => t,
            Err(AiError::Cancelled) => return Err(AiError::Cancelled),
            Err(err) => {
                return Err(AiError::ExternalTool(format!(
                    "第 {}/{} 段未完成；这次没有生成完整转写。{}",
                    idx + 1,
                    total,
                    err
                )));
            }
        };
        timed_lines.extend(format_chunk_with_timestamps(
            &transcription,
            chunk_start_secs,
            chunk_duration_secs,
        ));
    }

    if timed_lines.is_empty() {
        return Err(AiError::MalformedResponse("音轨中未识别到语音。".into()));
    }

    Ok(timed_lines.join("\n"))
}

async fn run_ffmpeg_segment(
    executable: &Path,
    args: &[String],
    cancel: &DownloadCancelToken,
) -> Result<(), AiError> {
    #[cfg(windows)]
    use crate::sidecar::{WindowsJobGuard, WindowsJobPolicy};

    let mut cmd = tokio::process::Command::new(executable);
    cmd.args(args)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::piped())
        .kill_on_drop(true);

    crate::sidecar::configure_subprocess_platform(&mut cmd);

    let mut child = cmd
        .spawn()
        .map_err(|err| AiError::ExternalTool(format!("无法启动 FFmpeg：{err}")))?;

    #[cfg(windows)]
    let job_guard = WindowsJobGuard::create_and_assign(&child, WindowsJobPolicy::KillOnClose);

    let stderr = child.stderr.take();
    let stderr_task = tokio::spawn(async move {
        use tokio::io::AsyncReadExt;
        let mut buf = Vec::new();
        if let Some(err_io) = stderr {
            let _ = err_io.take(4096).read_to_end(&mut buf).await;
        }
        String::from_utf8_lossy(&buf).trim().to_string()
    });

    let sleep_timeout = tokio::time::sleep(FFMPEG_ASR_TIMEOUT);
    tokio::pin!(sleep_timeout);

    let status = tokio::select! {
        _ = cancel.cancelled() => {
            #[cfg(windows)]
            crate::sidecar::kill_child_tree(&mut child, false, job_guard.as_ref()).await;
            #[cfg(not(windows))]
            crate::sidecar::kill_child_tree(&mut child, false).await;
            let _ = stderr_task.await;
            return Err(AiError::Cancelled);
        }
        _ = &mut sleep_timeout => {
            #[cfg(windows)]
            crate::sidecar::kill_child_tree(&mut child, false, job_guard.as_ref()).await;
            #[cfg(not(windows))]
            crate::sidecar::kill_child_tree(&mut child, false).await;
            let _ = stderr_task.await;
            return Err(AiError::Timeout("FFmpeg 音频切分超时。".into()));
        }
        wait_res = child.wait() => {
            wait_res.map_err(|err| AiError::ExternalTool(format!("等待 FFmpeg 退出失败：{err}")))?
        }
    };

    let stderr_msg = stderr_task.await.unwrap_or_default();
    if !status.success() {
        let code = status.code().unwrap_or(-1);
        let detail = if stderr_msg.is_empty() {
            format!("FFmpeg 退出码 {code}")
        } else {
            stderr_msg
        };
        return Err(AiError::ExternalTool(format!("音频提取失败：{detail}")));
    }

    Ok(())
}
