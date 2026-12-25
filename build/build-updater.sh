#!/bin/sh
# platform: host-agnostic
#   usage: build-updater.sh VERSION OUTDIR     prints OUTDIR/ringbuoy-updater.app, built x86_64 for 10.9 by shipyard's
#          build_updater.sh with the pinned clang22; the build's log goes to stderr
set -eu
cd "$(dirname "$0")/.."
. build/lib.sh
[ $# -eq 2 ] || { echo "usage: build-updater.sh VERSION OUTDIR" >&2; exit 2; }
sh "$SHIPYARD_SCRIPTS/build_updater.sh" --product ringbuoy --display-name "Ringbuoy for Mavericks" --version "$1" \
  --confirm-title "Ringbuoy for Mavericks updated" \
  --confirm-body "The new kernel fixes take effect the next time you restart." \
  --pubkey updater/ed25519_key.pub --clang22-pin components/clang22 --arch x86_64 --generic-icon --out-dir "$2"
