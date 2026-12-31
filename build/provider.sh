#!/bin/sh
# platform: host-agnostic
# spec: docs/HOW-IT-WORKS.md "Building" -- an explicit staged provider for development.
#       Do not infer the dependency from a local installation or the Ringbuoy version.
: "${RECAULK_PREFIX:?set RECAULK_PREFIX to the staged Recaulk tree}"
case "$RECAULK_PREFIX" in /*) ;; *) echo "RECAULK_PREFIX must be absolute" >&2; exit 1 ;; esac
rc_include="$RECAULK_PREFIX/share/recaulk/kernel"
rc="$(cat "$RECAULK_PREFIX/share/recaulk/version")"
case "$rc" in *[!0-9.]*|'') echo "Invalid Recaulk version" >&2; exit 1 ;; esac
printf '%s\n' "$rc" | grep -Eq '^20[0-9]{2}[01][0-9][0-3][0-9]\.[1-9][0-9]?$' || { echo "Invalid Recaulk version" >&2; exit 1; }
if command -v sha256sum >/dev/null 2>&1; then
  rc_header="$(sha256sum < "$rc_include/kpatch.h")"
else
  rc_header="$(shasum -a 256 < "$rc_include/kpatch.h")"
fi
rc_header="${rc_header%% *}"
[ "$rc_header" = 7fd07cc2de2a543f7aae2bb3d7199ba8313002c43d2d6abc00f7e42d0b874e2c ] || {
  echo "Unreviewed RecaulkPatch header" >&2; exit 1;
}
