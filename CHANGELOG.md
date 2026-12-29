# Changelog

All notable changes to this project will be documented in this file.

## [1.5.0] - 2026-12-29

### Fixed
- **Omarchy 4.6 / Qt 6.12 compatibility (`Panel.qml`):** Qualified `import qs.Commons as Commons` and `import QtQuick.Controls as QQC`, replaced all bare `Color.*` references with `Commons.Color.*`, standardized theme tokens (`vertical`, `barSize`, `foreground`, `accent`, `urgent`, `warning`, `textSecondary`, `textTertiary`, `subtleFill`, `hoverFill`, `selectedFill`, `fontFamily`), removed hardcoded surface/text hex colors, removed the hardcoded `/home/ozdil` fallback path, and used `root.barForeground` for active/inactive bar icon contrast.
- **UI & interaction fixes (`Panel.qml` & `qml/MainWindow.qml`):** Fixed card `MouseArea` stealing clicks from the copy-link button (`z: -1`), eliminated duplicated excerpt text inside `ReaderModal`, fixed tab overflow with compact elided pill tabs, added loading/error/empty states, improved keyboard modal guards (`Escape`, `Up`/`Down`, `Enter`, `c`, `o`, `a`, `1`-`6`, `r`), added scrollable clipping to `AboutModal` and `ReaderModal`, and updated launcher/status scripts (`omacomnews-dashboard` now preserves Omarchy/XDG/Wayland/DBus/Qt variables across `env -i`, prefers `omarchy-shell ozdil.omacom-news toggle`, and supports `--standalone`).
- **Standalone theme loader (`qml/theme/Theme.qml`):** Fixed `Qt.rgba` string-channel bug by converting parsed colors with `Qt.color(...)` before reading `.r`/`.g`/`.b`, fixed unquoted TOML hex parsing, added luminance-based light/dark detection when `mode` is omitted, standardized font families to `"JetBrainsMono Nerd Font"`, and used `XDG_STATE_HOME` fallback.
- **Rust panic & logic bugs:** Fixed UTF-8 byte-slice panics in excerpt truncation, console title truncation, ISO date slicing, and short `<![CDATA[]]>` handling; replaced 3-byte version prefix comparison with proper numeric semver tuple comparison; fixed `is_version_tag` matching words starting with `v`; passed session bus environment variables to desktop notification helpers with a fresh fallback deadline.

### Security
- **Strict feed & HTML sanitization (`src/feed.rs`):** Stripped `<script>`, `<style>`, `<noscript>`, `<iframe>`, `<object>`, `<svg>`, `<math>`, `<template>` blocks (including unclosed blocks), HTML comments, control/BiDi override characters, and HTML tags with single-pass entity decoding.
- **Strict HTTPS URL validation (`src/feed.rs`, `src/main.rs`, `Panel.qml`, `qml/MainWindow.qml`):** Enforced strict `https://` validation (rejecting `http://`, `javascript:`, `file:`, `data:`, userinfo `@`, whitespace/control/BiDi/backslash characters, invalid hosts/ports) before exposing, copying, or opening links via `/usr/bin/xdg-open --`.
- **Hardened feed fetching (`src/main.rs`):** Added `--fail`, `--proto =https`, `--proto-redir =https`, `--max-redirs 5`, `--max-filesize 1048576`, `--connect-timeout 2`, `--max-time 3`, dynamic `OmaNews/1.5.0` user agent, and `--` separator to `/usr/bin/curl`.
- **Hardened storage (`src/state.rs`):** Switched data directory resolution to `XDG_DATA_HOME` / `HOME/.local/share` (removed `/tmp` fallback), enforced `0700` dir and `0600` file permissions, rejected symlinks (`O_NOFOLLOW`) and traversal filenames, used unpredictable `O_EXCL` atomic temp writes, bounded read sizes, deduplicated/capped `read_ids`, and isolated unit tests from `$HOME`.
- **Clipboard & input hardening:** Used `/usr/bin/wl-copy` / `/usr/bin/xclip` with minimal env and exit-code verification; added UTF-8 byte counting and control/BiDi stripping to `qml/BoundedTextInput.qml`.
- **Metadata & CI:** Removed self-declared `"verified": true` from `manifest.json` and Verified badges from READMEs; added `.github/workflows/ci.yml` running manifest/version sync checks, `cargo clippy --all-targets -- -D warnings`, `cargo test --locked`, and `shellcheck`.

## [1.4.2] - 2026-09-08
- Used the heading font token in the reader modal.

## [1.4.1] - 2026-09-08
- Added dynamic manifest-backed About modal, `BoundedTextInput`, and `Text.PlainText` enforcement across UI text items.
