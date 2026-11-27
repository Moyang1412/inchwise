pub mod downloader;
pub mod image_cache;
pub mod protocol;

pub use downloader::{
    BenchmarkDownloadProgress, BenchmarkDownloadedMedia, BenchmarkDownloader, BenchmarkVideoLink,
    BenchmarkVideoMetadata, DownloadCancelToken, SsrfSafeDnsResolver,
};
pub use image_cache::{
    CachedRemoteImage, ImageFolder, RemoteImageCache, SidecarMeta, IMAGE_FETCH_TIMEOUT,
    MAX_IMAGE_BYTES, MAX_IMAGE_REDIRECTS,
};
pub use protocol::{
    build_media_url, build_media_url_for_platform, handle_media_request, register_media_protocol,
    MAX_FULL_RESPONSE_BYTES, MAX_RANGE_CHUNK_BYTES, MEDIA_SCHEME,
};

use serde::Serialize;
use sha2::{Digest, Sha256};
use std::fs::OpenOptions;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::time::{Duration, SystemTime, UNIX_EPOCH};
use thiserror::Error;
use uuid::Uuid;

pub const AVATARS_SUBDIR: &str = "avatars";
pub const WORK_COVERS_SUBDIR: &str = "covers/works";
pub const BENCHMARK_VIDEOS_SUBDIR: &str = "benchmarks/videos";
pub const ALLOWED_MEDIA_TOP_DIRS: [&str; 3] = ["benchmarks", "avatars", "covers"];

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Error)]
#[serde(tag = "code", content = "detail", rename_all = "camelCase")]
pub enum MediaError {
    #[error("无效输入：{0}")]
    InvalidInput(String),
    #[error("安全策略拦截：{0}")]
    NotAllowed(String),
    #[error("媒体文件不存在：{0}")]
    NotFound(String),
    #[error("文件超过大小上限（上限 {max_bytes} 字节）")]
    TooLarge {
        max_bytes: u64,
        actual_bytes: Option<u64>,
    },
    #[error("无效媒体内容：{0}")]
    InvalidMedia(String),
    #[error("HTTP {status}：{detail}")]
    HttpStatus { status: u16, detail: String },
    #[error("网络请求失败：{0}")]
    Network(String),
    #[error("已取消")]
    Cancelled,
    #[error("操作超时：{0}")]
    Timeout(String),
    #[error("外部工具错误：{0}")]
    ExternalTool(String),
    #[error("媒体 I/O 错误：{0}")]
    Io(String),
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    let mut hasher = Sha256::new();
    hasher.update(bytes);
    let digest = hasher.finalize();
    let mut out = String::with_capacity(64);
    for b in digest {
        use std::fmt::Write as _;
        let _ = write!(out, "{b:02x}");
    }
    out
}

pub fn is_safe_media_filename(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 128
        && !name.starts_with('.')
        && !name.contains('/')
        && !name.contains('\\')
        && !name.contains('\0')
        && !name.contains("..")
        && !name.contains(':')
        && name
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

pub(crate) fn is_safe_cache_key_name(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 200
        && !name.starts_with('.')
        && !name.contains('/')
        && !name.contains('\\')
        && !name.contains('\0')
        && !name.contains("..")
        && !name.contains(':')
}

pub(crate) fn ensure_dir_0700_sync(dir: &Path) -> Result<(), MediaError> {
    if let Ok(meta) = std::fs::symlink_metadata(dir) {
        if meta.file_type().is_symlink() {
            return Err(MediaError::NotAllowed(format!(
                "refusing to use symlinked media directory '{}'",
                dir.display()
            )));
        }
        if !meta.is_dir() {
            return Err(MediaError::NotAllowed(format!(
                "media directory path '{}' is not a directory",
                dir.display()
            )));
        }
    }
    std::fs::create_dir_all(dir)
        .map_err(|err| MediaError::Io(format!("unable to create '{}': {err}", dir.display())))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(dir, std::fs::Permissions::from_mode(0o700)).map_err(|err| {
            MediaError::Io(format!(
                "unable to set 0700 permissions on '{}': {err}",
                dir.display()
            ))
        })?;
    }
    Ok(())
}

pub(crate) fn ensure_controlled_subdir_0700_sync(
    root: &Path,
    subdir_parts: &[&str],
) -> Result<PathBuf, MediaError> {
    ensure_dir_0700_sync(root)?;
    let mut current = root.to_path_buf();
    for part in subdir_parts {
        current.push(part);
        ensure_dir_0700_sync(&current)?;
    }
    Ok(current)
}

pub(crate) fn set_file_0600_sync(path: &Path) -> Result<(), MediaError> {
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600)).map_err(|err| {
            MediaError::Io(format!(
                "unable to set 0600 permissions on '{}': {err}",
                path.display()
            ))
        })?;
    }
    #[cfg(not(unix))]
    let _ = path;
    Ok(())
}

#[cfg(unix)]
fn fsync_dir_sync(dir: &Path) {
    if let Ok(file) = std::fs::File::open(dir) {
        let _ = file.sync_all();
    }
}

#[cfg(not(unix))]
fn fsync_dir_sync(_dir: &Path) {}

fn rename_with_retry_sync(src: &Path, dst: &Path) -> std::io::Result<()> {
    #[cfg(windows)]
    {
        let mut last_err = None;
        for attempt in 0..4 {
            match std::fs::rename(src, dst) {
                Ok(()) => return Ok(()),
                Err(err)
                    if err.kind() == std::io::ErrorKind::PermissionDenied && attempt < 3 =>
                {
                    last_err = Some(err);
                    std::thread::sleep(Duration::from_millis(10));
                }
                Err(err) => return Err(err),
            }
        }
        Err(last_err.unwrap_or_else(|| {
            std::io::Error::new(std::io::ErrorKind::PermissionDenied, "rename failed")
        }))
    }
    #[cfg(not(windows))]
    {
        let _ = Duration::from_millis(0);
        std::fs::rename(src, dst)
    }
}

pub(crate) struct TempFileCleanup(pub(crate) Option<PathBuf>);

impl Drop for TempFileCleanup {
    fn drop(&mut self) {
        if let Some(path) = self.0.take() {
            let _ = std::fs::remove_file(path);
        }
    }
}

pub(crate) fn atomic_write_bytes_sync(
    target: &Path,
    tmp_prefix: &str,
    bytes: &[u8],
) -> Result<(), MediaError> {
    let parent = target.parent().ok_or_else(|| {
        MediaError::Io(format!("target '{}' has no parent directory", target.display()))
    })?;
    ensure_dir_0700_sync(parent)?;
    if let Ok(meta) = std::fs::symlink_metadata(target) {
        if meta.file_type().is_symlink() {
            return Err(MediaError::NotAllowed(format!(
                "refusing to overwrite symlink '{}'",
                target.display()
            )));
        }
    }
    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap_or_default()
        .as_nanos();
    let rand_hex = &Uuid::new_v4().simple().to_string()[..8];
    let tmp_name = format!("{tmp_prefix}{}-{nanos}-{rand_hex}.tmp", std::process::id());
    let tmp_path = parent.join(tmp_name);
    let mut cleanup = TempFileCleanup(Some(tmp_path.clone()));

    let mut opts = OpenOptions::new();
    opts.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        opts.mode(0o600);
    }
    let mut file = opts.open(&tmp_path).map_err(|err| {
        MediaError::Io(format!(
            "unable to create temp file '{}': {err}",
            tmp_path.display()
        ))
    })?;
    file.write_all(bytes).map_err(|err| {
        MediaError::Io(format!(
            "unable to write temp file '{}': {err}",
            tmp_path.display()
        ))
    })?;
    file.sync_all().map_err(|err| {
        MediaError::Io(format!(
            "unable to fsync temp file '{}': {err}",
            tmp_path.display()
        ))
    })?;
    drop(file);
    set_file_0600_sync(&tmp_path)?;

    rename_with_retry_sync(&tmp_path, target).map_err(|err| {
        MediaError::Io(format!(
            "unable to rename '{}' -> '{}': {err}",
            tmp_path.display(),
            target.display()
        ))
    })?;
    cleanup.0 = None;
    set_file_0600_sync(target)?;
    fsync_dir_sync(parent);
    Ok(())
}

pub(crate) async fn atomic_write_bytes(
    target: PathBuf,
    tmp_prefix: &'static str,
    bytes: Vec<u8>,
) -> Result<(), MediaError> {
    tokio::task::spawn_blocking(move || atomic_write_bytes_sync(&target, tmp_prefix, &bytes))
        .await
        .map_err(|err| MediaError::Io(format!("atomic write task failed: {err}")))?
}

pub(crate) fn atomic_move_file_sync(src: &Path, dst: &Path) -> Result<(), MediaError> {
    let parent = dst.parent().ok_or_else(|| {
        MediaError::Io(format!("destination '{}' has no parent", dst.display()))
    })?;
    ensure_dir_0700_sync(parent)?;
    if let Ok(meta) = std::fs::symlink_metadata(dst) {
        if meta.file_type().is_symlink() {
            return Err(MediaError::NotAllowed(format!(
                "refusing to overwrite symlink '{}'",
                dst.display()
            )));
        }
    }
    if let Ok(file) = std::fs::File::open(src) {
        let _ = file.sync_all();
    }
    set_file_0600_sync(src)?;
    if rename_with_retry_sync(src, dst).is_err() {
        let bytes = std::fs::read(src).map_err(|err| {
            MediaError::Io(format!("unable to read '{}': {err}", src.display()))
        })?;
        atomic_write_bytes_sync(dst, ".move-", &bytes)?;
        let _ = std::fs::remove_file(src);
        return Ok(());
    }
    set_file_0600_sync(dst)?;
    fsync_dir_sync(parent);
    Ok(())
}
