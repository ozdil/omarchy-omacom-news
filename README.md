# OmaNews - Official Omarchy Linux News and Release Hub

[![Buy Me A Coffee](https://img.shields.io/badge/Buy_Me_A_Coffee-Support_Development-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/ozdil)

![OmaNews Preview](preview.png)

Official Omarchy Linux news dispatches, distribution releases, and desktop notification hub for Omarchy Linux.

Author: Ozan Özdil (ozdil)  
License: MIT  
Version: 1.5.0  
Plugin ID: `ozdil.omacom-news`

---

## Features

- Multi-Feed Aggregator: Combines official Omarchy News (`omarchy.org/news/rss.xml`), GitHub distribution releases (`omacom/omarchy/releases.atom`), and local OS package version checks (`pacman -Q omarchy`).
- Category Classification: Automatic categorization for Release, Foundation, Distro, Community, and Ecosystem dispatches with clean status badges.
- Native Rust Engine: Hardened backend with isolated process groups, bounded buffers, strict HTTPS URL validation, and sanitized feed parsing.
- Desktop Notifications: Native desktop alerts (`omarchy-notification-send` with `notify-send` fallback) when fresh releases or news dispatches are published.
- Native Quickshell UI: Omarchy 4.6 / Qt 6.12 compatible bar widget (`Panel.qml`) and standalone dashboard (`qml/shell.qml`) with category tabs (`All`, `News`, `Releases`, `Foundation`, `Distro`, `Ecosystem`), search, keyboard navigation, clipboard copy (`c`), external open (`o`), and in-app `ReaderModal`.
- Offline Resilience: Automatic local caching (`0600` files in a `0700` directory) and built-in fallback dispatches for offline operation.

---

## Requirements

- `cargo` and `rustc` (Rust toolchain, for building from source)
- `curl` (for HTTPS feed fetching)
- `libnotify` (for desktop alerts via `notify-send`)
- `pacman` (for local package version checks)
- `wl-clipboard` (`wl-copy`) or `xclip` (optional, for clipboard link copy)

---

## Installation and Setup

### Why Building from Source is Required
Precompiled binaries are not committed to this Git repository. The native Rust engine must be compiled from source on your local machine after adding the plugin.

### Step 1: Add the Plugin to Omarchy
```bash
omarchy plugin add https://github.com/ozdil/omarchy-omacom-news.git
```

### Step 2: Build the Native Engine
Navigate to the plugin directory and compile the engine:
```bash
cd ~/.config/omarchy/plugins/ozdil.omacom-news
cargo build --release --locked
install -m 755 target/release/omacomnews-engine ./omacomnews-engine
```

### Step 3: Add to Omarchy Shell Configuration
Add `ozdil.omacom-news` to `bar.layout.right` in `~/.config/omarchy/shell.json`:
```json
{
  "id": "ozdil.omacom-news"
}
```

### Step 4: Restart Shell
```bash
omarchy-restart-shell
```

---

## Usage

```bash
# Toggle the bar widget panel (or fall back to standalone dashboard)
./omacomnews-dashboard

# Launch the standalone Quickshell dashboard directly
./omacomnews-dashboard --standalone

# Output formatted status summary JSON
./omacomnews-status

# Output machine-readable JSON feed state
./omacomnews-engine --json

# Mark one article or all articles as read
./omacomnews-engine --mark-read-single <article-id>
./omacomnews-engine --mark-all-read

# Copy or open a validated HTTPS dispatch URL
./omacomnews-engine --copy-url https://omarchy.org/news
./omacomnews-engine --read https://omarchy.org/news

# Dispatch notification if a newer item exists
./omacomnews-engine --check-notify
```

---

## Security and Architecture

- **Subprocess Isolation:** Subprocesses execute in isolated process groups (`cmd.process_group(0)`) with cleared environments, non-blocking I/O, bounded output caps, and strict monotonic deadlines.
- **Network Hardening:** `curl` enforces `--fail --proto =https --proto-redir =https --max-redirs 5 --max-filesize 1048576 --connect-timeout 2 --max-time 3` and `--` argument separation.
- **Feed & URL Sanitization:** RSS/Atom parsing strips scripts, styles, comments, HTML tags, control/BiDi characters, decodes entities in a single pass, and enforces strict `https://` URL validation before copying or opening external links.
- **State File Hardening:** State and cache files reside under `$XDG_DATA_HOME/omarchy/omacom-news` (or `$HOME/.local/share/omarchy/omacom-news`, no `/tmp` fallback) with `0700` directory mode, `0600` file mode, symlink rejection (`O_NOFOLLOW`), owner UID checks, bounded reads, and unpredictable atomic writes (`O_EXCL`).
- **Plain Text UI:** All dynamic text rendered in QML components uses `textFormat: Text.PlainText`.

---

## Support & Sponsorship

If you find OmaNews useful and want to support independent Linux development:

<a href="https://buymeacoffee.com/ozdil" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" style="height: 50px !important;width: 180px !important;" ></a>

---

## License

MIT License. See [LICENSE](LICENSE) for details.
