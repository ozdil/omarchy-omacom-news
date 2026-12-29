#!/bin/sh
set -eu

VERSION="1.5.1"
# Immutable engine-v1.5.1 release backs v1.5.1 with SLSA build provenance (identical src/, Cargo.toml, and Cargo.lock).
ENGINE_TAG="engine-v1.5.1"

MODE="--ensure"
if [ "$#" -gt 1 ]; then
  printf 'Usage: %s [--check | --ensure]\n' "$0" >&2
  exit 2
fi
if [ "$#" -eq 1 ]; then
  case "$1" in
    --check | --ensure) MODE="$1" ;;
    *)
      printf 'Usage: %s [--check | --ensure]\n' "$0" >&2
      exit 2
      ;;
  esac
fi

case "$(uname -s 2>/dev/null || true):$(uname -m 2>/dev/null || true)" in
  Linux:x86_64 | Linux:amd64)
    ARCH="x86_64"
    TAR_SHA="6ae07411ed509b0b891f6502fcdc512ac13f5800b59297e234ae84f362672cb3"
    BIN_SHA="ca87607c459167ffc5aa05c7fa47c00c0b9cb8793a57f8dcd15e8843fdc4e89a"
    ;;
  Linux:aarch64 | Linux:arm64)
    ARCH="aarch64"
    TAR_SHA="df43b4beffb5e90582a9bce28d334931fdc4ea9284fc4123dbc510f70bea440e"
    BIN_SHA="dd927abdd79542ac5e5293a1072d54094f00e9b10a69b2bbc601fdf2fac632d2"
    ;;
  *)
    printf 'Unsupported platform for omacomnews-engine: %s %s\n' \
      "$(uname -s 2>/dev/null || printf unknown)" \
      "$(uname -m 2>/dev/null || printf unknown)" >&2
    exit 2
    ;;
esac

case "${XDG_DATA_HOME:-}" in
  /*) DATA_BASE="${XDG_DATA_HOME%/}" ;;
  *) DATA_BASE="${HOME:?HOME is not set}/.local/share" ;;
esac

DATA="${DATA_BASE}/omarchy-omacom-news"
BIN="${DATA}/omacomnews-engine"
STAMP="${DATA}/version"
EXPECTED_STAMP="${VERSION}:${BIN_SHA}"

verify_installed_bin() {
  [ -x "$BIN" ] && printf '%s  %s\n' "$BIN_SHA" "$BIN" | sha256sum -c - >/dev/null 2>&1
}

verify_stamp() {
  [ -f "$STAMP" ] && [ "$(cat "$STAMP" 2>/dev/null || true)" = "$EXPECTED_STAMP" ]
}

if [ "$MODE" = "--check" ]; then
  if verify_installed_bin && verify_stamp; then
    exit 0
  fi
  exit 1
fi

TMP=""
DEST_TMP=""
STAMP_TMP=""

cleanup() {
  if [ -n "$DEST_TMP" ]; then
    rm -f -- "$DEST_TMP"
  fi
  if [ -n "$STAMP_TMP" ]; then
    rm -f -- "$STAMP_TMP"
  fi
  if [ -n "$TMP" ]; then
    rm -rf -- "$TMP"
  fi
}

trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

write_stamp() {
  STAMP_TMP="$(mktemp "${DATA}/.version.XXXXXX")"
  printf '%s\n' "$EXPECTED_STAMP" > "$STAMP_TMP"
  chmod 644 "$STAMP_TMP"
  mv -f -- "$STAMP_TMP" "$STAMP"
  STAMP_TMP=""
}

mkdir -p "$DATA"
if command -v flock >/dev/null 2>&1; then
  exec 9>"${DATA}/.install.lock"
  flock -w 120 9 || exit 1
fi

if verify_installed_bin; then
  if ! verify_stamp; then
    write_stamp
  fi
  exit 0
fi

ASSET="omacomnews-engine-${VERSION}-linux-${ARCH}.tar.gz"
URL="https://github.com/ozdil/omarchy-omacom-news/releases/download/${ENGINE_TAG}/${ASSET}"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/omarchy-omacom-news.XXXXXX")"
ARCHIVE="${TMP}/${ASSET}"

curl -fsSL --proto '=https' --tlsv1.2 --proto-redir '=https' \
  --max-redirs 5 --retry 2 --retry-delay 2 --connect-timeout 10 --max-time 60 \
  "$URL" -o "$ARCHIVE"

printf '%s  %s\n' "$TAR_SHA" "$ARCHIVE" | sha256sum -c - >&2
tar -xzf "$ARCHIVE" -C "$TMP" omacomnews-engine
printf '%s  %s\n' "$BIN_SHA" "${TMP}/omacomnews-engine" | sha256sum -c - >&2

DEST_TMP="$(mktemp "${DATA}/.omacomnews-engine.XXXXXX")"
install -m 755 "${TMP}/omacomnews-engine" "$DEST_TMP"
mv -f -- "$DEST_TMP" "$BIN"
DEST_TMP=""

write_stamp
