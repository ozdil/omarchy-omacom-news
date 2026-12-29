# OmaNews - Official Omarchy Linux News and Release Hub

[![Buy Me A Coffee](https://img.shields.io/badge/Buy_Me_A_Coffee-Support_Development-FFDD00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/ozdil)

![OmaNews Preview](preview.png)

Official Omarchy Linux news dispatches, distribution releases, and desktop notification hub for Omarchy Linux.

Author: Ozan Özdil (ozdil)  
License: MIT  
Version: 1.5.1  
Plugin ID: `ozdil.omacom-news`

---

## Features

- Multi-Feed Aggregator: Combines official Omarchy News (`omarchy.org/news/rss.xml`), GitHub distribution releases (`omacom/omarchy/releases.atom`), and local OS package version checks (`pacman -Q omarchy`).
- Category Classification: Automatic categorization for Release, Foundation, Distro, Community, and Ecosystem dispatches with clean status badges.
- Native Rust Engine: Hardened backend with isolated process groups, bounded buffers, strict HTTPS URL validation, and sanitized feed parsing.
- Automatic Verified Engine Setup: Downloads the official static Linux `omacomnews-engine` binary (`x86_64` or `aarch64`) on first use, verifies pinned SHA-256 digests for both archive and executable, and installs into a per-user directory with no elevated privileges.
- Desktop Notifications: Native desktop alerts (`omarchy-notification-send` with `notify-send` fallback) when fresh releases or news dispatches are published.
- Native Quickshell UI: Omarchy 4.6 / Qt 6.12 compatible bar widget (`Panel.qml`) and standalone dashboard (`qml/shell.qml`) with category tabs (`All`, `News`, `Releases`, `Foundation`, `Distro`, `Ecosystem`), search, keyboard navigation, clipboard copy (`c`), external open (`o`), and in-app `ReaderModal`.
- Offline Resilience: Automatic local caching (`0600` files in a `0700` directory) and built-in fallback dispatches for offline operation.

---

## Requirements

- `curl` (for HTTPS feed fetching and first-use engine download)
- `tar`, `gzip`, `sha256sum` (standard core utilities for verifying and extracting the engine archive)
- `libnotify` (for desktop alerts via `notify-send`)
- `pacman` (for local package version checks)
- `wl-clipboard` (`wl-copy`) or `xclip` (optional, for clipboard link copy)

No Rust toolchain is required for end users.

---

## Installation

Add and enable the plugin in one command:

```bash
omarchy plugin add https://github.com/ozdil/omarchy-omacom-news.git --enable
```

If you prefer adding it manually to `~/.config/omarchy/shell.json`, place `ozdil.omacom-news` in `bar.layout.right`:

```json
{
  "id": "ozdil.omacom-news"
}
```

Then restart the shell:

```bash
omarchy-restart-shell
```

### Automatic First-Use Engine Download

Precompiled binaries are not committed to this Git repository. On first launch (via the bar widget, standalone dashboard, `omacomnews-status`, or `omacomnews-dashboard --cli`), `scripts/install-engine.sh` runs under a 180-second timeout and:

1. Detects your Linux architecture (`x86_64` or `aarch64`).
2. Downloads the static `musl` tarball from the immutable `engine-v1.5.1` release (backing `v1.5.1` with GitHub Actions SLSA build provenance) over HTTPS only (`--proto '=https' --tlsv1.2 --proto-redir '=https'`).
3. Verifies the pinned SHA-256 digest of the `.tar.gz` archive **before** extracting `omacomnews-engine` and verifies the pinned SHA-256 digest of the extracted binary **before** installing it atomically via `install -m 755` and `mv -f`.
4. Stores the executable in your per-user directory (`${XDG_DATA_HOME:-$HOME/.local/share}/omarchy-omacom-news/omacomnews-engine`) with no elevated privileges, no system package changes, and no `PATH` edits.

If the first download fails (for example, while offline), automatic polling stays paused and a **Retry** button appears in the widget and dashboard.

### Uninstall Cleanup

Removing the plugin leaves the downloaded engine binary and cached feed state untouched. To remove them as well:

```bash
rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/omarchy-omacom-news"
rm -rf "${XDG_DATA_HOME:-$HOME/.local/share}/omarchy/omacom-news"
```

---

## Usage

```bash
# Toggle the bar widget panel (or fall back to standalone dashboard)
./omacomnews-dashboard

# Launch the standalone Quickshell dashboard directly
./omacomnews-dashboard --standalone

# Output formatted status summary JSON (ensures verified engine first)
./omacomnews-status

# Pass engine flags through omacomnews-status
./omacomnews-status --json

# Call the thin dispatcher directly (never downloads; exits 127 if missing)
./bin/omacomnews-engine --json

# Mark one article or all articles as read
./bin/omacomnews-engine --mark-read-single <article-id>
./bin/omacomnews-engine --mark-all-read

# Copy or open a validated HTTPS dispatch URL
./bin/omacomnews-engine --copy-url https://omarchy.org/news
./bin/omacomnews-engine --read https://omarchy.org/news

# Dispatch notification if a newer item exists
./bin/omacomnews-engine --check-notify

# Check whether the pinned binary is installed and matches SHA-256 (offline)
./scripts/install-engine.sh --check
```

---

## Security and Architecture

- **Verified Binary Installation:** `scripts/install-engine.sh` checks pinned `TAR_SHA` and `BIN_SHA` digests with `sha256sum -c -`, guards concurrent runs with `flock`, stages into a unique `mktemp` file inside `$DATA`, and atomically swaps via `mv -f`. Engine releases ship SLSA provenance attestations (`gh attestation verify <tarball> --repo ozdil/omarchy-omacom-news`).
- **Subprocess Isolation:** Subprocesses execute in isolated process groups (`cmd.process_group(0)`) with cleared environments, non-blocking I/O, bounded output caps, and strict monotonic deadlines.
- **Network Hardening:** `curl` enforces `--fail --proto =https --proto-redir =https --max-redirs 5 --max-filesize 1048576 --connect-timeout 2 --max-time 3` and `--` argument separation.
- **Feed & URL Sanitization:** RSS/Atom parsing strips scripts, styles, comments, HTML tags, control/BiDi characters, decodes entities in a single pass, and enforces strict `https://` URL validation before copying or opening external links.
- **State File Hardening:** State and cache files reside under `$XDG_DATA_HOME/omarchy/omacom-news` (or `$HOME/.local/share/omarchy/omacom-news`, no `/tmp` fallback) with `0700` directory mode, `0600` file mode, symlink rejection (`O_NOFOLLOW`), owner UID checks, bounded reads, and unpredictable atomic writes (`O_EXCL`).
- **Plain Text UI:** All dynamic text rendered in QML components uses `textFormat: Text.PlainText`.

---

## Development

Contributors building or verifying from source require Rust (`cargo`, `rustc`) and `shellcheck`:

```bash
cargo clippy --all-targets -- -D warnings
cargo test --locked
shellcheck omacomnews-dashboard omacomnews-status
shellcheck -s sh bin/omacomnews-engine scripts/install-engine.sh
shellcheck tests/test-installer.sh
bash tests/test-installer.sh
```

---

## Support & Sponsorship

If you find OmaNews useful and want to support independent Linux development:

<a href="https://buymeacoffee.com/ozdil" target="_blank"><img src="https://cdn.buymeacoffee.com/buttons/v2/default-yellow.png" alt="Buy Me A Coffee" style="height: 50px !important;width: 180px !important;" ></a>

---

## License

MIT License. See [LICENSE](LICENSE) for details.
