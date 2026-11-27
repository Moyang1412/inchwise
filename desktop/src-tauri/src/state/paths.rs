use super::StateError;
use std::collections::VecDeque;
use std::ffi::OsString;
use std::io::ErrorKind;
use std::path::{Component, Path, PathBuf, Prefix};

#[derive(Debug, Clone, Default)]
pub struct EnvRoots<'a> {
    pub home_dir: Option<&'a str>,
    pub appdata_dir: Option<&'a str>,
    pub userprofile_dir: Option<&'a str>,
    pub xdg_data_home: Option<&'a str>,
}

/// Validates and trims a workspace root path, rejecting empty/blank/flag-like values,
/// existing non-directory paths (or dangling symlinks), and (when `is_isolated_root` is true)
/// filesystem roots as well as any path equal to, nested under, or containing protected
/// real/legacy user data directories.
pub fn validate_workspace_root(
    root_dir: &Path,
    is_isolated_root: bool,
    env: &EnvRoots<'_>,
) -> Result<PathBuf, StateError> {
    let clean_root = trim_and_check_root_syntax(root_dir)?;
    let abs_candidate = absolutize_path(&clean_root)?;
    let resolved_candidate = resolve_path_top_down(&abs_candidate, true, false)?;

    if is_isolated_root {
        if is_filesystem_root(&resolved_candidate) {
            return Err(StateError::InvalidRoot(format!(
                "isolated workspace root '{}' must not be a filesystem root",
                clean_root.display()
            )));
        }

        let lex_candidate = normalize_lexical(&abs_candidate);
        let protected = protected_workspace_dirs(env);
        for prot_dir in protected {
            let abs_prot = match absolutize_path(&prot_dir) {
                Ok(p) => p,
                Err(_) => prot_dir.clone(),
            };
            let lex_prot = normalize_lexical(&abs_prot);
            let mut prot_variants = vec![lex_prot.clone()];
            if let Ok(resolved_prot) = resolve_path_top_down(&abs_prot, false, true) {
                if resolved_prot != lex_prot {
                    prot_variants.push(resolved_prot);
                }
            }

            for variant in &prot_variants {
                if is_same_or_descendant(&resolved_candidate, variant)
                    || is_same_or_descendant(variant, &resolved_candidate)
                    || is_same_or_descendant(&lex_candidate, variant)
                    || is_same_or_descendant(variant, &lex_candidate)
                    || unix_identity_overlaps(&resolved_candidate, variant)
                    || unix_identity_overlaps(variant, &resolved_candidate)
                {
                    return Err(StateError::InvalidRoot(format!(
                        "isolated workspace root '{}' overlaps protected user data directory '{}'",
                        clean_root.display(),
                        prot_dir.display()
                    )));
                }
            }
        }
    }

    Ok(clean_root)
}

pub(crate) fn env_roots_from_process() -> (
    Option<String>,
    Option<String>,
    Option<String>,
    Option<String>,
) {
    (
        std::env::var("HOME").ok(),
        std::env::var("APPDATA").ok(),
        std::env::var("USERPROFILE").ok(),
        std::env::var("XDG_DATA_HOME").ok(),
    )
}

fn trim_and_check_root_syntax(root: &Path) -> Result<PathBuf, StateError> {
    let os = root.as_os_str();
    if let Some(text) = os.to_str() {
        let trimmed = text.trim();
        if trimmed.is_empty() || trimmed.starts_with('-') {
            return Err(StateError::InvalidRoot(
                "root directory must not be empty, blank, or start with '-'".into(),
            ));
        }
        return Ok(PathBuf::from(trimmed));
    }

    #[cfg(unix)]
    {
        use std::os::unix::ffi::{OsStrExt, OsStringExt};
        let bytes = os.as_bytes();
        let start = bytes
            .iter()
            .position(|b| !b.is_ascii_whitespace())
            .unwrap_or(bytes.len());
        let end = bytes
            .iter()
            .rposition(|b| !b.is_ascii_whitespace())
            .map_or(start, |idx| idx + 1);
        let trimmed = &bytes[start..end];
        if trimmed.is_empty() || trimmed.starts_with(b"-") {
            return Err(StateError::InvalidRoot(
                "root directory must not be empty, blank, or start with '-'".into(),
            ));
        }
        return Ok(PathBuf::from(OsString::from_vec(trimmed.to_vec())));
    }

    #[cfg(windows)]
    {
        use std::os::windows::ffi::{OsStrExt, OsStringExt};
        let units: Vec<u16> = os.encode_wide().collect();
        let is_ws = |u: u16| u <= 0x7f && (u as u8).is_ascii_whitespace();
        let start = units.iter().position(|&u| !is_ws(u)).unwrap_or(units.len());
        let end = units
            .iter()
            .rposition(|&u| !is_ws(u))
            .map_or(start, |idx| idx + 1);
        let trimmed = &units[start..end];
        if trimmed.is_empty() || trimmed[0] == b'-' as u16 {
            return Err(StateError::InvalidRoot(
                "root directory must not be empty, blank, or start with '-'".into(),
            ));
        }
        return Ok(PathBuf::from(OsString::from_wide(trimmed)));
    }

    #[allow(unreachable_code)]
    Err(StateError::InvalidRoot(
        "unsupported non-UTF-8 workspace root path".into(),
    ))
}

fn absolutize_path(path: &Path) -> Result<PathBuf, StateError> {
    if path.is_absolute() {
        Ok(path.to_path_buf())
    } else {
        let cwd = std::env::current_dir().map_err(|err| {
            StateError::InvalidRoot(format!("unable to resolve current working directory: {err}"))
        })?;
        Ok(cwd.join(path))
    }
}

const MAX_SYMLINK_HOPS: usize = 40;

#[derive(Debug, Clone)]
enum PathStep {
    CurDir,
    ParentDir,
    Normal(OsString),
}

fn is_filesystem_root(path: &Path) -> bool {
    let cleaned = strip_windows_verbatim(path);
    !cleaned
        .components()
        .any(|comp| matches!(comp, Component::Normal(_)))
}

fn extract_root_and_steps(path: &Path) -> Result<(PathBuf, VecDeque<PathStep>), StateError> {
    let cleaned = strip_windows_verbatim(path);
    let mut root = PathBuf::new();
    let mut has_root_or_prefix = false;
    let mut steps = VecDeque::new();
    let mut in_prefix = true;

    for comp in cleaned.components() {
        match comp {
            Component::Prefix(p) if in_prefix => {
                root.push(p.as_os_str());
                has_root_or_prefix = true;
            }
            Component::RootDir if in_prefix => {
                root.push(comp.as_os_str());
                has_root_or_prefix = true;
                in_prefix = false;
            }
            Component::Prefix(_) | Component::RootDir => {}
            Component::CurDir => {
                in_prefix = false;
                steps.push_back(PathStep::CurDir);
            }
            Component::ParentDir => {
                in_prefix = false;
                steps.push_back(PathStep::ParentDir);
            }
            Component::Normal(seg) => {
                in_prefix = false;
                steps.push_back(PathStep::Normal(seg.to_os_string()));
            }
        }
    }

    if !has_root_or_prefix || root.as_os_str().is_empty() {
        return Err(StateError::InvalidRoot(format!(
            "workspace root path '{}' has no root prefix",
            path.display()
        )));
    }

    Ok((root, steps))
}

fn validate_and_canonicalize_root(
    root: &Path,
    enforce_dir_semantics: bool,
) -> Result<PathBuf, StateError> {
    if let Err(err) = std::fs::symlink_metadata(root) {
        return Err(StateError::InvalidRoot(format!(
            "workspace root prefix '{}' is inaccessible: {err}",
            root.display()
        )));
    }

    if enforce_dir_semantics {
        let meta = std::fs::metadata(root).map_err(|err| {
            StateError::InvalidRoot(format!(
                "unable to inspect workspace root prefix '{}': {err}",
                root.display()
            ))
        })?;
        if !meta.is_dir() {
            return Err(StateError::InvalidRoot(format!(
                "workspace root prefix '{}' is not a directory",
                root.display()
            )));
        }
    }

    match std::fs::canonicalize(root) {
        Ok(canon) => Ok(strip_windows_verbatim(&canon)),
        Err(_) if !enforce_dir_semantics => Ok(strip_windows_verbatim(root)),
        Err(err) => Err(StateError::InvalidRoot(format!(
            "unable to canonicalize workspace root prefix '{}': {err}",
            root.display()
        ))),
    }
}

fn parse_symlink_target(
    target: &Path,
    current_base: &Path,
) -> Result<(Option<PathBuf>, Vec<PathStep>), StateError> {
    let cleaned = strip_windows_verbatim(target);
    let mut comps = cleaned.components().peekable();

    let maybe_new_root = match comps.peek() {
        Some(Component::Prefix(_)) => {
            let mut root = PathBuf::new();
            while let Some(c) = comps.peek() {
                match c {
                    Component::Prefix(p) => {
                        root.push(p.as_os_str());
                        comps.next();
                    }
                    Component::RootDir => {
                        root.push(c.as_os_str());
                        comps.next();
                        break;
                    }
                    _ => break,
                }
            }
            Some(root)
        }
        Some(Component::RootDir) => {
            let mut root = PathBuf::new();
            if let Some(Component::Prefix(p)) = current_base.components().next() {
                root.push(p.as_os_str());
            }
            if let Some(c) = comps.next() {
                root.push(c.as_os_str());
            }
            Some(root)
        }
        _ => None,
    };

    let mut steps = Vec::new();
    for comp in comps {
        match comp {
            Component::CurDir => steps.push(PathStep::CurDir),
            Component::ParentDir => steps.push(PathStep::ParentDir),
            Component::Normal(seg) => steps.push(PathStep::Normal(seg.to_os_string())),
            Component::Prefix(_) | Component::RootDir => {}
        }
    }

    Ok((maybe_new_root, steps))
}

/// Resolves `abs_path` top-down component by component so `nonexistent/..` can never
/// skip symlink/junction canonicalization or directory-semantics validation on existing targets.
fn resolve_path_top_down(
    abs_path: &Path,
    enforce_dir_semantics: bool,
    follow_dangling_symlinks: bool,
) -> Result<PathBuf, StateError> {
    let (root, mut pending) = extract_root_and_steps(abs_path)?;
    let mut resolved_base = validate_and_canonicalize_root(&root, enforce_dir_semantics)?;
    let mut virtual_tail: Vec<OsString> = Vec::new();
    let mut symlink_hops: usize = 0;

    while let Some(step) = pending.pop_front() {
        match step {
            PathStep::CurDir => {}
            PathStep::ParentDir => {
                if !virtual_tail.is_empty() {
                    virtual_tail.pop();
                } else if resolved_base.pop() && enforce_dir_semantics {
                    let meta = std::fs::metadata(&resolved_base).map_err(|err| {
                        StateError::InvalidRoot(format!(
                            "unable to inspect parent workspace directory '{}': {err}",
                            resolved_base.display()
                        ))
                    })?;
                    if !meta.is_dir() {
                        return Err(StateError::InvalidRoot(format!(
                            "workspace parent path '{}' is not a directory",
                            resolved_base.display()
                        )));
                    }
                }
            }
            PathStep::Normal(seg) => {
                if !virtual_tail.is_empty() {
                    virtual_tail.push(seg);
                    continue;
                }

                let candidate = resolved_base.join(&seg);
                match std::fs::symlink_metadata(&candidate) {
                    Ok(meta) => {
                        if meta.file_type().is_symlink() {
                            if follow_dangling_symlinks {
                                match std::fs::canonicalize(&candidate) {
                                    Ok(canon) => {
                                        resolved_base = strip_windows_verbatim(&canon);
                                    }
                                    Err(_) => {
                                        symlink_hops += 1;
                                        if symlink_hops > MAX_SYMLINK_HOPS {
                                            return Err(StateError::InvalidRoot(format!(
                                                "too many symlink hops while resolving '{}'",
                                                abs_path.display()
                                            )));
                                        }
                                        let target =
                                            std::fs::read_link(&candidate).map_err(|err| {
                                                StateError::InvalidRoot(format!(
                                                    "unable to read symlink '{}': {err}",
                                                    candidate.display()
                                                ))
                                            })?;
                                        let (maybe_new_root, target_steps) =
                                            parse_symlink_target(&target, &resolved_base)?;
                                        if let Some(new_root) = maybe_new_root {
                                            resolved_base = validate_and_canonicalize_root(
                                                &new_root,
                                                enforce_dir_semantics,
                                            )?;
                                            virtual_tail.clear();
                                        }
                                        for s in target_steps.into_iter().rev() {
                                            pending.push_front(s);
                                        }
                                    }
                                }
                                continue;
                            }

                            let canon = std::fs::canonicalize(&candidate).map_err(|err| {
                                StateError::InvalidRoot(format!(
                                    "unable to resolve workspace root symlink '{}': {err}",
                                    candidate.display()
                                ))
                            })?;
                            let canon = strip_windows_verbatim(&canon);
                            if enforce_dir_semantics {
                                let target_meta = std::fs::metadata(&canon).map_err(|err| {
                                    StateError::InvalidRoot(format!(
                                        "unable to inspect symlink target '{}': {err}",
                                        canon.display()
                                    ))
                                })?;
                                if !target_meta.is_dir() {
                                    return Err(StateError::InvalidRoot(format!(
                                        "workspace root path '{}' is not a directory",
                                        candidate.display()
                                    )));
                                }
                            }
                            resolved_base = canon;
                        } else if !meta.is_dir() {
                            if enforce_dir_semantics {
                                return Err(StateError::InvalidRoot(format!(
                                    "workspace root path '{}' is not a directory",
                                    candidate.display()
                                )));
                            }
                            resolved_base = candidate;
                        } else {
                            let canon = std::fs::canonicalize(&candidate).map_err(|err| {
                                StateError::InvalidRoot(format!(
                                    "unable to resolve workspace root path '{}': {err}",
                                    candidate.display()
                                ))
                            })?;
                            resolved_base = strip_windows_verbatim(&canon);
                        }
                    }
                    Err(err) if err.kind() == ErrorKind::NotFound => {
                        virtual_tail.push(seg);
                    }
                    Err(err) => {
                        return Err(StateError::InvalidRoot(format!(
                            "unable to inspect workspace root path '{}': {err}",
                            candidate.display()
                        )));
                    }
                }
            }
        }
    }

    let mut resolved = resolved_base;
    for seg in virtual_tail {
        resolved.push(seg);
    }

    if enforce_dir_semantics {
        match std::fs::symlink_metadata(&resolved) {
            Ok(meta) => {
                if meta.file_type().is_symlink() {
                    return Err(StateError::InvalidRoot(format!(
                        "workspace root path '{}' resolved to an unfollowed symlink",
                        resolved.display()
                    )));
                }
                if !meta.is_dir() {
                    return Err(StateError::InvalidRoot(format!(
                        "workspace root path '{}' is not a directory",
                        resolved.display()
                    )));
                }
            }
            Err(err) if err.kind() == ErrorKind::NotFound => {}
            Err(err) => {
                return Err(StateError::InvalidRoot(format!(
                    "unable to inspect resolved workspace root '{}': {err}",
                    resolved.display()
                )));
            }
        }
    }

    Ok(resolved)
}

fn normalize_lexical(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    let mut has_root_or_prefix = false;
    let mut normal_depth: usize = 0;

    for comp in path.components() {
        match comp {
            Component::Prefix(p) => {
                out.push(p.as_os_str());
                has_root_or_prefix = true;
            }
            Component::RootDir => {
                out.push(comp.as_os_str());
                has_root_or_prefix = true;
            }
            Component::CurDir => {}
            Component::ParentDir => {
                if normal_depth > 0 {
                    out.pop();
                    normal_depth -= 1;
                } else if !has_root_or_prefix {
                    out.push(comp.as_os_str());
                }
            }
            Component::Normal(part) => {
                out.push(part);
                normal_depth += 1;
            }
        }
    }

    if out.as_os_str().is_empty() {
        PathBuf::from(".")
    } else {
        out
    }
}

fn protected_workspace_dirs(env: &EnvRoots<'_>) -> Vec<PathBuf> {
    fn clean(opt: Option<&str>) -> Option<&str> {
        opt.map(str::trim).filter(|s| !s.is_empty())
    }

    let mut dirs = Vec::new();

    if cfg!(target_os = "macos") {
        if let Some(home) = clean(env.home_dir) {
            let home_path = PathBuf::from(home);
            let support = home_path.join("Library").join("Application Support");
            dirs.push(support.join("Inchwise"));
            dirs.push(support.join("MediaWorkbench"));
            dirs.push(home_path.join(".dsh").join("media-desk"));
        }
    } else if cfg!(target_os = "windows") {
        if let Some(appdata) = clean(env.appdata_dir) {
            let base = PathBuf::from(appdata);
            dirs.push(base.join("Inchwise"));
            dirs.push(base.join("MediaWorkbench"));
        }
        if let Some(profile) = clean(env.userprofile_dir) {
            let roaming = PathBuf::from(profile).join("AppData").join("Roaming");
            dirs.push(roaming.join("Inchwise"));
            dirs.push(roaming.join("MediaWorkbench"));
        }
    } else {
        if let Some(xdg) = clean(env.xdg_data_home) {
            let base = PathBuf::from(xdg);
            dirs.push(base.join("Inchwise"));
            dirs.push(base.join("MediaWorkbench"));
        }
        if let Some(home) = clean(env.home_dir) {
            let home_path = PathBuf::from(home);
            let local_share = home_path.join(".local").join("share");
            dirs.push(local_share.join("Inchwise"));
            dirs.push(local_share.join("MediaWorkbench"));
            dirs.push(home_path.join(".dsh").join("media-desk"));
        }
    }

    dirs
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum NormComponent {
    Prefix(String),
    Root,
    Normal(OsString),
}

fn normalized_components(path: &Path) -> Vec<NormComponent> {
    let cleaned = strip_windows_verbatim(path);
    let case_insensitive = cfg!(any(target_os = "macos", target_os = "windows"));
    let mut comps = Vec::new();

    for comp in cleaned.components() {
        match comp {
            Component::Prefix(prefix) => {
                let raw = match prefix.kind() {
                    Prefix::VerbatimDisk(d) | Prefix::Disk(d) => {
                        format!("{}:", (d as char).to_ascii_uppercase())
                    }
                    Prefix::VerbatimUNC(srv, share) | Prefix::UNC(srv, share) => {
                        format!(
                            "\\\\{}\\{}",
                            srv.to_string_lossy().to_lowercase(),
                            share.to_string_lossy().to_lowercase()
                        )
                    }
                    _ => prefix.as_os_str().to_string_lossy().to_lowercase(),
                };
                comps.push(NormComponent::Prefix(raw));
            }
            Component::RootDir => comps.push(NormComponent::Root),
            Component::CurDir | Component::ParentDir => {}
            Component::Normal(part) => {
                if case_insensitive {
                    comps.push(NormComponent::Normal(OsString::from(
                        part.to_string_lossy().to_lowercase(),
                    )));
                } else {
                    comps.push(NormComponent::Normal(part.to_os_string()));
                }
            }
        }
    }

    comps
}

fn strip_windows_verbatim(path: &Path) -> PathBuf {
    #[cfg(windows)]
    {
        let text = path.to_string_lossy();
        if let Some(rest) = text.strip_prefix(r"\\?\UNC\") {
            return PathBuf::from(format!(r"\\{rest}"));
        }
        if let Some(rest) = text.strip_prefix(r"\\?\") {
            return PathBuf::from(rest);
        }
    }
    path.to_path_buf()
}

fn is_same_or_descendant(candidate: &Path, protected: &Path) -> bool {
    let cand_comps = normalized_components(candidate);
    let prot_comps = normalized_components(protected);
    if prot_comps.is_empty() || cand_comps.len() < prot_comps.len() {
        return false;
    }
    cand_comps[..prot_comps.len()] == prot_comps[..]
}

#[cfg(unix)]
fn unix_identity_overlaps(candidate: &Path, protected: &Path) -> bool {
    use std::os::unix::fs::MetadataExt;
    let Ok(prot_meta) = std::fs::metadata(protected) else {
        return false;
    };
    let prot_id = (prot_meta.dev(), prot_meta.ino());

    for ancestor in candidate.ancestors() {
        if let Ok(meta) = std::fs::metadata(ancestor) {
            if (meta.dev(), meta.ino()) == prot_id {
                return true;
            }
        }
    }
    false
}

#[cfg(not(unix))]
fn unix_identity_overlaps(_candidate: &Path, _protected: &Path) -> bool {
    false
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::state::WorkspaceStore;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn make_temp_test_dir(tag: &str) -> PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "inchwise_state_test_{}_{}_{}",
            tag,
            std::process::id(),
            nanos
        ));
        std::fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn placeholder_rejects_blank_flags_and_regular_files() {
        let tmp = make_temp_test_dir("placeholder_invalid");

        assert!(matches!(
            WorkspaceStore::new_placeholder("", true),
            Err(StateError::InvalidRoot(_))
        ));
        assert!(matches!(
            WorkspaceStore::new_placeholder("   ", true),
            Err(StateError::InvalidRoot(_))
        ));
        assert!(matches!(
            WorkspaceStore::new_placeholder("--weird", true),
            Err(StateError::InvalidRoot(_))
        ));
        assert!(matches!(
            WorkspaceStore::new_placeholder("  --weird", false),
            Err(StateError::InvalidRoot(_))
        ));

        let regular_file = tmp.join("regular_file");
        std::fs::write(&regular_file, b"not a directory").unwrap();
        assert!(matches!(
            WorkspaceStore::new_placeholder(&regular_file, true),
            Err(StateError::InvalidRoot(_))
        ));
        assert!(matches!(
            WorkspaceStore::new_placeholder(regular_file.join("nested"), true),
            Err(StateError::InvalidRoot(_))
        ));

        let valid_padded = format!(" {} ", tmp.join("ok_ws").display());
        let store = WorkspaceStore::new_placeholder(valid_padded, true).unwrap();
        assert_eq!(store.paths().root_dir, tmp.join("ok_ws"));
        assert!(store.is_isolated_root());

        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn validate_isolated_root_blocks_protected_dirs_and_symlinks() {
        let tmp = make_temp_test_dir("protected_isolation");

        if cfg!(target_os = "macos") {
            let fake_home = tmp.join("fake_home");
            let real_inchwise = fake_home
                .join("Library")
                .join("Application Support")
                .join("Inchwise");
            std::fs::create_dir_all(&real_inchwise).unwrap();

            let env = EnvRoots {
                home_dir: Some(fake_home.to_str().unwrap()),
                ..EnvRoots::default()
            };

            assert!(matches!(
                validate_workspace_root(&real_inchwise, true, &env),
                Err(StateError::InvalidRoot(_))
            ));
            let lower_inchwise = fake_home
                .join("library")
                .join("application support")
                .join("inchwise");
            assert!(matches!(
                validate_workspace_root(&lower_inchwise, true, &env),
                Err(StateError::InvalidRoot(_))
            ));
            assert!(matches!(
                validate_workspace_root(&real_inchwise.join("nested_not_created"), true, &env),
                Err(StateError::InvalidRoot(_))
            ));
            let legacy_wb = fake_home
                .join("Library")
                .join("Application Support")
                .join("MediaWorkbench");
            assert!(matches!(
                validate_workspace_root(&legacy_wb, true, &env),
                Err(StateError::InvalidRoot(_))
            ));
            let legacy_dsh = fake_home.join(".dsh").join("media-desk").join("sub");
            assert!(matches!(
                validate_workspace_root(&legacy_dsh, true, &env),
                Err(StateError::InvalidRoot(_))
            ));

            #[cfg(unix)]
            {
                let symlink = tmp.join("symlink_to_real");
                std::os::unix::fs::symlink(&real_inchwise, &symlink).unwrap();
                assert!(matches!(
                    validate_workspace_root(&symlink, true, &env),
                    Err(StateError::InvalidRoot(_))
                ));
                assert!(matches!(
                    validate_workspace_root(&symlink.join("nested_not_created"), true, &env),
                    Err(StateError::InvalidRoot(_))
                ));
            }

            let safe_sibling = fake_home
                .join("Library")
                .join("Application Support")
                .join("InchwiseIsolated");
            assert!(validate_workspace_root(&safe_sibling, true, &env).is_ok());
            assert!(validate_workspace_root(&real_inchwise, false, &env).is_ok());
        } else if cfg!(target_os = "windows") {
            let fake_appdata = tmp.join("fake_appdata").join("Roaming");
            let real_inchwise = fake_appdata.join("Inchwise");
            std::fs::create_dir_all(&real_inchwise).unwrap();

            let env = EnvRoots {
                appdata_dir: Some(fake_appdata.to_str().unwrap()),
                ..EnvRoots::default()
            };

            assert!(matches!(
                validate_workspace_root(&real_inchwise, true, &env),
                Err(StateError::InvalidRoot(_))
            ));
            assert!(matches!(
                validate_workspace_root(&fake_appdata.join("inchwise").join("nested"), true, &env),
                Err(StateError::InvalidRoot(_))
            ));
            assert!(matches!(
                validate_workspace_root(&fake_appdata.join("MediaWorkbench"), true, &env),
                Err(StateError::InvalidRoot(_))
            ));

            let safe_sibling = fake_appdata.join("InchwiseIsolated");
            assert!(validate_workspace_root(&safe_sibling, true, &env).is_ok());
        }

        let _ = std::fs::remove_dir_all(&tmp);
    }

    #[test]
    fn top_down_blocks_nonexistent_dotdot_files_dangling_roots_and_ancestors() {
        let tmp = make_temp_test_dir("top_down_adversarial");
        let isolated = tmp.join("isolated");
        std::fs::create_dir_all(&isolated).unwrap();

        let regular_file = isolated.join("regular_file");
        std::fs::write(&regular_file, b"not a dir").unwrap();

        assert!(matches!(
            validate_workspace_root(
                &isolated.join("nonexistent").join("..").join("regular_file"),
                true,
                &EnvRoots::default(),
            ),
            Err(StateError::InvalidRoot(_))
        ));
        assert!(matches!(
            validate_workspace_root(
                &regular_file.join("sub").join(".."),
                true,
                &EnvRoots::default(),
            ),
            Err(StateError::InvalidRoot(_))
        ));
        assert!(matches!(
            WorkspaceStore::new_placeholder(
                isolated.join("nonexistent").join("..").join("regular_file"),
                true,
            ),
            Err(StateError::InvalidRoot(_))
        ));

        assert!(validate_workspace_root(&isolated, true, &EnvRoots::default()).is_ok());
        assert!(validate_workspace_root(
            &isolated.join("new_sub").join(".."),
            true,
            &EnvRoots::default(),
        )
        .is_ok());

        if cfg!(target_os = "macos") {
            let fake_home = tmp.join("home");
            let app_support = fake_home.join("Library").join("Application Support");
            let real_inchwise = app_support.join("Inchwise");
            std::fs::create_dir_all(&real_inchwise).unwrap();

            let canon_home = std::fs::canonicalize(&fake_home).unwrap();
            let env_canon = EnvRoots {
                home_dir: Some(canon_home.to_str().unwrap()),
                ..EnvRoots::default()
            };

            for forbidden_ancestor in [
                PathBuf::from("/"),
                fake_home.clone(),
                fake_home.join("Library"),
                app_support.clone(),
                fake_home.join(".dsh"),
                tmp.clone(),
            ] {
                assert!(
                    matches!(
                        validate_workspace_root(&forbidden_ancestor, true, &env_canon),
                        Err(StateError::InvalidRoot(_))
                    ),
                    "expected ancestor '{}' to be rejected",
                    forbidden_ancestor.display()
                );
            }

            assert!(validate_workspace_root(&isolated, true, &env_canon).is_ok());
            assert!(validate_workspace_root(
                &isolated.join("new_sub").join(".."),
                true,
                &env_canon,
            )
            .is_ok());

            let non_canon_home_candidate = fake_home
                .join("nonexistent_dir")
                .join("..")
                .join("Library")
                .join("Application Support")
                .join("Inchwise");
            assert!(matches!(
                validate_workspace_root(&non_canon_home_candidate, true, &env_canon),
                Err(StateError::InvalidRoot(_))
            ));

            assert!(matches!(
                validate_workspace_root(
                    &app_support
                        .join("MissingSibling")
                        .join("..")
                        .join("Inchwise"),
                    true,
                    &env_canon,
                ),
                Err(StateError::InvalidRoot(_))
            ));

            #[cfg(unix)]
            {
                let link_home = isolated.join("link_home");
                std::os::unix::fs::symlink(&fake_home, &link_home).unwrap();
                assert!(matches!(
                    validate_workspace_root(
                        &link_home
                            .join("nonexistent")
                            .join("..")
                            .join("Library")
                            .join("Application Support")
                            .join("Inchwise"),
                        true,
                        &env_canon,
                    ),
                    Err(StateError::InvalidRoot(_))
                ));

                let link_support = isolated.join("link_support");
                std::os::unix::fs::symlink(&app_support, &link_support).unwrap();
                assert!(matches!(
                    validate_workspace_root(
                        &link_support
                            .join("MediaWorkbench")
                            .join("nonexistent")
                            .join(".."),
                        true,
                        &env_canon,
                    ),
                    Err(StateError::InvalidRoot(_))
                ));

                let dangling = isolated.join("dangling_sym");
                std::os::unix::fs::symlink(isolated.join("does_not_exist"), &dangling).unwrap();
                assert!(matches!(
                    validate_workspace_root(
                        &isolated.join("nonexistent").join("..").join("dangling_sym"),
                        true,
                        &env_canon,
                    ),
                    Err(StateError::InvalidRoot(_))
                ));
                assert!(matches!(
                    validate_workspace_root(&dangling.join("sub"), true, &env_canon),
                    Err(StateError::InvalidRoot(_))
                ));

                let link_to_file = isolated.join("link_to_file");
                std::os::unix::fs::symlink(&regular_file, &link_to_file).unwrap();
                assert!(matches!(
                    validate_workspace_root(
                        &isolated.join("nonexistent").join("..").join("link_to_file"),
                        true,
                        &env_canon,
                    ),
                    Err(StateError::InvalidRoot(_))
                ));

                let home_dangling = tmp.join("home_dangling");
                let app_support_dangling =
                    home_dangling.join("Library").join("Application Support");
                std::fs::create_dir_all(&app_support_dangling).unwrap();
                let sym_parent_existing = isolated.join("sym_parent_existing");
                std::fs::create_dir_all(&sym_parent_existing).unwrap();
                let future_sub = sym_parent_existing.join("future_sub");
                std::os::unix::fs::symlink(&future_sub, app_support_dangling.join("Inchwise"))
                    .unwrap();

                let env_dangling = EnvRoots {
                    home_dir: Some(home_dangling.to_str().unwrap()),
                    ..EnvRoots::default()
                };
                assert!(matches!(
                    validate_workspace_root(&future_sub, true, &env_dangling),
                    Err(StateError::InvalidRoot(_))
                ));
                assert!(matches!(
                    validate_workspace_root(&sym_parent_existing, true, &env_dangling),
                    Err(StateError::InvalidRoot(_))
                ));
            }
        } else if cfg!(target_os = "windows") {
            let fake_profile = tmp.join("home");
            let fake_appdata = fake_profile.join("AppData").join("Roaming");
            let real_inchwise = fake_appdata.join("Inchwise");
            std::fs::create_dir_all(&real_inchwise).unwrap();

            let env = EnvRoots {
                appdata_dir: Some(fake_appdata.to_str().unwrap()),
                userprofile_dir: Some(fake_profile.to_str().unwrap()),
                ..EnvRoots::default()
            };

            assert!(matches!(
                validate_workspace_root(Path::new(r"C:\"), true, &env),
                Err(StateError::InvalidRoot(_))
            ));
            assert!(matches!(
                validate_workspace_root(
                    Path::new(r"Z:\NonExistentMockDrive\InchwiseTest"),
                    true,
                    &env
                ),
                Err(StateError::InvalidRoot(_))
            ));
            for forbidden_ancestor in [
                fake_profile.clone(),
                fake_profile.join("AppData"),
                fake_appdata.clone(),
                tmp.clone(),
            ] {
                assert!(
                    matches!(
                        validate_workspace_root(&forbidden_ancestor, true, &env),
                        Err(StateError::InvalidRoot(_))
                    ),
                    "expected ancestor '{}' to be rejected",
                    forbidden_ancestor.display()
                );
            }

            assert!(matches!(
                validate_workspace_root(
                    &fake_appdata
                        .join("MissingSibling")
                        .join("..")
                        .join("Inchwise"),
                    true,
                    &env,
                ),
                Err(StateError::InvalidRoot(_))
            ));
            assert!(matches!(
                validate_workspace_root(
                    &fake_appdata
                        .join("MediaWorkbench")
                        .join("nonexistent")
                        .join(".."),
                    true,
                    &env,
                ),
                Err(StateError::InvalidRoot(_))
            ));

            assert!(validate_workspace_root(&isolated, true, &env).is_ok());
            assert!(validate_workspace_root(
                &isolated.join("new_sub").join(".."),
                true,
                &env,
            )
            .is_ok());
        }

        let _ = std::fs::remove_dir_all(&tmp);
    }
}
