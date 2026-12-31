#!/bin/sh
# platform: macOS-only -- reads the 10.9 guest's loaded kexts
#   usage: preflight.sh [KEXT_ID...]     fails, naming it, when a kext that patches the kernel (or one of KEXT_ID) is
#          already loaded: a patched kernel stays patched, so the tests would report on that kext's work
# spec: docs/HOW-IT-WORKS.md "Tests" -- each round needs a fresh boot of a kernel nothing has patched
set -eu
[ "$(sysctl -n kern.osversion)" = 13F1911 ] || { echo "FAIL: this guest runs $(sysctl -n kern.osversion), and every fix is 13F1911's"; exit 1; }
[ -f /Library/Extensions/RecaulkPatch.kext/Contents/MacOS/RecaulkPatch ] || { echo "FAIL: missing RecaulkPatch provider"; exit 1; }
fail=0
kextstat -l > /tmp/preflight.kexts
for id in dev.mavergreen.ringbuoy.kext dev.mavergreen.recaulk.kernelfixes wowfunhappy.KQueueScanContinuePatch "$@"; do
  if awk -v id="$id" '$6 == id { f = 1 } END { exit !f }' /tmp/preflight.kexts; then echo "FAIL: $id is already loaded, so this kernel is not fresh"; fail=1; fi
done
[ "$fail" = 0 ] && echo "preflight OK"
exit $fail
