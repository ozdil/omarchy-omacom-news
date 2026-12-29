mod feed;
mod state;
mod subproc;

use feed::{
    get_default_articles, is_safe_https_url, is_version_tag, parse_atom_releases, parse_rss,
    sanitize_plain_text, truncate_chars, Article,
};
use serde::{Deserialize, Serialize};
use state::{load_cache_file, load_state, save_cache_file, save_state};
use std::collections::HashSet;
use std::env;
use std::io::Write;
use std::process::{Command, ExitCode, Stdio};
use std::time::{Duration, Instant};
use subproc::run_cmd_bounded;

const USER_AGENT: &str = concat!("OmaNews/", env!("CARGO_PKG_VERSION"), " (Omarchy Linux)");
const MAX_FEED_BYTES: usize = 1_048_576; // 1 MiB cap

#[derive(Serialize, Deserialize, Debug, PartialEq, Eq)]
pub struct NewsState {
    pub status: String,
    pub total: usize,
    pub unread: usize,
    pub installed_version: String,
    pub latest_release: String,
    pub is_system_updated: bool,
    pub latest_title: String,
    pub latest_date: String,
    pub articles: Vec<Article>,
}

#[derive(Serialize, Deserialize, Debug, PartialEq, Eq)]
pub struct StatusOutput {
    pub text: String,
    pub tooltip: String,
    pub class: String,
}

fn session_env_pairs() -> Vec<(String, String)> {
    let keys = [
        "DBUS_SESSION_BUS_ADDRESS",
        "XDG_RUNTIME_DIR",
        "WAYLAND_DISPLAY",
        "DISPLAY",
        "XAUTHORITY",
    ];
    let mut pairs = Vec::new();
    for key in keys {
        if let Ok(val) = env::var(key) {
            if !val.is_empty() {
                pairs.push((key.to_string(), val));
            }
        }
    }
    pairs
}

fn parse_version_tuple(raw: &str) -> Option<Vec<u64>> {
    let stripped = raw
        .trim()
        .trim_start_matches(['v', 'V'])
        .split('-')
        .next()
        .unwrap_or("")
        .split('+')
        .next()
        .unwrap_or("");
    if stripped.is_empty() {
        return None;
    }
    let mut parts = Vec::new();
    for seg in stripped.split('.') {
        if seg.is_empty() || !seg.chars().all(|c| c.is_ascii_digit()) {
            return None;
        }
        parts.push(seg.parse::<u64>().ok()?);
    }
    Some(parts)
}

pub fn is_version_up_to_date(installed: &str, latest: &str) -> bool {
    let Some(mut inst) = parse_version_tuple(installed) else {
        return false;
    };
    let Some(mut lat) = parse_version_tuple(latest) else {
        return false;
    };
    let max_len = inst.len().max(lat.len());
    inst.resize(max_len, 0);
    lat.resize(max_len, 0);
    inst >= lat
}

fn is_valid_article_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= 256
        && !id.starts_with("--")
        && id.chars().all(|c| !c.is_control())
}

pub fn get_installed_omarchy_version() -> String {
    let deadline = Instant::now() + Duration::from_millis(500);
    if let Some(out) = run_cmd_bounded("/usr/bin/pacman", &["-Q", "omarchy"], &[], deadline, 4096) {
        let text = String::from_utf8_lossy(&out);
        if let Some(ver) = text.split_whitespace().nth(1) {
            return sanitize_plain_text(ver, 64);
        }
    }
    String::new()
}

pub fn fetch_feed_bounded(url: &str, cache_name: &str) -> Option<String> {
    if !is_safe_https_url(url) {
        return load_cache_file(cache_name);
    }

    let deadline = Instant::now() + Duration::from_secs(4);
    let output = run_cmd_bounded(
        "/usr/bin/curl",
        &[
            "-sSL",
            "--fail",
            "--proto",
            "=https",
            "--proto-redir",
            "=https",
            "--max-redirs",
            "5",
            "--max-filesize",
            "1048576",
            "--connect-timeout",
            "2",
            "--max-time",
            "3",
            "-A",
            USER_AGENT,
            "--",
            url,
        ],
        &[],
        deadline,
        MAX_FEED_BYTES,
    );

    if let Some(bytes) = output {
        if !bytes.is_empty() {
            let text = String::from_utf8_lossy(&bytes).to_string();
            if text.contains("<rss")
                || text.contains("<feed")
                || text.contains("<entry")
                || text.contains("<item")
            {
                save_cache_file(cache_name, &text);
                return Some(text);
            }
        }
    }

    load_cache_file(cache_name)
}

pub fn get_all_articles() -> (Vec<Article>, String, String, bool) {
    let mut all_articles = Vec::new();

    // 1. Fetch and parse Omarchy releases Atom feed
    let releases_xml = fetch_feed_bounded(
        "https://github.com/omacom/omarchy/releases.atom",
        "releases.atom.cache",
    );
    if let Some(xml) = releases_xml {
        all_articles.extend(parse_atom_releases(&xml));
    }

    // 2. Fetch and parse Omarchy official News RSS feed
    let news_xml = fetch_feed_bounded("https://omarchy.org/news/rss.xml", "news.rss.cache");
    if let Some(xml) = news_xml {
        all_articles.extend(parse_rss(&xml));
    }

    // Fallback to built-in default articles if network and cache are unavailable
    if all_articles.is_empty() {
        all_articles = get_default_articles();
    }

    // Deduplicate by ID
    let mut seen_ids = HashSet::new();
    let mut deduped = Vec::new();
    for a in all_articles {
        if seen_ids.insert(a.id.clone()) {
            deduped.push(a);
        }
    }

    // Sort by date descending (newest first)
    deduped.sort_by(|a, b| b.date.cmp(&a.date));

    // Determine installed version and latest release version
    let installed_ver = get_installed_omarchy_version();
    let mut latest_release = "v4.0.3".to_string();
    for a in &deduped {
        if a.category == "Release" {
            if let Some(tag) = a.title.split(':').next() {
                let clean_tag = tag.trim();
                if is_version_tag(clean_tag) {
                    latest_release = clean_tag.to_string();
                    break;
                }
            }
        }
    }

    let is_updated = if installed_ver.is_empty() {
        true
    } else {
        is_version_up_to_date(&installed_ver, &latest_release)
    };

    // Apply read state
    let state = load_state();
    let read_set: HashSet<String> = state.read_ids.into_iter().collect();
    for a in &mut deduped {
        if read_set.contains(&a.id) {
            a.is_read = true;
        }
    }

    (deduped, installed_ver, latest_release, is_updated)
}

pub fn send_desktop_notification(article: &Article) {
    let prefix = match article.category.as_str() {
        "Release" => "OMARCHY RELEASE UPDATE",
        "Foundation" => "OMACOM FOUNDATION DISPATCH",
        "Distro" => "OMARCHY DISTRO ANNOUNCEMENT",
        "Community" => "OMARCHY COMMUNITY",
        "Ecosystem" => "OMARCHY ECOSYSTEM",
        _ => "OMANEWS DISPATCH",
    };

    let summary = sanitize_plain_text(&format!("{}: {}", prefix, article.title), 180);
    let body_line1 = sanitize_plain_text(&format!("{} • {}", article.date, article.author), 140);
    let body_line2 = sanitize_plain_text(&article.excerpt, 220);
    let body = format!("{}\n{}", body_line1, body_line2);

    let env_owned = session_env_pairs();
    let env_refs: Vec<(&str, &str)> = env_owned
        .iter()
        .map(|(k, v)| (k.as_str(), v.as_str()))
        .collect();

    let glyph = "\u{f045a}";
    let status = run_cmd_bounded(
        "/usr/bin/omarchy-notification-send",
        &[
            "--app-name",
            "OmaNews",
            "-g",
            glyph,
            "-u",
            "normal",
            "--",
            &summary,
            &body,
        ],
        &env_refs,
        Instant::now() + Duration::from_secs(2),
        1024,
    );

    if status.is_none() {
        let _ = run_cmd_bounded(
            "/usr/bin/notify-send",
            &[
                "--app-name=OmaNews",
                "-i",
                "dialog-information",
                "--urgency=normal",
                "--",
                &summary,
                &body,
            ],
            &env_refs,
            Instant::now() + Duration::from_secs(2),
            1024,
        );
    }
}

pub fn check_and_notify_latest(articles: &[Article]) {
    if let Some(latest) = articles.first() {
        let mut state = load_state();
        if state.last_notified_id != latest.id {
            send_desktop_notification(latest);
            state.last_notified_id = latest.id.clone();
            let _ = save_state(&state);
        }
    }
}

fn copy_text_to_clipboard(url: &str) -> bool {
    let env_owned = session_env_pairs();
    let candidates: &[(&str, &[&str])] = &[
        ("/usr/bin/wl-copy", &[]),
        ("/usr/bin/xclip", &["-selection", "clipboard"]),
    ];

    for (bin, args) in candidates {
        let mut cmd = Command::new(bin);
        cmd.args(*args)
            .env_clear()
            .env("PATH", "/usr/bin:/bin")
            .env("LC_ALL", "C")
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::null());
        for (k, v) in &env_owned {
            cmd.env(k, v);
        }

        let Ok(mut child) = cmd.spawn() else {
            continue;
        };
        let wrote = match child.stdin.take() {
            Some(mut stdin) => stdin.write_all(url.as_bytes()).is_ok(),
            None => false,
        };
        let ok = child.wait().map(|s| s.success()).unwrap_or(false);
        if wrote && ok {
            return true;
        }
    }

    false
}

fn open_external_url(url: &str) -> bool {
    Command::new("/usr/bin/xdg-open")
        .args(["--", url])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .is_ok()
}

fn run() -> ExitCode {
    let args: Vec<String> = env::args().collect();

    // Handle URL actions immediately without unnecessary network fetches.
    if let Some(idx) = args.iter().position(|a| a == "--read") {
        let Some(target_url) = args.get(idx + 1) else {
            eprintln!("Usage: omacomnews-engine --read <https://url>");
            return ExitCode::FAILURE;
        };
        if !is_safe_https_url(target_url) {
            eprintln!("Security Warning: Rejected invalid or non-HTTPS URL");
            return ExitCode::FAILURE;
        }
        return if open_external_url(target_url) {
            ExitCode::SUCCESS
        } else {
            eprintln!("Failed to launch /usr/bin/xdg-open");
            ExitCode::FAILURE
        };
    }

    if let Some(idx) = args.iter().position(|a| a == "--copy-url") {
        let Some(url) = args.get(idx + 1) else {
            eprintln!("Usage: omacomnews-engine --copy-url <https://url>");
            return ExitCode::FAILURE;
        };
        if !is_safe_https_url(url) {
            eprintln!("Security Warning: Rejected invalid or non-HTTPS URL");
            return ExitCode::FAILURE;
        }
        return if copy_text_to_clipboard(url) {
            println!("Dispatched URL to clipboard: {}", url);
            ExitCode::SUCCESS
        } else {
            eprintln!("Failed to copy URL to clipboard (requires wl-copy or xclip)");
            ExitCode::FAILURE
        };
    }

    // Single article mark read: --mark-read-single <id> or --mark-read <id>
    if let Some(idx) = args.iter().position(|a| a == "--mark-read-single") {
        if let Some(target_id) = args.get(idx + 1) {
            if is_valid_article_id(target_id) {
                let mut state = load_state();
                if !state.read_ids.contains(target_id) {
                    state.read_ids.push(target_id.clone());
                    let _ = save_state(&state);
                }
                println!("Article {} marked as read.", target_id);
                return ExitCode::SUCCESS;
            }
        }
        eprintln!("Invalid or missing article ID");
        return ExitCode::FAILURE;
    }

    if let Some(idx) = args.iter().position(|a| a == "--mark-read") {
        if let Some(target_id) = args.get(idx + 1) {
            if !target_id.starts_with("--") {
                if !is_valid_article_id(target_id) {
                    eprintln!("Invalid article ID");
                    return ExitCode::FAILURE;
                }
                let mut state = load_state();
                if !state.read_ids.contains(target_id) {
                    state.read_ids.push(target_id.clone());
                    let _ = save_state(&state);
                }
                println!("Article {} marked as read.", target_id);
                return ExitCode::SUCCESS;
            }
        }
    }

    let (articles, installed_version, latest_release, is_system_updated) = get_all_articles();

    if args.iter().any(|a| a == "--check-notify") {
        check_and_notify_latest(&articles);
        println!("Notification check complete.");
        return ExitCode::SUCCESS;
    }

    if let Some(idx) = args.iter().position(|a| a == "--notify") {
        let target = if let Some(id) = args.get(idx + 1) {
            if !id.starts_with("--") {
                articles.iter().find(|a| &a.id == id)
            } else {
                articles.first()
            }
        } else {
            articles.first()
        };

        if let Some(art) = target {
            send_desktop_notification(art);
            let mut state = load_state();
            state.last_notified_id = art.id.clone();
            let _ = save_state(&state);
            println!("Notification dispatched for: {}", art.title);
        }
        return ExitCode::SUCCESS;
    }

    // Mark all read: --mark-all-read or bare --mark-read
    if args.iter().any(|a| a == "--mark-all-read" || a == "--mark-read") {
        let mut state = load_state();
        for a in &articles {
            if !state.read_ids.contains(&a.id) {
                state.read_ids.push(a.id.clone());
            }
        }
        let _ = save_state(&state);
        println!("All articles and updates marked as read.");
        return ExitCode::SUCCESS;
    }

    let unread = articles.iter().filter(|a| !a.is_read).count();
    let total = articles.len();
    let latest_title = articles
        .first()
        .map(|a| a.title.clone())
        .unwrap_or_default();
    let latest_date = articles
        .first()
        .map(|a| a.date.clone())
        .unwrap_or_default();

    if args.iter().any(|a| a == "--status") {
        let text = if unread > 0 {
            format!("OMANEWS: {} NEW", unread)
        } else {
            format!("OMANEWS: {}", latest_release)
        };

        let ver_display = if installed_version.is_empty() {
            "unknown"
        } else {
            &installed_version
        };
        let tooltip = format!(
            "OmaNews Hub\nOmarchy Version: {}\nLatest Release: {}\nLatest Dispatch: {}\nDate: {}\nUnread: {}\nEngine: Native Rust",
            ver_display, latest_release, latest_title, latest_date, unread
        );

        let out = StatusOutput {
            text,
            tooltip,
            class: if unread > 0 {
                "active".to_string()
            } else {
                "normal".to_string()
            },
        };
        return match serde_json::to_string(&out) {
            Ok(json) => {
                println!("{}", json);
                ExitCode::SUCCESS
            }
            Err(_) => ExitCode::FAILURE,
        };
    }

    if args.iter().any(|a| a == "--json") {
        let state = NewsState {
            status: "OK".to_string(),
            total,
            unread,
            installed_version,
            latest_release,
            is_system_updated,
            latest_title,
            latest_date,
            articles,
        };
        return match serde_json::to_string(&state) {
            Ok(json) => {
                println!("{}", json);
                ExitCode::SUCCESS
            }
            Err(_) => ExitCode::FAILURE,
        };
    }

    // Default console output
    let ver_display = if installed_version.is_empty() {
        "unknown"
    } else {
        &installed_version
    };
    println!("==========================================================================================");
    println!("                                   OMANEWS DESKTOP HUB                                   ");
    println!("==========================================================================================");
    println!(
        "Omarchy Installed: {} | Latest Distro Release: {} (Up to date: {})",
        ver_display, latest_release, is_system_updated
    );
    println!("Total Dispatches & Releases: {} | Unread: {}", total, unread);
    println!("------------------------------------------------------------------------------------------");
    println!("{:<12} {:<12} {:<54} {:<8}", "DATE", "CATEGORY", "TITLE", "STATUS");
    println!("------------------------------------------------------------------------------------------");
    for a in &articles {
        let mark = if a.is_read { "READ" } else { "NEW" };
        let short_title = truncate_chars(&a.title, 52);
        println!(
            "{:<12} [{:<10}] {:<54} [{}]",
            a.date, a.category, short_title, mark
        );
    }
    println!("==========================================================================================");
    ExitCode::SUCCESS
}

fn main() -> ExitCode {
    run()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_version_comparison() {
        assert!(is_version_up_to_date("4.0.3-1", "v4.0.3"));
        assert!(is_version_up_to_date("4.1.0-1", "v4.0.3"));
        assert!(is_version_up_to_date("4.10.0-1", "v4.2.0"));
        assert!(!is_version_up_to_date("4.0.2-1", "v4.0.3"));
        assert!(!is_version_up_to_date("4.2.0-1", "v4.10.0"));
        assert!(is_version_up_to_date("4.6", "v4.6.0"));
        assert!(!is_version_up_to_date("invalid", "v4.0.3"));
        assert!(!is_version_up_to_date("4.0.3", "v"));
    }

    #[test]
    fn test_article_id_validation() {
        assert!(is_valid_article_id("release-v4.0.3"));
        assert!(!is_valid_article_id(""));
        assert!(!is_valid_article_id("--help"));
        assert!(!is_valid_article_id("bad\nid"));
    }

    #[test]
    fn test_news_state_json_roundtrip() {
        let orig = NewsState {
            status: "OK".to_string(),
            total: 1,
            unread: 1,
            installed_version: "4.6.0-1".to_string(),
            latest_release: "v4.6.0".to_string(),
            is_system_updated: true,
            latest_title: "Omarchy 4.6".to_string(),
            latest_date: "2026-12-29".to_string(),
            articles: vec![Article {
                id: "release-v4.6.0".to_string(),
                title: "Omarchy 4.6".to_string(),
                date: "2026-12-29".to_string(),
                author: "omacom".to_string(),
                excerpt: "Safe excerpt".to_string(),
                url: "https://github.com/omacom/omarchy/releases/tag/v4.6.0".to_string(),
                category: "Release".to_string(),
                is_read: false,
            }],
        };
        let encoded = serde_json::to_string(&orig).unwrap();
        let decoded: NewsState = serde_json::from_str(&encoded).unwrap();
        assert_eq!(orig, decoded);
    }
}
