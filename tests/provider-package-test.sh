#!/bin/sh
# platform: host-agnostic
# spec: docs/HOW-IT-WORKS.md "Building" -- one checked package supplies the build header and the guest dependency.
set -eu
cd "$(dirname "$0")/.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/provider-package.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
pkg="${RECAULK_TEST_PKG:-}"
if [ -z "$pkg" ]; then
  : "${RECAULK_PREFIX:?set RECAULK_PREFIX}"
  pkg="$RECAULK_PREFIX/../provider.pkg"
fi
[ -s "$pkg" ] || { echo "FAIL: set RECAULK_TEST_PKG to the matching installer"; exit 1; }
. build/provider.sh
if command -v sha256sum >/dev/null 2>&1; then hash="$(sha256sum < "$pkg")"; else hash="$(shasum -a 256 < "$pkg")"; fi
hash="${hash%% *}"
pin="$tmp/pin"
stage() { sh build/stage-provider.sh "$pin" "$tmp/$1" "$pkg"; }
printf '%s %s\n' "$rc" "$hash" > "$pin"
prefix="$(stage 'matching input')"
cmp "$prefix/share/recaulk/kernel/kpatch.h" "$rc_include/kpatch.h"
cmp "$prefix/../provider.pkg" "$pkg"
[ "$(cat "$prefix/../provider.sha256")" = "$hash" ]
reject() {
  if stage "$1" > "$tmp/log" 2>&1; then echo "FAIL: accepted $1"; exit 1; fi
  grep -qF "$2" "$tmp/log" || { cat "$tmp/log"; exit 1; }
  [ ! -e "$tmp/$1" ] || { echo "FAIL: published incomplete stage"; exit 1; }
}
printf '20000101.1 %s\n' "$hash" > "$pin"
reject mismatch "staged version differs"
printf '%s %064d\n' "$rc" 0 > "$pin"
reject corrupt "package verification failed"
printf '%s %s\n%s %s\n' "$rc" "$hash" "$rc" "$hash" > "$pin"
reject ambiguous "expected one pin"
# spec: docs/HOW-IT-WORKS.md "Tests" -- refuse package changes before any guest installation.
printf '%s %s\n' "$rc" "$hash" > "$pin"
sh tests/guest/provider.sh check "$pin" "$pkg"
printf '%s %064d\n' "$rc" 0 > "$pin"
if sh tests/guest/provider.sh check "$pin" "$pkg" 2>/dev/null; then exit 1; fi
if RINGBUOY_KEXT_LOAD=0 sh tests/guest/provider.sh install "$pin" "$pkg" 2>"$tmp/error"; then exit 1; fi
grep -q 'disposable' "$tmp/error"
printf 'invalid %s\n' "$hash" > "$pin"
if sh tests/guest/provider.sh check "$pin" "$pkg" 2>"$tmp/error"; then echo "FAIL: accepted malformed version"; exit 1; fi
grep -q 'invalid version' "$tmp/error"
echo "provider package OK"
