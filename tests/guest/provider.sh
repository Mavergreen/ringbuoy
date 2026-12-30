#!/bin/sh
# platform: host-agnostic -- check reads a package. Only install runs in the disposable 10.9 guest.
# spec: docs/HOW-IT-WORKS.md "Tests" -- both rounds use the installer verified by the build.
set -eu
case "$1" in
  check) ;;
  install) [ "${RINGBUOY_KEXT_LOAD:-}" = 1 ] || { echo "requires disposable guest" >&2; exit 1; } ;;
  *) exit 2 ;;
esac
. "$(dirname "$0")/../../build/check-provider.sh"
check_provider "$2" "$3"
[ "$1" = install ] || exit 0
[ "$(uname -sr)" = 'Darwin 13.4.0' ] || exit 1
# platform: guarded macOS-only call -- the disposable guest installs on its boot volume.
sudo -n installer -pkg "$3" -target /
# platform: guarded macOS-only call -- verify the receipt on the guest.
[ "$(/usr/libexec/PlistBuddy -c 'Print :version' /usr/local/mavergreen/recaulk/mavergreen.plist)" = "$version" ]
# platform: guarded macOS-only call -- verify the bundle on the guest.
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' /Library/Extensions/RecaulkPatch.kext/Contents/Info.plist)" = "$version" ]
