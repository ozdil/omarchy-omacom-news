#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
REAL_INSTALLER="${REPO_ROOT}/scripts/install-engine.sh"
REAL_DISPATCHER="${REPO_ROOT}/bin/omacomnews-engine"
REAL_STATUS="${REPO_ROOT}/omacomnews-status"
REAL_DASHBOARD="${REPO_ROOT}/omacomnews-dashboard"

if [[ ! -x "${REAL_INSTALLER}" ]]; then
  echo "FAIL: ${REAL_INSTALLER} is missing or not executable" >&2
  exit 1
fi
if [[ ! -x "${REAL_DISPATCHER}" ]]; then
  echo "FAIL: ${REAL_DISPATCHER} is missing or not executable" >&2
  exit 1
fi

TMP_ROOT="$(mktemp -d "${TMPDIR:-/tmp}/omanews-installer-test.XXXXXX")"
cleanup() {
  rm -rf -- "${TMP_ROOT}"
}
trap cleanup EXIT HUP INT TERM

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local msg="$3"
  if [[ "${expected}" != "${actual}" ]]; then
    fail "${msg}: expected '${expected}', got '${actual}'"
  fi
}

# Build synthetic deterministic test archive & payload (no production test hooks).
make_fixture_archive() {
  local out_dir="$1"
  local label="$2"
  mkdir -p "${out_dir}/stage"
  cat > "${out_dir}/stage/omacomnews-engine" <<EOF
#!/bin/sh
printf 'FIXTURE:%s ARGS:%s\n' '${label}' "\$*"
EOF
  chmod 755 "${out_dir}/stage/omacomnews-engine"
  tar --sort=name --mtime='UTC 1970-01-01' --owner=0 --group=0 --numeric-owner \
    -C "${out_dir}/stage" -cf - omacomnews-engine | gzip -n > "${out_dir}/fixture.tar.gz"
  BIN_SHA="$(sha256sum "${out_dir}/stage/omacomnews-engine" | awk '{print $1}')"
  TAR_SHA="$(sha256sum "${out_dir}/fixture.tar.gz" | awk '{print $1}')"
}

# Create a patched test copy of scripts/install-engine.sh with fixture digests.
make_test_installer() {
  local dest_file="$1"
  local tar_sha="$2"
  local bin_sha="$3"
  local ver
  ver="$(awk -F'"' '/^VERSION="/ { print $2; exit }' "${REAL_INSTALLER}")"
  mkdir -p "$(dirname -- "${dest_file}")"
  python3 - "$REAL_INSTALLER" "$dest_file" "$tar_sha" "$bin_sha" <<'PY'
import re, sys
src, dst, tar_sha, bin_sha = sys.argv[1:5]
text = open(src, "r", encoding="utf-8").read()
text, n_tar = re.subn(r'TAR_SHA="[0-9a-f]{64}"', f'TAR_SHA="{tar_sha}"', text)
text, n_bin = re.subn(r'BIN_SHA="[0-9a-f]{64}"', f'BIN_SHA="{bin_sha}"', text)
if n_tar < 1 or n_bin < 1:
    raise SystemExit(f"expected pinned SHA placeholders in installer (tar={n_tar}, bin={n_bin})")
open(dst, "w", encoding="utf-8").write(text)
PY
  chmod 755 "${dest_file}"
  FIXTURE_VER="${ver}"
}

make_fake_uname() {
  local shim_dir="$1"
  local os_name="$2"
  local arch_name="$3"
  mkdir -p "${shim_dir}"
  cat > "${shim_dir}/uname" <<EOF
#!/bin/sh
case "\${1:-}" in
  -s) printf '%s\n' '${os_name}' ;;
  -m) printf '%s\n' '${arch_name}' ;;
  *) /usr/bin/uname "\$@" ;;
esac
EOF
  chmod 755 "${shim_dir}/uname"
}

make_fake_curl() {
  local shim_dir="$1"
  local archive_path="$2"
  local mode="$3"
  local log_file="${4:-}"
  mkdir -p "${shim_dir}"
  cat > "${shim_dir}/curl" <<EOF
#!/bin/sh
set -eu
OUT=""
while [ "\$#" -gt 0 ]; do
  case "\$1" in
    -o) OUT="\$2"; shift 2 ;;
    *) shift ;;
  esac
done
if [ -n '${log_file}' ]; then
  printf 'curl\n' >> '${log_file}'
fi
case '${mode}' in
  copy)
    cp -- '${archive_path}' "\$OUT"
    ;;
  delay-copy)
    sleep 0.3
    cp -- '${archive_path}' "\$OUT"
    ;;
  hang)
    sleep 30 &
    CHILD=\$!
    if [ -n '${log_file}' ]; then
      printf '%s\n' "\$CHILD" > '${log_file}.pid'
    fi
    wait "\$CHILD"
    ;;
esac
EOF
  chmod 755 "${shim_dir}/curl"
}

FIX_OK="${TMP_ROOT}/fix_ok"
make_fixture_archive "${FIX_OK}" "v1"
OK_BIN_SHA="${BIN_SHA}"
OK_TAR_SHA="${TAR_SHA}"

FIX_ALT="${TMP_ROOT}/fix_alt"
make_fixture_archive "${FIX_ALT}" "tampered"
ALT_BIN_SHA="${BIN_SHA}"
ALT_TAR_SHA="${TAR_SHA}"

# 1. Happy path + stamp + permissions + zero leftovers
echo "Test 1: happy path install and stamp"
T1="${TMP_ROOT}/t1"
mkdir -p "${T1}/home" "${T1}/xdg" "${T1}/plugin/scripts"
make_test_installer "${T1}/plugin/scripts/install-engine.sh" "${OK_TAR_SHA}" "${OK_BIN_SHA}"
make_fake_uname "${T1}/bin" "Linux" "x86_64"
make_fake_curl "${T1}/bin" "${FIX_OK}/fixture.tar.gz" "copy" "${T1}/curl.log"
HOME="${T1}/home" XDG_DATA_HOME="${T1}/xdg" PATH="${T1}/bin:${PATH}" \
  /bin/sh "${T1}/plugin/scripts/install-engine.sh" --ensure
DEST="${T1}/xdg/omarchy-omacom-news/omacomnews-engine"
STAMP="${T1}/xdg/omarchy-omacom-news/version"
[[ -x "${DEST}" ]] || fail "binary not executable after install"
assert_eq "${OK_BIN_SHA}" "$(sha256sum "${DEST}" | awk '{print $1}')" "installed binary digest"
assert_eq "${FIXTURE_VER}:${OK_BIN_SHA}" "$(cat "${STAMP}")" "version stamp content"
[[ -z "$(find "${T1}/xdg/omarchy-omacom-news" -name '.omacomnews-engine.*' -o -name '.version.*')" ]] || fail "leftover temp files"
assert_eq "1" "$(wc -l < "${T1}/curl.log" | tr -d ' ')" "curl called once on initial install"

# 2. --check pass/fail + fast-path idempotency (no curl call)
echo "Test 2: --check and fast-path idempotency"
HOME="${T1}/home" XDG_DATA_HOME="${T1}/xdg" PATH="${T1}/bin:${PATH}" \
  /bin/sh "${T1}/plugin/scripts/install-engine.sh" --check
HOME="${T1}/home" XDG_DATA_HOME="${T1}/xdg" PATH="${T1}/bin:${PATH}" \
  /bin/sh "${T1}/plugin/scripts/install-engine.sh" --ensure
assert_eq "1" "$(wc -l < "${T1}/curl.log" | tr -d ' ')" "idempotent --ensure must not re-download"
printf 'stale\n' > "${STAMP}"
if HOME="${T1}/home" XDG_DATA_HOME="${T1}/xdg" PATH="${T1}/bin:${PATH}" \
  /bin/sh "${T1}/plugin/scripts/install-engine.sh" --check >/dev/null 2>&1; then
  fail "--check must fail when stamp is stale"
fi
HOME="${T1}/home" XDG_DATA_HOME="${T1}/xdg" PATH="${T1}/bin:${PATH}" \
  /bin/sh "${T1}/plugin/scripts/install-engine.sh" --ensure
assert_eq "${FIXTURE_VER}:${OK_BIN_SHA}" "$(cat "${STAMP}")" "--ensure refreshes stamp without re-download"
assert_eq "1" "$(wc -l < "${T1}/curl.log" | tr -d ' ')" "stamp repair must not re-download when binary hash matches"

# 3. Tampered archive SHA rejected (no binary installed)
echo "Test 3: tampered archive SHA rejected"
T3="${TMP_ROOT}/t3"
mkdir -p "${T3}/home" "${T3}/xdg" "${T3}/plugin/scripts"
make_test_installer "${T3}/plugin/scripts/install-engine.sh" "${OK_TAR_SHA}" "${OK_BIN_SHA}"
make_fake_uname "${T3}/bin" "Linux" "x86_64"
make_fake_curl "${T3}/bin" "${FIX_ALT}/fixture.tar.gz" "copy"
if HOME="${T3}/home" XDG_DATA_HOME="${T3}/xdg" PATH="${T3}/bin:${PATH}" \
  /bin/sh "${T3}/plugin/scripts/install-engine.sh" --ensure >/dev/null 2>&1; then
  fail "tampered archive must fail"
fi
[[ ! -e "${T3}/xdg/omarchy-omacom-news/omacomnews-engine" ]] || fail "binary created on bad archive SHA"
[[ -z "$(find "${T3}/xdg" -name '.omacomnews-engine.*' -o -name '.version.*')" ]] || fail "leftover temp files on bad archive SHA"

# 4. Valid archive SHA wrapping wrong binary SHA rejected
echo "Test 4: tampered binary SHA rejected"
T4="${TMP_ROOT}/t4"
mkdir -p "${T4}/home" "${T4}/xdg" "${T4}/plugin/scripts"
make_test_installer "${T4}/plugin/scripts/install-engine.sh" "${ALT_TAR_SHA}" "${OK_BIN_SHA}"
make_fake_uname "${T4}/bin" "Linux" "x86_64"
make_fake_curl "${T4}/bin" "${FIX_ALT}/fixture.tar.gz" "copy"
if [[ "${ALT_BIN_SHA}" == "${OK_BIN_SHA}" ]]; then
  fail "fixture setup error: ALT_BIN_SHA must differ from OK_BIN_SHA"
fi
if HOME="${T4}/home" XDG_DATA_HOME="${T4}/xdg" PATH="${T4}/bin:${PATH}" \
  /bin/sh "${T4}/plugin/scripts/install-engine.sh" --ensure >/dev/null 2>&1; then
  fail "mismatched binary SHA must fail"
fi
[[ ! -e "${T4}/xdg/omarchy-omacom-news/omacomnews-engine" ]] || fail "binary created on bad binary SHA"
[[ -z "$(find "${T4}/xdg" -name '.omacomnews-engine.*' -o -name '.version.*')" ]] || fail "leftover temp files on bad binary SHA"

# 5. Unsupported arch exits 2 on real installer
echo "Test 5: unsupported architecture exits 2"
T5="${TMP_ROOT}/t5"
mkdir -p "${T5}/home" "${T5}/xdg"
make_fake_uname "${T5}/bin" "Linux" "riscv64"
set +e
HOME="${T5}/home" XDG_DATA_HOME="${T5}/xdg" PATH="${T5}/bin:${PATH}" \
  /bin/sh "${REAL_INSTALLER}" --ensure >/dev/null 2>&1
RC=$?
set -e
assert_eq "2" "${RC}" "unsupported arch exit code"

# 6. Unknown flag exits 2
echo "Test 6: unknown flag exits 2"
set +e
/bin/sh "${REAL_INSTALLER}" --bogus >/dev/null 2>&1
RC=$?
set -e
assert_eq "2" "${RC}" "unknown flag exit code"

# 7. Concurrent installs sharing XDG_DATA_HOME
echo "Test 7: concurrent installs"
T7="${TMP_ROOT}/t7"
mkdir -p "${T7}/home" "${T7}/xdg" "${T7}/plugin/scripts"
make_test_installer "${T7}/plugin/scripts/install-engine.sh" "${OK_TAR_SHA}" "${OK_BIN_SHA}"
make_fake_uname "${T7}/bin" "Linux" "x86_64"
make_fake_curl "${T7}/bin" "${FIX_OK}/fixture.tar.gz" "delay-copy"
HOME="${T7}/home" XDG_DATA_HOME="${T7}/xdg" PATH="${T7}/bin:${PATH}" \
  /bin/sh "${T7}/plugin/scripts/install-engine.sh" --ensure &
P1=$!
HOME="${T7}/home" XDG_DATA_HOME="${T7}/xdg" PATH="${T7}/bin:${PATH}" \
  /bin/sh "${T7}/plugin/scripts/install-engine.sh" --ensure &
P2=$!
wait "${P1}"
wait "${P2}"
assert_eq "${OK_BIN_SHA}" "$(sha256sum "${T7}/xdg/omarchy-omacom-news/omacomnews-engine" | awk '{print $1}')" "concurrent binary digest"
[[ -z "$(find "${T7}/xdg/omarchy-omacom-news" -name '.omacomnews-engine.*' -o -name '.version.*')" ]] || fail "leftover temp files after concurrent install"

# 8. Slow download killed by timeout (124) with no leftovers
echo "Test 8: timeout kill leaves no orphan binary or temp files"
T8="${TMP_ROOT}/t8"
mkdir -p "${T8}/home" "${T8}/xdg" "${T8}/plugin/scripts"
make_test_installer "${T8}/plugin/scripts/install-engine.sh" "${OK_TAR_SHA}" "${OK_BIN_SHA}"
make_fake_uname "${T8}/bin" "Linux" "x86_64"
make_fake_curl "${T8}/bin" "${FIX_OK}/fixture.tar.gz" "hang" "${T8}/curl.log"
set +e
HOME="${T8}/home" XDG_DATA_HOME="${T8}/xdg" PATH="${T8}/bin:${PATH}" \
  timeout --kill-after=2 2 /bin/sh "${T8}/plugin/scripts/install-engine.sh" --ensure >/dev/null 2>&1
RC=$?
set -e
assert_eq "124" "${RC}" "timeout exit code"
sleep 0.2
if [[ -f "${T8}/curl.log.pid" ]]; then
  CURL_SLEEP_PID="$(cat "${T8}/curl.log.pid")"
  if kill -0 "${CURL_SLEEP_PID}" 2>/dev/null; then
    fail "timeout left orphaned curl child PID ${CURL_SLEEP_PID}"
  fi
fi
[[ ! -e "${T8}/xdg/omarchy-omacom-news/omacomnews-engine" ]] || fail "binary exists after timeout"
[[ -z "$(find "${T8}/xdg" -name '.omacomnews-engine.*' -o -name '.version.*')" ]] || fail "leftover temp files after timeout"

# 9. Dispatcher exits 127 when missing (and ignores relative XDG_DATA_HOME)
echo "Test 9: bin/omacomnews-engine missing exits 127 and rejects relative XDG_DATA_HOME"
T9="${TMP_ROOT}/t9"
mkdir -p "${T9}/home"
set +e
HOME="${T9}/home" XDG_DATA_HOME="relative/path" /bin/sh "${REAL_DISPATCHER}" --status >/dev/null 2>&1
RC=$?
set -e
assert_eq "127" "${RC}" "missing dispatcher exit code"

# 10. Upgrade / stale-hash overwrite
echo "Test 10: stale-hash binary is overwritten atomically"
T10="${TMP_ROOT}/t10"
mkdir -p "${T10}/home" "${T10}/xdg/omarchy-omacom-news" "${T10}/plugin/scripts"
printf '#!/bin/sh\necho old\n' > "${T10}/xdg/omarchy-omacom-news/omacomnews-engine"
chmod 755 "${T10}/xdg/omarchy-omacom-news/omacomnews-engine"
make_test_installer "${T10}/plugin/scripts/install-engine.sh" "${OK_TAR_SHA}" "${OK_BIN_SHA}"
make_fake_uname "${T10}/bin" "Linux" "x86_64"
make_fake_curl "${T10}/bin" "${FIX_OK}/fixture.tar.gz" "copy"
HOME="${T10}/home" XDG_DATA_HOME="${T10}/xdg" PATH="${T10}/bin:${PATH}" \
  /bin/sh "${T10}/plugin/scripts/install-engine.sh" --ensure
assert_eq "${OK_BIN_SHA}" "$(sha256sum "${T10}/xdg/omarchy-omacom-news/omacomnews-engine" | awk '{print $1}')" "overwritten binary digest"

# 11. omacomnews-status passes --status by default and forwards explicit --json without --status
echo "Test 11: omacomnews-status default vs explicit args"
T11="${TMP_ROOT}/t11"
mkdir -p "${T11}/home" "${T11}/xdg" "${T11}/plugin/bin" "${T11}/plugin/scripts"
cp -- "${REAL_STATUS}" "${T11}/plugin/omacomnews-status"
cp -- "${REAL_DISPATCHER}" "${T11}/plugin/bin/omacomnews-engine"
chmod 755 "${T11}/plugin/omacomnews-status" "${T11}/plugin/bin/omacomnews-engine"
make_test_installer "${T11}/plugin/scripts/install-engine.sh" "${OK_TAR_SHA}" "${OK_BIN_SHA}"
make_fake_uname "${T11}/bin" "Linux" "x86_64"
make_fake_curl "${T11}/bin" "${FIX_OK}/fixture.tar.gz" "copy"
OUT_DEFAULT="$(HOME="${T11}/home" XDG_DATA_HOME="${T11}/xdg" PATH="${T11}/bin:${PATH}" "${T11}/plugin/omacomnews-status")"
OUT_JSON="$(HOME="${T11}/home" XDG_DATA_HOME="${T11}/xdg" PATH="${T11}/bin:${PATH}" "${T11}/plugin/omacomnews-status" --json)"
assert_eq "FIXTURE:v1 ARGS:--status" "${OUT_DEFAULT}" "omacomnews-status default arg"
assert_eq "FIXTURE:v1 ARGS:--json" "${OUT_JSON}" "omacomnews-status --json forwarding"

# 12. omacomnews-dashboard keeps LD_PRELOAD rejection and drops CARGO_HOME rejection / .cargo/bin
echo "Test 12: omacomnews-dashboard security env checks"
set +e
LD_PRELOAD=/nonexistent.so "${REAL_DASHBOARD}" --cli --status >/dev/null 2>&1
RC=$?
set -e
assert_eq "1" "${RC}" "omacomnews-dashboard must reject LD_PRELOAD"
if grep -q '\.cargo/bin' "${REAL_DASHBOARD}"; then
  fail "omacomnews-dashboard must not add .cargo/bin to PATH"
fi
if grep -q 'CARGO_HOME' "${REAL_DASHBOARD}"; then
  fail "omacomnews-dashboard must not reference obsolete CARGO_HOME build var"
fi

echo "ALL 12 INSTALLER & WRAPPER TESTS PASSED"
