#!/bin/sh
# platform: host-agnostic
# spec: docs/HOW-IT-WORKS.md "Building" -- the staged header and product version determine the dependency.
set -eu
cd "$(dirname "$0")/.."
tmp="$(mktemp -d "${TMPDIR:-/tmp}/provider-test.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
root="$tmp/staged tree"
data="$root/share/recaulk"
mkdir -p "$data/kernel"
check() { RECAULK_PREFIX="$1" sh -ec '. build/provider.sh; printf "%s\n" "$rc"'; }
reject() {
  if check "$1" >"$tmp/output" 2>"$tmp/error"; then
    echo "FAIL: provider accepted $2"
    exit 1
  fi
}
reject '' 'no prefix'
reject "$root" 'absent version'
printf '%s\n' 20261230.1 > "$data/version"
reject "$root" 'absent header'
cp "${RECAULK_PREFIX:?}/share/recaulk/kernel/kpatch.h" "$data/kernel/kpatch.h"
script="$PWD/build/provider.sh"
if (cd "$tmp" && RECAULK_PREFIX='staged tree' sh -ec '. "$1"' sh "$script") 2>"$tmp/error"; then
  echo "FAIL: accepted a valid provider at a relative path"
  exit 1
fi
grep -q 'must be absolute' "$tmp/error" || exit 1
for v in 20261230.1 20261230.99; do
  printf '%s\n' "$v" > "$data/version"
  [ "$(check "$root")" = "$v" ] || exit 1
done
for v in unknown 19991230.1 20265230.1 20261270.1 20261230.0 20261230.01 20261230.100 20261230.1.2; do
  printf '%s\n' "$v" > "$data/version"
  reject "$root" "$v"
done
printf '%s\n' 20261230.1 > "$data/version"
printf '\n' >> "$data/kernel/kpatch.h"
reject "$root" 'changed header'
echo 'provider OK'
