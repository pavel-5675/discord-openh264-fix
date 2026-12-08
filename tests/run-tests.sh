#!/usr/bin/env bash
# Offline functional tests for discord-openh264-fix.
#
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd)
SCRIPT="$ROOT/discord-openh264-fix"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/openh264-tests.XXXXXX")
trap 'rm -rf -- "$WORK"' EXIT

PASS=0
FAIL=0

ok() {
  PASS=$((PASS + 1))
  printf 'ok   %s\n' "$1"
}

not_ok() {
  FAIL=$((FAIL + 1))
  printf 'FAIL %s\n' "$1" >&2
}

assert_eq() {
  local expected=$1 actual=$2 name=$3
  if [[ $actual == "$expected" ]]; then ok "$name"; else not_ok "$name (expected '$expected', got '$actual')"; fi
}

assert_contains() {
  local haystack=$1 needle=$2 name=$3
  if [[ $haystack == *"$needle"* ]]; then ok "$name"; else not_ok "$name (missing '$needle')"; fi
}

assert_not_exists() {
  if [[ ! -e $1 ]]; then ok "$2"; else not_ok "$2 (unexpectedly exists: $1)"; fi
}

sha_of() {
  sha256sum -- "$1" | cut -d' ' -f1
}

# Create a payload and its bzip2 package, used as the fake OpenH264 library.
printf 'fake openh264 library %s\n' "$RANDOM" >"$WORK/libtest.so"
bzip2 -c "$WORK/libtest.so" >"$WORK/libtest.so.bz2"
PAYLOAD_SHA=$(sha_of "$WORK/libtest.so")

# make_asar <path> <url> <sha> <filename> [version]
make_asar() {
  local path=$1 url=$2 sha=$3 filename=$4 version=${5:-9.9.9}
  mkdir -p -- "$(dirname -- "$path")"
  printf '%s\n' \
    "exports.OPENH264_PIN=Object.freeze({version:\"$version\",url:\"$url\",sha256:\"$sha\",filename:\"$filename\"})" \
    >"$path"
}

# new_home <name> -> prints the home dir and creates a Discord layout inside it
new_home() {
  local name=$1 home="$WORK/$1"
  mkdir -p -- "$home/.config/discord/app-1.0.172/resources"
  printf '%s\n' "$home"
}

run_script() {
  local home=$1
  shift
  HOME="$home" \
    XDG_CONFIG_HOME="$home/.config" \
    XDG_DATA_HOME="$home/.local/share" \
    "$SCRIPT" "$@"
}

# --- 1. help and version ----------------------------------------------------
if "$SCRIPT" --help >/dev/null; then ok "--help exits 0"; else not_ok "--help exits 0"; fi
if "$SCRIPT" --version >/dev/null; then ok "--version exits 0"; else not_ok "--version exits 0"; fi

# --- 2. happy path using a local file:// URL --------------------------------
HOME1=$(new_home happy)
make_asar "$HOME1/.config/discord/app-1.0.172/resources/app.asar" \
  "file://$WORK/libtest.so.bz2" "$PAYLOAD_SHA" libtest.so
CACHE1="$HOME1/.config/discord/discord_asset_cache/openh264"
BACKUP1="$HOME1/.local/share/discord-openh264"

if output=$(run_script "$HOME1" --config-dir "$HOME1/.config/discord" 2>&1); then
  ok "installs from a local package"
else
  not_ok "installs from a local package (output: $output)"
fi
assert_eq "$PAYLOAD_SHA" "$(sha_of "$CACHE1/libtest.so" 2>/dev/null || true)" "installed file has the pinned hash"
assert_eq "$PAYLOAD_SHA" "$(sha_of "$BACKUP1/libtest.so" 2>/dev/null || true)" "backup file has the pinned hash"
assert_contains "$output" "Downloaded from file://" "reports the download source"

# --- 3. idempotent second run ----------------------------------------------
if output=$(run_script "$HOME1" --config-dir "$HOME1/.config/discord" 2>&1); then
  ok "second run exits 0"
else
  not_ok "second run exits 0"
fi
assert_contains "$output" "Already installed and valid" "second run is a no-op"

# --- 4. stale cache files are removed after a successful install -----------
HOME2=$(new_home stale)
make_asar "$HOME2/.config/discord/app-1.0.172/resources/app.asar" \
  "file://$WORK/libtest.so.bz2" "$PAYLOAD_SHA" libtest.so
CACHE2="$HOME2/.config/discord/discord_asset_cache/openh264"
mkdir -p -- "$CACHE2"
touch -- "$CACHE2/libtest-old.so" "$CACHE2/junk"
if run_script "$HOME2" --config-dir "$HOME2/.config/discord" >/dev/null 2>&1; then
  ok "run with stale files succeeds"
else
  not_ok "run with stale files succeeds"
fi
assert_not_exists "$CACHE2/libtest-old.so" "stale file is removed"
assert_not_exists "$CACHE2/junk" "unrelated junk is removed"

# --- 5. --file with a verified local copy ----------------------------------
HOME3=$(new_home local)
make_asar "$HOME3/.config/discord/app-1.0.172/resources/app.asar" \
  "file://$WORK/does-not-exist.bz2" "$PAYLOAD_SHA" libtest.so
CACHE3="$HOME3/.config/discord/discord_asset_cache/openh264"
if output=$(run_script "$HOME3" --config-dir "$HOME3/.config/discord" --file "$WORK/libtest.so.bz2" 2>&1); then
  ok "--file installs a verified copy"
else
  not_ok "--file installs a verified copy"
fi
assert_eq "$PAYLOAD_SHA" "$(sha_of "$CACHE3/libtest.so" 2>/dev/null || true)" "--file installs correct bytes"

# --- 6. bad hash must fail and leave no library behind ----------------------
HOME4=$(new_home badhash)
printf 'tampered\n' >"$WORK/tampered.so"
bzip2 -c "$WORK/tampered.so" >"$WORK/tampered.so.bz2"
make_asar "$HOME4/.config/discord/app-1.0.172/resources/app.asar" \
  "file://$WORK/does-not-exist.bz2" "$PAYLOAD_SHA" libtest.so
CACHE4="$HOME4/.config/discord/discord_asset_cache/openh264"
if run_script "$HOME4" --config-dir "$HOME4/.config/discord" \
    --file "$WORK/tampered.so.bz2" --no-wayback >/dev/null 2>&1; then
  not_ok "hash mismatch makes the script fail"
else
  ok "hash mismatch makes the script fail"
fi
assert_not_exists "$CACHE4/libtest.so" "no file is installed after a hash mismatch"

# --- 7. missing pin is reported, not swallowed by set -e -------------------
HOME5=$(new_home nopin)
mkdir -p -- "$HOME5/.config/discord/app-1.0.172/resources"
printf 'no pin here\n' >"$HOME5/.config/discord/app-1.0.172/resources/app.asar"
if output=$(run_script "$HOME5" --config-dir "$HOME5/.config/discord" 2>&1); then
  not_ok "missing pin fails"
else
  ok "missing pin fails"
fi
assert_contains "$output" "OPENH264_PIN not found" "missing pin has a clear error message"

# --- 8. dry run changes nothing --------------------------------------------
HOME6=$(new_home dryrun)
make_asar "$HOME6/.config/discord/app-1.0.172/resources/app.asar" \
  "file://$WORK/libtest.so.bz2" "$PAYLOAD_SHA" libtest.so
CACHE6="$HOME6/.config/discord/discord_asset_cache/openh264"
if output=$(run_script "$HOME6" --config-dir "$HOME6/.config/discord" --dry-run 2>&1); then
  ok "--dry-run exits 0"
else
  not_ok "--dry-run exits 0"
fi
assert_contains "$output" "Would install into" "--dry-run reports the target"
assert_not_exists "$CACHE6/libtest.so" "--dry-run writes nothing"

# --- 9. missing config dir is an error -------------------------------------
if run_script "$HOME6" --config-dir "$WORK/nope" >/dev/null 2>&1; then
  not_ok "missing config dir fails"
else
  ok "missing config dir fails"
fi

# --- 10. tolerates whitespace in the pin object ----------------------------
HOME7=$(new_home spaced)
printf '%s\n' \
  "exports.OPENH264_PIN = Object.freeze( {version: \"9.9.9\", url: \"file://$WORK/libtest.so.bz2\", sha256: \"$PAYLOAD_SHA\", filename: \"libtest.so\"} )" \
  >"$HOME7/.config/discord/app-1.0.172/resources/app.asar"
CACHE7="$HOME7/.config/discord/discord_asset_cache/openh264"
if run_script "$HOME7" --config-dir "$HOME7/.config/discord" >/dev/null 2>&1; then
  ok "parses a pretty-printed pin"
else
  not_ok "parses a pretty-printed pin"
fi
assert_eq "$PAYLOAD_SHA" "$(sha_of "$CACHE7/libtest.so" 2>/dev/null || true)" "pretty-printed pin installs correct bytes"

# --- 11. auto-detects multiple Discord channels ----------------------------
HOME8=$(new_home multi)
mkdir -p -- "$HOME8/.config/discordptb/app-1.0.172/resources"
make_asar "$HOME8/.config/discord/app-1.0.172/resources/app.asar" \
  "file://$WORK/libtest.so.bz2" "$PAYLOAD_SHA" libtest.so
make_asar "$HOME8/.config/discordptb/app-1.0.172/resources/app.asar" \
  "file://$WORK/libtest.so.bz2" "$PAYLOAD_SHA" libtest.so
if output=$(run_script "$HOME8" 2>&1); then
  ok "auto-detects multiple channels"
else
  not_ok "auto-detects multiple channels"
fi
assert_contains "$output" "==> $HOME8/.config/discord" "processes the stable channel"
assert_contains "$output" "==> $HOME8/.config/discordptb" "processes the PTB channel"
assert_eq "$PAYLOAD_SHA" "$(sha_of "$HOME8/.config/discord/discord_asset_cache/openh264/libtest.so" 2>/dev/null || true)" "stable cache is populated"
assert_eq "$PAYLOAD_SHA" "$(sha_of "$HOME8/.config/discordptb/discord_asset_cache/openh264/libtest.so" 2>/dev/null || true)" "PTB cache is populated"

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
((FAIL == 0))
