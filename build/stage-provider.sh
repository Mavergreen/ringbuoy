#!/bin/sh
# platform: host-agnostic
#   usage: stage-provider.sh PIN ABSOLUTE_NEW_DIRECTORY [LOCAL_PKG]
# spec: docs/HOW-IT-WORKS.md "Building" -- stage one verified installer for both build and guest.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/lib.sh"
. "$SHIPYARD_SCRIPTS/mavericks_fetch.sh"
fail() { echo "stage-provider: $*" >&2; exit 1; }
[ "$#" = 2 ] || [ "$#" = 3 ] || fail 'expected a pin, a new directory and optionally a package'
pin=$1
dest=$2
case "$dest" in /*) ;; *) fail 'destination must be absolute' ;; esac
[ ! -e "$dest" ] && [ ! -L "$dest" ] || fail 'destination exists'
. "$SELF/check-provider.sh"
read_provider_pin "$pin"
tmp="$(mktemp -d "$dest.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
url="https://github.com/Mavergreen/recaulk/releases/download/$version/recaulk-$version.pkg"
if [ "$#" = 3 ]; then
  [ -s "$3" ] && [ -f "$3" ] || fail 'missing local package'
  cp "$3" "$tmp/provider.pkg"
fi
shipyard_fetch_verified "$url" "$digest" "$tmp" provider.pkg || fail 'package verification failed'
sh "$SHIPYARD_SCRIPTS/pkg_read.sh" payload "$tmp/provider.pkg" dev.mavergreen.recaulk "$tmp/payload" >&2
mv "$tmp/payload/usr/local/mavergreen/recaulk" "$tmp/product"
RECAULK_PREFIX="$tmp/product"
. "$SELF/provider.sh"
[ "$version" = "$rc" ] || fail 'staged version differs from pin'
kext="$tmp/payload/Library/Extensions/RecaulkPatch.kext/Contents"
[ -x "$kext/MacOS/RecaulkPatch" ] || fail 'missing RecaulkPatch executable'
sd="$(sh "$SHIPYARD_SCRIPTS/fetch_stevedore.sh")"
expect() { [ "$("$sd" plist get "$1" "$2")" = "$3" ] || fail "unexpected $2 in $1"; }
expect "$RECAULK_PREFIX/mavergreen.plist" version "$version"
expect "$RECAULK_PREFIX/mavergreen.plist" identifier dev.mavergreen.recaulk
expect "$kext/Info.plist" CFBundleIdentifier dev.mavergreen.recaulk.patch
expect "$kext/Info.plist" CFBundleShortVersionString "$version"
expect "$kext/Info.plist" OSBundleCompatibleVersion 1.0.0
printf '%s\n' "$digest" > "$tmp/provider.sha256"
printf '%s\n' "$url" > "$tmp/provider.url"
rm -rf "$tmp/payload"
mv "$tmp" "$dest"
trap - EXIT
printf '%s/product\n' "$dest"
