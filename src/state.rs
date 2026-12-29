use serde::{Deserialize, Serialize};
use std::env;
use std::fs::{self, DirBuilder, File, OpenOptions};
use std::io::{ErrorKind, Read, Write};
use std::os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{SystemTime, UNIX_EPOCH};

const MAX_STATE_BYTES: usize = 512 * 1024;
const MAX_CACHE_BYTES: usize = 2 * 1024 * 1024;
const MAX_READ_IDS: usize = 2000;
const MAX_ID_BYTES: usize = 256;

#[cfg(any(target_arch = "aarch64", target_arch = "arm"))]
const O_NOFOLLOW: i32 = 0o100000;
#[cfg(not(any(target_arch = "aarch64", target_arch = "arm")))]
const O_NOFOLLOW: i32 = 0o400000;

const O_NONBLOCK: i32 = 0o4000;

static TMP_COUNTER: AtomicU64 = AtomicU64::new(0);

extern "C" {
    fn getuid() -> u32;
}

#[derive(Serialize, Deserialize, Default, Debug, Clone, PartialEq, Eq)]
pub struct SavedState {
    pub last_notified_id: String,
    pub read_ids: Vec<String>,
}

fn current_uid() -> u32 {
    // SAFETY: POSIX getuid() has no preconditions and cannot fail.
    unsafe { getuid() }
}

fn is_safe_filename(name: &str) -> bool {
    !name.is_empty()
        && name.len() <= 128
        && !name.starts_with('.')
        && !name.contains("..")
        && name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '_' || c == '-')
}

fn random_suffix() -> String {
    let mut bytes = [0u8; 8];
    let got_urandom = File::open("/dev/urandom")
        .and_then(|mut f| f.read_exact(&mut bytes))
        .is_ok();
    if got_urandom {
        let mut hex = String::with_capacity(16);
        for b in bytes {
            hex.push_str(&format!("{:02x}", b));
        }
        return hex;
    }

    let nanos = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let seq = TMP_COUNTER.fetch_add(1, Ordering::Relaxed);
    format!("{}_{}_{}", std::process::id(), nanos, seq)
}

fn ensure_private_dir(dir: &Path) -> bool {
    let uid = current_uid();
    match fs::symlink_metadata(dir) {
        Ok(meta) => {
            if meta.file_type().is_symlink() || !meta.file_type().is_dir() || meta.uid() != uid {
                return false;
            }
            if (meta.mode() & 0o777) != 0o700 && fs::set_permissions(dir, fs::Permissions::from_mode(0o700)).is_err() {
                return false;
            }
            true
        }
        Err(e) if e.kind() == ErrorKind::NotFound => {
            if let Some(parent) = dir.parent() {
                if !parent.exists() && fs::create_dir_all(parent).is_err() {
                    return false;
                }
                if let Ok(pmeta) = fs::symlink_metadata(parent) {
                    if pmeta.file_type().is_symlink() || !pmeta.file_type().is_dir() {
                        return false;
                    }
                }
            }
            if let Err(err) = DirBuilder::new().mode(0o700).create(dir) {
                if err.kind() != ErrorKind::AlreadyExists {
                    return false;
                }
            }
            match fs::symlink_metadata(dir) {
                Ok(meta) => {
                    if meta.file_type().is_symlink() || !meta.file_type().is_dir() || meta.uid() != uid {
                        return false;
                    }
                    let _ = fs::set_permissions(dir, fs::Permissions::from_mode(0o700));
                    true
                }
                Err(_) => false,
            }
        }
        Err(_) => false,
    }
}

pub fn get_data_dir() -> Option<PathBuf> {
    let base = match env::var_os("XDG_DATA_HOME") {
        Some(v) if !v.is_empty() => {
            let p = PathBuf::from(v);
            if p.is_absolute() {
                p
            } else {
                return None;
            }
        }
        _ => {
            let home = env::var_os("HOME")?;
            let p = PathBuf::from(home);
            if !p.is_absolute() {
                return None;
            }
            p.join(".local").join("share")
        }
    };

    let omarchy_dir = base.join("omarchy");
    if let Ok(meta) = fs::symlink_metadata(&omarchy_dir) {
        if meta.file_type().is_symlink() || !meta.file_type().is_dir() || meta.uid() != current_uid()
        {
            return None;
        }
    }

    let dir = omarchy_dir.join("omacom-news");
    if ensure_private_dir(&dir) {
        Some(dir)
    } else {
        None
    }
}

fn read_private_file(dir: &Path, name: &str, max_bytes: usize) -> Option<String> {
    if !is_safe_filename(name) {
        return None;
    }
    let dir_meta = fs::symlink_metadata(dir).ok()?;
    let uid = current_uid();
    if dir_meta.file_type().is_symlink() || !dir_meta.file_type().is_dir() || dir_meta.uid() != uid
    {
        return None;
    }

    let path = dir.join(name);
    let file = OpenOptions::new()
        .read(true)
        .custom_flags(O_NOFOLLOW | O_NONBLOCK)
        .open(&path)
        .ok()?;

    let meta = file.metadata().ok()?;
    if !meta.file_type().is_file() || meta.uid() != uid {
        return None;
    }
    if (meta.mode() & 0o777) != 0o600 {
        let _ = file.set_permissions(fs::Permissions::from_mode(0o600));
    }
    if meta.len() > max_bytes as u64 {
        return None;
    }

    let mut buf = Vec::new();
    let limit = max_bytes.saturating_add(1) as u64;
    if file.take(limit).read_to_end(&mut buf).is_err() || buf.len() > max_bytes {
        return None;
    }
    String::from_utf8(buf).ok()
}

fn atomic_write_private(dir: &Path, name: &str, content: &[u8], max_bytes: usize) -> bool {
    if !is_safe_filename(name) || content.len() > max_bytes || !ensure_private_dir(dir) {
        return false;
    }

    let target = dir.join(name);
    if let Ok(meta) = fs::symlink_metadata(&target) {
        if meta.file_type().is_symlink() || !meta.file_type().is_file() || meta.uid() != current_uid()
        {
            return false;
        }
    }

    let mut tmp_path = None;
    let mut file_opt = None;
    for _ in 0..8 {
        let candidate = dir.join(format!(".tmp_{}_{}", name, random_suffix()));
        match OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .custom_flags(O_NOFOLLOW)
            .open(&candidate)
        {
            Ok(f) => {
                tmp_path = Some(candidate);
                file_opt = Some(f);
                break;
            }
            Err(e) if e.kind() == ErrorKind::AlreadyExists => continue,
            Err(_) => return false,
        }
    }

    let (Some(tmp), Some(mut file)) = (tmp_path, file_opt) else {
        return false;
    };

    if file.set_permissions(fs::Permissions::from_mode(0o600)).is_err()
        || file.write_all(content).is_err()
        || file.sync_all().is_err()
    {
        let _ = fs::remove_file(&tmp);
        return false;
    }
    drop(file);

    if fs::rename(&tmp, &target).is_err() {
        let _ = fs::remove_file(&tmp);
        return false;
    }

    true
}

fn sanitize_saved_state(state: &SavedState) -> SavedState {
    let last_notified_id: String = state
        .last_notified_id
        .chars()
        .filter(|c| !c.is_control())
        .take(MAX_ID_BYTES)
        .collect();

    let mut deduped = Vec::new();
    for id in &state.read_ids {
        let clean: String = id
            .chars()
            .filter(|c| !c.is_control())
            .take(MAX_ID_BYTES)
            .collect();
        if !clean.is_empty() && !deduped.contains(&clean) {
            deduped.push(clean);
        }
    }
    if deduped.len() > MAX_READ_IDS {
        let drain_count = deduped.len() - MAX_READ_IDS;
        deduped.drain(0..drain_count);
    }

    SavedState {
        last_notified_id,
        read_ids: deduped,
    }
}

pub fn load_state_in(dir: &Path) -> SavedState {
    if let Some(content) = read_private_file(dir, "state.json", MAX_STATE_BYTES) {
        if let Ok(s) = serde_json::from_str::<SavedState>(&content) {
            return sanitize_saved_state(&s);
        }
    }
    SavedState::default()
}

pub fn save_state_in(dir: &Path, state: &SavedState) -> bool {
    let clean = sanitize_saved_state(state);
    let Ok(json) = serde_json::to_string_pretty(&clean) else {
        return false;
    };
    atomic_write_private(dir, "state.json", json.as_bytes(), MAX_STATE_BYTES)
}

pub fn save_cache_file_in(dir: &Path, name: &str, content: &str) -> bool {
    atomic_write_private(dir, name, content.as_bytes(), MAX_CACHE_BYTES)
}

pub fn load_cache_file_in(dir: &Path, name: &str) -> Option<String> {
    read_private_file(dir, name, MAX_CACHE_BYTES)
}

pub fn load_state() -> SavedState {
    match get_data_dir() {
        Some(dir) => load_state_in(&dir),
        None => SavedState::default(),
    }
}

pub fn save_state(state: &SavedState) -> bool {
    match get_data_dir() {
        Some(dir) => save_state_in(&dir, state),
        None => false,
    }
}

pub fn save_cache_file(name: &str, content: &str) {
    if let Some(dir) = get_data_dir() {
        let _ = save_cache_file_in(&dir, name, content);
    }
}

pub fn load_cache_file(name: &str) -> Option<String> {
    let dir = get_data_dir()?;
    load_cache_file_in(&dir, name)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::symlink;

    fn make_test_dir(label: &str) -> PathBuf {
        let dir = env::temp_dir().join(format!("omacomnews_test_{}_{}", label, random_suffix()));
        assert!(ensure_private_dir(&dir));
        dir
    }

    #[test]
    fn test_save_and_load_state_isolated() {
        let dir = make_test_dir("state");
        let state = SavedState {
            last_notified_id: "test-id-123".to_string(),
            read_ids: vec!["id-1".to_string(), "id-2".to_string(), "id-1".to_string()],
        };
        assert!(save_state_in(&dir, &state));

        let loaded = load_state_in(&dir);
        assert_eq!(loaded.last_notified_id, "test-id-123");
        assert_eq!(loaded.read_ids, vec!["id-1", "id-2"]);

        let dir_mode = fs::symlink_metadata(&dir).unwrap().mode() & 0o777;
        let file_mode = fs::symlink_metadata(dir.join("state.json")).unwrap().mode() & 0o777;
        assert_eq!(dir_mode, 0o700);
        assert_eq!(file_mode, 0o600);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_cache_file_atomic_and_rejects_traversal() {
        let dir = make_test_dir("cache");
        let cache_name = "test_feed_cache.xml";
        let content = "<xml>test</xml>";
        assert!(save_cache_file_in(&dir, cache_name, content));
        assert_eq!(load_cache_file_in(&dir, cache_name).as_deref(), Some(content));

        // Path traversal and hidden files rejected
        assert!(!save_cache_file_in(&dir, "../escape.xml", "bad"));
        assert!(!save_cache_file_in(&dir, "sub/file.xml", "bad"));
        assert!(!save_cache_file_in(&dir, ".hidden", "bad"));
        assert_eq!(load_cache_file_in(&dir, "../escape.xml"), None);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_rejects_symlinks_on_read_and_write() {
        let dir = make_test_dir("symlink");
        let target = dir.join("real.txt");
        fs::write(&target, "secret").unwrap();
        let link = dir.join("linked.cache");
        symlink(&target, &link).unwrap();

        assert_eq!(load_cache_file_in(&dir, "linked.cache"), None);
        assert!(!save_cache_file_in(&dir, "linked.cache", "overwrite"));
        assert_eq!(fs::read_to_string(&target).unwrap(), "secret");

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn test_rejects_oversized_state_read() {
        let dir = make_test_dir("oversize");
        let big = "a".repeat(MAX_STATE_BYTES + 10);
        fs::write(dir.join("state.json"), big).unwrap();
        assert_eq!(load_state_in(&dir), SavedState::default());
        let _ = fs::remove_dir_all(&dir);
    }
}
