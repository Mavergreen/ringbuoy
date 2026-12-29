#!/bin/sh
# platform: host-agnostic
# spec: docs/HOW-IT-WORKS.md "The kext"
# usage: VERSION=YYYYMMDD.N sh build/build-kext.sh OUT
#   OUT/obj/*.o, OUT/Ringbuoy.kext: built by shipyard's build-kext.sh, whose header says how. This names what is ours: the
#   sources, the pinned clang22 and cctools, and SDK when set.
#   For the tests: KEXT_SRC (default src/kfix) and KEXT_NAME (default Ringbuoy) build another kext the same way,
#   and KEXT_CFLAGS adds defines (the 10.9 tests' gate and kernel-file variants), split at spaces.
set -eu
SELF="$(cd "$(dirname "$0")" && pwd)"
. "$SELF/lib.sh"
OUT="${1:?usage: VERSION=YYYYMMDD.N sh build/build-kext.sh OUT}"
: "${VERSION:?build-kext: VERSION (YYYYMMDD.N) required}"
ringbuoy_tools
inc="$MAVERICKS_ROOT/src/kext"
if [ "${KEXT_NAME:-Ringbuoy}" = Ringbuoy ]; then
  . "$SELF/provider.sh"
  inc="$rc_include"
fi
cctools="$(sh "$SHIPYARD_SCRIPTS/fetch_cctools.sh" "$MAVERICKS_ROOT/components/cctools" "$OUT/tools/cctools")"
sh "$SHIPYARD_SCRIPTS/build-kext.sh" --name "${KEXT_NAME:-Ringbuoy}" --src "${KEXT_SRC:-$MAVERICKS_ROOT/src/kfix}" \
  --include "$inc" --version "$VERSION" --version-macro RINGBUOY_VERSION \
  --clang22 "$CL" --cctools "$cctools" ${SDK:+--sdk "$SDK"} "$OUT" -- ${KEXT_CFLAGS:-}
